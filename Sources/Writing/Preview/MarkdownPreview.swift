import SwiftUI
import WebKit

enum MarkdownFile {
    static let extensions: Set<String> = ["md", "markdown"]

    static func supports(_ url: URL) -> Bool {
        extensions.contains(url.pathExtension.lowercased())
    }

    static func resolve(_ reference: URL, document: URL, root: URL) -> URL? {
        guard reference.host == "project", reference.path == "/",
              let path = URLComponents(url: reference, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "path" })?.value,
              !path.hasPrefix("/"), !path.contains("\\"),
              let components = URLComponents(string: path), components.scheme == nil, components.host == nil,
              !components.path.isEmpty, !components.path.hasPrefix("/"),
              let resolved = URL(string: path, relativeTo: document)?.absoluteURL, resolved.isFileURL else { return nil }
        let candidate = resolved.standardizedFileURL.resolvingSymlinksInPath()
        let directory = root.standardizedFileURL.resolvingSymlinksInPath()
        guard ProjectFileActions.contains(directory, candidate),
              (try? candidate.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { return nil }
        return candidate
    }
}

enum MarkdownMode: String { case rich, source, split }

struct MarkdownDocument<Editor: View>: View {
    @Environment(\.interfaceScale) private var scale
    @State private var mode = MarkdownMode.rich
    @State private var sourceShare = 0.5
    @AppStorage("markdown.columnWidth") private var markdownWidth = 890
    @AppStorage("markdown.fullWidth") private var markdownFullWidth = false
    let text: String
    let file: URL
    let root: URL
    let workspaceID: UUID
    let visible: Bool
    let jump: LineJump?
    let open: (URL) -> Void
    let currentText: () -> String?
    let onEdit: (String) -> Void
    let onSave: () -> Void
    let onFocus: () -> Void
    let onError: (String) -> Void
    @ViewBuilder let editor: (Bool, @escaping (MarkdownMode) -> Void) -> Editor

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let header = EditorToolStrip.height(scale)
            let gap = mode == .split ? min(PaneDivider.thickness, width) : 0
            let free = max(0, width - gap)
            let sourceWidth = mode == .rich ? 0 : mode == .source ? width : free * sourceShare
            let sourceVisible = visible && mode != .rich
            ZStack(alignment: .topLeading) {
                MarkdownEditor(text: text, file: file, root: root, workspaceID: workspaceID, visible: visible,
                               mode: mode, sourceInset: sourceWidth + gap, columnWidth: markdownFullWidth ? 0 : markdownWidth,
                               jump: mode == .source ? nil : jump,
                               open: open, currentText: currentText, onEdit: onEdit, onSave: onSave,
                               onFocus: onFocus, onError: onError, onMode: { mode = $0 })
                HStack(spacing: 0) {
                    editor(sourceVisible, { mode = $0 })
                        .frame(width: sourceWidth).clipped()
                        .allowsHitTesting(sourceVisible).accessibilityHidden(!sourceVisible)
                    if mode == .split, free > 0 {
                        PaneDivider(axis: .horizontal, position: sourceWidth, range: (free * 0.25)...(free * 0.75),
                                    label: "调整 Markdown 源码和预览的宽度") { sourceShare = $0 / free }
                            .frame(width: gap)
                    }
                }
                .frame(width: sourceWidth + gap, height: max(0, geometry.size.height - header))
                .background(DeskChrome.canvas)
                .offset(y: header)
                .allowsHitTesting(sourceVisible)
            }
        }
        .background(DeskChrome.canvas)
    }
}

final class MarkdownWebView: WKWebView {
    var workspaceID: UUID?
    var file: URL?
    var saveDocument: (() -> Void)?
    var runShortcut: ((MarkdownShortcut) -> Bool)?
    var editingFormula = false

    func finishFormula() -> Bool {
        guard editingFormula else { return false }
        callAsyncJavaScript("window.finishMarkdownFormula()", arguments: [:], in: nil, in: .page)
        return true
    }

