import NaturalLanguage
import PDFKit

/// Ranges use PDFKit's logical selection offsets. Glyph indices can differ on typeset PDFs.
struct PDFSentences {
    struct Portion {
        let range: NSRange
        let bounds: CGRect
    }

    struct Sentence {
        let portions: [Portion]
        let text: String
        let canContinueAcrossPages: Bool
    }

    private let entries: [Sentence]
    private static let abbreviations = try! NSRegularExpression(
        pattern: #"(?i)\b(?:figs?|eqs?|secs?|refs?|dr|prof|no|vs|e\.g|i\.e|et al)\.(?=\s*[\p{L}\d])|(?im:^\s*(?:Fig\.|Table)\s+\d+)\."#
    )
    private static let words = try! NSRegularExpression(pattern: #"\S+"#)
    private static let caption = try! NSRegularExpression(
        pattern: #"(?i)^\s*(?:(?:table|figure|fig\.)\s+[\dIVXLCDM]+\s*[:.]|[表图]\s*\d+)"#
    )
    private static let pageNumber = try! NSRegularExpression(
        pattern: #"(?i)^(?:page\s+)?(?:\d+|[ivxlcdm]{1,6})(?:\s*(?:/|of)\s*\d+)?$"#
    )

    init(page: PDFPage, repeatedMargins: Set<String> = []) {
        let content = page.string ?? ""
        let text = content as NSString
        let pageBox = page.bounds(for: .cropBox)
        let lines = Self.runs(content, page: page).filter { run in
            let value = text.substring(with: run.range)
            let edge = min(run.bounds.midY - pageBox.minY, pageBox.maxY - run.bounds.midY)
            if edge < pageBox.height * 0.10, Self.matches(Self.pageNumber, value) { return false }
            return Self.marginKey(value, bounds: run.bounds, page: pageBox).map { !repeatedMargins.contains($0) } ?? true
        }
        let ordered = lines.sorted {
            if $0.bounds.midY != $1.bounds.midY { return $0.bounds.midY > $1.bounds.midY }
            return $0.bounds.minX < $1.bounds.minX
        }
        let table = Self.tableCells(in: ordered, pageWidth: pageBox.width)
        var prose: [[Portion]] = []
        var sentences: [Sentence] = []
        for (index, line) in ordered.enumerated() {
            if table.contains(index) || Self.matches(Self.caption, text.substring(with: line.range)) {
                sentences.append(contentsOf: Self.tokenize([line], text: text, page: page, prose: false))
                continue
            }
            var best: (index: Int, distance: CGFloat)?
            for j in prose.indices.reversed() {
                guard let previous = prose[j].last, Self.adjacent(previous.bounds, line.bounds) else { continue }
                let distance = previous.bounds.midY - line.bounds.midY
                if distance < (best?.distance ?? .infinity) { best = (j, distance) }
            }
            if let best { prose[best.index].append(line) }
            else { prose.append([line]) }
        }
        for block in prose {
            sentences.append(contentsOf: Self.tokenize(block, text: text, page: page, prose: true))
        }
        entries = sentences.sorted { $0.portions[0].range.location < $1.portions[0].range.location }
    }

    private static func matches(_ pattern: NSRegularExpression, _ value: String) -> Bool {
        pattern.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)) != nil
    }

    /// PDFKit can place more than one physical line or table cell in a single
    /// extracted line. Keep its selection offsets, but split by where words are drawn.
    private static func runs(_ content: String, page: PDFPage) -> [Portion] {
        let text = content as NSString
        var result: [Portion] = []
        var offset = 0
        while offset < text.length {
            var end = 0, contentEnd = 0
            text.getLineStart(nil, end: &end, contentsEnd: &contentEnd, for: NSRange(location: offset, length: 0))
            let full = NSRange(location: offset, length: contentEnd - offset)
            var run: Portion?
            var previous: CGRect?
            for match in words.matches(in: content, range: full) {
                guard let rect = page.selection(for: match.range)?.bounds(for: page), !rect.isEmpty else { continue }
                if let last = previous {
                    let height = max(rect.height, last.height)
                    let gap = max(rect.minX - last.maxX, last.minX - rect.maxX)
                    if abs(rect.midY - last.midY) > height * 0.53 || gap > max(7, height * 1.12) {
                        if let run { result.append(run) }
                        run = nil
                    }
                }
                run = Portion(range: run.map { NSUnionRange($0.range, match.range) } ?? match.range,
                              bounds: run.map { $0.bounds.union(rect) } ?? rect)
                previous = rect
            }
            if let run { result.append(run) }
            offset = end
        }
        return result
    }

    private static func adjacent(_ a: CGRect, _ b: CGRect) -> Bool {
        let height = max(a.height, b.height)
        let step = a.midY - b.midY
        let overlap = min(a.maxX, b.maxX) - max(a.minX, b.minX)
        return step >= min(a.height, b.height) * 0.58 && step <= height * 1.82 &&
            abs(a.minX - b.minX) < height * 1.6 && overlap > min(a.width, b.width) * 0.35 &&
            min(a.height, b.height) > height * 0.76
    }

    private static func tableCells(in lines: [Portion], pageWidth: CGFloat) -> Set<Int> {
        struct Pair {
            let left: Int
            let right: Int
        }
        // Look for repeated alignment of two short cells on nearby baselines.
        // Ordinary text columns are wider and do not have this compact row pattern.
        let compact = lines.indices.filter { lines[$0].bounds.width < pageWidth * 0.25 }
        var pairs: [Pair] = []
        for (position, i) in compact.enumerated() {
            let a = lines[i].bounds
            for j in compact.dropFirst(position + 1) {
                let b = lines[j].bounds
                let height = min(a.height, b.height)
                if a.midY - b.midY > a.height * 0.62 { break }
                let left = a.minX < b.minX ? a : b, right = a.minX < b.minX ? b : a
                if abs(a.midY - b.midY) <= height * 0.45 && right.minX - left.maxX > height * 0.4 &&
                    right.maxX - left.minX < pageWidth * 0.55 {
                    pairs.append(a.minX < b.minX ? Pair(left: i, right: j) : Pair(left: j, right: i))
                }
            }
        }
        func aligned(_ a: CGRect, _ b: CGRect) -> Bool {
            let height = max(a.height, b.height)
            return min(abs(a.minX - b.minX), abs(a.midX - b.midX), abs(a.maxX - b.maxX)) < height * 0.65
        }
        var cells = Set<Int>()
        for (i, pair) in pairs.enumerated() {
            let a = lines[pair.left].bounds, b = lines[pair.right].bounds
            for other in pairs.dropFirst(i + 1) {
                let c = lines[other.left].bounds, d = lines[other.right].bounds
                let height = max(a.height, b.height, c.height, d.height)
                let separation = abs(a.midY - c.midY)
                if separation > height * 3 { continue }
                guard separation >= height * 0.65, aligned(a, c), aligned(b, d) else { continue }
                cells.formUnion([pair.left, pair.right, other.left, other.right])
            }
        }
        // Some tight headings are extracted as a single run spanning table cells.
        for pair in pairs where cells.contains(pair.left) && cells.contains(pair.right) {
            let row = lines[pair.left].bounds.union(lines[pair.right].bounds)
            for (i, line) in lines.enumerated() where !cells.contains(i) {
                let bounds = line.bounds
                guard bounds.midY > row.midY, bounds.midY - row.midY <= row.height * 2,
                      bounds.minX >= row.minX - row.height, bounds.maxX <= row.maxX + row.height,
                      abs(bounds.minX - row.minX) < row.height else { continue }
                cells.insert(i)
            }
        }
        return cells
    }

    private static func tokenize(_ block: [Portion], text: NSString, page: PDFPage, prose: Bool) -> [Sentence] {
        var pieces: [(line: Portion, local: NSRange)] = []
        var value = ""
        var offset = 0
        for line in block {
            if !pieces.isEmpty { value += "\n"; offset += 1 }
            pieces.append((line, NSRange(location: offset, length: line.range.length)))
            value += text.substring(with: line.range)
            offset += line.range.length
        }
        let nsValue = value as NSString
        let tokens = sentences(in: value)
        let ranges = tokens.isEmpty ? [NSRange(location: 0, length: nsValue.length)] : tokens
        return ranges.compactMap { sentence in
            let parts: [Portion] = pieces.compactMap { piece in
                let local = NSIntersectionRange(piece.local, sentence)
                guard local.length > 0 else { return nil }
                let range = NSRange(location: piece.line.range.location + local.location - piece.local.location, length: local.length)
                if range == piece.line.range { return piece.line }
                guard let bounds = page.selection(for: range)?.bounds(for: page), !bounds.isEmpty else { return nil }
                return Portion(range: range, bounds: bounds)
            }
            guard !parts.isEmpty else { return nil }
            return Sentence(portions: parts, text: nsValue.substring(with: sentence), canContinueAcrossPages: prose)
        }
    }

    var opening: Sentence? { entries.first(where: \.canContinueAcrossPages) }
    var ending: Sentence? { entries.last(where: \.canContinueAcrossPages) }

    fileprivate static func margins(of page: PDFPage) -> Set<String> {
        let text = (page.string ?? "") as NSString
        guard text.length > 0 else { return [] }
        let box = page.bounds(for: .cropBox)
        var keys = Set<String>()
        func inspect(_ line: NSRange) {
            if let bounds = page.selection(for: line)?.bounds(for: page),
               let key = marginKey(text.substring(with: line), bounds: bounds, page: box) { keys.insert(key) }
        }
        var start = 0, end = text.length
        for _ in 0..<3 {
            if start < text.length {
                let line = text.lineRange(for: NSRange(location: start, length: 0))
                inspect(line); start = NSMaxRange(line)
            }
            if end > 0 {
                let line = text.lineRange(for: NSRange(location: end - 1, length: 0))
                inspect(line); end = line.location
            }
        }
        return keys
    }

    private static func marginKey(_ text: String, bounds: CGRect, page: CGRect) -> String? {
        guard !bounds.isEmpty, min(bounds.midY - page.minY, page.maxY - bounds.midY) < page.height * 0.085 else { return nil }
        let words = text.lowercased().replacingOccurrences(of: #"\d+"#, with: "#", options: .regularExpression)
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !words.isEmpty else { return nil }
        return (bounds.midY > page.midY ? "top:" : "bottom:") + words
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

    func hit(at point: CGPoint) -> Sentence? {
        var best: (sentence: Sentence, distance: CGFloat)?
        for sentence in entries {
            for part in sentence.portions where part.bounds.insetBy(dx: -1, dy: -1).contains(point) {
                let r = part.bounds
                let distance = max(r.minX - point.x, point.x - r.maxX, 0) + abs(point.y - r.midY) / r.height
                if distance < (best?.distance ?? .infinity) { best = (sentence, distance) }
            }
        }
        return best?.sentence
    }

    private static let wrappedWord = try! NSRegularExpression(
        pattern: #"([\p{L}\p{N}]+)(-[ \t]*(?:\r\n|[\r\n\u2028])[ \t]*)(?=([\p{L}\p{N}]+))"#
    )

    static func translationText(_ rendered: String, unbrokenWords: Set<String> = []) -> String {
        let text = NSMutableString(string: rendered
            .replacingOccurrences(of: #"\u00AD[ \t]*(?:\r\n|[\r\n\u2028])[ \t]*"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: "\u{00AD}", with: ""))
        for match in wrappedWord.matches(in: text as String, range: NSRange(location: 0, length: text.length)).reversed() {
            let joined = text.substring(with: match.range(at: 1)) + text.substring(with: match.range(at: 3))
            // PDFKit also inserts a literal hyphen at discretionary breaks. A matching
            // source word lets us rejoin "deploy-ments" without changing "cloud-native".
            let breaksInsideWord = unbrokenWords.contains(joined.precomposedStringWithCompatibilityMapping.lowercased())
            text.replaceCharacters(in: match.range(at: 2), with: breaksInsideWord ? "" : "-")
        }
        return (text as String).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

struct PDFSentenceFragment: Equatable {
    let page: Int
    let range: NSRange
}

/// Keeps the PDF's native per-page offsets for highlights and joins its text in reading order.
final class PDFSentenceIndex {
    private weak var document: PDFDocument?
    private var pages: [Int: PDFSentences] = [:]
    private var order: [Int] = []

    func reset() { document = nil; pages = [:]; order = [] }

    private func index(_ page: PDFPage, in doc: PDFDocument) -> PDFSentences {
        if document !== doc { reset(); document = doc }
        let i = doc.index(for: page)
        if let cached = pages[i] { return cached }
        let repeated = [i-1, i+1].filter { $0 >= 0 && $0 < doc.pageCount }
            .compactMap { doc.page(at: $0) }.reduce(into: Set<String>()) { $0.formUnion(PDFSentences.margins(of: $1)) }
        let value = PDFSentences(page: page, repeatedMargins: repeated)
        pages[i] = value; order.append(i)
        if order.count > 12 { pages.removeValue(forKey: order.removeFirst()) }
        return value
    }

    func sentence(at point: CGPoint, on page: PDFPage, in doc: PDFDocument) -> [PDFSentenceFragment] {
        let here = index(page, in: doc)
        guard let hit = here.hit(at: point) else { return [] }
        let selectedPage = doc.index(for: page)
        func fragments(_ sentence: PDFSentences.Sentence, on index: Int) -> [PDFSentenceFragment] {
            sentence.portions.map { PDFSentenceFragment(page: index, range: $0.range) }
        }
        var before: [[PDFSentenceFragment]] = [], after: [[PDFSentenceFragment]] = []
        var head = hit, headPage = selectedPage
        while headPage > 0, let current = doc.page(at: headPage), index(current, in: doc).opening?.portions.first?.range == head.portions.first?.range,
              let previous = doc.page(at: headPage - 1), let tail = index(previous, in: doc).ending,
              continues(from: tail, on: previous, to: head, on: current) {
            headPage -= 1; head = tail
            before.append(fragments(head, on: headPage))
        }
        var tail = hit, tailPage = selectedPage
        while tailPage + 1 < doc.pageCount, let current = doc.page(at: tailPage), index(current, in: doc).ending?.portions.last?.range == tail.portions.last?.range,
              let next = doc.page(at: tailPage + 1), let start = index(next, in: doc).opening,
              continues(from: tail, on: current, to: start, on: next) {
            tailPage += 1; tail = start
            after.append(fragments(tail, on: tailPage))
        }
        return before.reversed().flatMap { $0 } + fragments(hit, on: selectedPage) + after.flatMap { $0 }
    }

    private func continues(from end: PDFSentences.Sentence, on previous: PDFPage,
                           to start: PDFSentences.Sentence, on next: PDFPage) -> Bool {
        let a = end.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let b = start.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !a.isEmpty, !b.isEmpty, b.rangeOfCharacter(from: .letters) != nil else { return false }
        if b.range(of: #"(?i)^(?:[•●▪]|(?:\d+\.)+\s|appendix\s+[A-Z](?:\b|\s))"#,
                   options: .regularExpression) != nil { return false }
        let trailing = a.trimmingCharacters(in: CharacterSet(charactersIn: "\"’”'）)]」』"))
        if let last = trailing.last, ".!?。！？".contains(last),
           trailing.range(of: #"(?i)\b(?:figs?|eqs?|secs?|refs?|dr|prof|no|vs|e\.g|i\.e|et al)\.$"#,
                          options: .regularExpression) == nil { return false }
        guard let left = end.portions.last?.bounds, let right = start.portions.first?.bounds else { return false }
        let aBox = previous.bounds(for: .cropBox), bBox = next.bounds(for: .cropBox)
        guard left.height > 0, right.height > 0, right.height / left.height > 0.70,
              right.height / left.height < 1.43, left.midY < aBox.minY + aBox.height * 0.36,
              right.midY > bBox.minY + bBox.height * 0.64 else { return false }
        // A heading or the start of a new paragraph often starts in capitals. A wide
        // continued line or an explicit trailing connector is stronger evidence.
        let initial = b.first(where: { $0.isLetter })
        return initial?.isLowercase == true || b.first?.isNumber == true ||
            trailing.last.map { "-‐–,;:(".contains($0) } == true ||
            (left.width > aBox.width * 0.29 && right.width > bBox.width * 0.29)
    }

    static func selections(_ fragments: [PDFSentenceFragment], in doc: PDFDocument) -> [PDFSelection] {
        fragments.compactMap { doc.page(at: $0.page)?.selection(for: $0.range) }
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
        func scan(_ text: NSString, _ range: NSRange, origin: NSRange?, active: Set<String>,
                  budget: inout Int, depth: Int = 0) {
            guard depth < 32 else { return }
            let token = source ? sourceToken : pdfToken
            let string = text as String
            let limit = NSMaxRange(range)
            var next = range.location
            while next < limit,
                  let m = token.firstMatch(in: string, range: NSRange(location: next, length: limit - next)) {
                next = NSMaxRange(m.range)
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
                    if (name == "href" || name == "hyperlink"),
                       let destination = SourceStructure.argumentRange(in: text, after: NSMaxRange(m.range(at: 4)), limit: limit,
                                                                       literalPercent: name == "href"),
                       let label = SourceStructure.argumentRange(in: text, after: NSMaxRange(destination) + 1, limit: limit) {
                        next = NSMaxRange(label) + 1
                        let invocation = NSRange(location: m.range.location, length: next - m.range.location)
                        scan(text, label, origin: origin ?? invocation, active: active, budget: &budget, depth: depth + 1)
                        continue
                    }
                    guard let body = macros[name] as NSString?, !active.contains(name), active.count < 16 else { continue }
                    if origin == nil { budget = 128 }
                    guard budget > 0 else { continue }
                    budget -= 1
                    scan(body, NSRange(location: 0, length: body.length), origin: location,
                         active: active.union([name]), budget: &budget, depth: depth + 1)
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

    static func translationText(_ sentence: String, matching range: NSRange, in source: String,
                                macros: [String: String]) -> String {
        let unbroken = Set(words(source as NSString, in: range, source: true, macros: macros).map(\.value))
        return PDFSentences.translationText(sentence, unbrokenWords: unbroken)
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
