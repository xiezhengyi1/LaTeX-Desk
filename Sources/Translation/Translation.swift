import SwiftUI

@MainActor
final class Translation: ObservableObject {
    @Published var input = "" { didSet { if oldValue != input { cancel(); output = "" } } }
    @Published var output = ""
    @Published var error = ""
    @Published private(set) var busy = false
    @Published private(set) var progress: (completed: Int, total: Int)?
    private var task: Task<Void, Never>?

    deinit { task?.cancel() }

    func cancel() {
        task?.cancel()
        task = nil
        busy = false
        progress = nil
        error = ""
    }

    func stop() {
        cancel()
        error = "已停止翻译。"
    }

    func translate() {
        cancel()
        output = ""
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        guard text.count <= 30000 else { error = "请将原文分为 30000 字以内的选段。"; return }
        busy = true
        let service = TranslationService.saved
        task = Task { [weak self] in
            defer {
                if !Task.isCancelled {
                    self?.busy = false
                    self?.progress = nil
                    self?.task = nil
                }
            }
            do {
                _ = try await service.translate(text) { output, completed, total in
                    guard !Task.isCancelled else { return }
                    self?.output = output
                    self?.progress = (completed, total)
                }
            } catch {
                guard !Task.isCancelled else { return }
                self?.error = "翻译失败。\(error.localizedDescription)"
            }
        }
    }
}

struct TranslationPane: View {
    @Environment(\.interfaceScale) private var interfaceScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var docked = true
    var showsHeader = true
    @ObservedObject var model: Translation
    var body: some View {
        VStack(spacing: 0) {
            if showsHeader {
                HStack {
                    if docked { DockGrip(pane: .translation) }
                    Text("翻译").fontWeight(.medium)
                    if docked { Spacer().frame(maxHeight: .infinity).modifier(DockGrabRegion(pane: .translation)) } else { Spacer() }
                }.deskHeader(interfaceScale)
                    .modifier(PaneHeaderMenu(pane: .translation))
                DeskRule()
            }
            VStack(spacing: 0) {
                if model.busy {
                    TranslationLoading(progress: model.progress, stop: model.stop).padding(12)
                } else if !model.error.isEmpty {
                    Text(verbatim: model.error).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(12)
                }
                if model.output.isEmpty && !model.busy && model.error.isEmpty {
                    DeskPlaceholder(symbol: "character.bubble", title: "翻译所选文字",
                                    hint: showsHeader ? "在 PDF 中选择文字" : "在源码或 PDF 中选择文字", shortcut: "⌘T")
                } else {
                    ScrollView {
                        Text(verbatim: model.output).textSelection(.enabled)
                            .lineSpacing(4 * interfaceScale)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(12)
                    }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            }.animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: model.busy)
        }.background(DeskChrome.canvas)
    }
}

private struct TranslationLoading: View {
    @Environment(\.interfaceScale) private var scale
    var progress: (completed: Int, total: Int)?
    var stop: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10 * scale) {
            HStack {
                if let progress, progress.total > 1 {
                    Text("已译 \(progress.completed) / \(progress.total) 段")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                } else {
                    Text("正在翻译…").foregroundStyle(.secondary)
                }
                Spacer()
                Button("停止", action: stop).buttonStyle(.link)
            }.font(.system(size: 12 * scale))
            if let progress, progress.completed > 0 {
                ProgressView(value: Double(progress.completed), total: Double(progress.total))
                    .progressViewStyle(.linear)
                    .accessibilityLabel("翻译进度")
            } else {
                LoadingInk(lineWidths: [0.85, 1, 0.62], thickness: 6 * scale)
                    .frame(maxWidth: 320 * scale)
                    .frame(height: 32 * scale)
                    .accessibilityHidden(true)
            }
        }
    }
}

@objc protocol DeskSelectionTranslating {
    func translateDeskSelection(_ sender: Any?)
}
