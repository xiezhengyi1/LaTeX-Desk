import AppKit
import Combine

enum OpenTarget { case folder, source }

struct SourceFile {
    var baseline: Data
    var text: String
    let encoding: String.Encoding

    init(url: URL) throws {
        let data = try Data(contentsOf: url)
        let encoding: String.Encoding
        if data.starts(with: [0xff, 0xfe]) || data.starts(with: [0xfe, 0xff]) {
            encoding = .utf16
        } else {
            encoding = .utf8
        }
        guard let text = String(data: data, encoding: encoding) else {
            throw CocoaError(.fileReadInapplicableStringEncoding, userInfo: [NSFilePathErrorKey: url.path])
        }
        self.baseline = data
        self.text = text
        self.encoding = encoding
    }

    init(draft: Draft) {
        text = draft.text
        baseline = draft.baseline
        encoding = String.Encoding(rawValue: draft.encoding)
    }

    var savedText: String? { String(data: baseline, encoding: encoding) }
    var isDirty: Bool { text != savedText }

    var saveData: Data? {
        guard let data = text.data(using: encoding) else { return nil }
        if baseline.starts(with: [0xef, 0xbb, 0xbf]), !data.starts(with: [0xef, 0xbb, 0xbf]) {
            return Data([0xef, 0xbb, 0xbf]) + data
        }
        return data
    }
}

struct LineJump: Equatable {
    let id = UUID()
    let source: URL
    let line: Int
    var selection: NSRange? = nil
    var caretOnly = false
}

private struct ProjectToOpen {
    let url: URL
    let root: URL
    let items: [ProjectItem]
    let entry: URL
    let source: SourceFile

    init(_ input: URL) throws {
        url = input.resolvingSymlinksInPath().standardizedFileURL
        let directory = try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true
        root = directory ? url : url.deletingLastPathComponent()
        let tree = ProjectTree.read(root)
        try Task.checkCancellation()
        let files = tree.flatMap(\.fileURLs)
        if directory {
            guard let main = Self.chooseMain(in: files, root: root) else {
                throw NSError(domain: "LaTeXDesk", code: 1, userInfo: [NSLocalizedDescriptionKey: "此目录中没有找到可作为主文件的 .tex。"])
            }
            entry = main
        } else {
            guard url.pathExtension.lowercased() == "tex" else {
                throw NSError(domain: "LaTeXDesk", code: 1, userInfo: [NSLocalizedDescriptionKey: "请选择 .tex 文件或包含 .tex 的目录。"])
            }
            entry = url
        }
        source = try SourceFile(url: entry)
        items = files.contains(entry) ? tree : tree + [ProjectItem(url: entry, children: nil)]
    }

    static func chooseMain(in candidates: [URL], root: URL) -> URL? {
        let tex = candidates.filter { $0.pathExtension.lowercased() == "tex" }
        return tex.first { $0 == root.appendingPathComponent("main.tex") }
            ?? tex.first { $0.deletingLastPathComponent() == root && looksLikeMain($0) }
            ?? tex.first { $0.lastPathComponent == "main.tex" }
            ?? tex.first { looksLikeMain($0) }
            ?? tex.first
    }

    private static func looksLikeMain(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 64 * 1024) else { return false }
        return String(decoding: data, as: UTF8.self).contains("\\documentclass")
    }
}

