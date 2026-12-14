import AppKit

extension NSEvent {
    func shiftedHorizontalOffset(lineStep: CGFloat) -> CGFloat? {
        guard type == .scrollWheel,
              modifierFlags.intersection([.shift, .command, .option, .control]) == .shift else { return nil }
        // AppKit can report Shift-wheel on either axis, depending on the input device.
        let dominant = abs(scrollingDeltaX) > abs(scrollingDeltaY) ? scrollingDeltaX : scrollingDeltaY
        guard dominant.isFinite, dominant != 0 else { return nil }
        return -dominant * (hasPreciseScrollingDeltas ? 1 : max(1, lineStep))
    }

    func scrollLocation(in window: NSWindow) -> NSPoint? {
        guard (self.window ?? NSApp.keyWindow) === window else { return nil }
        return self.window == nil ? window.convertPoint(fromScreen: locationInWindow) : locationInWindow
    }
}

extension NSScrollView {
    @discardableResult
    func scrollHorizontally(by offset: CGFloat) -> Bool {
        let clip = contentView
        let bounds = clip.bounds
        let unitsPerPoint = clip.convert(NSSize(width: 1, height: 0), from: nil).width
        let x = clip.constrainBoundsRect(bounds.offsetBy(dx: offset * unitsPerPoint, dy: 0)).minX
        guard x != bounds.minX else { return false }
        clip.scroll(to: NSPoint(x: x, y: bounds.minY))
        reflectScrolledClipView(clip)
        return true
    }
}
