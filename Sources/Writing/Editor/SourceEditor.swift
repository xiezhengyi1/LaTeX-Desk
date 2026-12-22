import AppKit
import SwiftUI

struct SourceEditor: NSViewRepresentable {
    let formatTarget: FormatTarget
    let source: String
    let fontSize: Int
    let showsLineNumbers: Bool
    let focusLine: LineJump?
    let foldedBlocks: Set<SourceFold.ID>
    let errorLines: Set<Int>
    let completions: (Bool) -> [String]
    let onTranslate: (String) -> Void
    let onForward: (Int) -> Void
    let onEdit: (String) -> Void
    let onLine: (Int, Int) -> Void
    let onFold: (Set<SourceFold.ID>) -> Void
    let onFocus: () -> Void
    let visible: Bool
    let dropTarget: WritingDropTarget
    var usesTeX = true
    var onMarkdownMode: ((MarkdownMode) -> Void)? = nil

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        let container = NSTextContainer(containerSize: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        storage.addLayoutManager(layout)
        layout.addTextContainer(container)
        container.widthTracksTextView = true

        let scroll = NSScrollView()
        scroll.isHidden = !visible
        scroll.clipsToBounds = true
        let editor = EditorTextView(frame: .zero, textContainer: container)
        editor.usesTeX = usesTeX
        editor.changeMarkdownMode = { [weak coordinator = context.coordinator] mode in
            guard let parent = coordinator?.parent, parent.visible, let change = parent.onMarkdownMode else { return false }
            change(mode)
            return true
        }
        editor.dropTarget = dropTarget
        formatTarget.view = editor
        scroll.documentView = editor
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = true
        scroll.backgroundColor = DeskChrome.canvasColor

        editor.autoresizingMask = [.width]
        editor.isVerticallyResizable = true
        editor.isHorizontallyResizable = false
        editor.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        editor.backgroundColor = DeskChrome.canvasColor
        editor.textColor = .textColor
        editor.insertionPointColor = .textColor
        editor.selectedTextAttributes = [
            .backgroundColor: Monochrome.selectedBackground,
            .foregroundColor: NSColor.textColor
        ]
        editor.textContainerInset = NSSize(width: 13, height: 14)
        editor.isRichText = false
        editor.allowsUndo = true
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.isContinuousSpellCheckingEnabled = false
        editor.smartInsertDeleteEnabled = false
        editor.usesFindBar = true
        editor.updateDragTypeRegistration()
        editor.string = source

        let coordinator = context.coordinator
        editor.delegate = coordinator
        layout.delegate = coordinator
        editor.onToggleFold = { [weak coordinator, weak editor] in
            guard let coordinator, let editor else { return false }
            return coordinator.toggleCurrentFold(in: editor)
        }
        editor.onFocus = { [weak coordinator, weak editor] in
            guard let editor, let coordinator, coordinator.parent.visible else { return }
            coordinator.parent.onFocus()
            coordinator.reportLine(editor, force: true)
        }
        editor.onExpandAll = { [weak coordinator, weak editor] in
            if let editor { coordinator?.expandAll(in: editor) }
        }
        editor.onGo = { [weak coordinator, weak editor] in
            if let editor { coordinator?.goToLine(in: editor) }
        }
        editor.keyCandidates = { [weak coordinator] cite in coordinator?.parent.completions(cite) ?? [] }
        editor.translate = { [weak coordinator] in coordinator?.parent.onTranslate($0) }
        if usesTeX {
            editor.forward = { [weak coordinator] offset in
                guard let coordinator else { return }
                coordinator.parent.onForward(coordinator.structure.sourceLine(at: offset))
            }
        }
        let gutter = SourceGutter(scrollView: scroll, editor: editor, coordinator: coordinator)
        scroll.verticalRulerView = gutter
        scroll.hasVerticalRuler = true
        scroll.rulersVisible = true
        coordinator.gutter = gutter
        coordinator.applyFont(to: editor)
        coordinator.highlight(editor)
        DispatchQueue.main.async { [weak editor, weak coordinator] in
            guard let editor, let coordinator, coordinator.parent.visible else { return }
            coordinator.reportLine(editor, force: true)
        }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let editor = scroll.documentView as? EditorTextView else { return }
        let coordinator = context.coordinator
        let old = coordinator.parent
        coordinator.parent = self
        if scroll.isHidden == visible { scroll.isHidden = !visible }
        if !visible { editor.clearPDFTranslation() }
        editor.dropTarget = visible ? dropTarget : nil
        if editor.isEditable != visible { editor.isEditable = visible }
        if !visible, editor.window?.firstResponder === editor {
            DispatchQueue.main.async { [weak editor, weak coordinator] in
                guard let editor, let coordinator, !coordinator.parent.visible,
                      let window = editor.window, window.firstResponder === editor else { return }
                window.makeFirstResponder(nil)
            }
        }
        if visible && !old.visible {
            DispatchQueue.main.async { [weak coordinator, weak editor] in
                if let editor, let coordinator, coordinator.parent.visible { coordinator.reportLine(editor, force: true) }
            }
        }
        if editor.string != source {
            editor.clearPDFTranslation()
            coordinator.updating = true
            coordinator.refreshStructure(source)
            editor.string = source
            coordinator.history.removeAllActions()
            coordinator.applyFont(to: editor)
            coordinator.refreshLayout(in: editor)
            coordinator.highlight(editor)
            coordinator.updating = false
        } else if old.fontSize != fontSize || old.showsLineNumbers != showsLineNumbers || old.errorLines != errorLines {
            if old.fontSize != fontSize { coordinator.applyFont(to: editor) }
            coordinator.gutter?.refresh()
        }
        if let focusLine, coordinator.lastJump != focusLine.id {
            coordinator.lastJump = focusLine.id
            DispatchQueue.main.async { [weak editor, weak coordinator] in
                guard let editor, let coordinator, coordinator.parent.focusLine?.id == focusLine.id else { return }
                coordinator.jump(to: focusLine, in: editor)
            }
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate, NSLayoutManagerDelegate {
        var parent: SourceEditor
        var updating = false
        var lastJump: UUID?
        weak var gutter: SourceGutter?
        private(set) var structure: SourceStructure
        private(set) var collapsed: Set<SourceFold.ID>
        private var hiddenRanges: [NSRange]
        private var pendingHighlight: DispatchWorkItem?
        private var lastLine = 1
        private var lastColumn = 1
        let history = UndoManager()
        func undoManager(for view: NSTextView) -> UndoManager? { history }

        init(_ parent: SourceEditor) {
            self.parent = parent
            structure = SourceStructure(parent.source, usesTeX: parent.usesTeX)
            collapsed = parent.foldedBlocks
            hiddenRanges = structure.collapsedRanges(collapsed)
        }

        private var font: NSFont { .monospacedSystemFont(ofSize: CGFloat(parent.fontSize), weight: .regular) }

        func applyFont(to editor: NSTextView) {
            editor.font = font
            editor.typingAttributes = [.font: font, .foregroundColor: NSColor.textColor]
            gutter?.refresh()
        }

        func textDidChange(_ notification: Notification) {
            guard !updating, let editor = notification.object as? NSTextView else { return }
            (editor as? EditorTextView)?.clearPDFTranslation()
            let hadFolds = !hiddenRanges.isEmpty
            refreshStructure(editor.string)
            if hadFolds || !hiddenRanges.isEmpty { refreshLayout(in: editor) }
            editor.typingAttributes = [.font: font, .foregroundColor: NSColor.textColor]
            parent.onEdit(editor.string)
            reportLine(editor)
            gutter?.refresh()
            pendingHighlight?.cancel()
            let work = DispatchWorkItem { [weak self, weak editor] in
                if let editor { self?.highlight(editor) }
            }
            pendingHighlight = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.13, execute: work)
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard !updating, let editor = notification.object as? NSTextView else { return }
            (editor as? EditorTextView)?.validatePDFTranslation()
            reportLine(editor)
            gutter?.needsDisplay = true
        }

        func textView(_ view: NSTextView, shouldChangeTextIn range: NSRange,
                      replacementString: String?) -> Bool {
            guard !updating, replacementString != nil, !hiddenRanges.isEmpty else { return true }
            let intersecting = hiddenRanges.filter {
                range.length == 0 ? NSLocationInRange(range.location, $0) : NSIntersectionRange(range, $0).length > 0
            }
            guard !intersecting.isEmpty else { return true }
            let undo = view.undoManager
            let wholeSelection = range.length > 0 && intersecting.allSatisfy { NSIntersectionRange(range, $0) == $0 }
            if wholeSelection || undo?.isUndoing == true || undo?.isRedoing == true { return true }

            // Make a partially selected hidden region visible before editing across its boundary.
            let covering = structure.folds.filter { fold in
                collapsed.contains(fold.id) && intersecting.contains(where: {
                    NSIntersectionRange($0, fold.body).length > 0 &&
                    (range.length == 0 ? NSLocationInRange(range.location, fold.body)
                                       : NSIntersectionRange(range, fold.body).length > 0)
                })
            }
            collapsed.subtract(covering.map(\.id))
            hiddenRanges = structure.collapsedRanges(collapsed)
            parent.onFold(collapsed)
            // Finish this delegate callback before changing TextKit layout.
            DispatchQueue.main.async { [weak self, weak view] in
                guard let self, let view else { return }
                self.refreshLayout(in: view)
                self.highlight(view)
            }
            return false
        }

        func textView(_ view: NSTextView, willChangeSelectionFromCharacterRange oldRange: NSRange,
                      toCharacterRange proposed: NSRange) -> NSRange {
            guard proposed.length == 0, let hidden = hiddenRanges.first(where: {
                NSLocationInRange(proposed.location, $0)
            }) else { return proposed }
            let offset = oldRange.location <= proposed.location
                ? NSMaxRange(hidden)
                : endOfLine(before: hidden.location, in: view.string as NSString)
            return NSRange(location: offset, length: 0)
        }

        private func endOfLine(before body: Int, in text: NSString) -> Int {
            var limit = body
            while limit > 0 {
                let previous = text.character(at: limit - 1)
                guard previous == 10 || previous == 13 else { break }
                limit -= 1
            }
            return limit
        }

        func reportLine(_ editor: NSTextView, force: Bool = false) {
            let position = editor.selectedRange().location
            guard position <= structure.length else { return }
            let line = structure.sourceLine(at: position)
            let start = structure.lineStarts[line - 1]
            let text = editor.string as NSString
            guard position <= text.length else { return }
            let column = text.substring(with: NSRange(location: start, length: position - start)).count + 1
            guard force || line != lastLine || column != lastColumn else { return }
            lastLine = line
            lastColumn = column
            parent.onLine(line, column)
        }

        func expandAll(in editor: NSTextView) {
            guard !collapsed.isEmpty else { return }
            collapsed.removeAll()
            hiddenRanges.removeAll()
            parent.onFold(collapsed)
            refreshLayout(in: editor)
            highlight(editor)
            editor.scrollRangeToVisible(editor.selectedRange())
        }

        func goToLine(in editor: NSTextView) {
            guard let window = editor.window, window.attachedSheet == nil else { return }
            let alert = NSAlert()
            alert.messageText = "跳转到行或列"
            alert.informativeText = "共 \(structure.lineStarts.count) 行。输入行号，或输入行号和列号（例如 12:5）。"
            let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 275, height: 26))
            field.stringValue = String(structure.sourceLine(at: editor.selectedRange().location))
            alert.accessoryView = field
            alert.addButton(withTitle: "跳转")
            alert.addButton(withTitle: "取消")
            alert.window.initialFirstResponder = field
            alert.beginSheetModal(for: window) { [weak self, weak editor] response in
                guard let self, let editor, self.parent.visible else { return }
                editor.window?.makeFirstResponder(editor)
                guard response == .alertFirstButtonReturn else { return }
                let parts = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
                    .replacingOccurrences(of: "：", with: ":").components(separatedBy: ":")
                guard parts.count <= 2, let line = Int(parts[0]), (1...self.structure.lineStarts.count).contains(line),
                      let column = Int(parts.count == 2 ? parts[1] : "1"), column > 0 else { NSSound.beep(); return }
                let text = editor.string as NSString
                let start = self.structure.lineStarts[line - 1]
                var end = 0
                text.getLineStart(nil, end: nil, contentsEnd: &end, for: NSRange(location: start, length: 0))
                let row = text.substring(with: NSRange(location: start, length: end - start))
                let offset = start + row.prefix(column - 1).utf16.count
                self.reveal(line: line, selection: NSRange(location: offset, length: 0), caretOnly: true,
                            sentence: nil, in: editor)
            }
        }

