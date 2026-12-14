import Foundation

struct SourceFold {
    struct ID: Hashable {
        let opener: String
        let occurrence: Int
    }

    let id: ID
    let offset: Int
    let body: NSRange
}

struct SourceStructure {
    let outline: [OutlineEntry]
    let lineStarts: [Int]
    let folds: [SourceFold]
    let foldsByOffset: [Int: SourceFold]
    let length: Int

    static let levels = ["part", "chapter", "section", "subsection", "subsubsection", "paragraph", "subparagraph"]
    private static let verbatim = ["verbatim", "verbatim*", "Verbatim", "Verbatim*", "lstlisting", "minted", "comment", "filecontents", "filecontents*"]
    private static let marker = try! NSRegularExpression(
        pattern: #"(?m)^[\t ]*\\(?<heading>part|chapter|section|subsection|subsubsection|paragraph|subparagraph)(?![\p{L}@])\*?|\\(?<operation>begin|end)[\t ]*\{(?<environment>[^{}\r\n]+)\}|\\verb\*?(?<delimiter>[^A-Za-z\r\n])[^\r\n]*?\k<delimiter>|\\[^A-Za-z\r\n]|%[^\r\n]*"#
    )

    private static let outlineMarker = try! NSRegularExpression(pattern: marker.pattern + "|" + OutlineEntry.directivePattern)

    init(_ source: String, indexOutline: Bool = false, usesTeX: Bool = true) {
        let text = source as NSString
        length = text.length

        var starts = [0]
        var offset = 0
        while offset < text.length {
            var end = 0
            var contentEnd = 0
            text.getLineStart(nil, end: &end, contentsEnd: &contentEnd, for: NSRange(location: offset, length: 0))
            if end < text.length || contentEnd < end { starts.append(end) }
            offset = end
        }
        lineStarts = starts
        guard usesTeX else {
            outline = []
            folds = []
            foldsByOffset = [:]
            return
        }

        struct Opening {
            let id: SourceFold.ID
            let offset: Int
            let bodyStart: Int
        }
        var outline: [OutlineEntry] = []
        var headings: [(opening: Opening, level: Int)] = []
        var environments: [(opening: Opening, name: String)] = []
        var result: [SourceFold] = []
        var seen: [String: Int] = [:]

        func opening(at start: Int, through end: Int) -> Opening {
            let opener = text.substring(with: NSRange(location: start, length: end - start))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let occurrence = seen[opener, default: 0]
            seen[opener] = occurrence + 1
            let line = text.lineRange(for: NSRange(location: end - 1, length: 0))
            return Opening(id: SourceFold.ID(opener: opener, occurrence: occurrence),
                           offset: start, bodyStart: NSMaxRange(line))
        }

        func finish(_ opening: Opening, at end: Int) {
            guard opening.bodyStart < end else { return }
            result.append(SourceFold(id: opening.id, offset: opening.offset,
                                     body: NSRange(location: opening.bodyStart, length: end - opening.bodyStart)))
        }

        func closeHeadings(through level: Int, at boundary: Int) {
            while let last = headings.last, last.level >= level {
                headings.removeLast()
                let end = Self.beforeTrailingSeparatorLines(in: text, boundary: boundary, lowerBound: last.opening.bodyStart)
                finish(last.opening, at: end)
            }
        }

        let scanner = indexOutline ? Self.outlineMarker : Self.marker
        let matches = scanner.matches(in: source, range: NSRange(location: 0, length: text.length))
            .filter { $0.range(withName: "heading").location != NSNotFound ||
                      $0.range(withName: "operation").location != NSNotFound ||
                      (indexOutline && $0.range(withName: "directive").location != NSNotFound) }
        var titleEnd = 0
        for (index, match) in matches.enumerated() {
            guard match.range.location >= titleEnd else { continue }
            let literal = environments.last.flatMap { Self.verbatim.contains($0.name) ? $0.name : nil }
            let operationRange = match.range(withName: "operation")
            if operationRange.location != NSNotFound {
                let operation = text.substring(with: operationRange)
                let name = text.substring(with: match.range(withName: "environment"))
                var start = 0
                var contentEnd = 0
                text.getLineStart(&start, end: nil, contentsEnd: &contentEnd, for: match.range)
                if let literal {
                    let prefix = text.substring(with: NSRange(location: start, length: match.range.location - start))
                    guard operation == "end", name == literal,
                          prefix.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
                }
                if operation == "begin" {
                    environments.append((opening(at: start, through: contentEnd), name))
                    continue
                }
                if let last = environments.lastIndex(where: { $0.name == name }) {
                    finish(environments[last].opening, at: start)
                    environments.removeSubrange(last...)
                }
                if name == "document" {
                    closeHeadings(through: 0, at: start)
                    break
                }
                continue
            }
            guard literal == nil else { continue }
            if indexOutline, match.range(withName: "directive").location != NSNotFound {
                if let entry = OutlineEntry(directive: match, in: text) { outline.append(entry) }
                continue
            }
            let level = Self.levels.firstIndex(of: text.substring(with: match.range(withName: "heading")))!
            let nextMarker = matches[(index + 1)...].first {
                $0.range(withName: "heading").location != NSNotFound || $0.range(withName: "operation").location != NSNotFound
            }
            let limit = nextMarker?.range.location ?? text.length
            guard let title = Self.argumentRange(in: text, after: NSMaxRange(match.range), limit: limit) else { continue }
            let end = NSMaxRange(title) + 1
            let start = match.range.location
            let lineIndex = Self.line(at: start, starts: starts)
            let name = text.substring(with: title).split(whereSeparator: \.isWhitespace).joined(separator: " ")
            titleEnd = end
            if indexOutline {
                let starred = text.character(at: NSMaxRange(match.range) - 1) == 42
                outline.append(.heading(name, level: level, line: lineIndex, starred: starred))
            }
            closeHeadings(through: level, at: start)
            headings.append((opening(at: start, through: end), level))
        }
        closeHeadings(through: 0, at: text.length)
        self.outline = outline
        folds = result.sorted {
            $0.offset == $1.offset ? NSMaxRange($0.body) > NSMaxRange($1.body) : $0.offset < $1.offset
        }
        foldsByOffset = Dictionary(folds.map { ($0.offset, $0) }, uniquingKeysWith: { first, _ in first })
    }

