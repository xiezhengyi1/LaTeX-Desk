import Foundation

/// Literal text commands and local inputs, in the order TeX encounters them.
struct TextMacroFile {
    private enum Action {
        case define(String, String?, onlyIfMissing: Bool)
        case input(String)
    }
    private struct Event {
        let line: Int
        let action: Action
    }
    private var events: [Event] = []
    private(set) var definitionRanges: [NSRange] = []

    private static let directives = try! NSRegularExpression(pattern:
        #"%[^\r\n]*|\\verb\*?([^A-Za-z\r\n]).*?\1|\\[^A-Za-z@\r\n]|\\(newcommand|renewcommand|providecommand|DeclareRobustCommand|def)(?![A-Za-z@])\*?\s*(?:\{\s*\\([A-Za-z@]+)\s*\}|\\([A-Za-z@]+))\s*(?:\[\s*([0-9])\s*\]\s*)?|\\(input|include|subfile|usepackage|RequirePackage)(?![A-Za-z@])\s*(?:\[[^\]]*\]\s*)?(?:\{([^{}%]+)\}|([^\s{}%]+))"#)

    init(_ source: String, structure: SourceStructure) {
        let text = source as NSString
        var through = 0
        for match in Self.directives.matches(in: source, range: NSRange(location: 0, length: text.length)) {
            guard match.range.location >= through else { continue }
            func group(_ i: Int) -> String? {
                let range = match.range(at: i)
                return range.location == NSNotFound ? nil : text.substring(with: range)
            }
            let line = structure.sourceLine(at: match.range.location)
            if let kind = group(2), let name = group(3) ?? group(4),
               let body = SourceStructure.argumentRange(in: text, after: NSMaxRange(match.range), limit: text.length) {
                through = NSMaxRange(body) + 1
                definitionRanges.append(NSRange(location: match.range.location, length: through - match.range.location))
                let replacement = (group(5) ?? "0") == "0" ? text.substring(with: body) : nil
                events.append(Event(line: line, action: .define(name, replacement, onlyIfMissing: kind == "providecommand")))
            } else if let kind = group(6), let names = group(7) ?? group(8) {
                let package = kind == "usepackage" || kind == "RequirePackage"
                for entry in names.components(separatedBy: package ? "," : "\n") {
                    let name = entry.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !name.isEmpty, !name.contains("\\"), !name.hasPrefix("/") else { continue }
                    let path = (name as NSString).pathExtension.isEmpty ? name + (package ? ".sty" : ".tex") : name
                    events.append(Event(line: line, action: .input(path)))
                }
            }
        }
    }

    static func replacements(from main: URL, at target: URL, near line: Int,
                             file: (URL) -> TextMacroFile?) -> [String: String] {
        var values: [String: String] = [:]
        var visited = Set<URL>()
        let root = main.deletingLastPathComponent()
        func visit(_ url: URL, _ document: TextMacroFile) -> Bool {
            guard visited.insert(url).inserted else { return false }
            for entry in document.events {
                if url == target && entry.line > line { break }
                switch entry.action {
                case let .define(name, body, onlyIfMissing):
                    if !onlyIfMissing || values[name] == nil { values[name] = body }
                case let .input(path):
                    for dir in [root, url.deletingLastPathComponent()] {
                        let child = dir.appendingPathComponent(path).standardizedFileURL
                        if let input = file(child) {
                            if visit(child, input) { return true }
                            break
                        }
                    }
                }
            }
            return url == target
        }
        if let document = file(main), visit(main, document) { return values }
        if let document = file(target) { _ = visit(target, document) }
        return values
    }
}