        func refreshStructure(_ source: String) {
            structure = SourceStructure(source, usesTeX: parent.usesTeX)
            // A removed or renamed fold no longer owns a folded range.
            let valid = Set(structure.folds.map(\.id))
            if !collapsed.isSubset(of: valid) {
                collapsed.formIntersection(valid)
                parent.onFold(collapsed)
            }
            hiddenRanges = structure.collapsedRanges(collapsed)
        }

        func refreshLayout(in editor: NSTextView) {
            let range = NSRange(location: 0, length: editor.textStorage?.length ?? 0)
            if range.length > 0, let layout = editor.layoutManager {
                layout.invalidateGlyphs(forCharacterRange: range, changeInLength: 0, actualCharacterRange: nil)
                layout.invalidateLayout(forCharacterRange: range, actualCharacterRange: nil)
                if let textContainer = editor.textContainer {
                    layout.ensureLayout(for: textContainer)
                }
            }
            editor.needsDisplay = true
            gutter?.refresh()
        }

        func toggle(_ fold: SourceFold, in editor: NSTextView) {
            if collapsed.remove(fold.id) == nil {
                collapsed.insert(fold.id)
                if NSLocationInRange(editor.selectedRange().location, fold.body) {
                    let end = endOfLine(before: fold.body.location, in: editor.string as NSString)
                    editor.setSelectedRange(NSRange(location: end, length: 0))
                }
            }
            hiddenRanges = structure.collapsedRanges(collapsed)
            parent.onFold(collapsed)
            refreshLayout(in: editor)
            highlight(editor)
        }