    func sourceLine(at offset: Int) -> Int {
        Self.line(at: offset, starts: lineStarts)
    }

    private static func line(at offset: Int, starts lineStarts: [Int]) -> Int {
        var lower = 0
        var upper = lineStarts.count
        while lower + 1 < upper {
            let mid = (lower + upper) / 2
            if lineStarts[mid] <= offset { lower = mid }
            else { upper = mid }
        }
        return lower + 1
    }

    func collapsedRanges(_ ids: Set<SourceFold.ID>) -> [NSRange] {
        guard !ids.isEmpty else { return [] }
        let bodies = folds.filter { ids.contains($0.id) }.map(\.body).sorted { $0.location < $1.location }
        var ranges: [NSRange] = []
        for body in bodies {
            if let previous = ranges.last, body.location <= NSMaxRange(previous) {
                ranges[ranges.count - 1] = NSUnionRange(previous, body)
            } else {
                ranges.append(body)
            }
        }
        return ranges
    }

    private static func beforeTrailingSeparatorLines(in text: NSString, boundary: Int, lowerBound: Int) -> Int {
        var end = boundary
        while end > lowerBound {
            let previous = text.lineRange(for: NSRange(location: end - 1, length: 0))
            guard previous.location >= lowerBound else { break }
            let line = text.substring(with: previous).trimmingCharacters(in: .whitespacesAndNewlines)
            guard line.isEmpty || line.hasPrefix("%") else { break }
            end = previous.location
        }
        return end
    }

    static func argumentRange(in text: NSString, after command: Int, limit: Int,
                              literalPercent: Bool = false) -> NSRange? {
        func skipSpaceAndComments(_ start: Int) -> Int {
            var offset = start
            while offset < limit {
                switch text.character(at: offset) {
                case 9, 10, 13, 32: offset += 1
                case 37: offset = NSMaxRange(text.lineRange(for: NSRange(location: offset, length: 0)))
                default: return offset
                }
            }
            return offset
        }

        func groupEnd(_ start: Int, comments: Bool = true) -> Int? {
            var closing: [UInt16] = [text.character(at: start) == 91 ? 93 : 125]
            var index = start + 1
            while index < limit {
                let char = text.character(at: index)
                index += 1
                switch char {
                case 92: index += 1
                case 37 where comments: index = NSMaxRange(text.lineRange(for: NSRange(location: index - 1, length: 0)))
                case 123: closing.append(125)
                default:
                    if char == closing.last {
                        closing.removeLast()
                        if closing.isEmpty { return index }
                    }
                }
            }
            return nil
        }

        var start = skipSpaceAndComments(command)
        if start < limit, text.character(at: start) == 91 {
            guard let end = groupEnd(start) else { return nil }
            start = skipSpaceAndComments(end)
        }
        guard start < limit, text.character(at: start) == 123 else { return nil }
        guard let end = groupEnd(start, comments: !literalPercent) else { return nil }
        return NSRange(location: start + 1, length: end - start - 2)
    }
}
