import SwiftUI

struct ProjectNavigation: View {
    @Environment(\.interfaceScale) private var interfaceScale
    @ObservedObject var workspace: Workspace
    @Binding var entry: SidebarEntry
    @State private var query = ""
    @FocusState private var searchFocus: Bool
    private var searchTitle: String { workspace.singleFile == nil ? "项目搜索" : "文件搜索" }
    private var searchPrompt: String { workspace.singleFile == nil ? "搜索项目源码" : "搜索当前文件" }
    private var searching: Bool { entry == .search }

    private var outline: [NavigationHit] {
        if let file = workspace.selected, MarkdownFile.supports(file) {
            return MarkdownOutline.rows(workspace.index[file]?.outline ?? [], file: file)
        }
        guard let main = workspace.main else { return [] }
        return ProjectOutline.rows(main: main, selected: workspace.selected, index: workspace.index)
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
            PanelHeader(searching ? searchTitle : "章节导航") {
                Button {
                    entry = searching ? .outline : .search
                } label: { Image(systemName: searching ? "list.bullet.indent" : "magnifyingglass") }
                .buttonStyle(.borderless).help(searching ? "显示章节导航" : searchPrompt)
                .accessibilityLabel(searching ? "显示章节导航" : searchPrompt)
            }
            DeskRule()
            if searching {
                TextField(searchPrompt, text: $query).focused($searchFocus).textFieldStyle(.roundedBorder)
                    .onAppear { searchFocus = true }
                    .padding(.horizontal, 8).padding(.bottom, 5)
            }
            let items = searching ? matches : outline
            let active = searching ? nil : items.last { $0.url == workspace.selected && $0.line <= workspace.selectionLine }?.id
            let rows = searching ? [] : OutlineRow.visible(items, folded: workspace.foldedHeadings, current: active)
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        if items.isEmpty {
                            Text(searching ? (query.isEmpty ? "输入关键词" : "没有匹配结果") : "尚无章节标题")
                                .font(.system(size: 10 * interfaceScale)).foregroundStyle(.secondary).padding(8)
                        }
                        if searching {
                            ForEach(items.prefix(200)) { hit in
                                Button { workspace.go(hit.url, hit.line) } label: {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(hit.title).lineLimit(2).font(.system(size: 12 * interfaceScale))
                                        Text("\(workspace.relativePath(hit.url)) · \(hit.line)").lineLimit(1)
                                            .truncationMode(.middle).font(.system(size: 10 * interfaceScale)).foregroundStyle(.secondary)
                                    }.padding(5).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                                }.buttonStyle(.plain)
                            }
                            if items.count > 200 { Text("已显示前 200 项").font(.caption).foregroundStyle(.secondary) }
                        } else {
                            ForEach(rows) { row in outlineRow(row) }
                        }
                    }.padding(.horizontal, 7)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
                .onChange(of: entry, initial: true) { _, new in
                    if new == .outline, let row = rows.first(where: { $0.isCurrent }) { reader.scrollTo(row.id, anchor: .center) }
                }
            }
        }.onChange(of: entry, initial: true) { _, new in
            searchFocus = new == .search
        }.accessibilityIdentifier("project-navigation")
    }

    private func outlineRow(_ row: OutlineRow) -> some View {
        let folded = workspace.foldedHeadings.contains(row.id)
        return OutlineHeadingRow(title: row.hit.title, depth: row.depth, hasChildren: row.hasChildren,
                                 folded: folded, isCurrent: row.isCurrent,
                                 hint: "\(row.hit.title)\n\(workspace.relativePath(row.hit.url)) · \(row.hit.line)") {
            if folded { workspace.foldedHeadings.remove(row.id) }
            else { workspace.foldedHeadings.insert(row.id) }
        } activate: { workspace.go(row.hit.url, row.hit.line) }
    }
}
