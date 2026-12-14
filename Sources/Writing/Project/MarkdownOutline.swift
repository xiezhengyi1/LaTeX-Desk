import Foundation

enum MarkdownOutline {
    static func entries(_ text: String) -> [OutlineEntry] {
        guard let document = try? AttributedString(markdown: text, options: .init(appliesSourcePositionAttributes: true))
        else { return [] }
        var headings: [(id: Int, level: Int, line: Int, title: String)] = []
        for run in document.runs {
            guard let heading = run.presentationIntent?.components.first,
                  case .header(let level) = heading.kind,
                  let line = run.markdownSourcePosition?.startLine else { continue }
            let fragment = String(document[run.range].characters)
            if headings.last?.id == heading.identity {
                headings[headings.count - 1].title.append(fragment)
            } else {
                headings.append((heading.identity, level, line, fragment))
            }
        }
        return headings.compactMap {
            let title = $0.title.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            return title.isEmpty ? nil : .heading(title, level: $0.level, line: $0.line, starred: false)
        }
    }

    static func rows(_ entries: [OutlineEntry], file: URL) -> [NavigationHit] {
        var numbering: [(level: Int, count: Int)] = []
        return entries.compactMap { entry in
            guard case let .heading(title, level, line, _) = entry else { return nil }
            while let current = numbering.last, current.level > level { numbering.removeLast() }
            if numbering.last?.level == level { numbering[numbering.count - 1].count += 1 }
            else { numbering.append((level, 1)) }
            let prefix = numbering.map { String($0.count) }.joined(separator: ".")
            return NavigationHit(title: prefix + " " + title, url: file, line: line, level: level, heading: title)
        }
    }
}
