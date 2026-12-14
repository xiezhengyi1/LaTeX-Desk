import PDFKit

/// A point on the paper, expressed relative to the upper edge of the visible scroll area.
struct PDFViewport {
    let page: PDFPage
    let index: Int
    let point: CGPoint
    let zoom: CGFloat
    private let cursorOffset: CGPoint?

    init?(_ view: PDFView, around location: CGPoint? = nil) {
        guard let document = view.document, let clip = view.documentView?.enclosingScrollView?.contentView,
              view.scaleFactor.isFinite, view.scaleFactor > 0 else { return nil }
        let upper = location ?? view.convert(Self.reference(in: clip), from: clip)
        guard let page = view.page(for: upper, nearest: true) else { return nil }
        cursorOffset = location.map {
            let local = clip.convert($0, from: view)
            return CGPoint(x: local.x - clip.bounds.minX, y: local.y - clip.bounds.minY)
        }
        self.page = page
        index = document.index(for:page)
        point = view.convert(upper,to:page)
        zoom = view.scaleFactor
    }
    private static func reference(in clip: NSClipView) -> CGPoint {
        CGPoint(x:clip.bounds.midX, y:clip.isFlipped ? clip.bounds.minY+1 : clip.bounds.maxY-1)
    }
    func restore(in view: PDFView, fallbackIndex: Int? = nil, atScale scale: CGFloat? = nil) {
        guard let doc = view.document, doc.pageCount > 0,
              let scroll = view.documentView?.enclosingScrollView else { return }
        let newScale = scale ?? zoom
        if abs(newScale - view.scaleFactor) > 0.0001 { view.scaleFactor = newScale }
        let retained = page.document === doc && doc.index(for: page) < doc.pageCount
        guard let anchor = retained ? page : doc.page(at:min(max(0,fallbackIndex ?? index),doc.pageCount-1)) else { return }
        let clip = scroll.contentView
        let actual = clip.convert(view.convert(point,from:anchor),from:view)
        let upper = cursorOffset.map { CGPoint(x: clip.bounds.minX + $0.x, y: clip.bounds.minY + $0.y) }
            ?? Self.reference(in: clip)
        let proposed = clip.bounds.offsetBy(dx:actual.x-upper.x,dy:actual.y-upper.y)
        let bounds = clip.constrainBoundsRect(proposed)
        if abs(bounds.minX-clip.bounds.minX) > 0.25 || abs(bounds.minY-clip.bounds.minY) > 0.25 {
            clip.scroll(to:bounds.origin)
            scroll.reflectScrolledClipView(clip)
        }
    }
}
