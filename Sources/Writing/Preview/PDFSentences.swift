import NaturalLanguage
import PDFKit

/// Ranges use PDFKit's logical selection offsets. Glyph indices can differ on typeset PDFs.
struct PDFSentences {
    let ranges: [NSRange]
    private static let abbreviations = try! NSRegularExpression(
        pattern: #"(?i)\b(?:figs?|eqs?|secs?|refs?|dr|prof|no|vs|e\.g|i\.e|et al)\.(?=\s*[\p{L}\d])|(?im:^\s*(?:Fig\.|Table)\s+\d+)\."#
    )

    init(page: PDFPage) {
        let text = (page.string ?? "") as NSString
        var blocks: [NSRange] = []
        var block: NSRange?
        var previous: CGRect?
        var offset = 0
        while offset < text.length {
            var end = 0, contentEnd = 0
            text.getLineStart(nil, end: &end, contentsEnd: &contentEnd, for: NSRange(location: offset, length: 0))
            let line = NSRange(location: offset, length: contentEnd - offset)
            let bounds = page.selection(for: line)?.bounds(for: page)
            var boundary = line.length == 0
            if let a = previous, let b = bounds, !a.isEmpty, !b.isEmpty {
                let height = max(a.height, b.height)
                let overlap = min(a.maxX, b.maxX) - max(a.minX, b.minX)
                boundary = boundary || b.midY - a.midY > height || a.midY - b.midY > height * 1.85 || overlap < -height
            }
            if boundary, let finished = block { blocks.append(finished); block = nil }
            if line.length > 0 { block = block.map { NSUnionRange($0, line) } ?? line }
            previous = bounds
            offset = end
        }
        if let block { blocks.append(block) }
        ranges = blocks.flatMap { Self.sentences(in: text.substring(with: $0), start: $0.location) }
    }

    static func sentences(in block: String, start: Int = 0) -> [NSRange] {
        // Keep UTF-16 offsets stable while treating typeset line wraps as ordinary spaces.
        let masked = NSMutableString(string: block)
        let full = NSRange(location: 0, length: masked.length)
        for char in ["\r", "\n", "\u{2028}"] { masked.replaceOccurrences(of: char, with: " ", range: full) }
        for match in abbreviations.matches(in: masked as String, range: full) {
            masked.replaceOccurrences(of: ".", with: "·", range: match.range)
        }
        let normalized = masked as String
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = normalized
        var result: [NSRange] = []
        tokenizer.enumerateTokens(in: normalized.startIndex..<normalized.endIndex) { token, _ in
            let range = NSRange(token, in: normalized)
            result.append(NSRange(location: start + range.location, length: range.length))
            return true
        }
        return result
    }

    func hit(at point: CGPoint, page: PDFPage) -> NSRange? {
        guard let word = page.selectionForWord(at: point), word.numberOfTextRanges(on: page) > 0,
              word.bounds(for: page).insetBy(dx: -1, dy: -1).contains(point) else { return nil }
        let at = word.range(at: 0, on: page).location
        return ranges.first { NSLocationInRange(at, $0) }
    }
}