@MainActor
final class Workspace: ObservableObject {
    static let extensions: Set<String> = ["tex", "bib", "sty", "cls", "bst", "bbl", "ltx"]
    @Published private(set) var folder: URL?
    @Published private(set) var projectItems: [ProjectItem] = []
    @Published private(set) var expandedFolders: Set<URL> = []
    @Published var foldedHeadings = Set<OutlineRow.Key>()
    @Published var figureLinks = [String: FigurePublication]() {
        didSet {
            guard let folder, oldValue != figureLinks, let data = try? JSONEncoder().encode(figureLinks) else { return }
            UserDefaults.standard.set(data, forKey: "figureLinks." + folder.path)
        }
    }
    @Published private(set) var main: URL?
    @Published private(set) var selected: URL?
    @Published private(set) var sources: [URL: SourceFile] = [:]
    @Published private(set) var pdf: URL?
    private(set) var previewIndex: PreviewIndex?
    private var compiledMain: URL?
    @Published private(set) var result: BuildResult?
    @Published private(set) var building = false
    @Published var status = "打开一个 LaTeX 项目"
    @Published var selectionLine = 1
    @Published var jump: LineJump?
    @Published var showLog = false
    @Published var alert: String?
    @Published var openTarget: OpenTarget = .folder
    @Published var choosingFile = false
    @Published private(set) var openingProject = false
    private var openingTask: Task<Void, Never>?
    let didOpenProject = PassthroughSubject<Void, Never>()
    let translation = Translation()
    let layout = PaneSettings()
    @Published var pdfTarget: PDFPoint?
    @Published var diskConflict: DiskConflict?
    @Published private(set) var index: [URL: IndexedSource] = [:]
    @Published private(set) var conflictingFiles: Set<URL> = []
    @Published var autoBuild = UserDefaults.standard.bool(forKey: "build.afterSave") {
        didSet { UserDefaults.standard.set(autoBuild, forKey: "build.afterSave"); if !autoBuild && queuedBuild == .automatic { queuedBuild = nil } }
    }
    private var buildControl: BuildControl?
    private var monitorTask: Task<Void, Never>?
    private var editingIndex: [URL: Task<Void, Never>] = [:]
    private var ownWrites: [URL: FileStamp] = [:]
    private var approvedMissing: Set<URL> = []
    private enum NextBuild { case saved, automatic }
    private var queuedBuild: NextBuild?
    private var syncRequest = UUID()
    private var separatePDF = false
    var foldedBlocks: [URL: Set<SourceFold.ID>] = [:]

    private let buildRoot = FileManager.default.temporaryDirectory
        .appendingPathComponent("LaTeXDesk-" + UUID().uuidString, isDirectory: true)
    private(set) var previewWindowVisible = true
    var translationWindowVisible = false
    var dirtyFiles: [URL] { sources.keys.filter { sources[$0]?.isDirty == true } }
    var hasEdits: Bool { sources.values.contains(where: \.isDirty) }

    func showOpen(_ target: OpenTarget) {
        guard !building, !choosingFile else { return }
        openTarget = target
        choosingFile = true
    }

    func completeOpen(_ selection: Result<[URL], Error>) {
        switch selection {
        case .success(let urls):
            if let url = urls.first { open(url) }
        case .failure(let error):
            let nsError = error as NSError
            guard nsError.domain != NSCocoaErrorDomain || nsError.code != NSUserCancelledError else { return }
            alert = error.localizedDescription
        }
    }

    func open(_ input: URL) {
        guard !building else { return }
        if folder != nil {
            finishOpen(Result { try ProjectToOpen(input) })
            return
        }
        openingTask?.cancel()
        openingProject = true
        openingTask = Task.detached(priority: .userInitiated) { [weak self] in
            let result = Result { try ProjectToOpen(input) }
            await self?.finishOpen(result)
        }
    }

