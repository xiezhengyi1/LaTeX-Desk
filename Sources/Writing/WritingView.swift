import AppKit
import SwiftUI
import UniformTypeIdentifiers

private let accent = Color.primary

struct WritingView: View {
    @ObservedObject var workspace: Workspace
    @ObservedObject var preferences: EditorPreferences
    @Environment(\.deskTabActive) private var active
    var isolated: DeskPane? = nil
    var windowModel: DeskWindow? = nil
    @State private var sidebarEntry = SidebarEntry.files
    @State private var rawLog = false
    @SceneStorage("workspace.sidebar.visible") private var projectSidebarVisible = true
    @State private var fileSidebarVisible = false
    private var sidebarVisibility: Binding<Bool> {
        workspace.singleFile == nil ? $projectSidebarVisible : $fileSidebarVisible
    }
    private var sidebarVisible: Bool {
        get { sidebarVisibility.wrappedValue }
        nonmutating set { sidebarVisibility.wrappedValue = newValue }
    }
    @SceneStorage("workspace.sidebar.width") private var sidebarWidth = 214.0
    @SceneStorage("workspace.output.height") private var outputHeight = 175.0
    @State private var showsFileFilter = false
    @State private var fileFilter = ProjectFileFilter()

    private var interfaceScale: CGFloat { preferences.interfaceScale }

    var body: some View {
        windowContent
            .font(.system(size: NSFont.systemFontSize * interfaceScale))
            .environment(\.interfaceScale, interfaceScale)
    }

    @ViewBuilder private var windowContent: some View {
        if let isolated {
            WritingSplitPane(pane: isolated, workspace: workspace, preferences: preferences)
                .frame(minWidth: 280, minHeight: 260)
                .preferredColorScheme(preferences.theme.colorScheme)
                .onAppear { workspace.setDetached(isolated, visible: true) }
                .onDisappear { workspace.setDetached(isolated, visible: false) }
        } else { mainWindow }
    }

    private var mainWindow: some View {
        ZStack {
            if workspace.folder != nil {
                VStack(spacing: 0) {
                    HStack(spacing: sidebarVisible ? 0 : DeskChrome.collapsedSidebarGap) {
                        projectSidebar
                        editorArea
                    }
                    .frame(maxHeight: .infinity)
                    .padding(DeskChrome.workspaceInsets(bottom: 4))
                    statusBar
                }
            }
        }
        .background(DeskChrome.base)
        .navigationTitle(workspace.singleFile?.lastPathComponent ?? "LaTeX Desk")
        .frame(minWidth: workspace.folder != nil && sidebarVisible ? sidebarWidth + SidebarRail.width * interfaceScale + 570 : 670,
               minHeight: 510)
        .focusedSceneValue(\.projectFileFilter, active && workspace.folder != nil && workspace.singleFile == nil ? filterProjectFiles : nil)
        .tint(accent)
        .preferredColorScheme(preferences.theme.colorScheme)
        .onAppear {
            workspace.setPreviewWindowVisible(true)
        }
        .onChange(of: workspace.result?.diagnostics.first(where: { $0.level == .error })?.id) { _, id in
            if id != nil { rawLog = false }
        }
        .onReceive(workspace.layout.$tree.map(\.panes).removeDuplicates()) { _ in DispatchQueue.main.async { workspace.checkPreview() } }
        .sheet(item: $workspace.diskConflict) { conflict in
            ConflictSheet(conflict: conflict) { workspace.resolveConflict(keepLocal: $0) }
        }

        .toolbar {
            if active && workspace.folder != nil { workspaceToolbar }
        }

    }

    @ToolbarContentBuilder
    private var workspaceToolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button {
                sidebarVisible.toggle()
            } label: {
                Image(systemName: "sidebar.left")
                    .symbolVariant(sidebarVisible ? .fill : .none)
            }
            .disabled(workspace.folder == nil)
            .keyboardShortcut("1", modifiers: [.command, .option])
            .help(sidebarVisible ? "收起项目侧栏（⌘⌥1）" : "显示项目侧栏（⌘⌥1）")
            .accessibilityLabel(sidebarVisible ? "收起项目侧栏" : "显示项目侧栏")
            .accessibilityIdentifier("sidebar-toggle")

