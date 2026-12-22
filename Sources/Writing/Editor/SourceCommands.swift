import AppKit
import SwiftUI

/// The shortcut monitor, toolbar and contextual menu all address the same text view.
enum SourceCommand: Equatable {
    case line(LineAction), go, toggleFold, expandAll, forward, complete

    struct Binding {
        let command: SourceCommand
        let title: String
        let key: String
        let modifiers: NSEvent.ModifierFlags
        init(_ command: SourceCommand, _ title: String, _ key: String, _ modifiers: NSEvent.ModifierFlags = .command) {
            self.command = command
            self.title = title
            self.key = key
            self.modifiers = modifiers
        }

        var hint: String {
            let symbols: [(NSEvent.ModifierFlags, String)] = [(.control,"⌃"), (.option,"⌥"), (.shift,"⇧"), (.command,"⌘")]
            return symbols.filter { modifiers.contains($0.0) }.map(\.1).joined() + key.uppercased()
        }

        func matches(_ event: NSEvent) -> Bool {
            guard event.modifierFlags.intersection([.control,.option,.shift,.command]) == modifiers else { return false }
            switch key {
            case "↑": return event.keyCode == 126
            case "↓": return event.keyCode == 125
            case "⎋": return event.keyCode == 53
            default: return event.charactersIgnoringModifiers?.lowercased() == key
            }
        }
    }

    static let bindings: [Binding] = [
        Binding(.line(.comment), "切换行注释", "/"),
        Binding(.line(.indent), "增加缩进", "]"),
        Binding(.line(.outdent), "减少缩进", "["),
        Binding(.line(.select), "选中整行", "l"),
        Binding(.line(.moveUp), "向上移动行", "↑", .option),
        Binding(.line(.moveDown), "向下移动行", "↓", .option),
        Binding(.line(.copyUp), "向上复制行", "↑", [.shift,.option]),
        Binding(.line(.copyDown), "向下复制行", "↓", [.shift,.option]),
        Binding(.line(.delete), "删除整行", "k", [.shift,.command]),
        Binding(.go, "跳转到行或列…", "g", .control),
        Binding(.toggleFold, "折叠或展开当前区域", "[", [.option,.command]),
        Binding(.expandAll, "展开全部", "]", [.option,.command]),
        Binding(.forward, "在 PDF 中定位", "j", [.command,.shift]),
        Binding(.complete, "补全引用键", "⎋", .option)
    ]

    var needsTeX: Bool {
        switch self {
        case .go: return false
        case .line(let action): return action == .comment
        default: return true
        }
    }
}

@MainActor protocol SourceCommandResponder: AnyObject {
    func handleSourceKey(_ event: NSEvent) -> Bool
    func performSourceCommand(_ command: SourceCommand)
}

extension NSTextView {
    func applySourceEdit(_ edit: SourceEdit, title: String) {
        guard isEditable, !hasMarkedText(), !isHiddenOrHasHiddenAncestor else { return }
        breakUndoCoalescing()
        guard shouldChangeText(in: edit.range, replacementString: edit.text) else { return }
        replaceCharacters(in: edit.range, with: edit.text)
        didChangeText()
        setSelectedRange(edit.selection)
        scrollRangeToVisible(edit.selection)
        undoManager?.setActionName(title)
        breakUndoCoalescing()
    }
}

struct SourceCommandMenu: View {
    let target: FormatTarget
    var body: some View {
        Menu {
            ForEach(SourceCommand.bindings.indices, id: \.self) { i in
                let binding = SourceCommand.bindings[i]
                if binding.command == .go || binding.command == .line(.select) { Divider() }
                Button(binding.title + "    " + binding.hint) {
                    (target.view as? SourceCommandResponder)?.performSourceCommand(binding.command)
                }
            }
        } label: { Image(systemName: "ellipsis") }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .help("源码操作与快捷键").accessibilityLabel("源码操作与快捷键")
    }
}

// Column changes should only redraw the status label, not every workspace pane.
@MainActor final class SourceCursor: ObservableObject {
    @Published var column = 1
    weak var target: SourceCommandResponder?
    func reset() {
        column = 1
        target = nil
    }
}

struct SourceCursorLabel: View {
    let line: Int
    @ObservedObject var cursor: SourceCursor
    var body: some View {
        Button("行 \(line)，列 \(cursor.column)") { cursor.target?.performSourceCommand(.go) }
            .monospacedDigit().buttonStyle(.plain).help("跳转到行或列  ⌃G")
    }
}
