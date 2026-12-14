import AppKit
import PDFKit
import UniformTypeIdentifiers
import WebKit

@MainActor
enum MarkdownExporter {
    enum Format {
        case pdf, word
        var type: UTType { self == .pdf ? .pdf : UTType(filenameExtension: "docx")! }
        var name: String { self == .pdf ? "PDF" : "Word" }
    }

    static func present(_ format: Format, file: URL, root: URL, text: String, in window: NSWindow,
                        finished: @escaping (Result<URL, Error>) -> Void) {
        let panel = NSSavePanel()
        panel.title = "导出 Markdown 为 " + format.name
        panel.allowedContentTypes = [format.type]
        panel.directoryURL = file.deletingLastPathComponent()
        panel.nameFieldStringValue = file.deletingPathExtension().lastPathComponent
        panel.beginSheetModal(for: window) { result in
            guard result == .OK, let destination = panel.url else { return }
            Task { @MainActor in
                do {
                    try await export(format, file: file, root: root, text: text, to: destination)
                    finished(.success(destination))
                } catch { finished(.failure(error)) }
            }
        }
    }

    static func export(_ format: Format, file: URL, root: URL, text: String, to destination: URL) async throws {
        guard let entry = Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "Markdown") else {
            throw ProjectFileActions.error("应用缺少 Markdown 导出组件。")
        }
        let page = CGRect(x: 0, y: 0, width: 595, height: 842)
        let content = page.insetBy(dx: 42, dy: 42)
        let renderer = Renderer(width: content.width, height: content.height)
        try await renderer.open(entry)
        let references = try await renderer.run("return window.markdownExportImages(text)",
                                                arguments: ["text": text]) as? [String] ?? []
        let assets = await Task.detached { readImages(references, file: file, root: root) }.value
        let arguments: [String: Any] = ["text": text, "assets": assets, "height": content.height]
        let data: Data
        switch format {
        case .word:
            guard let encoded = try await renderer.run("return await window.markdownExportWord(text, assets)",
                                                        arguments: arguments) as? String,
                  let document = Data(base64Encoded: encoded), !document.isEmpty else {
                throw ProjectFileActions.error("无法生成 Word 文档。")
            }
            data = document
        case .pdf:
            guard let pages = try await renderer.run("return await window.markdownExportPDF(text, assets, height)",
                                                      arguments: arguments) as? [[String: Double]], !pages.isEmpty else {
                throw ProjectFileActions.error("无法排版 Markdown 文档。")
            }
            data = try await renderer.pdf(page: page, content: content, slices: pages)
        }
        try data.write(to: destination, options: .atomic)
    }

    nonisolated private static func readImages(_ references: [String], file: URL, root: URL) -> [String: String] {
        var data: [String: String] = [:]
        for path in references {
            if let (url, mime) = resolveImage(path, file: file, root: root),
               let bytes = try? Data(contentsOf: url, options: .mappedIfSafe) {
                data[path] = "data:\(mime);base64," + bytes.base64EncodedString()
            }
        }
        return data
    }

    nonisolated private static func resolveImage(_ path: String, file: URL, root: URL) -> (URL, String)? {
        var reference = URLComponents()
        reference.scheme = "desk-markdown-asset"
        reference.host = "project"
        reference.path = "/"
        reference.queryItems = [URLQueryItem(name: "path", value: path)]
        guard let encoded = reference.url, let url = MarkdownFile.resolve(encoded, document: file, root: root),
              let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 24 * 1024 * 1024,
              let type = UTType(filenameExtension: url.pathExtension), type.conforms(to: .image),
              let mime = type.preferredMIMEType else { return nil }
        return (url, mime)
    }

    private final class Renderer: NSObject, WKNavigationDelegate {
        let web: WKWebView
        private var loading: CheckedContinuation<Void, Error>?

        init(width: CGFloat, height: CGFloat) {
            let config = WKWebViewConfiguration()
            config.websiteDataStore = .nonPersistent()
            web = WKWebView(frame: CGRect(x: 0, y: 0, width: width, height: height), configuration: config)
            super.init()
            web.navigationDelegate = self
        }

        func open(_ entry: URL) async throws {
            try await withCheckedThrowingContinuation { next in
                loading = next
                if web.loadFileURL(entry, allowingReadAccessTo: entry.deletingLastPathComponent()) == nil {
                    finish(ProjectFileActions.error("无法载入 Markdown 导出组件。"))
                }
            }
        }

        func run(_ script: String, arguments: [String: Any]) async throws -> Any? {
            try await web.callAsyncJavaScript(script, arguments: arguments, in: nil, contentWorld: .page)
        }

        func pdf(page: CGRect, content: CGRect, slices: [[String: Double]]) async throws -> Data {
            let result = NSMutableData()
            guard let consumer = CGDataConsumer(data: result as CFMutableData),
                  let graphics = CGContext(consumer: consumer, mediaBox: nil, nil) else {
                throw ProjectFileActions.error("无法创建 PDF。")
            }
            var mediaBox = page
            let box = withUnsafeBytes(of: &mediaBox) { Data($0) }
            for slice in slices {
                guard let top = slice["top"], let height = slice["height"], top.isFinite, height.isFinite,
                      height > 0, height <= content.height else { throw ProjectFileActions.error("PDF 页面尺寸无效。") }
                let options = WKPDFConfiguration()
                options.rect = CGRect(x: 0, y: top, width: content.width, height: height)
                let bytes = try await web.pdf(configuration: options)
                guard let provider = CGDataProvider(data: bytes as CFData), let document = CGPDFDocument(provider),
                      let source = document.page(at: 1) else { throw ProjectFileActions.error("无法生成 PDF 页面。") }
                graphics.beginPDFPage([kCGPDFContextMediaBox as String: box] as CFDictionary)
                graphics.saveGState()
                graphics.translateBy(x: content.minX, y: content.maxY - height)
                graphics.clip(to: CGRect(x: 0, y: 0, width: content.width, height: height))
                graphics.drawPDFPage(source)
                graphics.restoreGState()
                graphics.endPDFPage()
            }
            graphics.closePDF()
            return result as Data
        }

        private func finish(_ error: Error? = nil) {
            let continuation = loading
            loading = nil
            if let error { continuation?.resume(throwing: error) }
            else { continuation?.resume() }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finish() }
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { finish(error) }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { finish(error) }
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            finish(ProjectFileActions.error("Markdown 导出进程已退出。"))
        }
    }
}