        func toggleCurrentFold(in editor: NSTextView) -> Bool {
            let selection = editor.selectedRange().location
            guard !hiddenRanges.contains(where: { NSLocationInRange(selection, $0) }) else { return false }
            let lineStart = structure.lineStarts[structure.sourceLine(at: selection) - 1]
            let candidate = structure.foldsByOffset[lineStart] ?? structure.folds.last {
                $0.offset <= selection && NSMaxRange($0.body) > selection
            }
            guard let candidate else { return false }
            toggle(candidate, in: editor)
            return true
        }

        func jump(to target: LineJump, in editor: NSTextView) {
            reveal(line: target.line, selection: target.selection, caretOnly: target.caretOnly,
                   sentence: target.renderedSentence, in: editor)
        }

        private func reveal(line: Int, selection requested: NSRange?, caretOnly: Bool, sentence: String?, in editor: NSTextView) {
            let index = min(max(0, line - 1), structure.lineStarts.count - 1)
            let start = structure.lineStarts[index]
            let selection = requested.flatMap { NSMaxRange($0) <= structure.length ? $0 : nil }
            let enclosing = structure.folds.filter { fold in
                if let selection, selection.length > 0 { return NSIntersectionRange(fold.body, selection).length > 0 }
                return NSLocationInRange(start, fold.body)
            }
            let before = collapsed
            collapsed.subtract(enclosing.map(\.id))
            if collapsed != before {
                hiddenRanges = structure.collapsedRanges(collapsed)
                parent.onFold(collapsed)
                refreshLayout(in: editor)
                highlight(editor)
            }
            let end = index + 1 < structure.lineStarts.count
                ? endOfLine(before: structure.lineStarts[index + 1], in: editor.string as NSString)
                : structure.length
            let range = selection ?? NSRange(location: start, length: caretOnly ? 0 : max(0, end - start))
            if let window = editor.window, window.isKeyWindow { window.makeFirstResponder(editor) }
            editor.setSelectedRange(range)
            (editor as? EditorTextView)?.associatePDFSentence(sentence, with: range)
            editor.scrollRangeToVisible(range)
            reportLine(editor)
        }

