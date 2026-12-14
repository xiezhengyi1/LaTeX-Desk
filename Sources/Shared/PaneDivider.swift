import AppKit
import SwiftUI

struct PaneDivider: NSViewRepresentable {
    static let thickness: CGFloat = 12

    let axis: Axis
    let position: CGFloat
    let range: ClosedRange<CGFloat>
    let label: String
    var showsLine = true
    let resize: (CGFloat) -> Void

    func makeNSView(context: Context) -> Handle { Handle(frame: .zero) }

    func updateNSView(_ view: Handle, context: Context) {
        view.axis = axis
        view.showsLine = showsLine
        view.position = position
        view.range = range
        view.resize = resize
        view.setAccessibilityLabel(label)
        view.setAccessibilityOrientation(axis == .horizontal ? .vertical : .horizontal)
        view.setAccessibilityValue(position)
        view.setAccessibilityMinValue(range.lowerBound)
        view.setAccessibilityMaxValue(range.upperBound)
    }

    final class Handle: NSView {
        var axis: Axis = .horizontal {
            didSet {
                guard axis != oldValue else { return }
                window?.invalidateCursorRects(for: self)
                needsDisplay = true
            }
        }
        var position: CGFloat = 0
        var range: ClosedRange<CGFloat> = 0...0
        var resize: ((CGFloat) -> Void)?
        var showsLine = true {
            didSet { if showsLine != oldValue { needsDisplay = true } }
        }
        private var dragStart: (pointer: CGFloat, position: CGFloat)?
        private weak var dragWindow: NSWindow?
        private var hoverTracking: NSTrackingArea?
        private var pendingHighlight: DispatchWorkItem?
        private var highlighted = false {
            didSet { if highlighted != oldValue { needsDisplay = true } }
        }

        override init(frame: NSRect) {
            super.init(frame: frame)
            setAccessibilityElement(true)
            setAccessibilityRole(.splitter)
        }

        required init?(coder: NSCoder) { nil }

        private var resizeCursor: NSCursor {
            if #available(macOS 15, *) { return axis == .horizontal ? .columnResize : .rowResize }
            return axis == .horizontal ? .resizeLeftRight : .resizeUpDown
        }

        override func resetCursorRects() {
            super.resetCursorRects()
            addCursorRect(visibleRect, cursor: resizeCursor)
        }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let hoverTracking { removeTrackingArea(hoverTracking) }
            let tracking = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                          owner: self, userInfo: nil)
            addTrackingArea(tracking)
            hoverTracking = tracking
        }

        override func mouseEntered(with event: NSEvent) { scheduleHighlight() }

        override func mouseExited(with event: NSEvent) { clearHighlight() }

        override func draw(_ dirtyRect: NSRect) {
            let active = highlighted || dragStart != nil
            guard active || showsLine else { return }
            let width: CGFloat = active ? 3 : 1
            let line = axis == .horizontal
                ? NSRect(x: bounds.midX - width / 2, y: bounds.minY, width: width, height: bounds.height)
                : NSRect(x: bounds.minX, y: bounds.midY - width / 2, width: bounds.width, height: width)
            let color = active ? NSColor.systemBlue : NSColor.labelColor.withAlphaComponent(0.17)
            color.setFill()
            line.fill()
        }

        override func mouseDown(with event: NSEvent) {
            clearHighlight()
            dragStart = (pointer(at: event.locationInWindow), position)
            needsDisplay = true
            if let window, window.areCursorRectsEnabled {
                dragWindow = window
                window.disableCursorRects()
            }
            resizeCursor.set()
        }

        override func mouseDragged(with event: NSEvent) {
            guard let start = dragStart else { return }
            move(to: start.position + pointer(at: event.locationInWindow) - start.pointer)
        }

        override func mouseUp(with event: NSEvent) {
            finishDrag()
            if pointerIsOverHandle { scheduleHighlight() }
        }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if newWindow !== window {
                if let window {
                    NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: window)
                }
                finishDrag()
                clearHighlight()
                if let newWindow {
                    NotificationCenter.default.addObserver(self, selector: #selector(clearHighlight),
                                                           name: NSWindow.didResignKeyNotification, object: newWindow)
                }
            }
            super.viewWillMove(toWindow: newWindow)
        }

        override func accessibilityPerformIncrement() -> Bool { move(to: position + 12) }
        override func accessibilityPerformDecrement() -> Bool { move(to: position - 12) }

        @discardableResult
        private func move(to value: CGFloat) -> Bool {
            let next = min(range.upperBound, max(range.lowerBound, value))
            guard let resize, next != position else { return false }
            resize(next)
            return true
        }

        private func pointer(at point: NSPoint) -> CGFloat {
            axis == .horizontal ? point.x : -point.y
        }

        private var pointerIsOverHandle: Bool {
            guard let window, window.isKeyWindow else { return false }
            return visibleRect.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil))
        }

        private func scheduleHighlight() {
            guard !highlighted, pendingHighlight == nil, dragStart == nil else { return }
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                pendingHighlight = nil
                highlighted = pointerIsOverHandle
            }
            pendingHighlight = work
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(400), execute: work)
        }

        @objc private func clearHighlight() {
            pendingHighlight?.cancel()
            pendingHighlight = nil
            highlighted = false
        }

        private func finishDrag() {
            if dragStart != nil { needsDisplay = true }
            dragStart = nil
            dragWindow?.enableCursorRects()
            dragWindow?.invalidateCursorRects(for: self)
            dragWindow = nil
        }
    }
}

struct SidebarSectionSplit<Upper: View, Lower: View>: View {
    @Binding var fraction: Double
    let minimumUpper: CGFloat
    let minimumLower: CGFloat
    let label: String
    @ViewBuilder var upper: Upper
    @ViewBuilder var lower: Lower

    var body: some View {
        GeometryReader { geometry in
            let gap = min(geometry.size.height, PaneDivider.thickness)
            let space = max(0, geometry.size.height - gap)
            let fit = min(1, space / (minimumUpper + minimumLower))
            let minimum = minimumUpper * fit
            let maximum = max(minimum, space - minimumLower * fit)
            let upperHeight = min(maximum, max(minimum, space * fraction))
            VStack(spacing: 0) {
                upper.frame(height: upperHeight).clipped()
                PaneDivider(axis: .vertical, position: upperHeight, range: minimum...maximum, label: label) { height in
                    if space > 0 { fraction = height / space }
                }.frame(height: gap)
                lower.frame(height: space - upperHeight).clipped()
            }
        }
    }
}
