import AppKit
import PDFKit

/// Observes clicks even when PDFKit's document subview owns the mouse sequence.
private final class ReadingClick: NSGestureRecognizer {
    private var down: CGPoint?
    private var command = false

    override func mouseDown(with event: NSEvent) {
        guard let pdf = view as? NavigablePDFView else { return }
        pdf.cancelJump()
        let modifiers = event.modifierFlags.intersection([.command, .option, .shift, .control])
        down = event.clickCount == 1 && (modifiers.isEmpty || modifiers == .command) ? event.locationInWindow : nil
        command = modifiers == .command
    }
    override func mouseDragged(with event: NSEvent) {
        if let down, hypot(event.locationInWindow.x - down.x, event.locationInWindow.y - down.y) > 3 {
            self.down = nil
            (view as? NavigablePDFView)?.clearHover()
        }
    }
    override func mouseUp(with event: NSEvent) {
        if let down, hypot(event.locationInWindow.x - down.x, event.locationInWindow.y - down.y) <= 3,
           let pdf = view as? NavigablePDFView {
            pdf.readClick(at: pdf.convert(event.locationInWindow, from: nil), command: command)
        }
        down = nil
        state = .failed
    }
    override func canPrevent(_ other: NSGestureRecognizer) -> Bool { false }
    override func canBePrevented(by other: NSGestureRecognizer) -> Bool { false }
}

final class NavigablePDFView: PDFView, DeskSelectionTranslating {
    var reverse: ((PDFPoint, String?) -> Void)?
    var translate: ((String) -> Void)?
    private var resizeAnchor: PDFViewport?
    override func setFrameSize(_ newSize: NSSize) {
        if newSize != frame.size, frame.width > 1, frame.height > 1, newSize.width > 1, newSize.height > 1,
           resizeAnchor == nil, let anchor = PDFViewport(self) {
            resizeAnchor = anchor
            if autoScales { autoScales = false; scaleFactor = anchor.zoom }
        }
        super.setFrameSize(newSize)
        if resizeAnchor != nil { needsLayout = true }
    }
    override func layout() {
        super.layout()
        if let anchor = resizeAnchor {
            resizeAnchor = nil
            anchor.restore(in:self)
        }
    }

    private var tracking: NSTrackingArea?
    private var indexedPage: PDFPage?
    private var sentences: PDFSentences?
    private var highlightedPage: PDFPage?
    private var highlightedRange: NSRange?
    private var pendingJump: DispatchWorkItem?

    override init(frame: CGRect) { super.init(frame: frame); installClick() }
    required init?(coder: NSCoder) { super.init(coder: coder); installClick() }
    private func installClick() {
        let click = ReadingClick(target: nil, action: nil)
        click.delaysPrimaryMouseButtonEvents = false
        addGestureRecognizer(click)
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.inVisibleRect, .activeInKeyWindow, .mouseMoved, .mouseEnteredAndExited], owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }
    override func mouseEntered(with event: NSEvent) { super.mouseEntered(with: event); updateHover(at: convert(event.locationInWindow, from: nil)) }
    override func mouseMoved(with event: NSEvent) { super.mouseMoved(with: event); updateHover(at: convert(event.locationInWindow, from: nil)) }
    override func mouseExited(with event: NSEvent) { super.mouseExited(with: event); clearHover() }

    func retire(_ pages: Set<ObjectIdentifier>) {
        cancelJump()
        if let indexedPage, pages.contains(ObjectIdentifier(indexedPage)) {
            self.indexedPage = nil
            sentences = nil
        }
        if let highlightedPage, pages.contains(ObjectIdentifier(highlightedPage)) { clearHover() }
    }
    func resetReading() {
        resizeAnchor = nil
        cancelJump()
        clearHover()
        indexedPage = nil
        sentences = nil
    }
    func clearHover() {
        guard highlightedPage != nil else { return }
        highlightedPage = nil
        highlightedRange = nil
        highlightedSelections = nil
    }
    private func hit(_ location: CGPoint) -> (PDFPage, CGPoint, NSRange?)? {
        guard let page = page(for: location, nearest: false) else { return nil }
        let point = convert(location, to: page)
        if page.annotation(at: point)?.type == "Link" { return nil }
        if page !== indexedPage { indexedPage = page; sentences = PDFSentences(page: page) }
        return (page, point, sentences?.hit(at: point, page: page))
    }
    func updateHover(at location: CGPoint) {
        guard let (page, _, range) = hit(location), let range else { clearHover(); return }
        guard page !== highlightedPage || range != highlightedRange else { return }
        guard let selection = page.selection(for: range) else { clearHover(); return }
        let lines = selection.selectionsByLine()
        for line in lines { line.color = NSColor.systemYellow.withAlphaComponent(0.32) }
        highlightedSelections = lines
        highlightedPage = page
        highlightedRange = range
    }
    func cancelJump() { pendingJump?.cancel(); pendingJump = nil }
    func readClick(at location: CGPoint, command: Bool) {
        guard reverse != nil, let (page, point, range) = hit(location), let document, command || range != nil else { return }
        let box = page.bounds(for: .mediaBox)
        let target = PDFPoint(page: document.index(for: page) + 1, x: point.x - box.minX, y: box.maxY - point.y)
        let sentence = range.flatMap { page.selection(for: $0)?.string }
        if command { reverse?(target, sentence); return }
        // Give a second click time to select a word before moving focus to the source editor.
        cancelJump()
        let work = DispatchWorkItem { [weak self, weak document] in
            guard let self, let document, self.document === document, self.window != nil else { return }
            self.reverse?(target, sentence)
        }
        pendingJump = work
        DispatchQueue.main.asyncAfter(deadline: .now() + NSEvent.doubleClickInterval, execute: work)
    }
    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = super.menu(for: event) ?? NSMenu()
        if translate != nil, let selection = currentSelection?.string, !selection.isEmpty {
            menu.insertItem(withTitle: "翻译选中文字", action: #selector(translateDeskSelection(_:)), keyEquivalent: "", at: 0).target = self
        }
        return menu
    }
    @objc func translateDeskSelection(_ sender: Any?) {
        cancelJump()
        guard let text = currentSelection?.string, !text.isEmpty else { NSSound.beep(); return }
        translate?(text)
    }
}
