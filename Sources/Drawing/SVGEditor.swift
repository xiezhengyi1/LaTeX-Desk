import SwiftUI
import WebKit
import UniformTypeIdentifiers

struct SVGEditor: NSViewRepresentable {
    @ObservedObject var workspace: Workspace
    let file: URL
    let fontSize: Int
    @Environment(\.interfaceScale) private var scale
    @Environment(\.colorScheme) private var scheme

    private static func resource(_ name: String, _ ext: String) -> String? {
        Bundle.main.url(forResource: name, withExtension: ext, subdirectory: "SVGEditor")
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) }
    }
    private static let shell = resource("editor", "html")
    private static let script: String? = {
        let names = ["canvas", "objects", "connectors", "labels", "gestures", "editor", "layers", "inspector", "menus"]
        let parts = names.compactMap { resource($0, "js") }
        guard parts.count == names.count else { return nil }
        return "(() => {\n\"use strict\";\n" + parts.joined(separator: "\n") + "\n})();"
    }()

    func makeCoordinator() -> Coordinator { Coordinator(workspace: workspace, file: file) }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        let bridge = config.userContentController
        bridge.add(context.coordinator, contentWorld: .defaultClient, name: "svgEditor")
        if let script = Self.script {
            bridge.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentEnd,
                                              forMainFrameOnly: true, in: .defaultClient))
        }
        let view = WKWebView(frame: .zero, configuration: config)
        context.coordinator.web = view
        view.navigationDelegate = context.coordinator
        view.loadHTMLString(Self.shell ?? "<p>无法加载 SVG 编辑器。</p>", baseURL: nil)
        return view
    }

    func updateNSView(_ view: WKWebView, context: Context) {
        let bridge = context.coordinator
        bridge.appearance = Appearance(scale: scale, size: fontSize, dark: scheme == .dark)
        if let current = workspace.sources[file]?.text { bridge.update(current) }
    }

    static func dismantleNSView(_ view: WKWebView, coordinator: Coordinator) {
        view.configuration.userContentController.removeScriptMessageHandler(forName: "svgEditor", contentWorld: .defaultClient)
        view.navigationDelegate = nil
        view.stopLoading()
    }

    struct Appearance: Equatable {
        let scale: CGFloat
        let size: Int
        let dark: Bool
    }

    @MainActor final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        let workspace: Workspace
        let file: URL
        weak var web: WKWebView?
        var appearance = Appearance(scale: 1, size: 14, dark: false)
        private var sentAppearance: Appearance?
        private var sentFigurePath: String?
        private var buffer: String?
        private var revision = 0
        private var ready = false

        init(workspace: Workspace, file: URL) { self.workspace = workspace; self.file = file }

        func update(_ text: String) {
            guard ready, let web else { return }
            if appearance != sentAppearance {
                sentAppearance = appearance
                web.callAsyncJavaScript("svgDesk.appearance(scale, size, dark)", arguments: [
                    "scale": appearance.scale, "size": appearance.size, "dark": appearance.dark
                ], in: nil, in: .defaultClient, completionHandler: nil)
            }
            let figurePath = workspace.figureLinks[workspace.relativePath(file)]?.pdf ?? ""
            if figurePath != sentFigurePath {
                sentFigurePath = figurePath
                invoke("svgDesk.setFigurePath(value)", value: figurePath)
            }
            if buffer != text {
                revision += 1
                buffer = text
                web.callAsyncJavaScript("svgDesk.load(source, version)", arguments: ["source": text, "version": revision],
                                        in: nil, in: .defaultClient, completionHandler: nil)
            }
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.frameInfo.isMainFrame, let data = message.body as? [String: Any],
                  let current = workspace.sources[file]?.text else { return }
            switch data["kind"] as? String {
            case "ready":
                ready = true
                buffer = nil
                sentAppearance = nil
                sentFigurePath = nil
                update(current)
            case "edit":
                guard data["version"] as? Int == revision, current == buffer else { update(current); return }
                guard let value = data["source"] as? String, current != value else { return }
                buffer = value
                workspace.change(value, in: file)
            case "copyArtwork":
                if let text = data["source"] as? String {
                    let board = NSPasteboard.general
                    board.clearContents()
                    board.setString(text, forType: NSPasteboard.PasteboardType("public.svg-image"))
                    board.setString(text, forType: .string)
                }
            case "pasteArtwork":
                let board = NSPasteboard.general
                if let text = board.string(forType: NSPasteboard.PasteboardType("public.svg-image")) ?? board.string(forType: .string) {
                    invoke("svgDesk.paste(value)", value: text)
                }
            case "importImage": importImage()
            case "importVector": importVector()
            case "linkFigure": chooseFigurePDF()
            case "unlinkFigure":
                workspace.unlinkFigure(file)
                update(current)
            case "copyFigureReference":
                do {
                    let reference = try workspace.figureReference(for: file)
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(reference, forType: .string)
                    workspace.status = "已复制 LaTeX 插图引用"
                } catch { workspace.alert = error.localizedDescription }
            case "exportArtwork":
                if let text = data["source"] as? String, let format = data["format"] as? String {
                    if let type = ArtworkFormat(rawValue: format) { export(text, format: type) }
                }
            case "save":
                workspace.saveAndCompile()
            default: break
            }
        }

        private func invoke(_ script: String, value: String) {
            web?.callAsyncJavaScript(script, arguments: ["value":value], in: nil, in: .defaultClient, completionHandler: nil)
        }

        private func chooseFigurePDF() {
            guard let window = web?.window else { return }
            let panel = NSSavePanel()
            panel.title = "关联论文使用的插图 PDF"
            panel.message = "请选择项目中的 PDF 位置。此后编译论文时，LaTeX Desk 会先把这张 SVG 的修改写入该 PDF。"
            panel.prompt = "关联"
            panel.allowedContentTypes = [.pdf]
            let target = workspace.figurePDF(for: file) ?? file.deletingPathExtension().appendingPathExtension("pdf")
            panel.directoryURL = target.deletingLastPathComponent()
            panel.nameFieldStringValue = target.lastPathComponent
            panel.beginSheetModal(for: window) { [weak self] result in
                guard let self, result == .OK, let url = panel.url, self.workspace.selected == self.file else { return }
                do {
                    try self.workspace.linkFigure(self.file, to: url)
                    self.workspace.saveAndCompile()
                } catch { self.workspace.alert = error.localizedDescription }
            }
        }

        private func importVector() {
            guard let window = web?.window else { return }
            let panel = NSOpenPanel()
            panel.allowedContentTypes = [.svg]
            panel.beginSheetModal(for: window) { [weak self] result in
                guard result == .OK, let self, let url = panel.url else { return }
                do {
                    let markup = try String(contentsOf: url, encoding: .utf8)
                    self.web?.callAsyncJavaScript("svgDesk.vector(markup,name)", arguments: [
                        "markup": markup, "name": url.deletingPathExtension().lastPathComponent
                    ], in: nil, in: .defaultClient, completionHandler: nil)
                } catch { self.workspace.alert = error.localizedDescription }
            }
        }

        private func importImage() {
            guard let window = web?.window else { return }
            let panel = NSOpenPanel()
            panel.allowedContentTypes = [.png, .jpeg, .gif, .webP]
            panel.beginSheetModal(for: window) { [weak self] result in
                guard result == .OK, let self, let url = panel.url else { return }
                do {
                    let bytes = try Data(contentsOf: url)
                    guard let mime = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType else { return }
                    self.invoke("return await svgDesk.image(value)", value: "data:" + mime + ";base64," + bytes.base64EncodedString())
                } catch { self.workspace.alert = error.localizedDescription }
            }
        }

        enum ArtworkFormat: String {
            case svg, png, pdf
            var contentType: UTType {
                switch self { case .svg: return .svg; case .png: return .png; case .pdf: return .pdf }
            }
        }
        static func exportData(_ source: String, format: ArtworkFormat) async throws -> Data {
            let data = Data(source.utf8)
            guard format != .svg else { return data }
            let pdf = try await SVGPrintRenderer.pdf(source)
            if format == .pdf { return pdf }
            guard let provider = CGDataProvider(data: pdf as CFData), let doc = CGPDFDocument(provider),
                  let page = doc.page(at: 1) else { throw CocoaError(.fileReadCorruptFile) }
            let bounds = page.getBoxRect(.mediaBox)
            let scale = min(2, 8192 / max(bounds.width, bounds.height))
            let width = max(1, Int((bounds.width * scale).rounded()))
            let height = max(1, Int((bounds.height * scale).rounded()))
            guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
                let context = NSGraphicsContext(bitmapImageRep: bitmap) else { throw CocoaError(.fileWriteUnknown) }
            let graphics = context.cgContext
            graphics.scaleBy(x: CGFloat(width) / bounds.width, y: CGFloat(height) / bounds.height)
            graphics.translateBy(x: -bounds.minX, y: -bounds.minY)
            graphics.drawPDFPage(page)
            guard let bytes = bitmap.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
            return bytes
        }

        private func export(_ source: String, format: ArtworkFormat) {
            guard let window = web?.window else { return }
            let panel = NSSavePanel()
            panel.allowedContentTypes = [format.contentType]
            panel.directoryURL = file.deletingLastPathComponent()
            panel.nameFieldStringValue = file.deletingPathExtension().lastPathComponent + (format == .svg ? " 副本.svg" : "." + format.rawValue)
            panel.beginSheetModal(for: window) { [weak self] result in
                guard result == .OK, let self, let url = panel.url else { return }
                Task { @MainActor in
                    do {
                        if url.standardizedFileURL == self.file { _ = self.workspace.saveAll(); return }
                        let data = try await Self.exportData(source, format: format)
                        try data.write(to: url, options: .atomic)
                    } catch { self.workspace.alert = error.localizedDescription }
                }
            }
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            let url = action.request.url?.absoluteString
            decisionHandler(action.navigationType == .other && (url == "about:blank" || url == "about:srcdoc") ? .allow : .cancel)
        }
    }
}