        func highlight(_ editor: NSTextView) {
            guard parent.usesTeX, let storage = editor.textStorage, let layout = editor.layoutManager else { return }
            TeXSyntax.highlight(storage.string, using: layout)
        }

        func layoutManager(_ layoutManager: NSLayoutManager,
                           shouldSetLineFragmentRect fragment: UnsafeMutablePointer<NSRect>,
                           lineFragmentUsedRect used: UnsafeMutablePointer<NSRect>,
                           baselineOffset: UnsafeMutablePointer<CGFloat>,
                           in textContainer: NSTextContainer, forGlyphRange range: NSRange) -> Bool {
            guard !hiddenRanges.isEmpty else { return false }
            let start = layoutManager.characterIndexForGlyph(at: range.location)
            guard hiddenRanges.contains(where: { NSLocationInRange(start, $0) }) else { return false }
            fragment.pointee.size.height = 0
            used.pointee.size.height = 0
            return true
        }

        func layoutManager(_ layoutManager: NSLayoutManager,
                           shouldGenerateGlyphs glyphs: UnsafePointer<CGGlyph>,
                           properties: UnsafePointer<NSLayoutManager.GlyphProperty>,
                           characterIndexes: UnsafePointer<Int>, font: NSFont,
                           forGlyphRange glyphRange: NSRange) -> Int {
            guard !hiddenRanges.isEmpty, let storage = layoutManager.textStorage else { return 0 }
            let text = storage.string as NSString
            let lineBreaks = CharacterSet.newlines
            var hidden: [Int] = []
            for index in 0..<glyphRange.length {
                let offset = characterIndexes[index]
                guard hiddenRanges.contains(where: { NSLocationInRange(offset, $0) }) else { continue }
                // Let TextKit finish each source line before it lays out the next visible glyph.
                if let scalar = UnicodeScalar(text.character(at: offset)), lineBreaks.contains(scalar) { continue }
                hidden.append(index)
            }
            guard !hidden.isEmpty else { return 0 }
            var maskedGlyphs = Array(UnsafeBufferPointer(start: glyphs, count: glyphRange.length))
            var maskedProperties = Array(UnsafeBufferPointer(start: properties, count: glyphRange.length))
            for index in hidden {
                maskedGlyphs[index] = 0
                maskedProperties[index] = .null
            }
            maskedGlyphs.withUnsafeBufferPointer { maskedGlyphs in
                maskedProperties.withUnsafeBufferPointer { maskedProperties in
                    layoutManager.setGlyphs(maskedGlyphs.baseAddress!, properties: maskedProperties.baseAddress!,
                                            characterIndexes: characterIndexes, font: font, forGlyphRange: glyphRange)
                }
            }
            return glyphRange.length
        }
    }
}

