import Foundation

/// Entries are indexed once per source file and replayed in TeX inclusion order.
enum OutlineEntry {
    case heading(String, level: Int, line: Int, starred: Bool)
    case documentClass(String), include(String), division(String)
    case counter(String, Int, add: Bool)
    case style(Int, String)

    static let directivePattern = #"\\(?<directive>documentclass\s*(?:\[[^\]%]*\]\s*)?\{\s*(?<class>[\w-]+)\s*\}|(?:input|include|subfile)(?![a-zA-Z@])\s*(?:\{(?<path>[^{}%\r\n]+)\}|(?<bare>[^\s{}%\\]+))|(?:appendices|appendix|frontmatter|mainmatter|backmatter)(?![a-zA-Z@])|(?<adjust>setcounter|addtocounter)\s*\{\s*(?<counter>[a-z]+)\s*\}\s*\{\s*(?<value>[+-]?\d+)\s*\}|renewcommand\*?\s*\{\s*\\the(?<level>[a-z]+)\s*\}\s*\{\s*\\(?<style>Roman|roman|Alph|alph|arabic)\s*\{\s*\k<level>\s*\}\s*\})"#

    init?(directive match: NSTextCheckingResult, in source: NSString) {
        func group(_ name: String) -> String? {
            let range = match.range(withName: name)
            return range.location == NSNotFound ? nil : source.substring(with: range)
        }
        if let name = group("class") { self = .documentClass(name) }
        else if let path = group("path") ?? group("bare") { self = .include(path.trimmingCharacters(in: .whitespaces)) }
        else if let name = group("counter"), let raw = group("value"), let value = Int32(raw) {
            self = .counter(name, Int(value), add: group("adjust") == "addtocounter")
        } else if let name = group("level"), let level = SourceStructure.levels.firstIndex(of: name), let style = group("style") {
            self = .style(level, style)
        } else if let command = group("directive"), ["appendices","appendix","frontmatter","mainmatter","backmatter"].contains(command) {
            self = .division(command)
        } else { return nil }
    }
}

enum ProjectOutline {
    static func rows(main: URL, selected: URL?, index: [URL: IndexedSource]) -> [NavigationHit] {
        var numbering = HeadingNumbers()
        var rows: [NavigationHit] = [], visits: [URL: Int] = [:], active = Set<URL>()
        func walk(_ file: URL, root: URL) {
            guard let source = index[file], active.insert(file).inserted else { return }
            defer { active.remove(file) }
            let visit = visits[file, default: 0]
            visits[file] = visit + 1
            for entry in source.outline {
                switch entry {
                case let .include(name):
                    let path = (name as NSString).pathExtension.isEmpty ? name + ".tex" : name
                    let project = root.appendingPathComponent(path).standardizedFileURL
                    let local = file.deletingLastPathComponent().appendingPathComponent(path).standardizedFileURL
                    walk(index[project] == nil ? local : project, root: root)
                case let .heading(title, level, line, starred):
                    let prefix = starred ? nil : numbering.step(level)
                    rows.append(NavigationHit(title: prefix.map { $0 + " " + title } ?? title, url: file,
                                              line: line, level: level, visit: visit, heading: title))
                case .documentClass("subfiles") where active.count > 1: break
                default: numbering.apply(entry)
                }
            }
        }
        walk(main, root: main.deletingLastPathComponent())
        if let selected, visits[selected] == nil, index[selected]?.outline.contains(where: {
            if case .heading = $0 { return true }; return false
        }) == true {
            rows.removeAll(); numbering = HeadingNumbers()
            walk(selected, root: selected.deletingLastPathComponent())
        }
        return rows
    }
}

private struct HeadingNumbers {
    private var values = Array(repeating: 0, count: SourceStructure.levels.count)
    private var styles: [Int: String] = [:]
    private var ieee = false, chapters = false, mainMatter = true, singleIEEEAppendix = false
    private var depth = 3