    static func saveFocused(in window: NSWindow?, workspaceID: UUID, file: URL?) -> Bool {
        guard let view = focused(in: window), view.workspaceID == workspaceID, view.file == file,
              let save = view.saveDocument else { return false }
        save()
        return true
    }

    static func focused(in window: NSWindow?) -> MarkdownWebView? {
        var responder = window?.firstResponder
        while let next = responder {
            if let view = next as? MarkdownWebView {
                return view.isHiddenOrHasHiddenAncestor ? nil : view
            }
            responder = next.nextResponder
        }
        return nil
    }
}

private struct MarkdownEditor: NSViewRepresentable {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.interfaceScale) private var scale
    let text: String
    let file: URL
    let root: URL
    let workspaceID: UUID
    let visible: Bool
    let mode: MarkdownMode
    let sourceInset: CGFloat
    let columnWidth: Int
    let jump: LineJump?
    let open: (URL) -> Void
    let currentText: () -> String?
    let onEdit: (String) -> Void
    let onSave: () -> Void
    let onFocus: () -> Void
    let onError: (String) -> Void
    let onMode: (MarkdownMode) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> MarkdownWebView {
        let coordinator = context.coordinator
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.setURLSchemeHandler(coordinator.assets, forURLScheme: "desk-markdown-asset")
        configuration.userContentController.addUserScript(WKUserScript(source: EditorToolStrip.webBootstrap, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        configuration.userContentController.add(coordinator, name: "markdownEditor")
        let view = MarkdownWebView(frame: .zero, configuration: configuration)
        view.underPageBackgroundColor = DeskChrome.canvasColor
        view.workspaceID = workspaceID
        view.file = file
        view.saveDocument = { [weak view, weak coordinator] in
            if let view { coordinator?.save(in: view) }
        }
        view.runShortcut = { [weak view, weak coordinator] shortcut in
            guard let view, let coordinator else { return false }
            return coordinator.runShortcut(shortcut, in: view)
        }
        view.navigationDelegate = coordinator
        view.allowsLinkPreview = false
        view.isHidden = !visible
        view.setAccessibilityIdentifier("markdown-preview")
        coordinator.load(in: view)
        return view
    }

    func updateNSView(_ view: MarkdownWebView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        if view.isHidden == visible { view.isHidden = !visible }
        coordinator.update(view, scale: scale, dark: scheme == .dark)
    }

    static func dismantleNSView(_ view: MarkdownWebView, coordinator: Coordinator) {
        coordinator.pending?.cancel()
        view.configuration.userContentController.removeScriptMessageHandler(forName: "markdownEditor")
        view.navigationDelegate = nil
        view.stopLoading()
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        var parent: MarkdownEditor
        let assets: MarkdownAssets
        var pending: Task<Void, Never>?
        private var bootstrap: URL?
        private var ready = false
        private var revision = 0
        private var appearance = Appearance(scale: 1, dark: false)
        private var rendered: Render?
        private var layout: Layout?
        private var lastJump: UUID?
        private var editorReady = false
        private var tableKey: String { "markdown.tables." + parent.file.path }

        private struct Appearance: Equatable {
            let scale: CGFloat
            let dark: Bool
        }
        private struct Render: Equatable {
            let text: String
            let appearance: Appearance
        }
        private struct Layout: Equatable {
            let mode: MarkdownMode
            let inset: CGFloat
            let columnWidth: Int
        }

        init(_ parent: MarkdownEditor) {
            self.parent = parent
            assets = MarkdownAssets(file: parent.file, root: parent.root)
        }

        func load(in view: WKWebView) {
            guard let url = Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "Markdown") else { return }
            bootstrap = url
            ready = false
            editorReady = false
            rendered = nil
            layout = nil
            lastJump = nil
            view.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        }

        func update(_ view: WKWebView, scale: CGFloat, dark: Bool) {
            appearance = Appearance(scale: scale, dark: dark)
            pending?.cancel()
            guard ready, parent.visible else { return }
            let nextLayout = Layout(mode: parent.mode, inset: parent.sourceInset.rounded(), columnWidth: parent.columnWidth)
            if layout != nextLayout {
                layout = nextLayout
                view.callAsyncJavaScript("window.updateMarkdownLayout(mode, inset, width)",
                    arguments: ["mode": nextLayout.mode.rawValue, "inset": nextLayout.inset, "width": nextLayout.columnWidth],
                    in: nil, in: .page)
            }
            let next = Render(text: parent.text, appearance: appearance)
            guard rendered != next else {
                revealHeading(in: view)
                return
            }
            pending = Task { [weak self, weak view] in
                try? await Task.sleep(for: .milliseconds(95))
                guard !Task.isCancelled, let self, let view else { return }
                if self.rendered?.text != next.text { self.revision += 1 }
                let tables = self.rendered == nil ? UserDefaults.standard.dictionary(forKey: self.tableKey) ?? [:] : [:]
                self.rendered = next
                let revision = self.revision
                view.callAsyncJavaScript("return await window.updateMarkdown(text, dark, scale, version, tables)",
                    arguments: ["text": next.text, "dark": dark, "scale": scale, "version": revision, "tables": tables],
                    in: nil, in: .page) { [weak self, weak view] result in
                        guard let self, let view, revision == self.revision, case .success = result else { return }
                        self.editorReady = true
                        self.revealHeading(in: view)
                    }
            }
        }

        private func revealHeading(in view: WKWebView) {
            guard editorReady, parent.mode != .source, let jump = parent.jump, jump.id != lastJump else { return }
            lastJump = jump.id
            view.callAsyncJavaScript("window.revealMarkdownHeading(line)",
                arguments: ["line": jump.line], in: nil, in: .page)
        }

        func runShortcut(_ shortcut: MarkdownShortcut, in view: WKWebView) -> Bool {
            guard parent.visible, editorReady else { return false }
            if let mode = MarkdownMode(rawValue: shortcut.id) {
                parent.onMode(mode)
            } else {
                guard parent.mode != .source else { return false }
                view.callAsyncJavaScript("window.runMarkdownFormat(action)", arguments: ["action": shortcut.id],
                                         in: nil, in: .page, completionHandler: nil)
            }
            return true
        }

        func save(in view: WKWebView) {
            view.callAsyncJavaScript("return window.markdownSnapshot?.()", arguments: [:], in: nil, in: .page) { [weak self] result in
                guard let self else { return }
                if case .success(let value) = result, let snapshot = value as? [String: Any] { self.receive(snapshot) }
                self.parent.onSave()
            }
        }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.frameInfo.isMainFrame, let data = message.body as? [String: Any] else { return }
            switch data["kind"] as? String {
            case "edit": receive(data)
            case "focus": if parent.visible { parent.onFocus() }
            case "math-focus":
                (message.webView as? MarkdownWebView)?.editingFormula = data["active"] as? Bool == true
            case "mode":
                if parent.visible, let name = data["mode"] as? String, let mode = MarkdownMode(rawValue: name) {
                    parent.onMode(mode)
                }
            case "table-layout":
                updateTableLayout(data)
            case "context":
                if parent.visible, parent.mode != .source, let view = message.webView,
                   let x = data["x"] as? Double, let y = data["y"] as? Double, x.isFinite, y.isFinite {
                    let point = CGPoint(x: x, y: view.isFlipped ? y : view.bounds.height - y)
                    MarkdownContextMenu(view: view, state: data).open(at: point)
                }
            case "link":
                if parent.visible, let href = data["href"] as? String { openLink(href) }
            case "error":
                if parent.visible, let error = data["message"] as? String { parent.onError(error) }
            default: break
            }
        }

        private func updateTableLayout(_ data: [String: Any]) {
            guard let updates = data["updates"] as? [String: [String: Any]], let removed = data["removed"] as? [String],
                  PropertyListSerialization.propertyList(updates, isValidFor: .binary) else { return }
            let defaults = UserDefaults.standard
            var tables = defaults.dictionary(forKey: tableKey) ?? [:]
            for id in removed { tables[id] = nil }
            for (id, layout) in updates { tables[id] = layout }
            if tables.isEmpty { defaults.removeObject(forKey: tableKey) }
            else { defaults.set(tables, forKey: tableKey) }
        }

        private func receive(_ data: [String: Any]) {
            guard data["revision"] as? Int == revision, let source = data["text"] as? String,
                  let rendered, parent.currentText() == rendered.text, rendered.text != source else { return }
            self.rendered = Render(text: source, appearance: rendered.appearance)
            parent.onEdit(source)
        }

        private func openLink(_ href: String) {
            guard let url = URL(string: href) else { return }
            if let scheme = url.scheme?.lowercased() {
                if ["https", "http", "mailto"].contains(scheme) { NSWorkspace.shared.open(url) }
            } else {
                var reference = URLComponents()
                reference.scheme = "desk-markdown-link"
                reference.host = "project"
                reference.path = "/"
                reference.queryItems = [URLQueryItem(name: "path", value: href)]
                if let url = reference.url, let local = MarkdownFile.resolve(url, document: parent.file, root: parent.root) {
                    parent.open(local)
                }
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            ready = true
            update(webView, scale: appearance.scale, dark: appearance.dark)
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { load(in: webView) }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            guard let url = action.request.url else { decisionHandler(.cancel); return }
            if action.navigationType != .linkActivated {
                decisionHandler(url == bootstrap ? .allow : .cancel)
                return
            }
            decisionHandler(.cancel)
            switch url.scheme?.lowercased() {
            case "desk-markdown-link":
                if let local = MarkdownFile.resolve(url, document: parent.file, root: parent.root) { parent.open(local) }
            case "https", "http", "mailto": NSWorkspace.shared.open(url)
            default: break
            }
        }
    }
}

