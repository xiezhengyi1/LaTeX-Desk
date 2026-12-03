import AppKit
import SwiftUI
import UniformTypeIdentifiers

private let accent = Color.primary
private enum WelcomePhase { case ready, departing, finished }

struct DeskView: View {
    @ObservedObject var workspace: Workspace
    @ObservedObject var preferences: EditorPreferences
    var isolated: DeskPane? = nil
    @Environment(\.dismissWindow) private var dismissWindow
    @Environment(\.openWindow) private var openWindow
    @StateObject private var formatTarget = FormatTarget()
    @State private var sidebarEntry = SidebarEntry.files
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var welcomePhase = WelcomePhase.ready
    @State private var rawLog = false
    @AppStorage("workspace.sidebar.visible") private var sidebarVisible = true
    @AppStorage("workspace.sidebar.width") private var sidebarWidth = 214.0
    @State private var initialSidebarWidth: Double?

    private var interfaceScale: CGFloat { preferences.interfaceScale }

    var body: some View {
        windowContent
            .font(.system(size: NSFont.systemFontSize * interfaceScale))
            .environment(\.interfaceScale, interfaceScale)
    }

    @ViewBuilder private var windowContent: some View {
        if let isolated {
            panel(isolated).frame(minWidth: 280, minHeight: 260)
                .preferredColorScheme(preferences.theme.colorScheme)
                .onAppear {
                    if workspace.reading { workspace.reading = false }
                    if isolated == .pdf { workspace.separatePreview(true) }
                    if isolated == .translation { workspace.translationWindowVisible = true }
                }
                .onDisappear {
                    if isolated == .pdf { workspace.separatePreview(false) }
                    if isolated == .translation { workspace.translationWindowVisible = false }
                }
        } else {
            Group {
                if workspace.reading { ReadingDesk(library:workspace.library) }
                else { mainWindow }
            }.toolbar {
                ToolbarItem(placement:.principal) {
                    Picker("模式",selection:$workspace.reading) { Text("写稿").tag(false);Text("阅读").tag(true) }
                        .pickerStyle(.segmented).fixedSize()
                }
            }.onChange(of:workspace.reading) { _, reading in
                if reading { for pane in DeskPane.allCases { dismissWindow(id:pane.rawValue) } }
            }
        }
    }

    private func translateSelection(_ text: String) {
        workspace.translateSelection(text)
        if workspace.translationWindowVisible || !workspace.previewWindowVisible { openWindow(id: DeskPane.translation.rawValue) }
    }

    @ViewBuilder private func panel(_ pane: DeskPane) -> some View {
        Group {
            switch pane {
            case .source: editor
            case .pdf: preview
            case .translation: TranslationPane(model: workspace.translation)
            }
        }.frame(minWidth: 160, maxWidth: .infinity, minHeight: 110, maxHeight: .infinity)
    }

