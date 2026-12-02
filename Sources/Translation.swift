import SwiftUI

@MainActor
final class Translation: ObservableObject {
    @Published var input = "" { didSet { if oldValue != input { cancel(); output = "" } } }
    @Published var output = ""
    @Published var error = ""
    @Published private(set) var busy = false
    private var task: Task<Void, Never>?

    func cancel() {
        task?.cancel()
        task = nil
        busy = false
        error = ""
    }

    func translate() {
        cancel()
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        guard text.count <= 30000 else { error = "请将原文分为 30000 字以内的选段。"; return }
        busy = true
        task = Task {
            do {
                let tokenFile = URL.applicationSupportDirectory.appending(path: "HyTranslator/data/api-token")
                let token = try String(contentsOf: tokenFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
                var request = URLRequest(url: URL(string: "http://127.0.0.1:17865/api/translate")!)
                request.httpMethod = "POST"
                request.timeoutInterval = 300
                request.setValue(token, forHTTPHeaderField: "X-Hy-Token")
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.httpBody = try JSONEncoder().encode(["text":text, "direction":"auto", "style":"technical"])
                let (data, response) = try await URLSession.shared.data(for: request)
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
                struct Reply: Decodable { let translation: String }
                let translation = try JSONDecoder().decode(Reply.self, from: data).translation
                try Task.checkCancellation()
                output = translation
            } catch {
                guard !Task.isCancelled else { return }
                self.error = "本机 Hy Translator 未完成翻译。\(error.localizedDescription)"
            }
            guard !Task.isCancelled else { return }
            busy = false
        }
    }
}

struct TranslationPane: View {
    @Environment(\.interfaceScale) private var interfaceScale
    @ObservedObject var model: Translation
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                DockGrip(pane: .translation)
                Text("翻译").fontWeight(.semibold).modifier(DockGrabRegion(pane: .translation))
                Spacer().frame(maxHeight: .infinity).modifier(DockGrabRegion(pane: .translation))
                if model.busy { ProgressView().controlSize(.small).accessibilityLabel("正在翻译") }
            }.font(.system(size: 12 * interfaceScale)).padding(.horizontal, 10).frame(height: max(32, 36 * interfaceScale))
            Divider()
            ScrollView {
                Group {
                    if !model.error.isEmpty { Text(verbatim: model.error).foregroundStyle(.secondary) }
                    else if !model.output.isEmpty { Text(verbatim: model.output).textSelection(.enabled) }
                    else if !model.busy { Text("选中源码或 PDF 中的文字，按 ⌘T 翻译。").foregroundStyle(.secondary) }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(12)
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }.background(Color(nsColor: .textBackgroundColor))
    }
}

@objc protocol DeskSelectionTranslating {
    func translateDeskSelection(_ sender: Any?)
}
