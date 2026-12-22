import Foundation

struct NavigationHit: Identifiable {
    struct ID: Hashable { let url: URL; let line: Int; let visit: Int }
    let title: String
    let url: URL
    let line: Int
    var level = 0
    var visit = 0
    var heading: String?
    var id: ID { ID(url: url, line: line, visit: visit) }
}

struct IndexedSource {
    let lines: [String]
    let outline: [OutlineEntry]
    let labels: [String]
    let citations: [String]
    let textMacros: TextMacroFile

    private static let key = try! NSRegularExpression(pattern: #"\\(label|bibitem)\s*(?:\[[^\]]*\]\s*)?\{([^{}\s]+)\}"#)
    private static let bib = try! NSRegularExpression(pattern: #"(?im)^\s*@(?!comment\b|string\b|preamble\b)[a-z]+\s*[\{\(]\s*([^,\s]+)\s*,"#)

    init(_ text: String, url: URL) {
        let ns = text as NSString
        let markdown = MarkdownFile.supports(url)
        let structure = SourceStructure(text, indexOutline: true, usesTeX: !markdown)
        textMacros = TextMacroFile(markdown ? "" : text, structure: structure)
        lines = structure.lineStarts.map { start in
            ns.substring(with: ns.lineRange(for: NSRange(location: start, length: 0))).trimmingCharacters(in: .newlines)
        }
        if markdown {
            outline = MarkdownOutline.entries(text)
            labels = []
            citations = []
            return
        }
        outline = structure.outline
        var refs = [String](), cites = [String]()
        for line in lines {
            let line = line as NSString
            var end = 0, escapes = 0
            while end < line.length {
                let char = line.character(at: end)
                if char == 37 && escapes % 2 == 0 { break }
                escapes = char == 92 ? escapes + 1 : 0
                end += 1
            }
            for match in Self.key.matches(in: line as String, range: NSRange(location: 0, length: end)) {
                let value = line.substring(with: match.range(at: 2))
                if line.substring(with: match.range(at: 1)) == "label" { refs.append(value) }
                else { cites.append(value) }
            }
        }
        if url.pathExtension.lowercased() == "bib" {
            for match in Self.bib.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                cites.append(ns.substring(with: match.range(at: 1)))
            }
        }
        labels = refs
        citations = cites
    }
}

struct FileStamp: Equatable {
    let date: Date?
    let size: Int?
    let inode: UInt64
    init(_ url: URL) {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        date = attributes?[.modificationDate] as? Date
        size = attributes?[.size] as? Int
        inode = (attributes?[.systemFileNumber] as? NSNumber)?.uint64Value ?? 0
    }
}

actor ProjectMonitor {
    private var prior: [URL: FileStamp] = [:]
    private var index: [URL: IndexedSource] = [:]
    private var treePaths: Set<URL> = []

    func poll(_ root: URL, only file: URL? = nil, editable: Set<String>) -> (items: [ProjectItem]?, changes: Set<URL>, index: [URL: IndexedSource], first: Bool) {
        let items = ProjectTree.read(root, only: file)
        let files = items.flatMap(\.fileURLs)
        func paths(_ items: [ProjectItem]) -> [URL] {
            items.flatMap { [$0.url] + paths($0.children ?? []) }
        }
        let currentTree = Set(paths(items))
        let treeChanged = treePaths != currentTree
        treePaths = currentTree
        let watched = editable.union(["svg","png","jpg","jpeg","eps","pdf"])
        let stamps = Dictionary(uniqueKeysWithValues: files.filter { watched.contains($0.pathExtension.lowercased()) }.map { ($0, FileStamp($0)) })
        let first = prior.isEmpty
        let changed = Set(stamps.keys).union(prior.keys).filter { prior[$0] != stamps[$0] }
        for file in changed where editable.contains(file.pathExtension.lowercased()) {
            if let source = try? SourceFile(url: file) { index[file] = IndexedSource(source.text, url: file) }
            else { index[file] = nil }
        }
        prior = stamps
        return (treeChanged ? items : nil, changed, index, first)
    }
}
