import SwiftUI
import UniformTypeIdentifiers

struct ProjectSidebar: View {
    @Environment(\.interfaceScale) private var interfaceScale
    @ObservedObject var workspace: Workspace

    let entry: SidebarEntry
    @AppStorage("sidebar.files.fraction") private var filesFraction = 0.50
    @State private var dragOrigin: CGFloat?
    @State private var naming: ProjectNameRequest?
    @State private var trashItem: ProjectItem?
    @State private var showsFilter = false
    @State private var filenameQuery = ""
    @FocusState private var filtering: Bool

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
        .sheet(item: $naming) { request in ProjectNameSheet(request: request, workspace: workspace) }
        .alert("移到废纸篓？", isPresented: Binding(get: { trashItem != nil }, set: { if !$0 { trashItem = nil } }),
               presenting: trashItem) { item in
            Button("取消", role: .cancel) {}
            Button("移到废纸篓", role: .destructive) {
                do { try workspace.trash(item) } catch { workspace.alert = error.localizedDescription }
            }
        } message: { item in Text("“" + item.name + "”将移到 macOS 废纸篓。该项目中的未保存修改会先保存。") }
    }

    private var files: some View {
        VStack(spacing: 0) {
            PanelHeader("项目文件") {
                Button {
                    showsFilter.toggle()
                    filenameQuery = ""
                    filtering = showsFilter
                } label: { Image(systemName: "line.3.horizontal.decrease") }
                    .help("按文件名筛选").accessibilityLabel("按文件名筛选")
                Button {
                    if let dir = workspace.figureDirectory { naming = .create(.svg, dir) }
                } label: { Image(systemName: "plus").font(.system(size: 11 * interfaceScale)) }
                .buttonStyle(.borderless).help("新建 SVG 图").accessibilityLabel("新建 SVG 图")
                Button { workspace.refreshFiles() } label: {
                    Image(systemName: "arrow.clockwise").font(.system(size: 11 * interfaceScale))
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help("刷新文件列表")
                .accessibilityLabel("刷新文件列表")
            }
            .contextMenu {
                if let root = workspace.folder {
                    ProjectCreateMenu(directory: root, workspace: workspace, name: { naming = $0 })
                }
            }

            if showsFilter {
                TextField("筛选文件名", text: $filenameQuery)
                    .focused($filtering).padding(.horizontal, 8).padding(.bottom, 5)
            }
            ScrollView {
                LazyVStack(spacing: 2) {
                    let items = ProjectTree.matching(filenameQuery, in: workspace.projectItems)
                    if items.isEmpty && !filenameQuery.isEmpty {
                        Text("没有匹配的文件").foregroundStyle(.secondary).padding(6)
                    }
                    ForEach(items) { item in
                        ProjectRow(item: item, depth: 0, filtering: !filenameQuery.isEmpty, workspace: workspace, name: { naming = $0 }, trash: { trashItem = $0 })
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

private enum ProjectNameRequest: Identifiable {
    case create(NewProjectItem, URL), rename(ProjectItem)
    var id: String { title + directory.path }
    var directory: URL {
        switch self { case let .create(_, url): return url; case .rename(let item): return item.url.deletingLastPathComponent() }
    }
    var title: String {
        switch self { case let .create(kind, _): return kind.rawValue; case .rename: return "重命名" }
    }
}

private struct ProjectNameSheet: View {
    let request: ProjectNameRequest
    let workspace: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var value = ""
    @State private var error = ""
    @FocusState private var focused: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(request.title).font(.headline)
            TextField("名称", text: $value).focused($focused).onSubmit(submit)
            Text("位置 · " + request.directory.lastPathComponent).foregroundStyle(.secondary)
            if !error.isEmpty { Text(error) }
            HStack { Spacer(); Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("确定", action: submit).keyboardShortcut(.defaultAction).disabled(value.isEmpty) }
        }.padding(20).frame(width: 330).onAppear {
            if case .rename(let item) = request { value = item.name }
            focused = true
        }
    }
    private func submit() {
        do {
            switch request {
            case let .create(kind, directory): try workspace.createItem(kind, named: value, in: directory)
            case .rename(let item): try workspace.rename(item, to: value)
            }
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}

private struct ProjectCreateMenu: View {
    let directory: URL
    let workspace: Workspace
    let name: (ProjectNameRequest) -> Void
    var body: some View {
        ForEach(NewProjectItem.allCases, id: \.self) { kind in Button(kind.rawValue + "…") { name(.create(kind, directory)) } }
        Button("粘贴项目") {
            do { try workspace.copyItems(ProjectFileActions.clipboardFiles, into: directory) }
            catch { workspace.alert = error.localizedDescription }
        }.disabled(!NSPasteboard.general.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly:true]))
    }
}

private struct ProjectRow: View {
    @Environment(\.interfaceScale) private var interfaceScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let item: ProjectItem
    let depth: Int
    let filtering: Bool
    @ObservedObject var workspace: Workspace
    let name: (ProjectNameRequest) -> Void
    let trash: (ProjectItem) -> Void
    @State private var hovered = false

    var body: some View {
        let expanded = item.isDirectory && (filtering || workspace.expandedFolders.contains(item.id))
        let selected = !item.isDirectory && workspace.selected == item.url
        Button {
            if item.isDirectory { workspace.toggleFolder(item) }
            else { workspace.select(item.url) }
        } label: {
            HStack(spacing: 7) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 8 * interfaceScale, weight: .semibold))
                    .rotationEffect(.degrees(expanded ? 90 : 0))
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: expanded)
                    .foregroundStyle(.secondary)
                    .frame(width: 10 * interfaceScale)
                    .opacity(item.isDirectory ? 1 : 0)
                    .accessibilityHidden(true)
                Image(systemName: item.isDirectory ? "folder" : ProjectItem.fileSymbol(item.url))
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
            Button(item.isDirectory ? (expanded ? "折叠" : "展开") : "打开") {
                if item.isDirectory { workspace.toggleFolder(item) } else { workspace.select(item.url); workspace.layout.show(.source) }
            }
            if item.url.pathExtension.lowercased() == "tex", !item.isDirectory, item.url != workspace.main {
                Button("设为主文件") { workspace.makeMain(item.url) }.disabled(workspace.building)
            }
            if item.isDirectory {
                Divider()
                ProjectCreateMenu(directory: item.url, workspace: workspace, name: name)
            }
            Divider()
            Button("重命名…") { name(.rename(item)) }.disabled(workspace.building)
            Button("移动到…") {
                let panel = NSOpenPanel()
                panel.title = "选择项目内的目标文件夹"
                panel.directoryURL = workspace.folder
                panel.canChooseFiles = false
                panel.canChooseDirectories = true
                guard panel.runModal() == .OK, let directory = panel.url else { return }
                do { try workspace.move(item, into: directory) } catch { workspace.alert = error.localizedDescription }
            }.disabled(workspace.building)
            Button("制作副本") {
                do { try workspace.copyItems([item.url], into: item.url.deletingLastPathComponent(), duplicate: true) }
                catch { workspace.alert = error.localizedDescription }
            }
            Button("复制") { ProjectFileActions.copyToClipboard(item.url) }
            Menu("复制路径") {
                Button("相对路径") { ProjectFileActions.copyPath(workspace.relativePath(item.url)) }
                Button("完整路径") { ProjectFileActions.copyPath(item.url.path) }
            }
            Button("在 Finder 中显示") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
            Divider()
            Button("移到废纸篓…", role: .destructive) { trash(item) }.disabled(workspace.building)
        }
        if expanded, let children = item.children {
            ForEach(children) { child in
                ProjectRow(item: child, depth: depth + 1, filtering: filtering, workspace: workspace, name: name, trash: trash)
            }
        }
    }

}

extension ProjectItem {
    @MainActor static func fileSymbol(_ url: URL) -> String {
        guard let type = UTType(filenameExtension: url.pathExtension) else { return "doc" }
        if type.conforms(to: .image) || url.pathExtension.lowercased() == "eps" { return "photo" }
        if type.conforms(to: .pdf) { return "doc.richtext" }
        if Workspace.isEditable(url) || type.conforms(to: .text) { return "doc.text" }
        return "doc"
    }
}
