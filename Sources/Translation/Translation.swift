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
                let service = TranslationService.saved
                let translation = try await service.translate(text, key:service.key())
                try Task.checkCancellation()
                output = translation
            } catch {
                guard !Task.isCancelled else { return }
                self.error = "翻译失败。\(error.localizedDescription)"
            }
            guard !Task.isCancelled else { return }
            busy = false
        }
    }
}

struct TranslationPane: View {
    @Environment(\.interfaceScale) private var interfaceScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var docked = true
    @State private var settings = false
    @ObservedObject var model: Translation
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                if docked { DockGrip(pane: .translation) }
                Text("翻译").fontWeight(.semibold)
                if docked { Spacer().frame(maxHeight: .infinity).modifier(DockGrabRegion(pane: .translation)) } else { Spacer() }
                Button { settings = true } label: { Image(systemName:"gearshape") }.buttonStyle(.plain).help("翻译服务设置")
            }.font(.system(size: 12 * interfaceScale)).padding(.horizontal, 10).frame(height: max(32, 36 * interfaceScale))
            Divider()
            ScrollView {
                Group {
                    if model.busy {
                        TranslationLoading()
                    } else if !model.error.isEmpty { Text(verbatim: model.error).foregroundStyle(.secondary) }
                    else if !model.output.isEmpty { Text(verbatim: model.output).textSelection(.enabled) }
                    else { Text("选中源码或 PDF 中的文字，按 ⌘T 翻译。").foregroundStyle(.secondary) }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(12)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: model.busy)
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }.background(Color(nsColor: .textBackgroundColor))
        .sheet(isPresented:$settings) { TranslationSettings { model.cancel() } }
    }
}

private struct TranslationLoading: View {
    @Environment(\.interfaceScale) private var scale

    var body: some View {
        VStack(alignment: .leading, spacing: 10 * scale) {
            Text("正在翻译…")
                .font(.system(size: 12 * scale))
                .foregroundStyle(.secondary)
            LoadingInk(lineWidths: [0.85, 1, 0.62], thickness: 6 * scale)
            .frame(maxWidth: 320 * scale)
            .frame(height: 32 * scale)
            .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
    }
}

@objc protocol DeskSelectionTranslating {
    func translateDeskSelection(_ sender: Any?)
}

private struct TranslationSettings: View {
    @Environment(\.dismiss) var dismiss
    @State private var service = TranslationService.saved
    @State private var secret = ""
    @State private var removeKey = false
    @State private var issue = ""
    let didSave: () -> Void
    var body: some View {
        Form {
            Picker("接口协议", selection:$service.api) {
                ForEach(TranslationAPI.allCases, id:\.self) { Text($0.rawValue).tag($0) }
            }.onChange(of:service.api) { _, api in service.endpoint = api.endpoint; service.model = "" }
            TextField("完整接口地址",text:$service.endpoint)
            if service.api != .hy { TextField("模型名称",text:$service.model) }
            SecureField("API 密钥（留空沿用该地址的密钥）", text:$secret)
            Toggle("清除此地址已保存的密钥",isOn:$removeKey)
            Text("选中文字会发送到以上地址。密钥存放在 macOS 钥匙串。").foregroundStyle(.secondary)
            if !issue.isEmpty { Text(issue).foregroundStyle(.red) }
            HStack {
                Spacer(); Button("取消") { dismiss() }
                Button("保存") {
                    do { try service.save(key:removeKey ? "" : secret.isEmpty ? nil : secret); didSave(); dismiss() }
                    catch { issue = error.localizedDescription }
                }.keyboardShortcut(.defaultAction)
            }
        }.onChange(of:service.endpoint) { _,_ in secret = ""; removeKey = false }
        .padding(24).frame(width:490)
    }
}
