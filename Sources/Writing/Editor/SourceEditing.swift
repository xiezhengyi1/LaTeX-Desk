import Foundation

/// Offsets are UTF-16, like NSTextView. Each command replaces one contiguous span.
struct SourceEdit {
    let range: NSRange
    let text: String
    let selection: NSRange
}

enum LineAction: String, CaseIterable {
    case comment, indent, outdent, moveUp, moveDown, copyUp, copyDown, delete, select

    func edit(in source: NSString, selection: NSRange) -> SourceEdit? {
        guard selection.location <= source.length, selection.length <= source.length - selection.location else { return nil }
        var start = 0, end = 0, content = 0
        // getLineStart excludes a following line when the selection ends at column one.
        source.getLineStart(&start, end: &end, contentsEnd: &content, for: selection)
        func range(_ lo: Int, _ hi: Int) -> NSRange { NSRange(location: lo, length: hi - lo) }
        func slice(_ lo: Int, _ hi: Int) -> String { source.substring(with: range(lo, hi)) }
        func newline() -> String {
            if content < end { return slice(content, end) }
            if start > 0 {
                var previous = 0
                source.getLineStart(nil, end: nil, contentsEnd: &previous, for: range(start - 1, start))
                return slice(previous, start)
            }
            return "\n"
        }
        func shifted(_ delta: Int, limit: Int) -> NSRange {
            let first = selection.location + delta
            return range(first, min(limit, NSMaxRange(selection) + delta))
        }
        let block = range(start, content)
        switch self {
        case .select:
            if selection == range(start, end), end < source.length {
                end = NSMaxRange(source.lineRange(for: range(end, end)))
            }
            return SourceEdit(range: range(start, start), text: "", selection: range(start, end))
        case .delete:
            guard source.length > 0 else { return nil }
            if end == content, start > 0 {
                let pos = start - (newline() as NSString).length
                return SourceEdit(range: range(pos, content), text: "", selection: range(pos, pos))
            }
            return SourceEdit(range: range(start, end), text: "", selection: range(start, start))
        case .copyUp, .copyDown:
            let separator = newline()
            let width = block.length + (separator as NSString).length
            let delta = self == .copyDown ? width : 0
            return SourceEdit(range: range(start, start), text: slice(start, content) + separator,
                              selection: shifted(delta, limit: source.length + width))
        case .moveUp:
            guard start > 0 else { return nil }
            var prev = 0, prevContent = 0
            source.getLineStart(&prev, end: nil, contentsEnd: &prevContent, for: range(start - 1, start))
            let replacement = slice(start, content) + slice(prevContent, start) + slice(prev, prevContent)
            return SourceEdit(range: range(prev, content), text: replacement, selection: shifted(prev - start, limit: source.length))
        case .moveDown:
            guard end > content, end < source.length else { return nil }
            var next = 0
            source.getLineStart(nil, end: nil, contentsEnd: &next, for: range(end, end))
            let replacement = slice(end, next) + slice(content, end) + slice(start, content)
            return SourceEdit(range: range(start, next), text: replacement, selection: shifted(next - content, limit: source.length))
        case .indent, .outdent, .comment:
            break
        }

        var lines: [(start: Int, prefix: Int, end: Int)] = []
        var line = start
        repeat {
            var last = 0, next = 0
            source.getLineStart(nil, end: &next, contentsEnd: &last, for: range(line, line))
            var prefix = line
            while prefix < last && (source.character(at: prefix) == 32 || source.character(at: prefix) == 9) { prefix += 1 }
            lines.append((line, prefix, last))
            line = next
        } while line < content
        let nonempty = lines.filter { $0.prefix < $0.end }
        let uncomment = !nonempty.isEmpty && nonempty.allSatisfy { source.character(at: $0.prefix) == 37 }
        var first = selection.location, last = NSMaxRange(selection)
        var replacement = "", cursor = start
        for row in lines {
            var pos = row.start, removed = 0, inserted = ""
            switch self {
            case .comment:
                if row.prefix == row.end && lines.count > 1 { continue }
                pos = row.prefix
                if uncomment {
                    removed = pos + 1 < row.end && source.character(at: pos + 1) == 32 ? 2 : 1
                } else { inserted = "% " }
            case .indent:
                if row.start == row.end && lines.count > 1 { continue }
                inserted = "  "
            case .outdent:
                guard pos < row.prefix else { continue }
                removed = pos + 1 < row.prefix && slice(pos, pos + 2) == "  " ? 2 : 1
            default: break
            }
            replacement += slice(cursor, pos) + inserted
            cursor = pos + removed
            func delta(_ offset: Int) -> Int {
                guard offset >= pos else { return 0 }
                return inserted.utf16.count - min(offset - pos, removed)
            }
            if selection.length == 0 || selection.location != start { first += delta(selection.location) }
            last += delta(NSMaxRange(selection))
        }
        replacement += slice(cursor, content)
        guard replacement != slice(start, content) else { return nil }
        return SourceEdit(range: block, text: replacement, selection: range(first, last))
    }
}

enum SourceTyping {
    static func newline(in text: NSString, caret: Int) -> SourceEdit? {
        var start = 0, content = 0, end = 0
        text.getLineStart(&start, end: &end, contentsEnd: &content, for: NSRange(location: caret, length: 0))
        let before = text.substring(with: NSRange(location: start, length: caret - start))
        let indent = String(before.prefix { $0 == " " || $0 == "\t" })
        let rest = before.dropFirst(indent.count)
        let separator: String
        if end > content {
            separator = text.substring(with: NSRange(location: content, length: end - content))
        } else if start > 0 {
            var previous = 0
            text.getLineStart(nil, end: nil, contentsEnd: &previous, for: NSRange(location: start - 1, length: 1))
            separator = text.substring(with: NSRange(location: previous, length: start - previous))
        } else { separator = "\n" }
        var entry = separator + indent, suffix = ""
        if rest.hasPrefix("\\begin{"), let close = rest.firstIndex(of: "}"), rest[rest.index(after: close)...].allSatisfy(\.isWhitespace) {
            let environment = rest.dropFirst(7).prefix { $0 != "}" }
            let after = text.substring(with: NSRange(location: caret, length: max(0, content - caret)))
            if after.hasPrefix("\\end{\(environment)}") { suffix = separator + indent }
            entry += "  "
        } else if rest.hasPrefix("\\item "), caret == content, !rest.dropFirst(6).allSatisfy(\.isWhitespace) {
            entry += "\\item "
        } else if indent.isEmpty && separator == "\n" {
            return nil
        }
        return SourceEdit(range: NSRange(location: caret, length: 0), text: entry + suffix,
                          selection: NSRange(location: caret + entry.utf16.count, length: 0))
    }
}
