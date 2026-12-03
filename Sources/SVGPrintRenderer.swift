import AppKit
import WebKit
import PDFKit

/// Print from the same SVG engine as the canvas. A separate view leaves the zoom,
/// selection handles and inspector out of the exported page.
@MainActor
final class SVGPrintRenderer: NSObject, WKNavigationDelegate {
    private var navigation: CheckedContinuation<Void, Error>?
    private let view: WKWebView

    private init(size: CGSize) {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        view = WKWebView(frame: CGRect(origin: .zero, size: size), configuration: config)
        super.init()
        view.navigationDelegate = self
    }

    static func pdf(_ source: String) async throws -> Data {
        guard let size = NSImage(data: Data(source.utf8))?.size,
              size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else {
            throw ProjectFileActions.error("无法读取这张 SVG 的画布尺寸。")
        }
        let viewport = CGSize(width: ceil(size.width), height: ceil(size.height))
        let renderer = SVGPrintRenderer(size: viewport)
        return try await renderer.render(source, size: size, viewport: viewport)
    }

    private func render(_ source: String, size: CGSize, viewport: CGSize) async throws -> Data {
        let shell = """
        <!doctype html><meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; img-src data:; font-src data:; base-uri 'none'; form-action 'none'">
        <style>html,body{margin:0;padding:0;overflow:hidden}body>svg{display:block}</style><body></body>
        """
        try await withCheckedThrowingContinuation { (ready: CheckedContinuation<Void, Error>) in
            navigation = ready
            view.loadHTMLString(shell, baseURL: nil)
        }
        _ = try await view.callAsyncJavaScript("""
            const xml = new DOMParser().parseFromString(source, "image/svg+xml");
            if (xml.documentElement.localName !== "svg" || xml.querySelector("parsererror")) throw Error("SVG 语法错误");
            const svg = document.importNode(xml.documentElement, true);
            svg.style.setProperty("width", width + "px", "important");
            svg.style.setProperty("height", height + "px", "important");
            // A redundant viewBox can introduce fractional rescaling when WebKit
            // rounds the CSS viewport to its nearest layout unit.
            const box = svg.getAttribute("viewBox")?.trim().split(/[ ,\\s]+/).map(Number);
            if (box?.length === 4 && box[0] === 0 && box[1] === 0 && box[2] === width && box[3] === height)
                svg.removeAttribute("viewBox");
            document.body.replaceChildren(svg);
            svg.getBoundingClientRect();
            await Promise.all([...svg.querySelectorAll("image")].map(async el => {
                const href = el.href.baseVal;
                if (href.startsWith("data:")) { const img = new Image(); img.src = href; await img.decode().catch(() => {}); }
            }));
            await document.fonts.ready;
            return true;
            """, arguments: ["source": source, "width": size.width, "height": size.height], in: nil, contentWorld: .defaultClient)
        let config = WKPDFConfiguration()
        config.rect = CGRect(origin: .zero, size: viewport)
        config.allowTransparentBackground = true
        let data = try await view.pdf(configuration: config)
        guard size != viewport else { return data }
        // WebKit rounds the capture rectangle to whole points. Crop the excess
        // at the right and bottom without scaling the drawing or its fonts.
        guard let doc = PDFDocument(data: data), let page = doc.page(at: 0) else { throw CocoaError(.fileReadCorruptFile) }
        let top = page.bounds(for: .mediaBox).maxY
        let bounds = CGRect(origin: CGPoint(x: 0, y: top - size.height), size: size)
        page.setBounds(bounds, for: .mediaBox)
        page.setBounds(bounds, for: .cropBox)
        guard let cropped = doc.dataRepresentation() else { throw CocoaError(.fileWriteUnknown) }
        return cropped
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        self.navigation?.resume()
        self.navigation = nil
    }

    private func fail(_ error: Error) {
        navigation?.resume(throwing: error)
        navigation = nil
    }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { fail(error) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { fail(error) }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { fail(CocoaError(.coderReadCorrupt)) }
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        decisionHandler(action.navigationType == .other && action.request.url?.absoluteString == "about:blank" ? .allow : .cancel)
    }
}
