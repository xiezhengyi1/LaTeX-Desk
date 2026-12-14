import AppKit
import PDFKit

/// Page-space footprints for raster images and embedded vector figures.
private final class ImageFootprints {
    var transform: CGAffineTransform
    var stack: [CGAffineTransform] = []
    var images: [CGPath] = []
    var figures: [CGPath] = []
    var paintsPaths = false
    let pageBounds: CGRect?
    let depth: Int
    init(_ transform: CGAffineTransform = .identity, pageBounds: CGRect? = nil, depth: Int = 0) {
        self.transform = transform
        self.pageBounds = pageBounds
        self.depth = depth
    }

    private static func state(_ pointer: UnsafeMutableRawPointer?) -> ImageFootprints {
        Unmanaged<ImageFootprints>.fromOpaque(pointer!).takeUnretainedValue()
    }

    private static let operators: CGPDFOperatorTableRef = {
        let table = CGPDFOperatorTableCreate()!
        CGPDFOperatorTableSetCallback(table, "q") { _, p in let s = state(p); s.stack.append(s.transform) }
        CGPDFOperatorTableSetCallback(table, "Q") { _, p in let s = state(p); if let saved = s.stack.popLast() { s.transform = saved } }
        CGPDFOperatorTableSetCallback(table, "cm") { scanner, p in
            var n = Array(repeating: CGFloat(0), count: 6)
            for i in n.indices.reversed() { guard CGPDFScannerPopNumber(scanner, &n[i]) else { return } }
            let s = state(p)
            s.transform = CGAffineTransform(a: n[0], b: n[1], c: n[2], d: n[3], tx: n[4], ty: n[5]).concatenating(s.transform)
        }
        CGPDFOperatorTableSetCallback(table, "BI") { _, p in state(p).addImage() }
        for name in ["S", "s", "f", "F", "f*", "B", "B*", "b", "b*", "sh"] {
            CGPDFOperatorTableSetCallback(table, name) { _, p in state(p).paintsPaths = true }
        }
        CGPDFOperatorTableSetCallback(table, "Do") { scanner, p in
            var name: UnsafePointer<CChar>?
            var stream: CGPDFStreamRef?
            let content = CGPDFScannerGetContentStream(scanner)
            guard CGPDFScannerPopName(scanner, &name), let name,
                  let obj = CGPDFContentStreamGetResource(content, "XObject", name),
                  CGPDFObjectGetValue(obj, .stream, &stream), let stream,
                  let dict = CGPDFStreamGetDictionary(stream) else { return }
            var kind: UnsafePointer<CChar>?
            guard CGPDFDictionaryGetName(dict, "Subtype", &kind), let kind else { return }
            let s = state(p)
            switch String(cString: kind) {
            case "Image": s.addImage()
            case "Form" where s.depth < 32: s.scanForm(stream, dictionary: dict, parent: content)
            default: break
            }
        }
        return table
    }()

    private func scanForm(_ stream: CGPDFStreamRef, dictionary: CGPDFDictionaryRef, parent: CGPDFContentStreamRef) {
        var matrix = CGAffineTransform.identity
        if let n = Self.numbers(in: dictionary, key: "Matrix", count: 6) {
            matrix = CGAffineTransform(a: n[0], b: n[1], c: n[2], d: n[3], tx: n[4], ty: n[5])
        }
        var resources: CGPDFDictionaryRef?
        CGPDFDictionaryGetDictionary(dictionary, "Resources", &resources)
        let nested = CGPDFContentStreamCreateWithStream(stream, resources ?? dictionary, parent)
        defer { CGPDFContentStreamRelease(nested) }
        let child = ImageFootprints(matrix.concatenating(transform), pageBounds: pageBounds, depth: depth + 1)
        child.scan(nested)
        images.append(contentsOf: child.images)

        // A full-page form can wrap ordinary body text. Preserve its embedded figures separately.
        if let pageBounds, child.paintsPaths,
           let n = Self.numbers(in: dictionary, key: "BBox", count: 4), n[0] < n[2], n[1] < n[3] {
            let box = CGRect(x: n[0], y: n[1], width: n[2] - n[0], height: n[3] - n[1])
            var transform = child.transform
            let figure = CGPath(rect: box, transform: &transform)
            let bounds = figure.boundingBoxOfPath
            if bounds.width < 0.95 * pageBounds.width || bounds.height < 0.95 * pageBounds.height {
                figures.append(figure)
                return
            }
        }
        figures.append(contentsOf: child.figures)
    }

    private static func numbers(in dictionary: CGPDFDictionaryRef, key: String, count: Int) -> [CGFloat]? {
        var array: CGPDFArrayRef?
        guard CGPDFDictionaryGetArray(dictionary, key, &array), let array else { return nil }
        var result = Array(repeating: CGFloat(0), count: count)
        for i in result.indices {
            guard CGPDFArrayGetNumber(array, i, &result[i]) else { return nil }
        }
        return result
    }