enum SourceSentence {
    // Keep the full command range so a terminal citation and its braces are selected too.
    private static let printedCitation =
        #"\[\s*(?:\d+|\?)(?:\s*[,;–—−-]\s*\d+)*(?:,\s*(?:pp?\.\s*)?\d+(?:[–-]\d+)?)?\s*\](?:\s*[,–—−-]?\s*\[\s*\d+(?:\s*[,–—−-]\s*\d+)*\s*\])*|\([^()\n]*\b(?:19|20)\d{2}[a-z]?(?:[;,][^()\n]*)?\)|\[[^\]\n]*\b(?:19|20)\d{2}[a-z]?\]"#
    private static let citationCommand =
        #"\\(?:[Cc]ite[a-zA-Z]*|parencite|textcite|autocite|footcite)\*?(?:\s*\[[^\]]*\]){0,2}\s*\{[^{}]*\}"#
    private static let referenceCommand = #"\\(?:ref|pageref|eqref)\*?\s*\{[^{}]+\}"#
    private static let wordPattern = #"[0-9]+(?:\.[0-9]+)+[a-zA-Z]?(?![\p{L}\p{N}])|[\p{L}\p{N}]+(?:\u00AD[\p{L}\p{N}]+)*|\?{2}"#
    private static let referenceNumber = try! NSRegularExpression(pattern: #"^(?:[a-z]?[0-9]+(?:\.[0-9]+)*[a-z]?|[ivxlcdm]+|[a-z]|\?\?)$"#)
    private static let sourceToken = try! NSRegularExpression(pattern:
        "(" + citationCommand + "|" + printedCitation + ")|(" + wordPattern + ")|(" + referenceCommand +
        #")|\\([a-zA-Z@]+)(?:\{\})?|%[^\r\n]*|\\[^a-zA-Z@\r\n]"#)
    private static let pdfToken = try! NSRegularExpression(pattern: "(" + printedCitation + ")|(" + wordPattern + ")")
    private struct Word { let value: String; let range: NSRange }
    private static func words(_ text: NSString, in range: NSRange, source: Bool,
                              macros: [String: String] = [:], ignoring declarations: [NSRange] = []) -> [Word] {
        var result: [Word] = []
        let excluded = declarations.filter { NSIntersectionRange($0, range).length > 0 }
        // Expanded words all point back to the invocation in the editable UTF-16 buffer.
        func scan(_ text: NSString, _ range: NSRange, origin: NSRange?, active: Set<String>, budget: inout Int) {
            for m in (source ? sourceToken : pdfToken).matches(in: text as String, range: range) {
                if origin == nil && excluded.contains(where: { NSLocationInRange(m.range.location, $0) }) { continue }
                let location = origin ?? m.range
                if m.range(at: 1).location != NSNotFound {
                    if let last = result.last, last.value == "<cite>" {
                        result[result.count - 1] = Word(value: last.value, range: NSUnionRange(last.range, location))
                    } else { result.append(Word(value: "<cite>", range: location)) }
                } else if m.range(at: 2).location != NSNotFound {
                    let value = text.substring(with: m.range).precomposedStringWithCompatibilityMapping.lowercased()
                    result.append(Word(value: value, range: location))
                } else if source, m.range(at: 3).location != NSNotFound {
                    result.append(Word(value: "<ref>", range: location))
                } else if source, m.range(at: 4).location != NSNotFound {
                    let name = text.substring(with: m.range(at: 4))
                    guard let body = macros[name] as NSString?, !active.contains(name), active.count < 16 else { continue }
                    if origin == nil { budget = 128 }
                    guard budget > 0 else { continue }
                    budget -= 1
                    scan(body, NSRange(location: 0, length: body.length), origin: location,
                         active: active.union([name]), budget: &budget)
                }
            }
        }
        var budget = 0
        scan(text, range, origin: nil, active: [], budget: &budget)
        return result
    }

    static func locate(_ sentence: String, in source: String, near line: Int,
                       macros: [String: String] = [:], ignoring declarations: [NSRange] = []) -> NSRange? {
        let text = source as NSString
        let cleaned = sentence.replacingOccurrences(of: #"(?:-|\u00AD)[ \t]*\r?\n\s*"#, with: "\u{00AD}", options: .regularExpression)
            .replacingOccurrences(of: #"(?i)^\s*(?:Fig\.|Table)\s+[\dIVX]+\.(?![\p{L}\p{N}])\s*"#, with: "", options: .regularExpression) as NSString
        let target = words(cleaned, in: NSRange(location: 0, length: cleaned.length), source: false).map(\.value)
        guard !target.isEmpty else { return nil }
        let starts = SourceStructure(source).lineStarts
        let hint = min(max(line - 1, 0), starts.count - 1)
        let begin = starts[max(0, hint - 12)], end = hint + 13 < starts.count ? starts[hint + 13] : text.length
        let items = words(text, in: NSRange(location: begin, length: end - begin), source: true,
                          macros: macros, ignoring: declarations)
        guard items.count >= target.count else { return nil }
        var best: NSRange?
        for i in 0...(items.count - target.count) {
            guard let endIndex = match(target, in: items, from: i) else { continue }
            var span = NSUnionRange(items[i].range, items[endIndex - 1].range)
            if NSMaxRange(span) < text.length,
               let scalar = UnicodeScalar(text.character(at: NSMaxRange(span))), ".!?。！？".unicodeScalars.contains(scalar) {
                span.length += 1
            }
            if best == nil || abs(span.location - starts[hint]) < abs(best!.location - starts[hint]) { best = span }
        }
        guard let best else { return nil }
        // A column break can end the PDF selection midway through a source sentence.
        // Only extend through an identifiable continuation on the same source line.
        let after = NSMaxRange(best)
        guard after < text.length, let last = sentence.trimmingCharacters(in: .whitespacesAndNewlines).last,
              last.isLetter || last.isNumber else { return best }
        let lineEnd = NSMaxRange(text.lineRange(for: NSRange(location: after, length: 0)))
        let rest = NSRange(location: after, length: lineEnd - after)
        guard text.range(of: #"^[ \t]+\p{Ll}"#, options: .regularExpression, range: rest).location == after else { return best }
        let lineTail = text.substring(with: NSRange(location: best.location, length: lineEnd - best.location))
        guard let first = PDFSentences.sentences(in: lineTail).first, first.location == 0,
              first.length > best.length else { return best }
        let full = (lineTail as NSString).substring(with: first).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let last = full.last, ".!?。！？".contains(last) else { return best }
        return NSRange(location: best.location, length: full.utf16.count)
    }

    private static func match(_ target: [String], in items: [Word], from start: Int) -> Int? {
        var i = start
        for word in target {
            guard i < items.count else { return nil }
            if items[i].value == word {
                i += 1
            } else if items[i].value == "<ref>",
                      referenceNumber.firstMatch(in: word, range: NSRange(location: 0, length: word.utf16.count)) != nil {
                i += 1
            } else if word.contains("\u{00AD}") {
                // PDFKit reports the same line break for "multi-agent" and a typeset "ob-ject".
                var pending = ""
                for piece in word.split(separator: "\u{00AD}") {
                    guard i < items.count else { return nil }
                    pending += piece
                    guard items[i].value.hasPrefix(pending) else { return nil }
                    if pending == items[i].value { i += 1; pending = "" }
                }
                guard pending.isEmpty else { return nil }
            } else {
                return nil
            }
        }
        return i
    }
}
