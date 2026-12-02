import SwiftUI
import UniformTypeIdentifiers

struct ProjectSidebar: View {
    @Environment(\.interfaceScale) private var interfaceScale
    @ObservedObject var workspace: Workspace

    let entry: SidebarEntry
    @AppStorage("sidebar.files.fraction") private var filesFraction = 0.50
    @State private var dragOrigin: CGFloat?

    var body: some View {
        GeometryReader { geo in
            let space = max(0, geo.size.height - 8)
            let minimum = min(105, space * 0.30)
            let top = min(space - minimum, max(minimum, space * filesFraction))
            VStack(spacing: 0) {
                files.frame(height: top)
                Rectangle().fill(Color.clear).frame(height: 8)
                    .overlay { Rectangle().fill(.separator).frame(height: 1) }
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .global)
                        .onChanged { drag in
                            if dragOrigin == nil { dragOrigin = top }
                            guard space > 0 else { return }
                            filesFraction = min(space - minimum, max(minimum, (dragOrigin ?? top) + drag.translation.height)) / space
                        }
                        .onEnded { _ in dragOrigin = nil })
                    .onHover { if $0 { NSCursor.resizeUpDown.set() } else { NSCursor.arrow.set() } }
                    .accessibilityLabel("调整项目文件与导航的高度")
                    .accessibilityAdjustableAction { direction in
                        filesFraction = min(0.85, max(0.15, filesFraction + (direction == .increment ? 0.05 : -0.05)))
                    }
                ProjectNavigation(workspace: workspace, entry: entry).frame(height: space - top)
            }
        }.background(Color(nsColor: .controlBackgroundColor))
    }

    private var files: some View {
        VStack(spacing: 0) {
            HStack {
                Text("项目文件")
                    .font(.system(size: 11 * interfaceScale, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Button { workspace.refreshFiles() } label: {
                    Image(systemName: "arrow.clockwise").font(.system(size: 11 * interfaceScale))
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help("刷新文件列表")
                .accessibilityLabel("刷新文件列表")
            }
            .padding(.horizontal, 13)
            .frame(height: 36 * interfaceScale)
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(workspace.projectItems) { item in
                        ProjectRow(item: item, depth: 0, workspace: workspace)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 10)
            }
        }
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.8))
        .accessibilityIdentifier("project-sidebar")
    }
}

private struct ProjectRow: View {
    @Environment(\.interfaceScale) private var interfaceScale
    let item: ProjectItem
    let depth: Int
    @ObservedObject var workspace: Workspace
    @State private var hovered = false

    var body: some View {
        let expanded = workspace.expandedFolders.contains(item.id)
        let selected = !item.isDirectory && workspace.selected == item.url
        Button {
            if item.isDirectory { workspace.toggleFolder(item) }
            else { workspace.select(item.url) }
        } label: {
            HStack(spacing: 7) {
                Image(systemName: expanded ? "chevron.down" : "chevron.right")
                    .font(.system(size: 8 * interfaceScale, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 10 * interfaceScale)
                    .opacity(item.isDirectory ? 1 : 0)
                    .accessibilityHidden(true)
                Image(systemName: item.isDirectory ? "folder" : Self.fileSymbol(item.url))
                    .font(.system(size: 12 * interfaceScale))
                    .foregroundStyle(item.url == workspace.main ? Color.primary : Color.secondary)
                    .frame(width: 14 * interfaceScale)
                    .accessibilityHidden(true)
                Text(item.name)
                    .font(.system(size: 12 * interfaceScale, weight: selected || workspace.main == item.url ? .medium : .regular))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 2)
                if workspace.sources[item.url]?.isDirty == true {
                    Circle().fill(Color.primary).frame(width: 5, height: 5)
                        .accessibilityLabel("未保存")
                }
            }
            .padding(.leading, CGFloat(depth) * 13 + 5)
            .padding(.trailing, 6)
            .frame(height: 26 * interfaceScale)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                selected ? Color.primary.opacity(0.13) :
                    hovered ? Color.primary.opacity(0.05) : Color.clear,
                in: RoundedRectangle(cornerRadius: 5)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityLabel(item.name)
        .accessibilityValue(item.isDirectory ? (expanded ? "已展开" : "已折叠") : "")
        .help(workspace.relativePath(item.url))
        .contextMenu {
            if item.url.pathExtension.lowercased() == "tex", !item.isDirectory, item.url != workspace.main {
                Button("设为主文件") { workspace.makeMain(item.url) }.disabled(workspace.building)
            }
            Button("在 Finder 中显示") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
        }
        if expanded, let children = item.children {
            ForEach(children) { child in
                ProjectRow(item: child, depth: depth + 1, workspace: workspace)
            }
        }
    }

    static func fileSymbol(_ url: URL) -> String {
        guard let type = UTType(filenameExtension: url.pathExtension) else { return "doc" }
        if type.conforms(to: .image) || url.pathExtension.lowercased() == "eps" { return "photo" }
        if type.conforms(to: .pdf) { return "doc.richtext" }
        if Workspace.isEditable(url) || type.conforms(to: .text) { return "doc.text" }
        return "doc"
    }
}