    private func addImage() {
        var t = transform
        images.append(CGPath(rect: CGRect(x: 0, y: 0, width: 1, height: 1), transform: &t))
    }

    func scan(_ content: CGPDFContentStreamRef) {
        let scanner = CGPDFScannerCreate(content, Self.operators, Unmanaged.passUnretained(self).toOpaque())
        defer { CGPDFScannerRelease(scanner) }
        CGPDFScannerScan(scanner)
    }
}

func pageImagePaths(_ page: PDFPage, includingVectorFigures: Bool = false) -> [CGPath] {
    guard let ref = page.pageRef else { return [] }
    let footprints = ImageFootprints(pageBounds: includingVectorFigures ? ref.getBoxRect(.cropBox) : nil)
    let stream = CGPDFContentStreamCreateWithPage(ref)
    defer { CGPDFContentStreamRelease(stream) }
    footprints.scan(stream)
    return footprints.images + footprints.figures
}

private final class NightPage {
    let images: [CGPath]
    let lines: [CGRect]
    init(_ page: PDFPage) {
        images = pageImagePaths(page, includingVectorFigures: true)
        let length = page.numberOfCharacters
        lines = length > 0 ? page.selection(for: NSRange(location: 0, length: length))?
            .selectionsByLine().map { $0.bounds(for: page) } ?? [] : []
    }
}

private final class PDFSelectionBackground: NSView {
    private weak var pdf: DeskPDFView?
    private weak var page: PDFPage?

    init(pdf: DeskPDFView, page: PDFPage) {
        self.pdf = pdf
        self.page = page
        super.init(frame: .zero)
        wantsLayer = true
        // Lighten the paper under the selection without dimming the text above it.
        layer?.compositingFilter = "lightenBlendMode"
    }

    required init?(coder: NSCoder) { nil }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        NSGraphicsContext.current?.cgContext.clear(dirtyRect)
        guard let pdf, pdf.nightPaper, let page, let selection = pdf.currentSelection else { return }
        let count = selection.numberOfTextRanges(on: page)
        guard count > 0 else { return }

        var tint = NSColor.controlAccentColor
        NSAppearance(named: .aqua)?.performAsCurrentDrawingAppearance {
            tint = NSColor.selectedTextBackgroundColor.usingColorSpace(.sRGB) ?? tint
        }
        (tint.blended(withFraction: 0.70, of: .black) ?? tint).setFill()
        for index in 0..<count {
            let range = selection.range(at: index, on: page)
            guard range.location != NSNotFound, range.length > 0,
                  let lines = page.selection(for: range)?.selectionsByLine() else { continue }
            for line in lines {
                let rect = convert(pdf.convert(line.bounds(for: page), from: page), from: pdf)
                if rect.intersects(dirtyRect) { NSBezierPath.fill(rect) }
            }
        }
    }
}

/// Render only the on-screen PDF tiles. Annotations, selections and exported pages stay native.
class DeskPDFView: PDFView, PDFPageOverlayViewProvider {
    private var viewportMonitor: Any?
    private(set) var changingZoom = false
    private let selectionBackgrounds = NSHashTable<NSView>.weakObjects()

    override init(frame: NSRect) {
        super.init(frame: frame)
        pageOverlayViewProvider = self
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        pageOverlayViewProvider = self
    }

    func pdfView(_ view: PDFView, overlayViewFor page: PDFPage) -> NSView? {
        let background = PDFSelectionBackground(pdf: self, page: page)
        selectionBackgrounds.add(background)
        return background
    }

    func pdfView(_ view: PDFView, willDisplayOverlayView overlayView: NSView, for page: PDFPage) {
        overlayView.needsDisplay = true
    }

