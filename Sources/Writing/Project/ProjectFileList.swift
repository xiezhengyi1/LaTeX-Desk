import AppKit
import Quartz
import SwiftUI

struct ProjectFileList: NSViewRepresentable {
    @Environment(\.interfaceScale) private var scale
    @Environment(\.deskTabActive) private var active
    let workspace: Workspace
    let filter: ProjectFileFilter
    let create: (NewProjectItem, URL) -> Void
    let showFilter: () -> Void

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.contentView.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = ProjectFileTable(frame: .zero)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        (scroll.documentView as? ProjectFileTable)?.update(self, scale: scale, active: active)
    }
}

private final class FileTableRowView: NSTableRowView {
    private var hoverArea: NSTrackingArea?
    private var isHovered = false

    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(rect: .zero, options: [.activeInKeyWindow, .inVisibleRect, .mouseEnteredAndExited],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        needsDisplay = true
    }

    override func drawBackground(in dirtyRect: NSRect) {
        super.drawBackground(in: dirtyRect)
        if isHovered && !isSelected { drawHighlight(opacity: 0.05) }
    }

    override func drawSelection(in dirtyRect: NSRect) {
        drawHighlight(opacity: 0.13)
    }

    private func drawHighlight(opacity: CGFloat) {
        NSColor.labelColor.withAlphaComponent(opacity).setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 8, dy: 0), xRadius: 5, yRadius: 5).fill()
    }
}

private final class FileTableCell: NSTableCellView {
    let disclosure = NSButton()
    let icon = NSImageView()
    let name = NSTextField(labelWithString: "")
    private let dirty = NSImageView()
    private let row = NSStackView()

    override init(frame: NSRect) {
        super.init(frame: frame)
        disclosure.isBordered = false
        disclosure.refusesFirstResponder = true
        icon.imageScaling = .scaleProportionallyDown
        name.lineBreakMode = .byTruncatingMiddle
        name.textColor = .labelColor
        name.setContentHuggingPriority(.defaultLow, for: .horizontal)
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        textField = name
        row.addArrangedSubview(disclosure)
        row.addArrangedSubview(icon)
        row.addArrangedSubview(name)
        row.addArrangedSubview(dirty)
        row.alignment = .centerY
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.centerYAnchor.constraint(equalTo: centerYAnchor),
            disclosure.widthAnchor.constraint(equalToConstant: 11),
            icon.widthAnchor.constraint(equalToConstant: 15),
            dirty.widthAnchor.constraint(equalToConstant: 7)
        ])
    }
    required init?(coder: NSCoder) { nil }

    func configure(_ item: ProjectItem, depth: Int, expanded: Bool, main: Bool, changed: Bool, scale: CGFloat) {
        let fontSize = 12 * scale
        let iconFont = NSImage.SymbolConfiguration(pointSize: fontSize, weight: .regular)
        let chevron = expanded ? "chevron.down" : "chevron.right"
        disclosure.image = NSImage(systemSymbolName: chevron,
                                   accessibilityDescription: expanded ? "折叠文件夹" : "展开文件夹")?
            .withSymbolConfiguration(.init(pointSize: 8 * scale, weight: .semibold))
        disclosure.isEnabled = item.isDirectory
        disclosure.alphaValue = item.isDirectory ? 1 : 0
        disclosure.setAccessibilityHidden(!item.isDirectory)
        icon.image = NSImage(systemSymbolName: item.isDirectory ? "folder" : ProjectItem.fileSymbol(item.url),
                             accessibilityDescription: nil)?.withSymbolConfiguration(iconFont)
        icon.contentTintColor = main ? .labelColor : .secondaryLabelColor
        dirty.image = changed ? NSImage(systemSymbolName: "circle.fill", accessibilityDescription: "未保存")?
            .withSymbolConfiguration(.init(pointSize: 5 * scale, weight: .regular)) : nil
        row.spacing = 6 * scale
        row.edgeInsets = .init(top: 0, left: 13 + CGFloat(depth) * 13 * scale, bottom: 0, right: 14)
        name.font = .systemFont(ofSize: fontSize, weight: main ? .medium : .regular)
        name.stringValue = item.name
        name.toolTip = item.name
        name.setAccessibilityLabel(item.name)
    }
}

