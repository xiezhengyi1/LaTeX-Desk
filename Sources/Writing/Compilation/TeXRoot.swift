import Foundation

enum TeXRoot {
    struct InvalidDirective: LocalizedError {
        let path: String
        let source: URL
        let line: Int

        var errorDescription: String? { "无法打开指定的主文件 \(path)。" }
    }

    private static let rootDirective = try! NSRegularExpression(pattern: #"(?im)^[ \t]*%[ \t]*![ \t]*tex[ \t]+root[ \t]*=[ \t]*(.+?)[ \t]*\r?$"#)
    private static let commands = try! NSRegularExpression(pattern: #"%[^\r\n]*|\\verb\*?([^A-Za-z\r\n]).*?\1|\\(documentclass)\b|\\(?:input|include|subfile)\s*(?:\{([^{}\r\n]+)\}|([^\s%{}]+))|\\[^A-Za-z\r\n]"#)

    static func resolve(selected: URL, current: URL, files: [URL], sources: [URL:SourceFile]) throws -> URL {
        guard selected.pathExtension.lowercased() == "tex" else { return current }
        var cache: [URL:(master: Bool, includes: [String])] = [:]
        func text(_ file: URL) -> String { sources[file]?.text ?? (try? SourceFile(url:file).text) ?? "" }
        func info(_ file: URL) -> (master: Bool, includes: [String]) {
            if let stored = cache[file] { return stored }
            let raw = text(file) as NSString
            var master = false, includes = [String]()
            for m in commands.matches(in: raw as String, range: NSRange(location: 0,length: raw.length)) {
                if m.range(at: 2).location != NSNotFound { master = true }
                for group in [3,4] where m.range(at: group).location != NSNotFound { includes.append(raw.substring(with: m.range(at: group))) }
            }
            cache[file] = (master,includes)
            return (master,includes)
        }
        let src = text(selected) as NSString
        if let m = rootDirective.firstMatch(in:src as String,range:NSRange(location:0,length:src.length)) {
            let path = src.substring(with:m.range(at:1)).trimmingCharacters(in:CharacterSet(charactersIn:"\"' \t"))
            let url = URL(fileURLWithPath:path,relativeTo:selected.deletingLastPathComponent()).absoluteURL.standardizedFileURL.resolvingSymlinksInPath()
            guard url.pathExtension.lowercased() == "tex", FileManager.default.isReadableFile(atPath:url.path) else {
                let line = SourceStructure(src as String).sourceLine(at: m.range.location)
                throw InvalidDirective(path: path, source: selected, line: line)
            }
            return url
        }
        if info(selected).master { return selected }
        let available = Set(files)
        func contains(_ entry: URL) -> Bool {
            var visited = Set<URL>()
            func visit(_ file: URL) -> Bool {
                guard visited.insert(file).inserted else { return false }
                if file == selected { return true }
                for name in info(file).includes {
                    let filename = (name as NSString).pathExtension.isEmpty ? name + ".tex" : name
                    for dir in [entry.deletingLastPathComponent(),file.deletingLastPathComponent()] {
                        let url = dir.appendingPathComponent(filename).standardizedFileURL
                        if available.contains(url), visit(url) { return true }
                    }
                }
                return false
            }
            return visit(entry)
        }
        if current != selected, info(current).master, contains(current) { return current }
        let parents = files.filter { $0 != current && $0.pathExtension.lowercased() == "tex" }.sorted {
            let first = $0.pathComponents.commonPrefixLength(with: selected.pathComponents)
            let second = $1.pathComponents.commonPrefixLength(with: selected.pathComponents)
            return first == second ? $0.path < $1.path : first > second
        }
        return parents.first { info($0).master && contains($0) } ?? selected
    }
}

private extension Array where Element == String {
    func commonPrefixLength(with other: [String]) -> Int { zip(self,other).prefix { $0 == $1 }.count }
}
