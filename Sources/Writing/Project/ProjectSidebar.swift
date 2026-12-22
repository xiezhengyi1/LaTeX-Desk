import SwiftUI
import UniformTypeIdentifiers

struct ProjectSidebar: View {
    @Environment(\.interfaceScale) private var interfaceScale
    @ObservedObject var workspace: Workspace

    @Binding var entry: SidebarEntry
    @SceneStorage("sidebar.files.fraction") private var filesFraction = 0.50
    @Binding var showsFilter: Bool
    @Binding var fileFilter: ProjectFileFilter
    @State private var naming: ProjectNameRequest?
    @FocusState private var filtering: Bool

    var body: some View {
        SidebarSectionSplit(fraction: $filesFraction, minimumUpper: 105, minimumLower: 105,
                            label: "调整项目文件与导航的高度") {
            files
        } lower: {
            ProjectNavigation(workspace: workspace, entry: $entry)
        }
        .sheet(item: $naming) { request in ProjectNameSheet(request: request, workspace: workspace) }

    }

    @ViewBuilder private var fileActions: some View {
        Button {
            showsFilter.toggle()
        } label: { Label("筛选项目文件", systemImage: "line.3.horizontal.decrease") }
            .help("按文件名或类型筛选（⇧⌘F）").accessibilityLabel("筛选项目文件")
        Menu {
            if let root = workspace.folder {
                CreateProjectItems(directory: root, name: { naming = $0 })
            }
        } label: { Label("新建", systemImage: "plus").font(.system(size: 11 * interfaceScale)) }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .disabled(workspace.folder == nil).help("新建项目文件或文件夹").accessibilityLabel("新建项目文件或文件夹")
        Button { workspace.refreshFiles() } label: {
            Label("刷新文件列表", systemImage: "arrow.clockwise").font(.system(size: 11 * interfaceScale))
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.secondary)
        .help("刷新文件列表")
        .accessibilityLabel("刷新文件列表")
    }

    private var files: some View {
        VStack(spacing: 0) {
            PanelHeader("项目文件") {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 7 * interfaceScale) { fileActions }.labelStyle(.iconOnly)
                    Menu { fileActions } label: { Image(systemName: "ellipsis") }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                        .help("项目文件操作").accessibilityLabel("项目文件操作")
                }
            }
            .contextMenu {
                if let root = workspace.folder {
                    ProjectCreateMenu(directory: root, workspace: workspace, name: { naming = $0 })
                }
            }
            DeskRule()

            if showsFilter {
                HStack(spacing: 5) {
                    TextField("文件名", text: $fileFilter.name)
                        .focused($filtering)
                    Menu {
                        Picker("文件类型", selection: $fileFilter.type) {
                            Text("所有类型").tag("")
                            ForEach(ProjectTree.fileTypes(in: workspace.projectItems), id: \.self) { fileType in
                                Text(fileType == ProjectFileFilter.noExtension ? "无扩展名" : "." + fileType).tag(fileType)
                            }
                        }.pickerStyle(.inline)
                    } label: {
                        if fileFilter.type.isEmpty || fileFilter.type == ProjectFileFilter.noExtension {
                            Image(systemName: fileFilter.type.isEmpty ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                        } else {
                            Text("." + fileFilter.type).lineLimit(1)
                        }
                    }
                    .menuStyle(.borderlessButton).fixedSize(horizontal: true, vertical: false)
                    .accessibilityLabel("筛选文件类型")
                    .help("筛选文件类型")
                }
                .padding(.horizontal, 8).padding(.bottom, 5)
                .task { filtering = true }
            }
            ProjectFileList(
                workspace: workspace,
                filter: showsFilter ? fileFilter : ProjectFileFilter(),
                create: { naming = .create($0, $1) },
                showFilter: {
                    if showsFilter { filtering = true }
                    else { showsFilter = true }
                }
            )
        }
        .accessibilityIdentifier("project-sidebar")
    }

}

private enum ProjectNameRequest: Identifiable {
    case create(NewProjectItem, URL)
    var id: String { title + directory.path }
    var directory: URL {
        switch self { case let .create(_, url): return url }
    }
    var title: String {
        switch self { case let .create(kind, _): return kind.rawValue }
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
            focused = true
        }
    }
    private func submit() {
        do {
            switch request {
            case let .create(kind, directory): try workspace.createItem(kind, named: value, in: directory)
            }
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}

private struct CreateProjectItems: View {
    let directory: URL
    let name: (ProjectNameRequest) -> Void
    var body: some View {
        ForEach([NewProjectItem.directory, .tex, .markdown, .svg], id: \.self) { kind in
            Button { name(.create(kind, directory)) } label: { Label(kind.rawValue + "…", systemImage: kind.icon) }
        }
    }
}

private struct ProjectCreateMenu: View {
    let directory: URL
    let workspace: Workspace
    let name: (ProjectNameRequest) -> Void
    var body: some View {
        CreateProjectItems(directory: directory, name: name)
        Button(NewProjectItem.file.rawValue + "…") { name(.create(.file, directory)) }
        Divider()
        Button("粘贴项目") {
            do { try workspace.copyItems(ProjectFileActions.clipboardFiles, into: directory) }
            catch { workspace.alert = error.localizedDescription }
        }.disabled(!NSPasteboard.general.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly:true]))
    }
}

extension ProjectItem {
    static func fileSymbol(_ url: URL) -> String {
        let ext = url.pathExtension.lowercased()
        switch ext {
        case "tex", "ltx": return "sum"
        case "bib", "bbl", "bst", "ris": return "books.vertical"
        case "md", "markdown": return "number"
        case "ppt", "pptx", "key", "odp": return "rectangle.on.rectangle"
        case "doc", "docx", "pages", "odt", "rtf": return "doc.text"
        case "xls", "xlsx", "numbers", "ods", "csv", "tsv": return "tablecells"
        case "svg": return "point.3.connected.trianglepath.dotted"
        case "eps": return "photo"
        case "sty", "cls": return "gearshape"
        case "json", "yaml", "yml", "toml": return "curlybraces"
        default: break
        }
        guard let type = UTType(filenameExtension: ext) else { return "doc" }
        if type.conforms(to: .pdf) { return "doc.richtext" }
        if type.conforms(to: .image) { return "photo" }
        if type.conforms(to: .presentation) { return "rectangle.on.rectangle" }
        if type.conforms(to: .spreadsheet) { return "tablecells" }
        if type.conforms(to: .archive) { return "archivebox" }
        if type.conforms(to: .audio) { return "waveform" }
        if type.conforms(to: .movie) { return "film" }
        if type.conforms(to: .sourceCode) { return "chevron.left.forwardslash.chevron.right" }
        if type.conforms(to: .text) { return "text.alignleft" }
        return "doc"
    }
}