@MainActor
final class ProjectFileTable: NSTableView, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate,
                              @preconcurrency QLPreviewPanelDataSource, @preconcurrency QLPreviewPanelDelegate {
    private struct Row: Equatable {
        let item: ProjectItem
        let depth: Int
        let expanded: Bool
        let main: Bool
        let dirty: Bool

        static func == (left: Self, right: Self) -> Bool {
            left.item.url == right.item.url && left.item.isDirectory == right.item.isDirectory && left.depth == right.depth &&
                left.expanded == right.expanded && left.main == right.main && left.dirty == right.dirty
        }
    }

    private weak var workspace: Workspace?
    private var rows: [Row] = []
    private var previousFolder: URL?
    private var previousFile: URL?
    private var requestedSelection: Set<URL>?
    private var pendingRename: URL?
    private var editing: ProjectItem?
    private var scale: CGFloat = 1
    private var active = false
    private var create: ((NewProjectItem, URL) -> Void)?
    private var showFilter: (() -> Void)?
    private let cellID = NSUserInterfaceItemIdentifier("project-file")

    override init(frame: NSRect) {
        super.init(frame: frame)
        allowsMultipleSelection = true
        allowsEmptySelection = true
        allowsTypeSelect = true
        backgroundColor = .clear
        style = .plain
        rowHeight = 26
        intercellSpacing = NSSize(width: 0, height: 2)
        headerView = nil
        let column = NSTableColumn(identifier: cellID)
        column.resizingMask = .autoresizingMask
        addTableColumn(column)
        columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        delegate = self
        dataSource = self
        action = #selector(activateClickedRow)
        target = self
        setAccessibilityIdentifier("project-file-list")
        setAccessibilityLabel("项目文件")
        setDraggingSourceOperationMask([.copy,.move], forLocal: true)
        setDraggingSourceOperationMask(.copy, forLocal: false)
        registerForDraggedTypes([.fileURL])
    }
    required init?(coder: NSCoder) { nil }

    func update(_ parent: ProjectFileList, scale: CGFloat, active: Bool) {
        let oldSelection = selectedItems.map(\.url)
        let newProject = previousFolder != parent.workspace.folder
        let newFile = previousFile != parent.workspace.selected
        previousFolder = parent.workspace.folder
        previousFile = parent.workspace.selected
        workspace = parent.workspace
        self.active = active
        create = parent.create
        showFilter = parent.showFilter
        let oldRows = rows
        rows.removeAll(keepingCapacity: true)
        let items = parent.filter.isActive ? ProjectTree.matching(parent.filter, in: parent.workspace.projectItems) : parent.workspace.projectItems
        append(items, depth: 0, filter: parent.filter.isActive, workspace: parent.workspace)
        let resized = self.scale != scale
        self.scale = scale
        if resized { rowHeight = (26 * scale).rounded() }
        if oldRows != rows || resized {
            if editing != nil { editing = nil; window?.endEditing(for: nil) }
            reloadData()
        }
        if let requestedSelection {
            self.requestedSelection = nil
            applySelection(requestedSelection, scroll: true)
        } else if newProject || newFile && window?.firstResponder !== self && editing == nil {
            applySelection(Set(parent.workspace.selected.map { [$0] } ?? []), scroll: true)
        } else if oldRows != rows || resized {
            applySelection(Set(oldSelection), scroll: false)
        }
        if let url = pendingRename, let index = rows.firstIndex(where: { $0.item.url == url }) {
            pendingRename = nil
            DispatchQueue.main.async { [weak self] in
                guard let self, rows.indices.contains(index), rows[index].item.url == url else { return }
                window?.makeFirstResponder(self)
                beginRename(row: index)
            }
        }
    }

    private func append(_ items: [ProjectItem], depth: Int, filter: Bool, workspace: Workspace) {
        for item in items {
            let expanded = item.isDirectory && (filter || workspace.expandedFolders.contains(item.url))
            rows.append(Row(item: item, depth: depth, expanded: expanded, main: workspace.main == item.url,
                            dirty: workspace.sources[item.url]?.isDirty == true))
            if expanded, let children = item.children { append(children, depth: depth + 1, filter: filter, workspace: workspace) }
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, typeSelectStringFor tableColumn: NSTableColumn?, row: Int) -> String? {
        rows[row].item.name
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        FileTableRowView(frame: .zero)
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let cell = (makeView(withIdentifier: cellID, owner: self) as? FileTableCell) ?? FileTableCell(frame: .zero)
        let info = rows[row]
        cell.identifier = cellID
        cell.configure(info.item, depth: info.depth, expanded: info.expanded, main: info.main, changed: info.dirty, scale: scale)
        cell.disclosure.target = self
        cell.disclosure.action = #selector(toggleDisclosure(_:))
        cell.name.delegate = self
        return cell
    }

    @objc private func toggleDisclosure(_ sender: NSButton) {
        toggleFolder(at: row(for: sender))
    }

    @objc private func activateClickedRow() {
        guard active, rows.indices.contains(clickedRow), let event = NSApp.currentEvent,
              event.type == .leftMouseUp || event.type == .leftMouseDown,
              event.clickCount == 1, event.modifierFlags.isDisjoint(with: [.command, .shift, .option, .control]) else { return }
        let item = rows[clickedRow].item
        if item.isDirectory { workspace?.toggleFolder(item) }
        else { workspace?.select(item.url) }
    }

    private func toggleFolder(at index: Int) {
        guard active, rows.indices.contains(index), rows[index].item.isDirectory else { return }
        workspace?.toggleFolder(rows[index].item)
    }

    private var selectedItems: [ProjectItem] {
        selectedRowIndexes.compactMap { rows.indices.contains($0) ? rows[$0].item : nil }
    }

    private func applySelection(_ urls: Set<URL>, scroll: Bool) {
        let indices = IndexSet(rows.indices.filter { urls.contains(rows[$0].item.url) })
        if indices != selectedRowIndexes { selectRowIndexes(indices, byExtendingSelection: false) }
        if scroll, let first = indices.first { scrollRowToVisible(first) }
    }

    private func open(_ items: [ProjectItem]) {
        for item in items {
            if item.isDirectory {
                if !rows.contains(where: { $0.item.url == item.url && $0.expanded }) { workspace?.toggleFolder(item) }
            } else { workspace?.select(item.url) }
        }
    }

    override var acceptsFirstResponder: Bool { true }

    func handleShortcut(_ event: NSEvent) -> Bool {
        guard active, editing == nil else { return false }
        let flags = event.modifierFlags.intersection([.command,.shift,.option,.control])
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        switch (flags, event.keyCode, key) {
        case ([], 36, _), ([], 76, _):
            if selectedRowIndexes.count == 1 { beginRename(row: selectedRow) }
        case ([], 49, _), (.command, _, "y"): togglePreview()
        case ([], 123, _): navigateFolder(expand: false)
        case ([], 124, _): navigateFolder(expand: true)
        case (.command, 125, _), (.command, _, "o"): open(selectedItems)
        case (.command, 126, _): selectParent()
        case (.command, 51, _): if !event.isARepeat { trashSelection() }
        case (.command, _, "a"): selectAll(nil)
        case (.command, _, "c"): copySelection()
        case ([.command, .option], _, "c"): copyPaths()
        case (.command, _, "v"): if !event.isARepeat { paste() }
        case ([.command, .option], _, "v"): if !event.isARepeat { paste(move: true) }
        case (.command, _, "d"): if !event.isARepeat { duplicateSelection() }
        case (.command, _, "z"): if workspace?.building == false { workspace?.projectFileUndo.undo() }
        case ([.command, .shift], _, "z"): if workspace?.building == false { workspace?.projectFileUndo.redo() }
        case ([.command, .shift], _, "n"): if !event.isARepeat { newFolder() }
        case (.command, _, "f"): showFilter?()
        case (.command, _, "i"): if !event.isARepeat { getInfo() }
        default: return false
        }
        return true
    }

    private func navigateFolder(expand: Bool) {
        guard rows.indices.contains(selectedRow) else { return }
        let entry = rows[selectedRow]
        if entry.item.isDirectory && entry.expanded != expand {
            workspace?.toggleFolder(entry.item)
        } else if !expand && !entry.expanded {
            selectParent()
        }
    }

    private func selectParent() {
        guard let item = selectedItems.first else { return }
        applySelection([item.url.deletingLastPathComponent().standardizedFileURL], scroll: true)
    }

    private func beginRename(row index: Int) {
        guard workspace?.building == false, rows.indices.contains(index) else { return }
        scrollRowToVisible(index)
        guard let cell = view(atColumn: 0, row: index, makeIfNecessary: true) as? FileTableCell else { return }
        let item = rows[index].item
        editing = item
        cell.name.isEditable = true
        cell.name.isSelectable = true
        guard window?.makeFirstResponder(cell.name) == true, let editor = cell.name.currentEditor() else {
            cell.name.isEditable = false
            cell.name.isSelectable = false
            editing = nil
            return
        }
        let stem = item.isDirectory ? item.name : item.url.deletingPathExtension().lastPathComponent
        editor.selectedRange = NSRange(location: 0, length: stem.utf16.count)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        guard let field = control as? NSTextField, let item = editing else { return false }
        if commandSelector == #selector(cancelOperation(_:)) {
            editing = nil
            field.stringValue = item.name
            window?.makeFirstResponder(self)
            field.isEditable = false
            field.isSelectable = false
            return true
        }
        if commandSelector == #selector(insertNewline(_:)) {
            window?.makeFirstResponder(self)
            return true
        }
        return false
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        guard let field = notification.object as? NSTextField else { return }
        field.isEditable = false
        field.isSelectable = false
        guard let item = editing else { return }
        editing = nil
        perform {
            guard let url = try workspace?.rename(item, to: field.stringValue) else { return }
            requestedSelection = [url]
        }
        field.stringValue = item.name
    }

    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool {
        active && !selectedItems.isEmpty
    }
    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        panel.dataSource = self
        panel.delegate = self
    }
    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        panel.dataSource = nil
        panel.delegate = nil
    }
    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { selectedItems.count }
    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        let items = selectedItems
        return items.indices.contains(index) ? items[index].url as NSURL : nil
    }
    func previewPanel(_ panel: QLPreviewPanel!, handle event: NSEvent!) -> Bool {
        guard event.type == .keyDown else { return false }
        if event.keyCode == 49 || event.keyCode == 53 { panel.orderOut(nil); return true }
        return false
    }
    func tableViewSelectionDidChange(_ notification: Notification) {
        guard QLPreviewPanel.sharedPreviewPanelExists(), let panel = QLPreviewPanel.shared(),
              panel.isVisible, panel.currentController as AnyObject? === self else { return }
        if selectedItems.isEmpty { panel.orderOut(nil) }
        else { panel.reloadData() }
    }
    private func togglePreview() {
        guard !selectedItems.isEmpty, let panel = QLPreviewPanel.shared() else { return }
        if panel.isVisible && panel.currentController as AnyObject? === self { panel.orderOut(nil) }
        else { panel.updateController(); panel.makeKeyAndOrderFront(nil) }
    }

    private var selectedURLs: [URL] { ProjectFileActions.topLevel(selectedItems.map(\.url)) }

    private func destination(for items: [ProjectItem]) -> URL? {
        if items.count == 1, let item = items.first, item.isDirectory { return item.url }
        let parents = Set(items.map { $0.url.deletingLastPathComponent().standardizedFileURL })
        return parents.count == 1 ? parents.first : workspace?.folder
    }

    private func copySelection() { ProjectFileActions.copyToClipboard(selectedURLs) }

    private func copyPaths() {
        let paths = selectedItems.map { $0.url.path }
        if !paths.isEmpty { ProjectFileActions.copyPath(paths.joined(separator: "\n")) }
    }

    private func paste(move: Bool = false, at directory: URL? = nil) {
        guard let target = directory ?? destination(for: selectedItems) else { return }
        transfer(ProjectFileActions.clipboardFiles, into: target, moving: move)
    }

    private func transfer(_ items: [URL], into target: URL, moving: Bool) {
        let urls = ProjectFileActions.topLevel(items)
        guard let workspace, !urls.isEmpty else { return }
        perform {
            let added = try moving ? workspace.moveItems(urls, into: target) : workspace.copyItems(urls, into: target)
            requestedSelection = Set(added)
            if let entry = rows.first(where: { $0.item.url.path == target.path }), !entry.expanded { workspace.toggleFolder(entry.item) }
        }
    }

    private func duplicateSelection() {
        guard let workspace else { return }
        perform {
            let groups = Dictionary(grouping: selectedURLs) { $0.deletingLastPathComponent() }
            let copies = try groups.flatMap { directory, items in
                try workspace.copyItems(items, into: directory, duplicate: true)
            }
            if !copies.isEmpty { requestedSelection = Set(copies) }
        }
    }

    private func trashSelection() {
        guard let workspace, !workspace.building else { return }
        let urls = Set(selectedURLs)
        let items = selectedItems.filter { urls.contains($0.url.standardizedFileURL) }
        let next = selectedRow > 0 ? rows[selectedRow - 1].item.url : nil
        perform {
            for item in items { try workspace.trash(item) }
            if let next { requestedSelection = [next] }
        }
    }

    private func newFolder(in target: URL? = nil) {
        guard let workspace, let directory = target ?? destination(for: selectedItems) else { return }
        perform {
            let base = "未命名文件夹"
            var name = base
            var suffix = 2
            while FileManager.default.fileExists(atPath: directory.appendingPathComponent(name).path) {
                name = "\(base) \(suffix)"
                suffix += 1
            }
            let folder = try workspace.createItem(.directory, named: name, in: directory)
            requestedSelection = [folder]
            pendingRename = folder
        }
    }

    private func getInfo() {
        let items = selectedItems
        guard !items.isEmpty, let window else { return }
        let alert = NSAlert()
        alert.messageText = items.count == 1 ? items[0].name : "\(items.count) 个项目"
        alert.informativeText = items.prefix(8).map { item in
            let properties = try? item.url.resourceValues(forKeys: [.localizedTypeDescriptionKey,.fileSizeKey,.contentModificationDateKey])
            var details = [properties?.localizedTypeDescription ?? (item.isDirectory ? "文件夹" : "文件"), item.url.path]
            if !item.isDirectory, let bytes = properties?.fileSize {
                details.append(ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file))
            }
            if let date = properties?.contentModificationDate { details.append(date.formatted(date: .abbreviated, time: .shortened)) }
            return details.joined(separator: "\n")
        }.joined(separator: "\n\n")
        alert.addButton(withTitle: "好")
        alert.beginSheetModal(for: window)
    }

    private func perform(_ operation: () throws -> Void) {
        do { try operation() }
        catch { workspace?.alert = error.localizedDescription }
    }

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> (any NSPasteboardWriting)? {
        guard rows.indices.contains(row) else { return nil }
        let item = rows[row].item
        let entry = NSPasteboardItem()
        entry.setString(item.url.absoluteString, forType: .fileURL)
        if !item.isDirectory, let data = try? JSONEncoder().encode(WritingTabDrag.projectFile(item.url)) {
            entry.setData(data, forType: WritingTabDrag.pasteboardType)
        }
        return entry
    }

    private func dropDestination(at row: Int) -> URL? {
        if rows.indices.contains(row), rows[row].item.isDirectory { return rows[row].item.url }
        return workspace?.folder
    }

    private func dropOperation(_ drag: NSDraggingInfo) -> NSDragOperation {
        if (drag.draggingSource as AnyObject?) === self, drag.draggingSourceOperationMask.contains(.move),
           NSApp.currentEvent?.modifierFlags.contains(.option) != true, workspace?.building == false {
            return .move
        }
        return drag.draggingSourceOperationMask.contains(.copy) ? .copy : []
    }

    func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int,
                   proposedDropOperation operation: NSTableView.DropOperation) -> NSDragOperation {
        guard active, let target = dropDestination(at: row) else { return [] }
        let urls = ProjectFileActions.files(in: info.draggingPasteboard)
        guard !urls.isEmpty, urls.allSatisfy({ !ProjectFileActions.contains($0.standardizedFileURL, target) }) else { return [] }
        setDropRow(rows.indices.contains(row) && rows[row].item.isDirectory ? row : -1, dropOperation: .on)
        return dropOperation(info)
    }

    func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo, row: Int,
                   dropOperation operation: NSTableView.DropOperation) -> Bool {
        guard let target = dropDestination(at: row) else { return false }
        let items = ProjectFileActions.files(in: info.draggingPasteboard)
        let action = dropOperation(info)
        guard !items.isEmpty, !action.isEmpty else { return false }
        transfer(items, into: target, moving: action == .move)
        return true
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard active, let workspace, let root = workspace.folder else { return nil }
        let index = row(at: convert(event.locationInWindow, from: nil))
        if index >= 0 && !selectedRowIndexes.contains(index) { selectRowIndexes([index], byExtendingSelection: false) }
        window?.makeFirstResponder(self)
        let items = index >= 0 ? selectedItems : []
        let urls = items.map(\.url)
        let target = destination(for: items) ?? root
        let menu = NSMenu()
        menu.autoenablesItems = false
        if !items.isEmpty {
            menu.addItem(ProjectFileMenuItem("打开", key: "o", action: { [weak self] in self?.open(items) }))
            if items.count == 1, let item = items.first, !item.isDirectory, let openWith = externalApps(for: item.url) {
                menu.addItem(openWith)
            }
            menu.addItem(ProjectFileMenuItem("快速查看", key: "y") { [weak self] in self?.togglePreview() })
            menu.addItem(ProjectFileMenuItem("显示简介", key: "i") { [weak self] in self?.getInfo() })
            menu.addItem(.separator())
            menu.addItem(ProjectFileMenuItem("复制", key: "c") { [weak self] in self?.copySelection() })
            menu.addItem(ProjectFileMenuItem("制作副本", key: "d") { [weak self] in self?.duplicateSelection() })
            menu.addItem(ProjectFileMenuItem("拷贝路径", key: "c", modifiers: [.command,.option]) { [weak self] in self?.copyPaths() })
            menu.addItem(ProjectFileMenuItem("重命名", key: "\r", modifiers: [], enabled: items.count == 1 && !workspace.building) { [weak self] in
                guard let self else { return }
                beginRename(row: selectedRow)
            })
        }
        let available = !ProjectFileActions.clipboardFiles.isEmpty
        menu.addItem(ProjectFileMenuItem("粘贴项目", key: "v", enabled: available) { [weak self] in self?.paste(at: target) })
        menu.addItem(ProjectFileMenuItem("将项目移到这里", key: "v", modifiers: [.command,.option], enabled: available && !workspace.building) { [weak self] in
            self?.paste(move: true, at: target)
        })
        menu.addItem(.separator())
        menu.addItem(ProjectFileMenuItem("新建文件夹", key: "n", modifiers: [.command,.shift]) { [weak self] in self?.newFolder(in: target) })
        for kind in [NewProjectItem.tex,.markdown,.svg,.file] {
            menu.addItem(ProjectFileMenuItem(kind.rawValue + "…") { [weak self] in self?.create?(kind, target) })
        }
        if let item = items.first, items.count == 1 {
            if item.url.pathExtension.lowercased() == "tex", !item.isDirectory, item.url != workspace.main {
                menu.addItem(ProjectFileMenuItem("设为主文件", enabled: !workspace.building) { [weak workspace] in workspace?.makeMain(item.url) })
            }
            menu.addItem(ProjectFileMenuItem("复制相对路径") { [weak workspace] in
                if let path = workspace?.relativePath(item.url) { ProjectFileActions.copyPath(path) }
            })
        }
        if !items.isEmpty {
            menu.addItem(ProjectFileMenuItem("在 Finder 中显示") { NSWorkspace.shared.activateFileViewerSelecting(urls) })
            menu.addItem(.separator())
            menu.addItem(ProjectFileMenuItem("移到废纸篓", key: "\u{7f}", enabled: !workspace.building) { [weak self] in self?.trashSelection() })
        }
        return menu
    }

    private func externalApps(for file: URL) -> NSMenuItem? {
        let apps = NSWorkspace.shared.urlsForApplications(toOpen: file)
        guard !apps.isEmpty else { return nil }
        let item = NSMenuItem(title: "打开方式", action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        submenu.autoenablesItems = false
        let defaultApp = NSWorkspace.shared.urlForApplication(toOpen: file)
        for url in apps.sorted(by: { $0 == defaultApp && $1 != defaultApp }) {
            let title = FileManager.default.displayName(atPath: url.path)
            submenu.addItem(ProjectFileMenuItem(title + (url == defaultApp ? "（默认）" : "")) {
                NSWorkspace.shared.open([file], withApplicationAt: url, configuration: NSWorkspace.OpenConfiguration())
            })
        }
        item.submenu = submenu
        return item
    }
}

private final class ProjectFileMenuItem: NSMenuItem {
    private let run: () -> Void
    init(_ title: String, key: String = "", modifiers: NSEvent.ModifierFlags = .command,
         enabled: Bool = true, action: @escaping () -> Void) {
        run = action
        super.init(title: title, action: #selector(dispatchAction), keyEquivalent: key)
        target = self
        keyEquivalentModifierMask = modifiers
        isEnabled = enabled
    }
    required init(coder: NSCoder) { fatalError("Programmatic only") }
    @objc private func dispatchAction() { run() }
}
