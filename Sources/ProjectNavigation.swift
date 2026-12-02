import SwiftUI

struct ProjectNavigation: View {
    @Environment(\.interfaceScale) private var interfaceScale
    @ObservedObject var workspace: Workspace
    let entry: SidebarEntry
    @State private var searching = false
    @State private var query = ""
    @FocusState private var searchFocus: Bool

    private static let include = try! NSRegularExpression(pattern: #"^[^%]*?\\(?:input|include)\s*\{([^{}]+)\}"#)
    private var outline: [NavigationHit] {
        guard let main = workspace.main else { return [] }
        var visited = Set<URL>()
        func walk(_ file: URL) -> [NavigationHit] {
            guard visited.insert(file).inserted, let source = workspace.index[file] else { return [] }
            var entries = source.titles.map { ($0.line, [$0]) }
            for (index, line) in source.lines.enumerated() where line.contains("\\input") || line.contains("\\include") {
                let ns = line as NSString
                guard let match = Self.include.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) else { continue }
                var path = ns.substring(with: match.range(at: 1))
                if (path as NSString).pathExtension.isEmpty { path += ".tex" }
                let projectFile = main.deletingLastPathComponent().appendingPathComponent(path).standardizedFileURL
                let localFile = file.deletingLastPathComponent().appendingPathComponent(path).standardizedFileURL
                entries.append((index + 1, walk(workspace.index[projectFile] != nil ? projectFile : localFile)))
            }
            return entries.sorted { $0.0 < $1.0 }.flatMap { $0.1 }
        }
        let result = walk(main)
        if let selected = workspace.selected, !visited.contains(selected),
           let other = workspace.index[selected], !other.titles.isEmpty { return other.titles }
        return result
    }

    private var matches: [NavigationHit] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return [] }
        var hits: [NavigationHit] = []
        for file in workspace.index.keys.sorted(by: { $0.path < $1.path }) {
            guard let source = workspace.index[file] else { continue }
            for (idx, line) in source.lines.enumerated() where line.localizedCaseInsensitiveContains(needle) {
                hits.append(NavigationHit(title: line.trimmingCharacters(in: .whitespaces), url: file, line: idx + 1))
                if hits.count == 201 { return hits }
            }
        }
        return hits
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(searching ? "项目搜索" : "章节导航").font(.system(size: 11 * interfaceScale, weight: .medium)).foregroundStyle(.secondary)
                Spacer()
                Button {
                    searching.toggle()
                    searchFocus = searching
                } label: { Image(systemName: searching ? "list.bullet.indent" : "magnifyingglass") }
                .buttonStyle(.borderless).help(searching ? "显示章节导航" : "搜索项目源码")
                .accessibilityLabel(searching ? "显示章节导航" : "搜索项目源码")
            }.padding(.horizontal, 13).frame(height: 32 * interfaceScale)
            if searching {
                TextField("搜索项目源码", text: $query).focused($searchFocus).textFieldStyle(.roundedBorder)
                    .onAppear { searchFocus = true }
                    .padding(.horizontal, 8).padding(.bottom, 5)
            }
            let items = searching ? matches : outline
            let active = searching ? nil : items.last { $0.url == workspace.selected && $0.line <= workspace.selectionLine }?.id
            let base = searching ? 0 : (items.map(\.level).min() ?? 0)
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        if items.isEmpty {
                            Text(searching ? (query.isEmpty ? "输入关键词" : "没有匹配结果") : "尚无章节标题")
                                .font(.system(size: 10 * interfaceScale)).foregroundStyle(.secondary).padding(8)
                        }
                        ForEach(items.prefix(200)) { hit in
                            Button { workspace.go(hit.url, hit.line) } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(hit.title).lineLimit(searching ? 2 : 1).font(.system(size: 12 * interfaceScale))
                                    if searching { Text("\(workspace.relativePath(hit.url)) · \(hit.line)").lineLimit(1)
                                            .truncationMode(.middle).font(.system(size: 10 * interfaceScale)).foregroundStyle(.secondary) }
                                }.padding(.leading, 5 + CGFloat(max(0, hit.level - base)) * 10)
                                .padding(.vertical, 4).frame(maxWidth: .infinity, alignment: .leading)
                                .background(active == hit.id ? Color.primary.opacity(0.10) : .clear, in: RoundedRectangle(cornerRadius: 4))
                                .contentShape(Rectangle())
                            }.buttonStyle(.plain).help("\(hit.title)\n\(workspace.relativePath(hit.url)) · \(hit.line)")
                        }
                        if items.count > 200 { Text("已显示前 200 项").font(.system(size: 10 * interfaceScale)).foregroundStyle(.secondary) }
                    }.padding(.horizontal, 7)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
                .onAppear { if entry == .outline, let active { reader.scrollTo(active, anchor: .center) } }
            }
        }.onAppear {
            searching = entry == .search
            searchFocus = searching
        }.accessibilityIdentifier("project-navigation")
    }
}
