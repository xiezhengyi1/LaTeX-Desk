import AppKit
import PDFKit

/// Observes clicks even when PDFKit's document subview owns the mouse sequence.
final class PDFSentenceClick: NSGestureRecognizer {
    var onStart: (() -> Void)?
    var onDrag: (() -> Void)?
    var onClick: ((CGPoint, Bool) -> Void)?
    private var down: CGPoint?
    private var command = false

    override func mouseDown(with event: NSEvent) {
        onStart?()
        let modifiers = event.modifierFlags.intersection([.command, .option, .shift, .control])
        down = event.clickCount == 1 && (modifiers.isEmpty || modifiers == .command) ? event.locationInWindow : nil
        command = modifiers == .command
    }
    override func mouseDragged(with event: NSEvent) {
        if let down, hypot(event.locationInWindow.x - down.x, event.locationInWindow.y - down.y) > 3 {
            self.down = nil
            onDrag?()
        }
    }
    override func mouseUp(with event: NSEvent) {
        if let down, hypot(event.locationInWindow.x - down.x, event.locationInWindow.y - down.y) <= 3,
           let view {
            onClick?(view.convert(event.locationInWindow, from: nil), command)
        }
        down = nil
        state = .failed
    }
    override func canPrevent(_ other: NSGestureRecognizer) -> Bool { false }
    override func canBePrevented(by other: NSGestureRecognizer) -> Bool { false }
}

private final class SentenceHover: NSObject {
    weak var pdf: NavigablePDFView?
    init(_ pdf: NavigablePDFView) { self.pdf = pdf }

    @objc(mouseEntered:) func mouseEntered(with event: NSEvent) { mouseMoved(with: event) }
    @objc(mouseMoved:) func mouseMoved(with event: NSEvent) {
        guard let pdf, !pdf.isHiddenOrHasHiddenAncestor,
              let window = event.window, window === pdf.window, let root = window.contentView else { return }
        let point = root.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow
        guard let hit = root.hitTest(point), hit === pdf || hit.isDescendant(of: pdf), !(hit is NSScroller) else {
            pdf.clearHover()
            return
        }
        pdf.updateHover(at: pdf.convert(event.locationInWindow, from: nil))
    }
    @objc(mouseExited:) func mouseExited(with event: NSEvent) { pdf?.clearHover() }
}