    private func finishOpen(_ result: Result<ProjectToOpen, Error>) {
        guard !Task.isCancelled else { return }
        openingTask = nil
        openingProject = false
        do {
            let project = try result.get()
            let root = project.root, entry = project.entry
            // Saving a previous workspace can change the file we are about to open.
            guard confirmClose() else { return }
            let initial = folder == nil ? project.source : try SourceFile(url: entry)
            folder = root
            figureLinks = FigurePublication.load(for: root)
            main = entry
            monitorTask?.cancel()
            editingIndex.values.forEach { $0.cancel() }
            editingIndex = [:]
            index = [:]
            ownWrites = [:]
            approvedMissing = []
            conflictingFiles = []
            diskConflict = nil
            translation.input = ""
            sources = [entry: initial]
            for draft in DraftStore.read(root: root) {
                let file = URL(fileURLWithPath: draft.path).resolvingSymlinksInPath().standardizedFileURL
                guard file.path.hasPrefix(root.path + "/"), Self.isEditable(file) else { continue }
                let buffer = SourceFile(draft: draft)
                let disk = try? SourceFile(url: file)
                guard disk?.text != buffer.text else { DraftStore.remove(file, root: root); continue }
                sources[file] = buffer
                if disk?.baseline != buffer.baseline { conflictingFiles.insert(file) }
            }
            foldedBlocks.removeAll()
            selected = entry
            selectionLine = 1
            projectItems = project.items
            expandedFolders = []
            reveal(entry)
            jump = nil
            resetBuild()
            status = "已打开 \(entry.lastPathComponent)"
            for (file, source) in sources where source.isDirty { scheduleIndex(file, text: source.text) }
            if hasEdits { status = "已恢复 \(dirtyFiles.count) 份未保存的草稿" }
            startMonitor(root)
            RecentProjects.record(project.url)
            didOpenProject.send()
        } catch {
            alert = error.localizedDescription
        }
    }

    func select(_ file: URL) {
        do {
            if Self.isEditable(file), sources[file] == nil {
                sources[file] = try SourceFile(url: file)
            }
            reveal(file)
            if selected != file {
                selectionLine = 1
                selected = file
            }
        } catch {
            alert = error.localizedDescription
        }
    }

    func change(_ text: String, in file: URL) {
        guard var source = sources[file], source.text != text else { return }
        source.text = text
        sources[file] = source
        persistDraft(file, source)
        scheduleIndex(file, text: text)
    }

    private func persistDraft(_ file: URL, _ source: SourceFile) {
        guard let folder else { return }
        do { try DraftStore.update(file, source: source, root: folder) }
        catch { status = "草稿备份失败：\(error.localizedDescription)" }
    }

    private func scheduleIndex(_ file: URL, text: String) {
        guard Self.extensions.contains(file.pathExtension.lowercased()) else { return }
        editingIndex[file]?.cancel()
        editingIndex[file] = Task {
            try? await Task.sleep(for: .milliseconds(220))
            guard !Task.isCancelled else { return }
            let parsed = await Task.detached { IndexedSource(text, url: file) }.value
            guard !Task.isCancelled, sources[file]?.text == text else { return }
            index[file] = parsed
            editingIndex[file] = nil
        }
    }

    private func startMonitor(_ root: URL) {
        let monitor = ProjectMonitor()
        let events = ProjectEvents(root: root)
        monitorTask = Task { [weak self] in
            defer { withExtendedLifetime(events) {} }
            for await _ in events.updates {
                let snapshot = await monitor.poll(root, editable: Self.extensions)
                guard !Task.isCancelled, let self, self.folder == root else { return }
                if let items = snapshot.items { self.projectItems = items }
                let changed = snapshot.changes
                var refreshBuild = false
                for file in changed {
                    let own = self.ownWrites.removeValue(forKey: file)
                    if let source = self.sources[file] {
                        let disk = try? SourceFile(url: file)
                        if source.baseline != disk?.baseline {
                            if source.isDirty || disk == nil {
                                self.conflictingFiles.insert(file)
                            } else if let disk {
                                self.sources[file] = disk
                                self.conflictingFiles.remove(file)
                            }
                        } else { self.conflictingFiles.remove(file) }
                    }
                    if self.sources[file]?.isDirty != true { self.index[file] = snapshot.index[file] }
                    if !snapshot.first && (own == nil || own != FileStamp(file)) { refreshBuild = true }
                }
                if refreshBuild { self.requestAutoBuild() }
            }
        }
    }

    func reviewConflict(_ url: URL) {
        guard let local = sources[url] else { return }
        diskConflict = DiskConflict(url: url, disk: try? SourceFile(url: url), local: local.text)
    }