            Button { workspace.showOpen(.folder) } label: {
                Image(systemName: "folder")
            }
            .disabled(workspace.building)
            .help("打开项目文件夹（⌘O）")
            .accessibilityLabel("打开项目文件夹")
            .accessibilityIdentifier("open-folder")
        }

        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            ToolbarItem(placement: .principal) { projectTitle }
                .sharedBackgroundVisibility(.hidden)
        } else {
            ToolbarItem(placement: .principal) { projectTitle }
        }

        #else
        ToolbarItem(placement: .principal) { projectTitle }
        #endif

        ToolbarItemGroup(placement: .primaryAction) {
            if let windowModel { TabSwitcherMenu(mode: .writing, model: windowModel) }
            LayoutMenu(settings: workspace.layout, owner: workspace.id)
            Button { if workspace.building { workspace.stopBuild() } else { workspace.saveAndCompile() } } label: {
                Label(workspace.building ? "停止" : "编译", systemImage: workspace.building ? "stop.fill" : "play.fill")
                    .font(.system(size: NSFont.systemFontSize * interfaceScale))
            }
            .disabled(workspace.main == nil)
            .keyboardShortcut(.return, modifiers: .command)
            .help(workspace.building ? "停止当前编译（⌘Return）" : "编译主文件（⌘Return）")
            .accessibilityIdentifier("build")

            Menu {
                Button("打开 TeX 或 Markdown 文件…", systemImage: "doc.text") {
                    workspace.showOpen(.source)
                }.disabled(workspace.building)
                Button(workspace.editingMarkdown ? "保存" : "保存并编译", systemImage: "square.and.arrow.down") {
                    workspace.saveFromKeyboard()
                }.disabled(!workspace.editingMarkdown && workspace.main == nil)
                Divider()
                Button(workspace.showLog ? "隐藏编译日志" : "显示编译日志", systemImage: "text.alignleft") {
                    workspace.showLog.toggle()
                }.disabled(workspace.result == nil)
                if workspace.editingMarkdown {
                    Button("导出 Markdown 为 PDF…", systemImage: "doc.richtext") { workspace.exportMarkdown(.pdf) }
                    Button("导出 Markdown 为 Word…", systemImage: "doc.text") { workspace.exportMarkdown(.word) }
                } else {
                    Button("导出 PDF…", systemImage: "square.and.arrow.up") {
                        workspace.exportPDF()
                    }.disabled(workspace.pdf == nil)
                }
                Divider()
                DeskSettingsButton(page: .editor)
            } label: {
                Image(systemName: "ellipsis")
            }
            .help("文件与编译操作")
            .accessibilityLabel("更多操作")
        }
    }

    private var projectTitle: some View {
        Text((workspace.singleFile ?? workspace.folder)?.lastPathComponent ?? "LaTeX Desk")
            .font(.system(size: 13 * interfaceScale, weight: .semibold))
            .lineLimit(1)
            .frame(maxWidth: 250)
            .fixedSize(horizontal: true, vertical: false)
            .help((workspace.singleFile ?? workspace.folder)?.path ?? "LaTeX Desk")
            .accessibilityIdentifier("workspace-title")
    }

    private var projectSidebar: some View {
        let standalone = workspace.singleFile != nil
        let current = standalone && sidebarEntry == .files ? SidebarEntry.outline : sidebarEntry
        return CollapsibleSidebar(sidebarVisible: sidebarVisibility, sidebarWidth: $sidebarWidth) {
            if standalone {
                ProjectNavigation(workspace: workspace, entry: $sidebarEntry)
            } else {
                ProjectSidebar(workspace: workspace, entry: $sidebarEntry,
                               showsFilter: $showsFileFilter, fileFilter: $fileFilter)
            }
        } rail: {
            SidebarRail(layout: workspace.layout, entry: sidebarVisible ? current : nil, standalone: standalone) { entry in
                let close = (standalone || entry == .files) && sidebarVisible && current == entry
                sidebarEntry = entry
                sidebarVisible = !close
            }
        }
    }

    private var editorArea: some View {
        GeometryReader { geometry in
            let height = geometry.size.height
            let result = workspace.showLog ? workspace.result : nil
            let gap = result == nil ? 0 : PaneDivider.thickness
            let limit = 82.0...max(82, height - gap - 200)
            let output = result == nil ? 0 : min(limit.upperBound, max(limit.lowerBound, outputHeight))
            VStack(spacing: 0) {
                PaneLayout(settings: workspace.layout) { pane in
                    WritingSplitPane(pane: pane, workspace: workspace, preferences: preferences)
                }
                .frame(height: max(0, height - output - gap))
                .deskCard()
                if let result {
                    PaneDivider(axis: .vertical, position: height - output - gap,
                                range: (height - limit.upperBound - gap)...(height - limit.lowerBound - gap),
                                label: "调整编译输出高度", showsLine: false) { outputHeight = height - gap - $0 }
                        .frame(height: gap)
                    diagnostics(result).frame(height: output).deskCard()
                }
            }
        }
    }

    private func filterProjectFiles() {
        if !sidebarVisible {
            sidebarVisible = true
            showsFileFilter = true
        } else {
            showsFileFilter.toggle()
        }
    }

    private func diagnostics(_ result: BuildResult) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                ForEach([false, true], id: \.self) { full in
                    Button { rawLog = full } label: {
                        Text(full ? "完整日志" : "诊断").deskTab(active: rawLog == full, scale: interfaceScale)
                    }.buttonStyle(.plain)
                        .accessibilityAddTraits(rawLog == full ? .isSelected : [])
                }
                Spacer()
                if !result.diagnostics.isEmpty {
                    Button { workspace.stepDiagnostic(backwards: true) } label: { Image(systemName: "chevron.up") }
                        .help("上一条诊断  ⇧F8").accessibilityLabel("上一条诊断")
                    Button { workspace.stepDiagnostic(backwards: false) } label: { Image(systemName: "chevron.down") }
                        .help("下一条诊断  F8").accessibilityLabel("下一条诊断")
                }
                Button {
                    workspace.showLog = false
                } label: { Image(systemName: "xmark") }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("关闭构建输出")
            }
            .deskTabHeader(interfaceScale)
            ScrollView {
                if rawLog {
                    Text(result.log).font(.system(size: 11 * interfaceScale, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                } else if result.diagnostics.isEmpty {
                    Text("没有编译诊断").foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                } else {
                    LazyVStack(spacing: 2) {
                        ForEach(result.diagnostics) { issue in
                            Button {
                                workspace.openDiagnostic(issue)
                            } label: {
                                HStack(alignment: .top, spacing: 8) {
                                    Image(systemName: issue.level == .error ? "xmark.octagon.fill" : "exclamationmark.triangle.fill")
                                        .foregroundStyle(issue.level == .error ? Color.primary : Color.secondary)
                                    if let file = issue.source, let line = issue.line {
                                        Text("\(workspace.relativePath(file)) · 第 \(line) 行")
                                            .font(.system(size: 11 * interfaceScale, design: .monospaced))
                                            .foregroundStyle(issue.level == .error ? Color(nsColor: .systemRed) : Color.secondary)
                                    }
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(issue.message).font(.system(size: 12 * interfaceScale))
                                        if issue.line == nil, issue.level == .error {
                                            Text("编译器未提供行号").font(.caption).foregroundStyle(.secondary)
                                        }
                                    }
                                    Spacer(minLength: 0)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.vertical, 4)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled(workspace.diagnosticSource(issue) == nil)
                            .help(issue.context ?? issue.message)
                        }
                    }
                    .padding(.horizontal, 12).padding(.vertical, 6)
                }
            }
        }
    }

    private var statusBar: some View {
        HStack(spacing: 12 * interfaceScale) {
            HStack(spacing: 5) {
                if workspace.building { ProgressView().controlSize(.small).scaleEffect(0.7) }
                else if let result = workspace.result {
                    Button { workspace.showLog.toggle() } label: {
                        Image(systemName: result.diagnostics.contains { $0.level == .error }
                              ? "exclamationmark.circle" : "checkmark.circle")
                    }.buttonStyle(.plain).help("展开或收起编译输出").accessibilityLabel("编译输出")
                }
                Text(workspace.status).lineLimit(1).accessibilityIdentifier("build-status")
            }
            Spacer(minLength: 4)
            if let selected = workspace.selected, Workspace.extensions.contains(selected.pathExtension.lowercased()) {
                SourceCursorLabel(line: workspace.selectionLine, cursor: workspace.cursor)
            }
            if workspace.hasEdits { Label("\(workspace.dirtyFiles.count) 个文件未保存", systemImage: "circle.fill").lineLimit(1) }
        }
        .deskStatus(interfaceScale)
    }
}

private struct ProjectFileFilterKey: FocusedValueKey {
    typealias Value = () -> Void
}

extension FocusedValues {
    var projectFileFilter: (() -> Void)? {
        get { self[ProjectFileFilterKey.self] }
        set { self[ProjectFileFilterKey.self] = newValue }
    }
}