    @objc private func redrawSelectionBackgrounds() {
        for view in selectionBackgrounds.allObjects { view.needsDisplay = true }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        let center = NotificationCenter.default
        center.removeObserver(self, name: .PDFViewSelectionChanged, object: self)
        center.removeObserver(self, name: NSColor.systemColorsDidChangeNotification, object: nil)
        if let viewportMonitor { NSEvent.removeMonitor(viewportMonitor); self.viewportMonitor = nil }
        guard window != nil else { return }
        center.addObserver(self, selector: #selector(redrawSelectionBackgrounds), name: .PDFViewSelectionChanged, object: self)
        center.addObserver(self, selector: #selector(redrawSelectionBackgrounds), name: NSColor.systemColorsDidChangeNotification, object: nil)
        viewportMonitor = NSEvent.addLocalMonitorForEvents(matching: [.magnify, .scrollWheel]) { [weak self] event in
            guard let self, self.document != nil, !self.isHiddenOrHasHiddenAncestor,
                  let window = self.window, let location = event.scrollLocation(in: window),
                  let root = window.contentView else { return event }
            let hitPoint = root.superview?.convert(location, from: nil) ?? location
            guard let hit = root.hitTest(hitPoint), hit === self || hit.isDescendant(of: self),
                  !(hit is NSScroller) else { return event }

            if let scroll = self.documentView?.enclosingScrollView,
               let offset = event.shiftedHorizontalOffset(lineStep: scroll.horizontalLineScroll) {
                scroll.scrollHorizontally(by: offset)
                return nil
            }

            let factor: CGFloat
            if event.type == .magnify {
                factor = 1 + event.magnification
            } else {
                let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
                guard modifiers == .command, event.scrollingDeltaY != 0 else { return event }
                let scale: CGFloat = event.hasPreciseScrollingDeltas ? 0.003 : 0.028
                factor = exp(max(-0.08, min(0.08, event.scrollingDeltaY * scale)))
            }
            self.changeZoom(by: factor, around: self.convert(location, from: nil))
            return nil
        }
    }

    override func zoomIn(_ sender: Any?) { changeZoom(by: sqrt(2)) }
    override func zoomOut(_ sender: Any?) { changeZoom(by: 1 / sqrt(2)) }

    func willChangeZoom() {}

    func changeZoom(by factor: CGFloat, around point: CGPoint? = nil) {
        let previous = scaleFactor
        guard document != nil, factor.isFinite, factor > 0, factor != 1, previous.isFinite, previous > 0 else { return }
        let minimum = min(0.1, previous)
        let maximum = max(8, previous)
        let requested = min(maximum, max(minimum, previous * factor))
        guard abs(requested - previous) > 0.0001 else { return }
        let viewport = PDFViewport(self, around: point)
        willChangeZoom()
        changingZoom = true
        defer { changingZoom = false }
        if autoScales { autoScales = false }
        if minScaleFactor != minimum { minScaleFactor = minimum }
        if maxScaleFactor != maximum { maxScaleFactor = maximum }
        if let viewport { viewport.restore(in: self, atScale: requested) }
        else { scaleFactor = requested }
    }

    private let cache: NSCache<PDFPage, NightPage> = {
        let cache = NSCache<PDFPage, NightPage>()
        cache.countLimit = 64
        return cache
    }()
    var nightPaper = false {
        didSet {
            guard oldValue != nightPaper else { return }
            redrawTiles()
            redrawSelectionBackgrounds()
        }
    }

    func redrawTiles() {
        // PDFKit keeps its page tiles below the enclosing PDFView.
        func invalidate(_ view: NSView) {
            view.needsDisplay = true
            view.layer?.setNeedsDisplay()
            view.subviews.forEach(invalidate)
        }
        if let documentView { invalidate(documentView) }
        needsDisplay = true
    }

    override func draw(_ page: PDFPage, to context: CGContext) {
        if nightPaper {
            context.saveGState()
            context.setFillColor(gray: 1, alpha: 1)
            context.fill(context.boundingBoxOfClipPath)
            context.restoreGState()
        }
        super.draw(page, to: context)
        guard nightPaper, let ref = page.pageRef else { return }
        let info: NightPage
        if let cached = cache.object(forKey: page) { info = cached }
        else { info = NightPage(page); cache.setObject(info, forKey: page) }
        context.saveGState()
        defer { context.restoreGState() }
        page.transform(context, for: displayBox)
        let pageBox = page.bounds(for: displayBox)
        let tile = context.boundingBoxOfClipPath.intersection(pageBox)
        guard !tile.isEmpty, !tile.isNull else { return }
        let images = info.images.filter { $0.boundingBoxOfPath.intersects(tile) }
        let lines = info.lines.filter { line in
            line.intersects(tile) && !images.contains { $0.boundingBoxOfPath.intersects(line) }
        }
        if !lines.isEmpty {
            context.saveGState()
            context.clip(to: lines)
            context.setBlendMode(.darken)
            context.setAlpha(0.60)
            context.translateBy(x: 0.16, y: 0)
            context.drawPDFPage(ref)
            context.restoreGState()
        }
        // Cut each image out of the inversion mask. Overlapping image masks stay transparent.
        context.setBlendMode(.difference)
        context.beginTransparencyLayer(in: tile, auxiliaryInfo: nil)
        context.setFillColor(gray: 0.94, alpha: 1)
        context.fill(tile)
        context.setBlendMode(.clear)
        for image in images {
            context.addPath(image)
            context.fillPath()
        }
        context.endTransparencyLayer()
    }
}
