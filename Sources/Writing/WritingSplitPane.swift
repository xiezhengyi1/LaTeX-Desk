import SwiftUI
import UniformTypeIdentifiers

struct WritingSplitPane: View {
    let pane: DeskPane
    @ObservedObject var workspace: Workspace
    @ObservedObject var preferences: EditorPreferences
    @Environment(\.interfaceScale) private var scale
    @State private var dropFeedback = WritingDropFeedback()

    private var tabs: WritingPaneTabs { workspace.paneTabs[pane] ?? WritingPaneTabs() }

    var body: some View {
        VStack(spacing: 0) {
            header.modifier(PaneHeaderMenu(pane: pane))
                .overlay(alignment: .bottom) {
                    if tabs.selected == .preview, workspace.building, workspace.pdf != nil {
                        LoadingInk(lineWidths: [1], thickness: 2).frame(height: 2).allowsHitTesting(false)
                    }
                }
            if let file = tabs.selected?.file {
                filePath(file)
                Divider()
            }
            ZStack {
                if tabs.items.isEmpty {
                    Text("拖入项目文件").font(.callout).foregroundStyle(.secondary)
                }
                ForEach(tabs.items) { tab in
                    let selected = tabs.selected == tab
                    content(tab, selected: selected)
                        .opacity(selected ? 1 : 0)
                        .allowsHitTesting(selected)
                        .accessibilityHidden(!selected)
                        .zIndex(selected ? 1 : 0)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(DeskChrome.canvas)
                .onDrop(of: [WritingTabDrag.type], isTargeted: Binding(
                    get: { dropFeedback.hosting },
                    set: { dropFeedback.update($0, native: false) }
                )) { acceptDrop($0) }
        }
        .background(DeskChrome.canvas)
        .overlay { WritingDropOutline(feedback: dropFeedback).allowsHitTesting(false) }
        .accessibilityIdentifier("writing-pane-" + pane.rawValue)
    }

    private var header: some View {
        HStack(spacing: 4) {
            DockGrip(pane: pane, height: DeskChrome.tabHeight(scale))
            DeskTabStrip(items: tabs.items, selected: tabs.selected, spacing: 2,
                         select: { workspace.openTab($0, in: pane) },
                         drop: DeskTabDrop(type: WritingTabDrag.type) { providers, neighbor in
                             acceptDrop(providers, at: neighbor.map(WritingTabInsertion.before) ?? .end)
                         }, tab: tabButton) { tab in
                let name = tabName(tab)
                let title = duplicateName(for: tab, name: name)
                    ? "\(name) — \(tab.file.map(workspace.relativePath) ?? name)" : name
                Label(title, systemImage: tabSymbol(tab))
            }
            Menu {
                Button("PDF 预览", systemImage: "doc.richtext") { workspace.openTab(.preview, in: pane) }
                Button("翻译", systemImage: "character.bubble") { workspace.openTab(.translation, in: pane) }
            } label: { Image(systemName: "plus") }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel("添加面板标签")
            if let selected = tabs.selected {
                let external = selected == .preview ? workspace.pdf : selected.file
                if let external, selected == .preview || !Workspace.isEditable(external) {
                    Button { NSWorkspace.shared.open(external) } label: { Image(systemName: "arrow.up.right.square") }
                        .help("在外部打开文件")
                }
                if let file = selected.file {
                    if workspace.conflictingFiles.contains(file) {
                        Button { workspace.reviewConflict(file) } label: { Image(systemName: "exclamationmark.triangle") }
                            .help("比较版本")
                    }
                    if file == workspace.selected, Workspace.extensions.contains(file.pathExtension.lowercased()), workspace.pdf != nil {
                        Button { workspace.forward(file, line: workspace.selectionLine) } label: {
                            Image(systemName: "scope")
                        }.help("在 PDF 中定位当前行（⌘点击源码）")
                    }
                }
            }
        }
        .buttonStyle(.borderless)
        .deskTabHeader(scale)
    }

    private func filePath(_ file: URL) -> some View {
        let path = workspace.relativePath(file)
        let parent = path.split(separator: "/").dropLast().joined(separator: "  ›  ")
        return HStack(spacing: 6 * scale) {
            if let root = workspace.folder {
                Label(root.lastPathComponent, systemImage: "folder")
                    .lineLimit(1).foregroundStyle(.secondary)
                Image(systemName: "chevron.right").imageScale(.small).foregroundStyle(.tertiary)
            }
            if !parent.isEmpty {
                Text(parent).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                Image(systemName: "chevron.right").imageScale(.small).foregroundStyle(.tertiary)
            }
            Text(file.lastPathComponent).fontWeight(.medium)
                .lineLimit(1).truncationMode(.middle).layoutPriority(1)
            Spacer(minLength: 0)
        }
        .font(.system(size: 11 * scale)).padding(.horizontal, 10 * scale)
        .frame(height: max(17, 19 * scale))
        .contentShape(Rectangle())
        .help(file.path)
        .contextMenu {
            Button("复制相对路径", systemImage: "doc.on.doc") { ProjectFileActions.copyPath(path) }
            Button("在 Finder 中显示", systemImage: "folder") { NSWorkspace.shared.activateFileViewerSelecting([file]) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("active-file-path")
    }

    private func tabName(_ tab: WritingPaneTab) -> String {
        tab.file?.lastPathComponent ?? (tab == .preview ? workspace.pdf?.lastPathComponent ?? "PDF 预览" : "翻译")
    }

    private func tabSymbol(_ tab: WritingPaneTab) -> String {
        tab.file.map(ProjectItem.fileSymbol) ?? (tab == .preview ? "doc.richtext" : "character.bubble")
    }

    private func duplicateName(for tab: WritingPaneTab, name: String) -> Bool {
        tab.file != nil && tabs.items.contains { $0 != tab && $0.file?.lastPathComponent == name }
    }

    private func tabButton(_ tab: WritingPaneTab) -> some View {
        let active = tabs.selected == tab
        let name = tabName(tab)
        let symbol = tabSymbol(tab)
        let duplicate = duplicateName(for: tab, name: name)
        return HStack(spacing: 4) {
            Button { workspace.openTab(tab, in: pane) } label: {
                HStack(spacing: 5 * scale) {
                    Label(name, systemImage: symbol)
                    if duplicate, let file = tab.file {
                        Text(file.deletingLastPathComponent().lastPathComponent)
                            .font(.system(size: 10 * scale)).foregroundStyle(.secondary)
                    }
                }.lineLimit(1).truncationMode(.middle)
                    .frame(maxWidth: 230 * scale).fixedSize(horizontal: true, vertical: false)
            }
            .accessibilityAddTraits(active ? .isSelected : [])
            .onDrag {
                WritingTabDrag.openTab(workspace: workspace.id, pane: pane, tab: tab).provider(named: name)
            } preview: {
                Label(name, systemImage: symbol).font(.system(size: 12 * scale))
                    .lineLimit(1).padding(.horizontal, 8).padding(.vertical, 6)
                    .background(DeskChrome.canvas, in: RoundedRectangle(cornerRadius: 5))
            }
            if let url = tab.file, workspace.sources[url]?.isDirty == true {
                Circle().fill(Color.primary).frame(width: 5, height: 5).accessibilityLabel("未保存")
            }
            Button { workspace.closeTab(tab, in: pane) } label: {
                Image(systemName: "xmark").font(.system(size: 8 * scale, weight: .medium))
            }.foregroundStyle(.secondary).accessibilityLabel("关闭 " + name)
        }
        .fixedSize(horizontal: true, vertical: false)
        .buttonStyle(.plain)
        .deskTab(active: active, scale: scale)
        .help(tab.file.map(workspace.relativePath) ?? name)
        .modifier(PaneHeaderMenu(pane: pane))
    }

    @ViewBuilder private func content(_ tab: WritingPaneTab, selected: Bool) -> some View {
        switch tab {
        case .file(let file):
            WritingFileTab(workspace: workspace, preferences: preferences, file: file, pane: pane, selected: selected,
                           dropTarget: WritingDropTarget(feedback: dropFeedback) { [weak workspace] drag in
                               workspace?.acceptDrop(drag, in: pane)
                           })
        case .preview: compiledPreview(visible: selected)
        case .translation: TranslationPane(docked: false, showsHeader: false, model: workspace.translation)
        }
    }

    private func acceptDrop(_ providers: [NSItemProvider], at insertion: WritingTabInsertion? = nil) -> Bool {
        let type = WritingTabDrag.type.identifier
        guard let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(type) }) else { return false }
        provider.loadDataRepresentation(forTypeIdentifier: type) { [weak workspace] data, _ in
            guard let data, let drag = try? JSONDecoder().decode(WritingTabDrag.self, from: data) else { return }
            DispatchQueue.main.async { workspace?.acceptDrop(drag, in: pane, at: insertion) }
        }
        return true
    }

    @ViewBuilder private func compiledPreview(visible: Bool) -> some View {
        if let pdf = workspace.pdf {
            PDFPane(url: pdf, visible: visible, temporary: true, index: workspace.previewIndex, target: workspace.pdfTarget, onReverse: workspace.reverse,
                    onTranslate: workspace.translateSelection)
                .accessibilityIdentifier("pdf-preview")
        } else {
            VStack(spacing: 9) {
                if workspace.building {
                    RoundedRectangle(cornerRadius: 4 * scale)
                        .fill(DeskChrome.canvas)
                        .overlay { RoundedRectangle(cornerRadius: 4 * scale).strokeBorder(.secondary.opacity(0.32)) }
                        .overlay(alignment: .topLeading) {
                            LoadingInk(lineWidths: [0.68, 1, 0.94, 0.78], thickness: 3 * scale)
                                .frame(height: 34 * scale)
                                .padding(9 * scale)
                        }
                        .frame(width: 62 * scale, height: 78 * scale)
                        .accessibilityHidden(true)
                } else {
                    Image(systemName: "doc")
                        .font(.system(size: 32 * scale, weight: .ultraLight))
                        .foregroundStyle(.secondary)
                }
                Text(workspace.building ? "正在生成 PDF" : "编译后显示 PDF")
                    .font(.system(size: 14 * scale))
                    .foregroundStyle(.secondary)
                if !workspace.building {
                    Text("⌘S").font(.system(size: 12 * scale, design: .monospaced))
                        .foregroundStyle(.tertiary)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct WritingDropOutline: View {
    @ObservedObject var feedback: WritingDropFeedback

    var body: some View {
        if feedback.isTargeted {
            RoundedRectangle(cornerRadius: 5)
                .strokeBorder(Color.accentColor, lineWidth: 2)
                .accessibilityHidden(true)
        }
    }
}

private struct WritingFileTab: View {
    @Environment(\.deskTabActive) private var active
    @ObservedObject var workspace: Workspace
    @ObservedObject var preferences: EditorPreferences
    let file: URL
    let pane: DeskPane
    let selected: Bool
    let dropTarget: WritingDropTarget
    @StateObject private var formatTarget = FormatTarget()

    var body: some View {
        if file.pathExtension.lowercased() == "svg", workspace.sources[file] != nil {
            SVGEditor(workspace: workspace, file: file, fontSize: preferences.fontSize, visible: selected)
        } else if let source = workspace.sources[file] {
            if MarkdownFile.supports(file), let root = workspace.folder {
                MarkdownDocument(text: source.text, file: file, root: root, workspaceID: workspace.id,
                                 visible: active && selected, jump: workspace.jumpPane == pane && workspace.jump?.source == file ? workspace.jump : nil,
                                 open: { workspace.select($0, in: pane) },
                                 currentText: { workspace.sources[file]?.text }, onEdit: { workspace.change($0, in: file) },
                                 onSave: { _ = workspace.saveAll() }, onFocus: { workspace.focusFile(file) },
                                 onError: { workspace.alert = $0 }) { visible, changeMode in
                    sourceEditor(source.text, visible: visible, usesTeX: false, onMarkdownMode: changeMode)
                }
            } else {
                VStack(spacing: 0) {
                    FormatBar(target: formatTarget).zIndex(1)
                    sourceEditor(source.text, visible: active && selected)
                }
            }
        } else if file.pathExtension.lowercased() == "pdf" {
            PDFPane(url: file, visible: selected, onTranslate: workspace.translateSelection).accessibilityIdentifier("asset-preview")
        } else {
            AssetPreview(url: file, visible: selected).accessibilityIdentifier("asset-preview")
        }
    }

    private func sourceEditor(_ text: String, visible: Bool, usesTeX: Bool = true,
                              onMarkdownMode: ((MarkdownMode) -> Void)? = nil) -> some View {
        SourceEditor(
            formatTarget: formatTarget, source: text, fontSize: preferences.fontSize,
            showsLineNumbers: preferences.showsLineNumbers,
            focusLine: visible && workspace.jumpPane == pane ? workspace.jump.flatMap { $0.source == file ? $0 : nil } : nil,
            foldedBlocks: workspace.foldedBlocks[file, default: []],
            errorLines: workspace.errorLines(for: file),
            completions: { cite in
                Set(workspace.index.values.flatMap { cite ? $0.citations : $0.labels }).sorted()
            },
            onTranslate: workspace.translateSelection,
            onForward: { workspace.forward(file, line: $0) },
            onEdit: { workspace.change($0, in: file) },
            onLine: { if selected && workspace.selected == file { workspace.selectionLine = $0 } },
            onFold: { workspace.foldedBlocks[file] = $0 },
            onFocus: { if selected { workspace.focusFile(file) } },
            visible: visible, dropTarget: dropTarget, usesTeX: usesTeX, onMarkdownMode: onMarkdownMode
        ).accessibilityIdentifier("source-editor")
    }
}