    func resolveConflict(keepLocal: Bool) {
        guard let conflict = diskConflict, let source = sources[conflict.url] else { return }
        let url = conflict.url
        let now = try? SourceFile(url: url)
        guard now?.baseline == conflict.disk?.baseline else { reviewConflict(url); return }
        if var resolved = now {
            if keepLocal { resolved.text = source.text }
            sources[url] = resolved
            persistDraft(url, resolved)
            scheduleIndex(url, text: resolved.text)
        } else {
            guard keepLocal, !FileManager.default.fileExists(atPath: url.path) else {
                alert = "无法读取磁盘文件，请检查文件权限。"; return
            }
            approvedMissing.insert(url)
        }
        conflictingFiles.remove(url)
        diskConflict = nil
        status = keepLocal ? "已保留当前编辑，按 ⌘S 保存" : "已载入磁盘版本"
    }

    private func requestAutoBuild() {
        guard autoBuild, !hasEdits, conflictingFiles.isEmpty, pdfVisible else { return }
        if building {
            if queuedBuild == nil { queuedBuild = .automatic }
        } else { compileSavedFiles() }
    }

    @discardableResult
    func saveAll() -> Bool {
        save(files: dirtyFiles)
    }

    private func save(files: [URL]) -> Bool {
        let pending = files.sorted { $0.path < $1.path }
        do {
            // Check every file for external changes before writing any file.
            for url in pending {
                let data = try? Data(contentsOf: url)
                guard sources[url]?.baseline == data || (approvedMissing.contains(url) && data == nil && !FileManager.default.fileExists(atPath: url.path)) else {
                    conflictingFiles.insert(url)
                    reviewConflict(url)
                    return false
                }
            }
            for url in pending {
                guard var source = sources[url], let data = source.saveData else { continue }
                try data.write(to: url, options: .atomic)
                source.baseline = data
                sources[url] = source
                ownWrites[url] = FileStamp(url)
                approvedMissing.remove(url)
                conflictingFiles.remove(url)
                persistDraft(url, source)
            }
            if !pending.isEmpty { status = "已保存 \(pending.count) 个文件" }
            return true
        } catch {
            alert = error.localizedDescription
            return false
        }
    }

    func stopBuild() {
        queuedBuild = nil
        buildControl?.cancel()
        if building { status = "正在停止编译…" }
    }

    func saveAndCompile() {
        guard saveAll(), let current = main, let selected else { return }
        do {
            let target = try TeXRoot.resolve(selected: selected, current: current, files: projectItems.flatMap(\.fileURLs), sources: sources)
            if target != current {
                main = target
                if compiledMain != target { closePreview(); result = nil; showLog = false }
            }
        } catch { alert = error.localizedDescription; return }
        if !pdfVisible { layout.show(.pdf) }
        if building {
            queuedBuild = .saved
            status = "已保存，本次编译结束后将重新编译"
        } else { compileSavedFiles() }
    }

