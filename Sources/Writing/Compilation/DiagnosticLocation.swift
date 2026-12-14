import Foundation

enum DiagnosticLocation {
    private static let inputReference = try! NSRegularExpression(pattern: #"\(([^()\r\n]+)"#)
    private static let runaway = try! NSRegularExpression(pattern: #"(?m)^Runaway (?:argument|definition|text)\?[ \t]*\r?\n\{([^\\{}\r\n]+)"#)

    static func source(named file: String, relativeTo main: URL) -> URL {
        let name = file.trimmingCharacters(in: .whitespaces)
        let url = (name.hasPrefix("/") ? URL(fileURLWithPath: name)
                   : main.deletingLastPathComponent().appendingPathComponent(name)).standardizedFileURL
        if url.pathExtension.isEmpty {
            let tex = url.appendingPathExtension("tex")
            if FileManager.default.isReadableFile(atPath: tex.path) { return tex }
        }
        return url
    }

    static func unfinishedArgument(_ transcript: String, main: URL) -> (URL, Int)? {
        let text = transcript as NSString
        guard let excerpt = runaway.firstMatch(in: transcript, range: NSRange(location: 0, length: text.length)) else { return nil }
        let words = text.substring(with: excerpt.range(at: 1)).split(whereSeparator: \.isWhitespace).prefix(5)
        guard words.joined().count >= 6 else { return nil }
        let literal = words.map { NSRegularExpression.escapedPattern(for: String($0)) }.joined(separator: #"\s+"#)
        guard let pattern = try? NSRegularExpression(pattern: #"\{\s*"# + literal) else { return nil }
        var inputs: Set<URL> = [main.standardizedFileURL]
        let root = main.deletingLastPathComponent().resolvingSymlinksInPath()
        for match in inputReference.matches(in: transcript, range: NSRange(location: 0, length: text.length)) {
            let url = source(named: text.substring(with: match.range(at: 1)), relativeTo: main).resolvingSymlinksInPath()
            if url.path.hasPrefix(root.path + "/"), ["tex", "ltx", "sty", "cls"].contains(url.pathExtension.lowercased()) {
                inputs.insert(url)
            }
        }

        // Only suggest a source location when the transcript excerpt identifies a unique opening brace.
        var location: (URL, Int)?
        for url in Set(inputs.map { $0.resolvingSymlinksInPath() }) {
            guard let source = try? SourceFile(url: url) else { continue }
            let matches = pattern.matches(in: source.text, range: NSRange(location: 0, length: source.text.utf16.count))
            if matches.isEmpty { continue }
            guard matches.count == 1, location == nil, let match = matches.first else { return nil }
            let line = SourceStructure(source.text).sourceLine(at: match.range.location)
            location = (url, line)
        }
        return location
    }

    static func lastContentLine(in file: URL) -> Int? {
        guard let source = try? SourceFile(url: file) else { return nil }
        let lines = source.text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        return lines.lastIndex(where: { $0.contains { !$0.isWhitespace } }).map { $0 + 1 } ?? 1
    }
}
