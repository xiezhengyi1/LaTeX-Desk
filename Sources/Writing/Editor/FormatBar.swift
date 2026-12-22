import AppKit
import SwiftUI

enum TeXFormat: String, CaseIterable, Identifiable {
    case bold, italic, underline, section, subsection, bullets, numbers, subsubsection, monospace, inlineMath, displayMath
    var id: Self { self }
    var title: String {
        switch self {
        case .underline: "下划线"; case .bold: "加粗"; case .italic: "斜体"; case .section: "节标题"; case .subsection: "小节标题"
        case .bullets: "无序列表"; case .numbers: "有序列表"; case .subsubsection: "三级标题"
        case .monospace: "等宽文字"; case .inlineMath: "行内公式"; case .displayMath: "独立公式"
        }
    }
    var key: KeyEquivalent {
        switch self {
        case .underline: "u"; case .bold: "b"; case .italic: "i"; case .section: "1"; case .subsection: "2"; case .subsubsection: "3"
        case .bullets: "u"; case .numbers: "o"; case .monospace: "k"; case .inlineMath: "m"; case .displayMath: "d"
        }
    }
    var modifiers: EventModifiers {
        switch self {
        case .bold,.italic,.underline,.section,.subsection,.subsubsection: .command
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
        let symbols: [(EventModifiers, String)] = [(.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
        let chord = symbols.filter { modifiers.contains($0.0) }.map(\.1).joined() + String(key.character).uppercased()
        return "\(title)  \(chord)"
    }
    @ViewBuilder var toolbarLabel: some View {
        switch self {
        case .underline: Image(systemName: "underline")
        case .bold: Image(systemName: "bold")
        case .italic: Image(systemName: "italic")
        case .section: Text("H1")
        case .subsection: Text("H2")
        case .subsubsection: Text("H3")
        case .bullets: Image(systemName: "list.bullet")
        case .numbers: Image(systemName: "list.number")
        case .monospace: Text("TT").monospaced()
        case .inlineMath: Text("ƒx").italic()
        case .displayMath: Text("∑")
        }
    }

    var isHeading: Bool { [.section, .subsection, .subsubsection].contains(self) }
    var isList: Bool { self == .bullets || self == .numbers }

    typealias Edit = SourceEdit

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
        case .underline: (head,tail) = ("\\underline{","}")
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

        if isHeading, NSMaxRange(range) < source.length, source.character(at: NSMaxRange(range)) == 125 {
            for level in [Self.section, .subsection, .subsubsection] {
                let prefix = "\\" + level.rawValue + "{"
                let n = prefix.utf16.count
                guard range.location >= n else { continue }
                let start = range.location - n
                guard source.substring(with: NSRange(location: start, length: n)) == prefix,
                      SourceStructure.argumentRange(in: source, after: range.location - 1, limit: source.length) == range else { continue }
                let newHead = self == level ? "" : head
                return Edit(range: NSRange(location: start, length: n + range.length + 1),
                            text: newHead + selected + (self == level ? "" : "}"),
                            selection: NSRange(location: start + newHead.utf16.count, length: range.length))
            }
        }
        if [.bold, .italic, .underline, .monospace, .inlineMath].contains(self), range.length > 0 {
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
        view.applySourceEdit(edit, title: title)
    }
}

@objc protocol TeXFormattingResponder { func applyTeXFormat(_ sender: NSString) }

@MainActor final class FormatTarget: ObservableObject { weak var view: NSTextView? }

private struct HoveredFormatAnchor: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = nextValue() ?? value
    }
}

struct FormatBar: View {
    @Environment(\.interfaceScale) private var interfaceScale
    @State private var hovered: TeXFormat?
    @State private var commentHovered = false
    let target: FormatTarget
    private let actions: [TeXFormat] = [
        .bold, .italic, .underline, .section, .subsection, .subsubsection,
        .bullets, .numbers, .monospace, .inlineMath, .displayMath
    ]

    var body: some View {
        let scale = interfaceScale
        let width = EditorToolStrip.controlWidth(scale)
        let height = EditorToolStrip.controlHeight(scale)
        HStack(spacing: 0) {
            ScrollView(.horizontal) {
                HStack(spacing: EditorToolStrip.gap(scale)) {
                    Button {
                        (target.view as? SourceCommandResponder)?.performSourceCommand(.line(.comment))
                    } label: {
                        Text("%").font(.system(size: EditorToolStrip.font(scale), weight: .medium))
                            .frame(width: width, height: height)
                            .background(commentHovered ? DeskChrome.hover : .clear,
                                        in: RoundedRectangle(cornerRadius: EditorToolStrip.radius(scale)))
                            .contentShape(Rectangle())
                    }
                    .onHover { commentHovered = $0 }
                    .buttonStyle(.plain).help("切换行注释  ⌘/").accessibilityLabel("切换行注释")
                    ForEach(actions) { action in
                        if [.bold, .section, .bullets, .monospace].contains(action) {
                            Rectangle().fill(DeskChrome.rule).frame(width: 1, height: height * 0.66)
                                .padding(.horizontal, EditorToolStrip.gap(scale))
                        }
                        Button {
                            if let view = target.view { action.apply(to: view) }
                        } label: {
                            action.toolbarLabel
                                .font(.system(size: action.isHeading || action == .monospace ? EditorToolStrip.font(scale) : EditorToolStrip.glyph(scale),
                                              weight: .medium))
                                .frame(width: width, height: height)
                                .background(hovered == action ? DeskChrome.hover : .clear,
                                            in: RoundedRectangle(cornerRadius: EditorToolStrip.radius(scale)))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(action.title)
                        .accessibilityHint(Text(verbatim: action.hint))
                        .onHover { inside in
                            if inside { hovered = action }
                            else if hovered == action { hovered = nil }
                        }
                        .anchorPreference(key: HoveredFormatAnchor.self, value: .bounds) {
                            hovered == action ? $0 : nil
                        }
                    }
                }
                .padding(.horizontal, EditorToolStrip.inset(scale))
                .frame(height: EditorToolStrip.height(scale))
            }
            .scrollIndicators(.hidden)
            SourceCommandMenu(target: target).frame(width: width, height: height).padding(.trailing, 4)
        }
        .frame(height: EditorToolStrip.height(scale))
        .frame(maxWidth: .infinity, alignment: .leading)
        .font(.system(size: EditorToolStrip.font(scale)))
        .imageScale(.medium)
        .background(DeskChrome.canvas)
        .overlay(alignment: .bottom) { DeskRule() }
        .overlayPreferenceValue(HoveredFormatAnchor.self) { anchor in
            if let hovered, let anchor {
                GeometryReader { bar in
                    let button = bar[anchor]
                    let width = bar.size.width
                    Text(verbatim: hovered.hint)
                        .font(.system(size: 12 * interfaceScale))
                        .fixedSize()
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(DeskChrome.canvas, in: RoundedRectangle(cornerRadius: 5))
                        .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(DeskChrome.rule) }
                        .shadow(color: .black.opacity(0.18), radius: 3, y: 1)
                        .visualEffect { label, geometry in
                            let x = min(button.midX - geometry.size.width / 2, width - geometry.size.width - 3)
                            return label.offset(x: max(3, x), y: button.maxY + 3)
                        }
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
    }
}