protocol MarkdownModeResponder: AnyObject { func selectMarkdownMode(_ mode: MarkdownMode) -> Bool }

private final class EditorTextView: NSTextView, DeskSelectionTranslating, TeXFormattingResponder, MarkdownModeResponder, SourceCommandResponder {
    var changeMarkdownMode: ((MarkdownMode) -> Bool)?
    func selectMarkdownMode(_ mode: MarkdownMode) -> Bool { changeMarkdownMode?(mode) == true }
    var usesTeX = true
    @objc func applyTeXFormat(_ sender: NSString) {
        if usesTeX { TeXFormat(rawValue: sender as String)?.apply(to: self) }
    }
    override func responds(to selector: Selector!) -> Bool {
        if !usesTeX && selector == #selector(applyTeXFormat(_:)) { return false }
        return super.responds(to: selector)
    }

    var onExpandAll: (() -> Void)?
    var onGo: (() -> Void)?
    var onToggleFold: (() -> Bool)?
    var keyCandidates: ((Bool) -> [String])?
    var translate: ((String) -> Void)?
    var forward: ((Int) -> Void)?

    var dropTarget: WritingDropTarget?

    override func updateDragTypeRegistration() {
        super.updateDragTypeRegistration()
        let types = registeredDraggedTypes
        if !types.contains(WritingTabDrag.pasteboardType) {
            registerForDraggedTypes(types + [WritingTabDrag.pasteboardType])
        }
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard let dropTarget, dropTarget.recognizes(sender) else { return super.draggingEntered(sender) }
        dropTarget.feedback.update(true, native: true)
        return .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        if dropTarget?.recognizes(sender) == true { return .copy }
        return super.draggingUpdated(sender)
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        dropTarget?.feedback.update(false, native: true)
        if let sender, dropTarget?.recognizes(sender) == true { return }
        super.draggingExited(sender)
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        if dropTarget?.recognizes(sender) == true { return true }
        return super.prepareForDragOperation(sender)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        if let dropTarget, dropTarget.recognizes(sender) { return dropTarget.receive(sender) }
        return super.performDragOperation(sender)
    }