    private func compileSavedFiles() {
        guard let main, !building else { return }
        let previousIndex = previewIndex
        let control = BuildControl()
        buildControl = control
        let output = buildRoot.appendingPathComponent(UUID().uuidString, isDirectory: true)
        building = true
        status = "正在编译 \(main.lastPathComponent)…"
        Task {
            defer {
                building = false
                buildControl = nil
                pruneBuildRoot()
                let next = queuedBuild
                queuedBuild = nil
                if next == .saved { compileSavedFiles() }
                else if next == .automatic { requestAutoBuild() }
            }
            do {
                try await refreshFigurePublications(control: control)
                guard !control.wasCancelled, queuedBuild != .saved, self.main == main else { throw CancellationError() }
            } catch is CancellationError {
                status = "编译已停止"
                return
            } catch {
                if queuedBuild == .saved { return }
                let message = error.localizedDescription
                result = BuildResult(pdf: nil, log: message, diagnostics: [
                    BuildDiagnostic(level: .error, message: message, source: nil, line: nil)
                ])
                status = "论文插图更新失败"
                showLog = true
                return
            }
            status = "正在编译 \(main.lastPathComponent)…"
            let job = await Task.detached(priority: .userInitiated) {
                Result { () -> BuildResult in
                    var result = try TeXCompiler.compile(main: main, output: output, control: control)
                    result.previewIndex = result.pdf.flatMap { PreviewIndex.read($0, previous: previousIndex) }
                    return result
                }
            }.value
            if control.wasCancelled {
                discardOutput(output)
                status = "编译已停止"
                return
            }
            if queuedBuild == .saved || self.main != main {
                discardOutput(output)
                return
            }
            guard pdfVisible else {
                status = "编译已结束，PDF 预览已收起"
                discardOutput(output)
                return
            }
            switch job {
            case .success(let next):
                result = next
                if let newPDF = next.pdf {
                    let previous = pdf
                    pdfTarget = nil
                    previewIndex = next.previewIndex
                    compiledMain = main
                    pdf = newPDF
                    if let previous { discardOutput(previous.deletingLastPathComponent()) }
                    let unchanged = next.previewIndex.flatMap { index in previousIndex?.equivalent(to: index) } == true
                    status = unchanged ? "编译成功，PDF 无变化" : "编译成功"
                    if !next.diagnostics.isEmpty { status += "，\(next.diagnostics.count) 条警告" }
                } else {
                    discardOutput(output)
                    status = pdf == nil ? "编译失败" : "本次编译失败，预览为上次成功结果"
                    showLog = true
                }
            case .failure(let error):
                discardOutput(output)
                status = "无法运行编译器"
                alert = error.localizedDescription
            }
        }
    }

    func makeMain(_ file: URL) {
        guard !building, file.pathExtension.lowercased() == "tex", main != file else { return }
        select(file)
        main = file
        resetBuild()
        status = "主文件已设为 \(relativePath(file))"
    }

    private func macroFile(_ url: URL) -> TextMacroFile? {
        if editingIndex[url] == nil, let entry = index[url] { return entry.textMacros }
        guard let buffer = sources[url] else { return nil }
        return TextMacroFile(buffer.text, structure: SourceStructure(buffer.text))
    }

    func openDiagnostic(_ issue: BuildDiagnostic, sentence: String? = nil) {
        guard let file = issue.source, let line = issue.line,
              let folder,
              Self.extensions.contains(file.pathExtension.lowercased()) else { return }
        let target = file.resolvingSymlinksInPath().standardizedFileURL
        guard target.path.hasPrefix(folder.path.hasSuffix("/") ? folder.path : folder.path + "/"),
              FileManager.default.isReadableFile(atPath: target.path) else { return }
        if !projectItems.flatMap(\.fileURLs).contains(target) {
            refreshFiles()
        }
        select(target)
        guard selected == target else { return }
        let selection = sentence.flatMap { phrase -> NSRange? in
            guard let text = sources[target]?.text else { return nil }
            let macros = TextMacroFile.replacements(from: compiledMain ?? main ?? target, at: target,
                                                    near: line, file: macroFile)
            return SourceSentence.locate(phrase, in: text, near: line, macros: macros,
                                         ignoring: macroFile(target)?.definitionRanges ?? [])
        }
        jump = LineJump(source: target, line: line, selection: selection, caretOnly: sentence != nil && selection == nil)
    }

    func exportPDF() {
        guard let pdf else { return }
        let data: Data
        do {
            data = try Data(contentsOf: pdf)
        } catch {
            alert = error.localizedDescription
            return
        }
        let panel = NSSavePanel()
        panel.title = "导出 PDF"
        panel.nameFieldStringValue = pdf.lastPathComponent
        panel.directoryURL = folder
        if panel.runModal() == .OK, let destination = panel.url {
            do {
                try data.write(to: destination, options: .atomic)
                ownWrites[destination.standardizedFileURL] = FileStamp(destination)
                status = "已导出 \(destination.lastPathComponent)"
            } catch { alert = error.localizedDescription }
        }
    }

