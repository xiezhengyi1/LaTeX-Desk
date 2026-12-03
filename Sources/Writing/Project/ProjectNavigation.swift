import SwiftUI

struct ProjectNavigation: View {
    @Environment(\.interfaceScale) private var interfaceScale
    @ObservedObject var workspace: Workspace
    let entry: SidebarEntry
    @State private var searching = false
    @State private var query = ""
    @FocusState private var searchFocus: Bool

    private var outline: [NavigationHit] {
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
                .onAppear {
                    if entry == .outline, let row = rows.first(where: { $0.isCurrent }) { reader.scrollTo(row.id, anchor: .center) }
                }
            }
        }.onAppear {
            searching = entry == .search
            searchFocus = searching
        }.accessibilityIdentifier("project-navigation")
    }

    private func outlineRow(_ row: OutlineRow) -> some View {
        let folded = workspace.foldedHeadings.contains(row.id)
        let size = row.depth == 0 ? 13.0 : row.depth == 1 ? 12.0 : 11.5
        let weight: Font.Weight = row.depth == 0 ? .semibold : row.depth == 1 ? .medium : .regular
        let action = folded ? "展开子标题" : "收起子标题"
        return HStack(spacing: 1) {
            if row.hasChildren {
                Button {
                    if folded { workspace.foldedHeadings.remove(row.id) }
                    else { workspace.foldedHeadings.insert(row.id) }
                } label: {
                    Image(systemName: folded ? "chevron.right" : "chevron.down")
                        .font(.system(size: 9 * interfaceScale, weight: .semibold))
                        .frame(width: 20 * interfaceScale, height: 24 * interfaceScale).contentShape(Rectangle())
                }.buttonStyle(.plain).foregroundStyle(.secondary).help(action)
                    .accessibilityLabel(action + "，" + row.hit.title)
            } else { Color.clear.frame(width: 20 * interfaceScale, height: 1).accessibilityHidden(true) }
            Button { workspace.go(row.hit.url, row.hit.line) } label: {
                Text(row.hit.title).font(.system(size: size * interfaceScale, weight: weight))
                    .foregroundStyle(row.depth > 1 ? Color.secondary : Color.primary)
                    .lineLimit(2).multilineTextAlignment(.leading)
                    .padding(.vertical, (row.depth == 0 ? 6 : 4) * interfaceScale)
                    .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain).help("\(row.hit.title)\n\(workspace.relativePath(row.hit.url)) · \(row.hit.line)")
        }
        .padding(.leading, CGFloat(row.depth) * 12 * interfaceScale)
        .background(row.isCurrent ? Color.primary.opacity(0.09) : .clear, in: RoundedRectangle(cornerRadius: 5))
        .padding(.top, (row.depth == 0 ? 5 : 1) * interfaceScale)
    }
}
