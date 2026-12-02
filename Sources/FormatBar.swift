import AppKit
import SwiftUI

enum TeXFormat: String, CaseIterable, Identifiable {
    case bold, italic, section, subsection, bullets, numbers, subsubsection, monospace, inlineMath, displayMath
    var id: Self { self }
    var title: String {
        switch self {
        case .bold: "加粗"; case .italic: "斜体"; case .section: "节标题"; case .subsection: "小节标题"
        case .bullets: "无序列表"; case .numbers: "有序列表"; case .subsubsection: "三级标题"
        case .monospace: "等宽文字"; case .inlineMath: "行内公式"; case .displayMath: "独立公式"
        }
    }
    var key: KeyEquivalent {
        switch self {
        case .bold: "b"; case .italic: "i"; case .section: "1"; case .subsection: "2"; case .subsubsection: "3"
        case .bullets: "u"; case .numbers: "o"; case .monospace: "k"; case .inlineMath: "m"; case .displayMath: "d"
        }
    }
    var modifiers: EventModifiers {
        switch self {
        case .bold,.italic,.section,.subsection,.subsubsection: .command
        case .bullets,.numbers: [.shift,.command]
        default: [.control,.command]
        }
    }
    static func shortcut(for event: NSEvent) -> Self? {
        let flags = event.modifierFlags.intersection([.command,.option,.shift,.control])
        guard flags.contains(.command), let letter = event.charactersIgnoringModifiers?.lowercased() else { return nil }
        return allCases.first { command in
            var wanted: NSEvent.ModifierFlags = .command
            if command.modifiers.contains(.shift) { wanted.insert(.shift) }
            if command.modifiers.contains(.control) { wanted.insert(.control) }
            return flags == wanted && letter == String(command.key.character)
        }
    }

    var hint: String {
        let extra = modifiers.contains(.shift) ? "⇧" : modifiers.contains(.control) ? "⌃" : ""
        return "\(title)  \(extra)⌘\(String(key.character).uppercased())"
    }
    var symbol: String? {
        switch self {
        case .bold: "bold"; case .italic: "italic"; case .bullets: "list.bullet"; case .numbers: "list.number"
        default: nil
        }
    }
    var isHeading: Bool { [.section, .subsection, .subsubsection].contains(self) }
    var isList: Bool { self == .bullets || self == .numbers }

    struct Edit {
        let range: NSRange
        let text: String
        let selection: NSRange
    }

    func edit(in source: NSString, range: NSRange) -> Edit {
        let selected = source.substring(with: range)
        let newline = source.range(of: "\r\n").location == NSNotFound ? "\n" : "\r\n"
        if isList, let edit = ListEditing.edit(in: source, selection: range, requested: self == .bullets ? "itemize" : "enumerate", newline: newline) {
            return edit
        }
        let placeholder = isHeading ? "标题" : isList ? "条目" : [.inlineMath,.displayMath].contains(self) ? "x" : "文字"
        var body = selected.isEmpty ? placeholder : selected
        var head: String, tail: String
        switch self {
        case .bold: (head,tail) = ("\\textbf{","}")
        case .italic: (head,tail) = ("\\textit{","}")
        case .monospace: (head,tail) = ("\\texttt{","}")
        case .inlineMath: (head,tail) = ("\\(","\\)")
        case .displayMath: (head,tail) = ("\\[" + newline, newline + "\\]")
        case .section, .subsection, .subsubsection: (head,tail) = ("\\" + rawValue + "{","}")
        case .bullets, .numbers:
            let name = self == .bullets ? "itemize" : "enumerate"
            let lines = body.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            body = lines.isEmpty ? placeholder : lines.joined(separator: newline + "  \\item ")
            (head,tail) = ("\\begin{" + name + "}" + newline + "  \\item ", newline + "\\end{" + name + "}")
        }

        if [.bold, .italic, .monospace, .inlineMath].contains(self), range.length > 0 {
            // A second press on the selected contents removes the surrounding markup.
            let h = (head as NSString).length, t = (tail as NSString).length
            if range.location >= h, NSMaxRange(range) + t <= source.length,
               source.substring(with: NSRange(location: range.location-h, length:h)) == head,
               source.substring(with: NSRange(location:NSMaxRange(range),length:t)) == tail {
                let whole = NSRange(location:range.location-h,length:h+range.length+t)
                return Edit(range: whole,text:selected,selection:NSRange(location:whole.location,length:range.length))
            }
        }
        if isHeading || isList || self == .displayMath {
            let eol = CharacterSet.newlines
            let before = range.location > 0 ? UnicodeScalar(source.character(at:range.location-1)) : nil
            if let before, !eol.contains(before) { head = newline + head }
            let end = NSMaxRange(range)
            let after = end < source.length ? UnicodeScalar(source.character(at:end)) : nil
            if let after, !eol.contains(after) { tail += newline }
        }
        return Edit(range:range,text:head + body + tail,
                    selection:NSRange(location:range.location + (head as NSString).length,length:(body as NSString).length))
    }

    @MainActor func apply(to view: NSTextView) {
        guard !view.hasMarkedText(), view.isEditable else { return }
        view.window?.makeFirstResponder(view)
        let edit = edit(in: view.string as NSString, range: view.selectedRange())
        guard view.shouldChangeText(in: edit.range, replacementString: edit.text) else { return }
        view.breakUndoCoalescing()
        view.replaceCharacters(in: edit.range, with: edit.text)
        view.didChangeText()
        view.setSelectedRange(edit.selection)
        view.scrollRangeToVisible(edit.selection)
        view.undoManager?.setActionName(title)
        view.breakUndoCoalescing()
    }
}

@objc protocol TeXFormattingResponder { func applyTeXFormat(_ sender: NSString) }

@MainActor final class FormatTarget: ObservableObject { weak var view: NSTextView? }

struct FormatBar: View {
    @Environment(\.interfaceScale) private var interfaceScale
    let target: FormatTarget
    private let common: [TeXFormat] = [.bold,.italic,.section,.subsection,.bullets,.numbers]
    private func apply(_ action: TeXFormat) { if let view = target.view { action.apply(to:view) } }
    private func menu(_ actions: [TeXFormat]) -> some View {
        Menu {
            ForEach(actions) { action in Button(action.hint) { apply(action) } }
        } label: { Image(systemName:"ellipsis") }
        .menuStyle(.borderlessButton).fixedSize().accessibilityLabel("更多排版操作")
    }
    private func row(_ count: Int) -> some View {
        HStack(spacing:2) {
            ForEach(common.prefix(count)) { action in
                Button { apply(action) } label: {
                    Group {
                        if let symbol = action.symbol { Image(systemName:symbol) }
                        else { Text(action == .section ? "H1" : "H2").fontWeight(.medium) }
                    }.frame(width: 26 * interfaceScale, height: 23 * interfaceScale).contentShape(Rectangle())
                }.buttonStyle(.borderless).help(action.hint).accessibilityLabel(action.title)
            }
            Divider().frame(height: 13 * interfaceScale).padding(.horizontal,4)
            menu(Array(common.dropFirst(count)) + [.subsubsection,.monospace,.inlineMath,.displayMath])
        }.fixedSize()
    }
    var body: some View {
        ViewThatFits(in:.horizontal) { row(6); row(4); row(2); row(0) }
            .font(.system(size:12 * interfaceScale)).padding(.horizontal,9).frame(maxWidth:.infinity,alignment:.leading).frame(height: 29 * interfaceScale)
            .background(Color(nsColor:.textBackgroundColor))
    }
}