    private static let keyContext = try! NSRegularExpression(
        pattern: #"\\(cite[a-zA-Z]*|[Cc]ref|ref|eqref|pageref|autoref|nameref)\*?(?:\[[^\]\n]*\]){0,2}\{(?:[^{}\n]*,\s*)?([^{}\s,]*)$"#
    )
    private var keyMatch: (range: NSRange, citation: Bool)? {
        let ns = string as NSString
        let position = selectedRange().location
        guard usesTeX, position <= ns.length else { return nil }
        let start = ns.lineRange(for: NSRange(location: position, length: 0)).location
        let prefix = ns.substring(with: NSRange(location: start, length: position - start)) as NSString
        guard let match = Self.keyContext.firstMatch(in: prefix as String, range: NSRange(location: 0, length: prefix.length)) else { return nil }
        let key = match.range(at: 2)
        return (NSRange(location: start + key.location, length: key.length), prefix.substring(with: match.range(at: 1)).hasPrefix("cite"))
    }

    override var rangeForUserCompletion: NSRange { keyMatch?.range ?? super.rangeForUserCompletion }
    override func completions(forPartialWordRange range: NSRange, indexOfSelectedItem index: UnsafeMutablePointer<Int>) -> [String]? {
        guard let match = keyMatch else { return super.completions(forPartialWordRange: range, indexOfSelectedItem: index) }
        let prefix = (string as NSString).substring(with: match.range)
        index.pointee = -1
        return keyCandidates?(match.citation).filter { $0.hasPrefix(prefix) }
    }

    var onFocus: (() -> Void)?