@MainActor
private final class MarkdownAssets: NSObject, WKURLSchemeHandler {
    let file: URL
    let root: URL
    private var pending: [ObjectIdentifier: Task<Void, Never>] = [:]
    private static let types = [
        "png": "image/png", "jpg": "image/jpeg", "jpeg": "image/jpeg", "gif": "image/gif",
        "svg": "image/svg+xml", "webp": "image/webp", "avif": "image/avif", "bmp": "image/bmp"
    ]
    private static let maximumBytes = 24 * 1024 * 1024

    init(file: URL, root: URL) {
        self.file = file
        self.root = root
    }

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let request = task.request.url, let url = MarkdownFile.resolve(request, document: file, root: root),
              let type = Self.types[url.pathExtension.lowercased()] else {
            task.didFailWithError(CocoaError(.fileReadNoSuchFile))
            return
        }
        let key = ObjectIdentifier(task)
        let limit = Self.maximumBytes
        pending[key] = Task {
            let result = await Task.detached {
                Result { () throws -> Data in
                    let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? Int.max
                    guard size <= limit else { throw CocoaError(.fileReadTooLarge) }
                    return try Data(contentsOf: url, options: .mappedIfSafe)
                }
            }.value
            guard !Task.isCancelled else { return }
            pending[key] = nil
            switch result {
            case .success(let bytes):
                task.didReceive(URLResponse(url: request, mimeType: type, expectedContentLength: bytes.count, textEncodingName: nil))
                task.didReceive(bytes)
                task.didFinish()
            case .failure(let error):
                task.didFailWithError(error)
            }
        }
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {
        pending.removeValue(forKey: ObjectIdentifier(task))?.cancel()
    }
}