final class NavigablePDFView: DeskPDFView, DeskSelectionTranslating {
    var reverse: ((PDFPoint, String?) -> Void)?
    var translate: ((String) -> Void)?
    private var resizeAnchor: PDFViewport?
    override func setFrameSize(_ newSize: NSSize) {
        if !changingZoom, newSize != frame.size, frame.width > 1, frame.height > 1, newSize.width > 1, newSize.height > 1,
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
    private lazy var sentenceHover = SentenceHover(self)
    private let sentenceIndex = PDFSentenceIndex()
    private var highlighted: [PDFSentenceFragment] = []
    private var pendingJump: DispatchWorkItem?
    private var clickedSentence: PDFSelection?
    private var clickedText: String?
    private var committedSentence: PDFSelection?

    override init(frame: CGRect) { super.init(frame: frame); installClick() }
    required init?(coder: NSCoder) { super.init(coder: coder); installClick() }
    private func installClick() {
        let click = PDFSentenceClick(target: nil, action: nil)
        click.onStart = { [weak self] in self?.beginPointerSelection() }
        click.onDrag = { [weak self] in self?.clearHover() }
        click.onClick = { [weak self] point, command in self?.readClick(at: point, command: command) }
        click.delaysPrimaryMouseButtonEvents = false
        addGestureRecognizer(click)
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        removeSentenceTracking()
        guard !isHiddenOrHasHiddenAncestor else { return }
        // Hovering a sentence paints a highlight. PDFKit alone handles its pointer shapes.
        let area = NSTrackingArea(rect: .zero, options: [.inVisibleRect, .activeInKeyWindow, .mouseMoved, .mouseEnteredAndExited],
                                  owner: sentenceHover, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }
    private func removeSentenceTracking() {
        if let tracking { removeTrackingArea(tracking); self.tracking = nil }
    }
    func setPaneVisible(_ visible: Bool) {
        let hidden = !visible
        guard isHidden != hidden else { return }
        isHidden = hidden
        if hidden {
            removeSentenceTracking()
            beginPointerSelection()
            clearHover()
        } else {
            updateTrackingAreas()
        }
    }

    func retire(_ pages: Set<ObjectIdentifier>) {
        beginPointerSelection()
        sentenceIndex.reset()
        clearHover()
    }
    override func willChangeZoom() {
        resizeAnchor = nil
        cancelJump()
        clearHover()
    }

    func resetReading() {
        resizeAnchor = nil
        beginPointerSelection()
        clearHover()
        sentenceIndex.reset()
    }
    func clearHover() {
        guard !highlighted.isEmpty else { return }
        highlighted = []
        highlightedSelections = nil
    }
    private func hit(_ location: CGPoint, in document: PDFDocument) -> (PDFPage, CGPoint, [PDFSentenceFragment])? {
        guard let page = page(for: location, nearest: false) else { return nil }
        let point = convert(location, to: page)
        if page.annotation(at: point)?.type == "Link" { return nil }
        return (page, point, sentenceIndex.sentence(at: point, on: page, in: document))
    }
    func updateHover(at location: CGPoint) {
        guard !isHiddenOrHasHiddenAncestor, let document,
              let (_, _, fragments) = hit(location, in: document), !fragments.isEmpty else { clearHover(); return }
        guard fragments != highlighted else { return }
        let lines = PDFSentenceIndex.selections(fragments, in: document)
        for line in lines { line.color = NSColor.systemYellow.withAlphaComponent(0.32) }
        highlightedSelections = lines
        highlighted = fragments
    }
    func cancelJump() { pendingJump?.cancel(); pendingJump = nil }
    func beginPointerSelection() {
        cancelJump()
        clickedSentence = nil
        clickedText = nil
        committedSentence = nil
    }

    func readClick(at location: CGPoint, command: Bool) {
        guard let document, let (page, point, fragments) = hit(location, in: document), command || !fragments.isEmpty else { return }
        let box = page.bounds(for: .mediaBox)
        let target = PDFPoint(page: document.index(for: page) + 1, x: point.x - box.minX, y: box.maxY - point.y)
        let parts = PDFSentenceIndex.selections(fragments, in: document)
        let sentence = parts.compactMap(\.string).joined(separator: "\n")
        if let selection = parts.first {
            for part in parts.dropFirst() { selection.add(part) }
            clickedSentence = selection
            clickedText = sentence
        }
        if command {
            selectClickedSentence()
            reverse?(target, sentence.isEmpty ? nil : sentence)
            return
        }
        // Give a second click time to select a word before moving focus to the source editor.
        cancelJump()
        let work = DispatchWorkItem { [weak self, weak document] in
            guard let self, let document, self.document === document, self.window != nil,
                  !self.isHiddenOrHasHiddenAncestor else { return }
            self.pendingJump = nil
            self.selectClickedSentence()
            self.reverse?(target, sentence.isEmpty ? nil : sentence)
        }
        pendingJump = work
        DispatchQueue.main.asyncAfter(deadline: .now() + NSEvent.doubleClickInterval, execute: work)
    }
    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = super.menu(for: event) ?? NSMenu()
        if translate != nil, translationText != nil {
            menu.insertItem(withTitle: "翻译选中文字", action: #selector(translateDeskSelection(_:)), keyEquivalent: "", at: 0).target = self
        }
        return menu
    }
    @objc func translateDeskSelection(_ sender: Any?) {
        cancelJump()
        guard let text = translationText else { NSSound.beep(); return }
        selectClickedSentence()
        translate?(text)
    }
    private func selectClickedSentence() {
        guard let clickedSentence else { return }
        setCurrentSelection(clickedSentence, animate: false)
        committedSentence = currentSelection
        self.clickedSentence = nil
    }
    private var translationText: String? {
        let raw = clickedSentence != nil || (committedSentence != nil && currentSelection === committedSentence)
            ? clickedText : currentSelection?.string
        let text = PDFSentences.translationText(raw ?? "")
        return text.isEmpty ? nil : text
    }
}