    override func becomeFirstResponder() -> Bool {
        guard super.becomeFirstResponder() else { return false }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.window?.firstResponder === self else { return }
            self.onFocus?()
        }
        return true
    }

    override func mouseDown(with event: NSEvent) {
        clearPDFTranslation()
        if event.modifierFlags.contains(.command), let forward {
            forward(characterIndexForInsertion(at: convert(event.locationInWindow, from: nil)))
            return
        }
        super.mouseDown(with: event)
    }

    override func resetCursorRects() {
        guard isEditable, !isHiddenOrHasHiddenAncestor, !visibleRect.isEmpty else { return }
        addCursorRect(visibleRect, cursor: .iBeam)
    }

    private var pdfTranslation: (range: NSRange, text: String)?

    func associatePDFSentence(_ text: String?, with range: NSRange) {
        pdfTranslation = text.flatMap { $0.isEmpty ? nil : (range, $0) }
    }

    func clearPDFTranslation() { pdfTranslation = nil }

    func validatePDFTranslation() {
        if let pdfTranslation, selectedRange() != pdfTranslation.range { clearPDFTranslation() }
    }

    private var translationText: String? {
        let range = selectedRange()
        if let pdfTranslation, pdfTranslation.range == range { return pdfTranslation.text }
        return range.length == 0 ? nil : (string as NSString).substring(with: range)
    }

    @objc func translateDeskSelection(_ sender: Any?) {
        guard let translationText else { NSSound.beep(); return }
        translate?(translationText)
    }
    override func menu(for event: NSEvent) -> NSMenu? {
        guard let menu = super.menu(for: event) else { return nil }
        if translationText != nil {
            menu.insertItem(withTitle: "翻译选中文字", action: #selector(translateDeskSelection(_:)), keyEquivalent: "", at: 0).target = self
        }
        let submenu = NSMenu()
        for (index, binding) in SourceCommand.bindings.enumerated() where usesTeX || !binding.command.needsTeX {
            let item = submenu.addItem(withTitle: binding.title + "    " + binding.hint,
                                       action: #selector(runCommand(_:)), keyEquivalent: "")
            item.tag = index
            item.target = self
        }
        menu.insertItem(withTitle: "源码操作", action: nil, keyEquivalent: "", at: 0).submenu = submenu
        return menu
    }

    @objc private func runCommand(_ item: NSMenuItem) {
        performSourceCommand(SourceCommand.bindings[item.tag].command)
    }

    func handleSourceKey(_ event: NSEvent) -> Bool {
        guard isEditable, !isHiddenOrHasHiddenAncestor, !hasMarkedText(),
              let binding = SourceCommand.bindings.first(where: { $0.matches(event) }),
              usesTeX || !binding.command.needsTeX else { return false }
        if binding.command == .complete && keyMatch == nil { return false }
        if event.isARepeat && [.line(.comment), .go, .toggleFold].contains(binding.command) { return true }
        performSourceCommand(binding.command)
        return true
    }

    func performSourceCommand(_ command: SourceCommand) {
        guard isEditable, !isHiddenOrHasHiddenAncestor, !hasMarkedText(),
              usesTeX || !command.needsTeX else { return }
        window?.makeFirstResponder(self)
        switch command {
        case .line(let action):
            guard selectedRanges.count == 1,
                  let edit = action.edit(in: string as NSString, selection: selectedRange()) else { return }
            if action == .select {
                setSelectedRange(edit.selection)
                scrollRangeToVisible(edit.selection)
            } else {
                let title = SourceCommand.bindings.first { $0.command == command }?.title ?? "编辑源码"
                applySourceEdit(edit, title: title)
            }
        case .go: onGo?()
        case .forward: forward?(selectedRange().location)
        case .toggleFold: _ = onToggleFold?()
        case .expandAll: onExpandAll?()
        case .complete: if keyMatch != nil { complete(nil) } else { NSSound.beep() }
        }
    }

    override func insertTab(_ sender: Any?) {
        if selectedRange().length > 0 && !hasMarkedText() { performSourceCommand(.line(.indent)) }
        else { super.insertTab(sender) }
    }

    override func insertBacktab(_ sender: Any?) {
        if hasMarkedText() { super.insertBacktab(sender) }
        else { performSourceCommand(.line(.outdent)) }
    }

    override func insertNewline(_ sender: Any?) {
        if usesTeX, isEditable, !hasMarkedText(), selectedRanges.count == 1, selectedRange().length == 0,
           let edit = SourceTyping.newline(in: string as NSString, caret: selectedRange().location) {
            applySourceEdit(edit, title: "换行")
        } else { super.insertNewline(sender) }
    }
}