    mutating func apply(_ entry: OutlineEntry) {
        switch entry {
        case .documentClass(let name):
            ieee = name.lowercased() == "ieeetran"
            chapters = ["book","report","ctexbook","ctexrep","scrbook","scrreprt","memoir"].contains(name)
            depth = ieee ? 4 : chapters ? 2 : 3
        case let .counter(name, value, add):
            if name == "secnumdepth" { depth = (add ? depth : 0) + value }
            else if let i = SourceStructure.levels.firstIndex(of: name) { values[i] = (add ? values[i] : 0) + value }
        case let .style(level, style): styles[level] = style
        case let .division(command):
            if command == "frontmatter" || command == "backmatter" { mainMatter = false }
            else if command == "mainmatter" { mainMatter = true }
            else {
                let first = chapters ? 1 : 2
                for i in first..<values.count { values[i] = 0 }
                styles[first] = "Alph"
                singleIEEEAppendix = ieee && command == "appendix"
            }
        default: break
        }
    }

    mutating func step(_ level: Int) -> String? {
        let latexLevel = level == 0 && !chapters ? 0 : level - 1
        guard latexLevel <= depth, !(chapters && level == 1 && !mainMatter),
              !(singleIEEEAppendix && level == 2) else { return nil }
        values[level] += 1
        // A part is independent of the chapter and section counters.
        if level > 0 { for i in (level + 1)..<values.count { values[i] = 0 } }
        let value = label(level)
        return ieee && level >= 2 ? value + (level <= 3 ? "." : ")") : value
    }

    private func label(_ level: Int) -> String {
        if let custom = styles[level] { return Self.format(values[level], as: custom) }
        if ieee {
            let styles = ["Roman","arabic","Roman","Alph","arabic","alph","arabic"]
            return Self.format(values[level], as: styles[level])
        }
        if level == 0 { return Self.format(values[0], as: "Roman") }
        if level <= (chapters ? 1 : 2) { return String(values[level]) }
        return label(level - 1) + "." + String(values[level])
    }

    private static func format(_ number: Int, as style: String) -> String {
        switch style {
        case "Alph", "alph":
            guard (1...26).contains(number) else { return number == 0 ? "" : String(number) }
            return String(UnicodeScalar((style == "Alph" ? 64 : 96) + number)!)
        case "Roman", "roman":
            guard (1...3999).contains(number) else { return number == 0 ? "" : String(number) }
            var rest = number, result = ""
            for (value, digits) in [(1000,"M"),(900,"CM"),(500,"D"),(400,"CD"),(100,"C"),(90,"XC"),
                                    (50,"L"),(40,"XL"),(10,"X"),(9,"IX"),(5,"V"),(4,"IV"),(1,"I")] {
                result += String(repeating: digits, count: rest / value)
                rest %= value
            }
            return style == "Roman" ? result : result.lowercased()
        default: return String(number)
        }
    }
}

struct OutlineRow: Identifiable {
    struct Heading: Hashable {
        let file: URL
        let visit: Int
        let level: Int
        let title: String
    }
    struct Key: Hashable {
        let heading: Heading
        let occurrence: Int
    }

    let id: Key
    let hit: NavigationHit
    let depth: Int
    let hasChildren: Bool
    var isCurrent = false

    static func visible(_ hits: [NavigationHit], folded: Set<Key>, current: NavigationHit.ID?) -> [Self] {
        var rows: [Self] = []
        var occurrences: [Heading: Int] = [:]
        var ancestors: [Int] = []
        var hiddenBelow: Int?
        for (i, hit) in hits.enumerated() {
            while let parent = ancestors.last, parent >= hit.level { ancestors.removeLast() }
            let heading = Heading(file: hit.url, visit: hit.visit, level: hit.level, title: hit.heading ?? hit.title)
            let key = Key(heading: heading, occurrence: occurrences[heading, default: 0])
            occurrences[heading, default: 0] += 1
            if let level = hiddenBelow, hit.level <= level { hiddenBelow = nil }
            if hiddenBelow == nil {
                let children = i + 1 < hits.count && hits[i + 1].level > hit.level
                rows.append(Self(id: key, hit: hit, depth: ancestors.count, hasChildren: children))
                if children && folded.contains(key) { hiddenBelow = hit.level }
            }
            if hit.id == current { rows[rows.count - 1].isCurrent = true }
            ancestors.append(hit.level)
        }
        return rows
    }
}