    private var mainWindow: some View {
        ZStack {
            if workspace.folder != nil {
                VStack(spacing: 0) {
                    HStack(spacing: 0) {
                        projectSidebar
                        PaneLayout(settings: workspace.layout) { panel($0) }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .frame(maxHeight: .infinity)
                    if workspace.showLog, let result = workspace.result {
                        Divider()
                        diagnostics(result).frame(height: 185)
                    }
                    Divider()
                    statusBar
                }
            }
            if welcomePhase != .finished {
                WelcomeView(choosing: workspace.choosingFile, opening: workspace.openingProject, departing: welcomePhase == .departing,
                            openFolder: { workspace.showOpen(.folder) }, openProject: workspace.open)
                    .allowsHitTesting(workspace.folder == nil && !workspace.openingProject)
                    .accessibilityHidden(workspace.folder != nil)
                    .zIndex(1)
            }
        }
        .onChange(of: workspace.folder != nil) { _, opened in
            guard opened else { welcomePhase = .ready; return }
            guard welcomePhase == .ready else { return }
            if reduceMotion {
                welcomePhase = .finished
            } else {
                withAnimation(LaTeXWordmark.flight, completionCriteria: .removed) {
                    welcomePhase = .departing
                } completion: {
                    if workspace.folder != nil { welcomePhase = .finished }
                }
            }
        }
        .frame(minWidth: workspace.folder != nil && sidebarVisible ? sidebarWidth + 608 : 620, minHeight: 510)
        .tint(accent)
        .preferredColorScheme(preferences.theme.colorScheme)
        .onAppear {
            if workspace.folder != nil { welcomePhase = .finished }
            workspace.setPreviewWindowVisible(true)
        }
        .onDisappear { if !workspace.reading { workspace.setPreviewWindowVisible(false) } }
        .onReceive(workspace.layout.$tree.map(\.panes).removeDuplicates()) { _ in DispatchQueue.main.async { workspace.checkPreview() } }
        .sheet(item: $workspace.diskConflict) { conflict in
            ConflictSheet(conflict: conflict) { workspace.resolveConflict(keepLocal: $0) }
        }
        .onChange(of: preferences.theme, initial: true) { _, theme in
            NSApplication.shared.appearance = theme.appearance
        }
        .toolbar {
            if workspace.folder != nil { workspaceToolbar }
        }
        .fileImporter(
            isPresented: $workspace.choosingFile,
            allowedContentTypes: workspace.openTarget == .folder
                ? [.folder]
                : [UTType(filenameExtension: "tex") ?? .data],
            allowsMultipleSelection: false
        ) { selection in
            workspace.completeOpen(selection)
        }
        .alert("LaTeX Desk", isPresented: Binding(
            get: { workspace.alert != nil },
            set: { if !$0 { workspace.alert = nil } }
        )) {
            Button("好", role: .cancel) { }
        } message: {
            Text(workspace.alert ?? "")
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
            LayoutMenu(settings: workspace.layout)
            Button { if workspace.building { workspace.stopBuild() } else { workspace.saveAndCompile() } } label: {
                Label(workspace.building ? "停止" : "编译", systemImage: workspace.building ? "stop.fill" : "play.fill")
                    .font(.system(size: NSFont.systemFontSize * interfaceScale))
            }
            .disabled(workspace.main == nil)
            .keyboardShortcut(.return, modifiers: .command)
            .help(workspace.building ? "停止当前编译（⌘Return）" : "编译主文件（⌘Return）")
            .accessibilityIdentifier("build")

            Menu {
                Button("打开 .tex 文件…", systemImage: "doc.text") {
                    workspace.showOpen(.source)
                }.disabled(workspace.building)
                Button("保存并编译", systemImage: "square.and.arrow.down") {
                    workspace.saveAndCompile()
                }.disabled(workspace.main == nil)
                Divider()
                Toggle("外部源码或图片变化后编译", isOn: $workspace.autoBuild)
                Button(workspace.showLog ? "隐藏编译日志" : "显示编译日志", systemImage: "text.alignleft") {
                    workspace.showLog.toggle()
                }.disabled(workspace.result == nil)
                Button("导出 PDF…", systemImage: "square.and.arrow.up") {
                    workspace.exportPDF()
                }.disabled(workspace.pdf == nil)
                Divider()
                EditorDisplayControls(preferences: preferences)
            } label: {
                Image(systemName: "ellipsis")
            }
            .help("文件与编译操作")
            .accessibilityLabel("更多操作")
        }
    }

    private var projectTitle: some View {
        Text(workspace.folder?.lastPathComponent ?? "LaTeX Desk")
            .font(.system(size: 13 * interfaceScale, weight: .semibold))
            .lineLimit(1)
            .frame(maxWidth: 250)
            .fixedSize(horizontal: true, vertical: false)
            .help(workspace.folder?.path ?? "LaTeX Desk")
            .accessibilityIdentifier("workspace-title")
    }

    private var sidebarDivider: some View {
        Color.clear
            .frame(width: 7)
            .frame(maxHeight: .infinity)
            .overlay(alignment: .leading) {
                Rectangle().fill(.separator).frame(width: 1)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { value in
                    if initialSidebarWidth == nil { initialSidebarWidth = sidebarWidth }
                    let origin = initialSidebarWidth ?? sidebarWidth
                    sidebarWidth = min(350, max(148, origin + value.translation.width))
                }
                .onEnded { _ in initialSidebarWidth = nil }
            )
            .onHover { over in
                if over { NSCursor.resizeLeftRight.set() }
                else { NSCursor.arrow.set() }
            }
    }

    private var projectSidebar: some View {
        ZStack(alignment: .leading) {
            if sidebarVisible {
                HStack(spacing: 0) {
                    ProjectSidebar(workspace: workspace, entry: sidebarEntry)
                        .frame(width: sidebarWidth)
                    sidebarDivider
                }
                .transition(.offset(x: -24).combined(with: .opacity))
            } else {
                SidebarRail(layout: workspace.layout) { entry in
                    sidebarEntry = entry
                    sidebarVisible = true
                }
                .transition(.opacity)
            }
        }
        .frame(width: sidebarVisible ? sidebarWidth + 7 : SidebarRail.width * interfaceScale, alignment: .leading)
        .clipped()
        .overlay(alignment: .trailing) { if !sidebarVisible { Divider() } }
        .animation(reduceMotion ? nil : .smooth(duration: 0.25), value: sidebarVisible)
    }

    private var editor: some View {
        VStack(spacing: 0) {
            fileHeader
            Divider()
            if let file = workspace.selected {
                if file.pathExtension.lowercased() == "svg", workspace.sources[file] != nil {
                    SVGEditor(workspace: workspace, file: file, fontSize: preferences.fontSize)
                        .id(file)
                } else if let source = workspace.sources[file] {
                    FormatBar(target: formatTarget)
                        .zIndex(1)
                    Divider()
                    SourceEditor(
                        formatTarget: formatTarget,
                        source: source.text,
                        fontSize: preferences.fontSize,
                        showsLineNumbers: preferences.showsLineNumbers,
                        focusLine: workspace.jump.flatMap { $0.source == file ? $0 : nil },
                        foldedBlocks: workspace.foldedBlocks[file, default: []],
                        completions: { cite in
                            Set(workspace.index.values.flatMap { cite ? $0.citations : $0.labels }).sorted()
                        },
                        onTranslate: translateSelection,
                        onForward: { workspace.forward(file, line: $0) },
                        onEdit: { workspace.change($0, in: file) },
                        onLine: { if workspace.selected == file { workspace.selectionLine = $0 } },
                        onFold: { workspace.foldedBlocks[file] = $0 }
                    )
                    .id(file)
                    .accessibilityIdentifier("source-editor")
                } else if file.pathExtension.lowercased() == "pdf" {
                    PDFPane(url: file, onTranslate: translateSelection)
                        .id(file)
                        .accessibilityIdentifier("asset-preview")
                } else {
                    AssetPreview(url: file)
                        .id(file)
                        .accessibilityIdentifier("asset-preview")
                }
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
    }

    private var fileHeader: some View {
        HStack(spacing: 6) {
            DockGrip(pane: .source)
            if let file = workspace.selected {
                let directory = (workspace.relativePath(file) as NSString).deletingLastPathComponent
                if !directory.isEmpty {
                    Text(directory.replacingOccurrences(of: "/", with: "  /  "))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8 * interfaceScale, weight: .semibold))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
                HStack(spacing: 6) {
                    Image(systemName: ProjectItem.fileSymbol(file))
                        .foregroundStyle(.secondary)
                    Text(file.lastPathComponent).fontWeight(.medium)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if workspace.sources[file]?.isDirty == true {
                        Circle().fill(accent).frame(width: 5, height: 5)
                            .accessibilityLabel("未保存")
                    }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 5))
                .layoutPriority(1)
                .modifier(DockGrabRegion(pane: .source))
                Spacer(minLength: 0).frame(maxHeight: .infinity).modifier(DockGrabRegion(pane: .source))
                if workspace.conflictingFiles.contains(file) {
                    Button("比较版本") { workspace.reviewConflict(file) }.buttonStyle(.borderless)
                }
                if Workspace.extensions.contains(file.pathExtension.lowercased()), workspace.pdf != nil {
                    Button { workspace.forward(file, line: workspace.selectionLine) } label: {
                        Image(systemName: "scope")
                    }.buttonStyle(.borderless).help("在 PDF 中定位当前行（⌘点击源码）")
                }
                if !Workspace.extensions.contains(file.pathExtension.lowercased()) {
                    Button { NSWorkspace.shared.open(file) } label: {
                        Image(systemName: "arrow.up.right.square")
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("在外部打开文件")
                }
            } else {
                Text("源码").foregroundStyle(.secondary)
                Spacer()
            }
        }
        .font(.system(size: 12 * interfaceScale))
        .padding(.horizontal, 12)
        .frame(height: max(32, 36 * interfaceScale))
        .background(Color(nsColor: .textBackgroundColor))
    }

    private var preview: some View {
        VStack(spacing: 0) {
            HStack {
                DockGrip(pane: .pdf)
                Text(workspace.pdf?.lastPathComponent ?? "PDF 预览")
                    .font(.system(size: 12 * interfaceScale, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                    .modifier(DockGrabRegion(pane: .pdf))
                    .help(workspace.main.map { workspace.relativePath($0) } ?? "PDF 预览")
                Spacer().frame(maxHeight: .infinity).modifier(DockGrabRegion(pane: .pdf))
                if workspace.building, workspace.pdf != nil {
                    Text("正在编译").font(.system(size: 11 * interfaceScale)).foregroundStyle(.secondary)
                }
                if let pdf = workspace.pdf {
                    Button {
                        NSWorkspace.shared.open(pdf)
                    } label: {
                        Image(systemName: "arrow.up.right.square")
                    }
                    .buttonStyle(.borderless)
                    .help("用系统 PDF 阅读器打开")
                    .accessibilityLabel("在外部打开 PDF")
                    Button {
                        workspace.closePreview()
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .buttonStyle(.borderless)
                    .help("关闭 PDF 预览")
                    .accessibilityLabel("关闭 PDF 预览")
                }
            }
            .padding(.horizontal, 12)
            .frame(height: max(32, 36 * interfaceScale))
            .background(Color(nsColor: .textBackgroundColor))
            Divider()
                .overlay {
                    if workspace.building, workspace.pdf != nil {
                        LoadingInk(lineWidths: [1], thickness: 2)
                            .frame(height: 2)
                            .allowsHitTesting(false)
                    }
                }
            if let pdf = workspace.pdf {
                PDFPane(url: pdf, temporary: true, index: workspace.previewIndex, target: workspace.pdfTarget, onReverse: workspace.reverse,
                        onTranslate: translateSelection)
                    .accessibilityIdentifier("pdf-preview")
            } else {
                VStack(spacing: 9) {
                    if workspace.building {
                        RoundedRectangle(cornerRadius: 4 * interfaceScale)
                            .fill(Color(nsColor: .textBackgroundColor))
                            .overlay { RoundedRectangle(cornerRadius: 4 * interfaceScale).strokeBorder(.secondary.opacity(0.32)) }
                            .overlay(alignment: .topLeading) {
                                LoadingInk(lineWidths: [0.68, 1, 0.94, 0.78], thickness: 3 * interfaceScale)
                                    .frame(height: 34 * interfaceScale)
                                    .padding(9 * interfaceScale)
                            }
                            .frame(width: 62 * interfaceScale, height: 78 * interfaceScale)
                            .accessibilityHidden(true)
                    } else {
                        Image(systemName: "doc")
                            .font(.system(size: 32 * interfaceScale, weight: .ultraLight))
                            .foregroundStyle(.secondary)
                    }
                    Text(workspace.building ? "正在生成 PDF" : "编译后显示 PDF")
                        .font(.system(size: 14 * interfaceScale))
                        .foregroundStyle(.secondary)
                    if !workspace.building {
                        Text("⌘Return").font(.system(size: 12 * interfaceScale, design: .monospaced))
                            .foregroundStyle(.tertiary)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(nsColor: .windowBackgroundColor))
            }
        }
    }

    private func diagnostics(_ result: BuildResult) -> some View {
        VStack(spacing: 0) {
            HStack {
                Picker("构建输出", selection: $rawLog) {
                    Text("诊断").tag(false)
                    Text("完整日志").tag(true)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 155 * interfaceScale)
                Spacer()
                Button {
                    workspace.showLog = false
                } label: { Image(systemName: "xmark") }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("关闭构建输出")
            }
            .padding(.horizontal, 12)
            .frame(height: max(28, 34 * interfaceScale))
            Divider()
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
                                        Text("\(file.lastPathComponent):\(line)")
                                            .font(.system(size: 11 * interfaceScale, design: .monospaced))
                                            .foregroundStyle(accent)
                                    }
                                    Text(issue.message)
                                        .font(.system(size: 12 * interfaceScale))
                                    Spacer(minLength: 0)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.vertical, 4)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 12).padding(.vertical, 6)
                }
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
    }

    private var statusBar: some View {
        HStack {
            Text(workspace.status)
                .lineLimit(1)
                .accessibilityIdentifier("build-status")
            Spacer()
            if let selected = workspace.selected, Workspace.extensions.contains(selected.pathExtension.lowercased()) { Text("第 \(workspace.selectionLine) 行") }
            if workspace.hasEdits { Text("\(workspace.dirtyFiles.count) 个文件未保存") }
        }
        .font(.system(size: 11 * interfaceScale))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .frame(height: 26 * interfaceScale)
        .background(.bar)
    }
}
