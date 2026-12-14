import AppKit
import WebKit

final class SVGCanvasWebView: WKWebView {
    var wheelBounds: CGRect = .null
    private var wheelMonitor: Any?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        removeWheelMonitor()
        guard window != nil else { return }
        wheelMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            guard let self, self.panFromWheel(event) else { return event }
            return nil
        }
    }

    func removeWheelMonitor() {
        if let wheelMonitor {
            NSEvent.removeMonitor(wheelMonitor)
            self.wheelMonitor = nil
        }
    }

    private func panFromWheel(_ event: NSEvent) -> Bool {
        guard let distance = event.shiftedHorizontalOffset(lineStep: 16),
              !wheelBounds.isEmpty, !isHiddenOrHasHiddenAncestor,
              let window, let location = event.scrollLocation(in: window),
              let root = window.contentView else { return false }
        let hitPoint = root.superview?.convert(location, from: nil) ?? location
        guard let hit = root.hitTest(hitPoint), hit === self || hit.isDescendant(of: self) else { return false }
        let point = convert(location, from: nil)
        let x = point.x - bounds.minX
        let y = isFlipped ? point.y - bounds.minY : bounds.maxY - point.y
        guard wheelBounds.contains(CGPoint(x: x, y: y)) else { return false }
        callAsyncJavaScript("svgDesk.panFromWheel(distance, x, y)", arguments: ["distance": distance, "x": x, "y": y],
                            in: nil, in: .defaultClient, completionHandler: nil)
        return true
    }
}
