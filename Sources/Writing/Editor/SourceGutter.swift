import AppKit

final class SourceGutter: NSRulerView {
    private weak var editor: NSTextView?
    private weak var coordinator: SourceEditor.Coordinator?
    private var visibleRows: [(CGRect, Int)] = []
    private var visibleFolds: [(CGRect, SourceFold)] = []

    init(scrollView: NSScrollView, editor: NSTextView, coordinator: SourceEditor.Coordinator) {
        self.editor = editor
        self.coordinator = coordinator
        super.init(scrollView: scrollView, orientation: .verticalRuler)
        clipsToBounds = true
        clientView = editor
        scrollView.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(boundsChanged),
                                               name: NSView.boundsDidChangeNotification, object: scrollView.contentView)
        refresh()
    }

    required init(coder: NSCoder) { super.init(coder: coder) }

    deinit { NotificationCenter.default.removeObserver(self) }

    override var isFlipped: Bool { true }

    @objc private func boundsChanged() { needsDisplay = true }

    func refresh() {
        guard let coordinator else { return }
        let digits = String(coordinator.structure.lineStarts.count).count
        let newWidth = (coordinator.parent.showsLineNumbers || !coordinator.parent.errorLines.isEmpty)
            ? max(46, 32 + CGFloat(digits) * CGFloat(coordinator.parent.fontSize) * 0.64)
            : 25
        if ruleThickness != newWidth { ruleThickness = newWidth }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        Monochrome.ruler.setFill()
        bounds.fill()
        DeskChrome.ruleColor.setFill()
        NSRect(x: bounds.maxX - 1, y: bounds.minY, width: 1, height: bounds.height).fill()
        visibleFolds.removeAll(keepingCapacity: true)
        visibleRows.removeAll(keepingCapacity: true)

        guard let editor, let coordinator,
              let layout = editor.layoutManager, let container = editor.textContainer else { return }
        let offset = editor.textContainerOrigin
        let area = editor.visibleRect.offsetBy(dx: -offset.x, dy: -offset.y)
        let glyphs = layout.glyphRange(forBoundingRect: area, in: container)
        let structure = coordinator.structure
        let font = NSFont.monospacedDigitSystemFont(
            ofSize: max(9, CGFloat(coordinator.parent.fontSize - 2)), weight: .regular
        )
        let numberAttrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: Monochrome.rulerNumber]

        let errorAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: font.pointSize, weight: .semibold),
            .foregroundColor: NSColor.systemRed
        ]

        func drawLine(at y: CGFloat, height: CGFloat, line: Int, fold: SourceFold?) {
            let point = convert(NSPoint(x: 0, y: y + offset.y), from: editor)
            let middle = point.y + height / 2
            guard bounds.minY - height <= middle, bounds.maxY + height >= middle else { return }
            let hasError = coordinator.parent.errorLines.contains(line)
            if coordinator.parent.showsLineNumbers || hasError {
                visibleRows.append((NSRect(x: 23, y: point.y, width: max(0, bounds.width - 23), height: height), line))
                let attrs = hasError ? errorAttrs : numberAttrs
                if hasError {
                    NSColor.systemRed.withAlphaComponent(0.10).setFill()
                    NSRect(x: 23, y: point.y, width: max(0, bounds.width - 24), height: height).fill()
                }
                let number = String(line) as NSString
                let size = number.size(withAttributes: attrs)
                number.draw(at: NSPoint(x: bounds.maxX - size.width - 8, y: middle - size.height / 2),
                            withAttributes: attrs)
            }
            if let fold {
                let arrow = NSBezierPath()
                if coordinator.collapsed.contains(fold.id) {
                    arrow.move(to: NSPoint(x: 8, y: middle - 4))
                    arrow.line(to: NSPoint(x: 14, y: middle))
                    arrow.line(to: NSPoint(x: 8, y: middle + 4))
                } else {
                    arrow.move(to: NSPoint(x: 7, y: middle - 3))
                    arrow.line(to: NSPoint(x: 15, y: middle - 3))
                    arrow.line(to: NSPoint(x: 11, y: middle + 3))
                }
                arrow.close()
                Monochrome.rulerNumber.setFill()
                arrow.fill()
                visibleFolds.append((NSRect(x: 0, y: point.y, width: 23, height: height), fold))
            }
        }

        layout.enumerateLineFragments(forGlyphRange: glyphs) { rect, _, _, range, _ in
            guard rect.height > 0 else { return }
            let start = layout.characterIndexForGlyph(at: range.location)
            let line = structure.sourceLine(at: start)
            // Wrapped screen rows reuse the original source line's number.
            guard start == structure.lineStarts[line - 1] else { return }
            drawLine(at: rect.minY, height: rect.height, line: line, fold: structure.foldsByOffset[start])
        }
        let trailing = layout.extraLineFragmentRect
        if structure.lineStarts.last == structure.length, !trailing.isEmpty {
            drawLine(at: trailing.minY, height: trailing.height, line: structure.lineStarts.count, fold: nil)
        }
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let fold = visibleFolds.first(where: { $0.0.contains(point) })?.1, let editor {
            coordinator?.toggle(fold, in: editor)
            return
        }
        guard let editor, let coordinator, editor.isEditable, !editor.hasMarkedText(),
              let line = visibleRows.first(where: { $0.0.contains(point) })?.1 else { return }
        let structure = coordinator.structure
        guard line <= structure.lineStarts.count else { return }
        let start = structure.lineStarts[line - 1]
        let end = line < structure.lineStarts.count ? structure.lineStarts[line] : structure.length
        var range = NSRange(location: start, length: end - start)
        if event.modifierFlags.contains(.shift) {
            let text = editor.string as NSString
            range = NSUnionRange(range, text.lineRange(for: editor.selectedRange()))
        }
        editor.window?.makeFirstResponder(editor)
        editor.setSelectedRange(range)
    }
}