    func closePreview() {
        guard let previous = pdf else { return }
        previewIndex = nil
        compiledMain = nil
        pdfTarget = nil
        pdf = nil
        if result?.pdf == previous {
            result = nil
            showLog = false
        }
        discardOutput(previous.deletingLastPathComponent())
        if !building { status = "已关闭 PDF 预览" }
    }

    var pdfVisible: Bool { (previewWindowVisible && layout.order.contains(.pdf)) || separatePDF }
    func separatePreview(_ visible: Bool) { separatePDF = visible; checkPreview() }
    func checkPreview() { if !pdfVisible { closePreview() } }

    func go(_ file: URL, _ line: Int) {
        layout.show(.source)
        openDiagnostic(BuildDiagnostic(level: .warning, message: "", source: file, line: line))
    }

    func forward(_ file: URL, line: Int) {
        guard let pdf, let main else { status = "请先编译生成 PDF"; return }
        let request = UUID()
        syncRequest = request
        Task {
            let target = await Task.detached { PDFSync.forward(pdf: pdf, main: main, file: file, line: line) }.value
            guard self.pdf == pdf, syncRequest == request else { return }
            guard let target else { status = "本行在上次编译的 PDF 中没有对应位置"; return }
            if !pdfVisible { layout.show(.pdf) }
            pdfTarget = target
            status = "已定位到 PDF 第 \(target.page) 页"
        }
    }
    func reverse(_ point: PDFPoint, sentence: String?) {
        guard let pdf, let main else { return }
        let request = UUID()
        syncRequest = request
        Task {
            let hit = await Task.detached { PDFSync.reverse(pdf: pdf, main: main, point: point) }.value
            guard self.pdf == pdf, syncRequest == request else { return }
            guard let hit, let folder, hit.source.path.hasPrefix(folder.path + "/") else {
                status = "该位置没有对应的项目源码"; return
            }
            layout.show(.source)
            openDiagnostic(BuildDiagnostic(level: .warning, message: "", source: hit.source, line: hit.line), sentence: sentence)
        }
    }
    func translateSelection(_ text: String) {
        if previewWindowVisible && !translationWindowVisible { layout.show(.translation) }
        translation.input = text
        translation.translate()
    }

    func setPreviewWindowVisible(_ visible: Bool) {
        previewWindowVisible = visible
        checkPreview()
    }

    func confirmClose() -> Bool {
        guard hasEdits else { return true }
        let warning = NSAlert()
        warning.messageText = "是否保存当前修改？"
        warning.informativeText = "有 \(dirtyFiles.count) 个文件尚未保存。"
        warning.addButton(withTitle: "保存")
        warning.addButton(withTitle: "取消")
        warning.addButton(withTitle: "不保存")
        switch warning.runModal() {
        case .alertFirstButtonReturn: return saveAll()
        case .alertThirdButtonReturn:
            if let folder { for url in dirtyFiles { DraftStore.remove(url, root: folder) } }
            return true
        default: return false
        }
    }

    func cleanup() { try? FileManager.default.removeItem(at: buildRoot) }

    private func discardOutput(_ output: URL) {
        try? FileManager.default.removeItem(at: output)
        if !building { pruneBuildRoot() }
    }

    private func pruneBuildRoot() {
        let manager = FileManager.default
        if let contents = try? manager.contentsOfDirectory(atPath: buildRoot.path), contents.isEmpty {
            try? manager.removeItem(at: buildRoot)
        }
    }

    func relativePath(_ url: URL) -> String {
        guard let folder else { return url.lastPathComponent }
        let prefix = folder.path.hasSuffix("/") ? folder.path : folder.path + "/"
        let path = url.path.hasPrefix(prefix) ? url.path : url.resolvingSymlinksInPath().standardizedFileURL.path
        guard path.hasPrefix(prefix) else { return url.lastPathComponent }
        return String(path.dropFirst(prefix.count))
    }

    private func resetBuild() {
        compiledMain = nil
        previewIndex = nil
        pdf = nil
        pdfTarget = nil
        result = nil
        showLog = false
        cleanup()
    }

    static func isEditable(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        return ["svg", "txt", "md"].contains(ext) || extensions.contains(ext)
    }

    func toggleFolder(_ item: ProjectItem) {
        guard item.isDirectory else { return }
        if expandedFolders.contains(item.id) {
            expandedFolders.remove(item.id)
        } else {
            let current = (try? item.url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]))
            guard current?.isDirectory == true, current?.isSymbolicLink != true else {
                refreshFiles()
                return
            }
            expandedFolders.insert(item.id)
        }
    }

    func refreshFiles() {
        guard let folder else { return }
        projectItems = ProjectTree.read(folder)
    }

    var figureDirectory: URL? {
        projectItems.first { $0.isDirectory && $0.name == "figures" }?.url ?? folder
    }

    func createSVG(named name: String) throws {
        guard let directory = figureDirectory else { return }
        try createItem(.svg, named: name, in: directory)
    }

    func recordFigureWrite(_ url: URL) { ownWrites[url] = FileStamp(url) }

    func checkProjectLocation(_ url: URL, allowRoot: Bool) throws {
        guard let folder, ProjectFileActions.contains(folder, url.resolvingSymlinksInPath().standardizedFileURL),
              allowRoot || folder.path != url.path else { throw ProjectFileActions.error("此项目路径已发生变化，请刷新文件列表。") }
    }

    func createItem(_ kind: NewProjectItem, named name: String, in directory: URL) throws {
        try checkProjectLocation(directory, allowRoot: true)
        let folder = kind == .directory
        var url = try ProjectFileActions.destination(name: name, in: directory, folder: folder)
        if kind == .svg && url.pathExtension.lowercased() != "svg" { url.appendPathExtension("svg") }
        if kind == .file && url.pathExtension.isEmpty { url.appendPathExtension("tex") }
        if folder {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        } else {
            let svg = "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"800\" height=\"450\" viewBox=\"0 0 800 450\">\n</svg>\n"
            try Data((url.pathExtension.lowercased() == "svg" ? svg : "").utf8).write(to: url, options: .withoutOverwriting)
            ownWrites[url] = FileStamp(url)
        }
        refreshFiles()
        reveal(url)
        if folder { expandedFolders.insert(url) }
        else {
            if main == nil && url.pathExtension.lowercased() == "tex" { main = url }
            select(url)
            layout.show(.source)
        }
    }

    func copyItems(_ urls: [URL], into directory: URL, duplicate: Bool = false) throws {
        guard !urls.isEmpty else { return }
        try checkProjectLocation(directory, allowRoot: true)
        defer { refreshFiles() }
        let copies = try ProjectFileActions.copy(urls, into: directory, asDuplicate: duplicate)
        if let first = copies.first { reveal(first) }
    }

    func rename(_ item: ProjectItem, to name: String) throws {
        guard !building else { throw ProjectFileActions.error("请在编译结束后重命名。") }
        try checkProjectLocation(item.url, allowRoot: false)
        let destination = try ProjectFileActions.destination(name: name, in: item.url.deletingLastPathComponent(), folder: item.isDirectory)
        guard item.name != destination.lastPathComponent else { return }
        if !item.isDirectory && !Self.isEditable(destination), sources[item.url]?.isDirty == true {
            guard save(files: [item.url]) else { return }
        }
        try FileManager.default.moveItem(at: item.url, to: destination)
        updatePaths(after: item.url, destination: destination)
    }

    func move(_ item: ProjectItem, into directory: URL) throws {
        guard !building else { throw ProjectFileActions.error("请在编译结束后移动。") }
        try checkProjectLocation(directory, allowRoot: true)
        try checkProjectLocation(item.url, allowRoot: false)
        let destination = directory.appendingPathComponent(item.name, isDirectory: item.isDirectory)
        guard destination.standardizedFileURL != item.url.standardizedFileURL else { return }
        guard !ProjectFileActions.contains(item.url, directory.resolvingSymlinksInPath()) else {
            throw ProjectFileActions.error("不能将文件夹移入其自身。")
        }
        try FileManager.default.moveItem(at: item.url, to: destination)
        updatePaths(after: item.url, destination: destination)
        reveal(destination)
    }

    func trash(_ item: ProjectItem) throws {
        guard !building else { throw ProjectFileActions.error("请在编译结束后移到废纸篓。") }
        try checkProjectLocation(item.url, allowRoot: false)
        let pending = dirtyFiles.filter { ProjectFileActions.contains(item.url, $0) }
        guard pending.isEmpty || save(files: pending) else { return }
        try FileManager.default.trashItem(at: item.url, resultingItemURL: nil)
        updatePaths(after: item.url, destination: nil)
    }

    private func updatePaths(after old: URL, destination: URL?) {
        guard let folder else { return }
        func mapped(_ url: URL) -> URL? {
            guard ProjectFileActions.contains(old, url) else { return url }
            guard let destination else { return nil }
            if url.path == old.path { return destination }
            let suffix = String(url.path.dropFirst(old.path.count + 1))
            return destination.appendingPathComponent(suffix, isDirectory: url.hasDirectoryPath)
        }

        monitorTask?.cancel()
        var links = [String: FigurePublication]()
        for (key, link) in figureLinks {
            guard let svg = mapped(folder.appendingPathComponent(key)), svg.pathExtension.lowercased() == "svg",
                  let pdf = mapped(folder.appendingPathComponent(link.pdf)), pdf.pathExtension.lowercased() == "pdf" else { continue }
            links[relativePath(svg)] = FigurePublication(pdf: relativePath(pdf), sourceHash: link.sourceHash, pdfHash: link.pdfHash)
        }
        figureLinks = links
        let moved = sources.keys.filter { ProjectFileActions.contains(old, $0) }
        for file in moved {
            editingIndex.removeValue(forKey: file)?.cancel()
            let buffer = sources.removeValue(forKey: file)!
            if let url = mapped(file), Self.isEditable(url) {
                sources[url] = buffer
                if buffer.isDirty { persistDraft(url, buffer); scheduleIndex(url, text: buffer.text) }
            }
            DraftStore.remove(file, root: folder)
        }
        for file in index.keys.filter({ ProjectFileActions.contains(old, $0) }) { index.removeValue(forKey: file) }
        for file in foldedBlocks.keys.filter({ ProjectFileActions.contains(old, $0) }) {
            let folds = foldedBlocks.removeValue(forKey: file)
            if let url = mapped(file) { foldedBlocks[url] = folds }
        }
        expandedFolders = Set(expandedFolders.compactMap(mapped))
        conflictingFiles = Set(conflictingFiles.compactMap(mapped))
        approvedMissing = Set(approvedMissing.compactMap(mapped))
        ownWrites = ownWrites.filter { !ProjectFileActions.contains(old, $0.key) }
        if let issue = diskConflict, ProjectFileActions.contains(old, issue.url) { diskConflict = nil }
        if let jump, ProjectFileActions.contains(old, jump.source) { self.jump = nil }
        let previousMain = main
        refreshFiles()
        main = main.flatMap(mapped).flatMap { $0.pathExtension.lowercased() == "tex" ? $0 : nil }
            ?? ProjectToOpen.chooseMain(in: projectItems.flatMap(\.fileURLs), root: folder)
        if previousMain != main { resetBuild() }
        if let current = selected, ProjectFileActions.contains(old, current) {
            selected = nil
            if let next = mapped(current) ?? main { select(next) }
        }
        startMonitor(folder)
    }

    private func reveal(_ file: URL) {
        let directories = relativePath(file).split(separator: "/").dropLast()
        guard var parent = folder else { return }
        for component in directories {
            parent = parent.appendingPathComponent(String(component), isDirectory: true).standardizedFileURL
            expandedFolders.insert(parent)
        }
    }
}
