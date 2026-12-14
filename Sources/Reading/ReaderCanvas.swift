import PDFKit
import SwiftUI

enum SelectionAction: Int, CaseIterable {
  case highlight, removeHighlight, underline, strike, note, translate, copy

  var descriptor: (title: String, icon: String, key: String?, shifted: Bool) {
    switch self {
    case .highlight: ("高亮", "highlighter", "h", true)
    case .removeHighlight: ("取消高亮", "eraser", nil, false)
    case .underline: ("下划线", "underline", "u", false)
    case .strike: ("删除线", "strikethrough", "x", true)
    case .note: ("批注", "note.text.badge.plus", "m", true)
    case .translate: ("翻译", "character.bubble", "t", false)
    case .copy: ("复制", "doc.on.doc", "c", false)
    }
  }

  var inkMarkup: InkMarkup? {
    switch self {
    case .highlight: .highlight
    case .underline: .underline
    default: nil
    }
  }

  var hint: String {
    let d = descriptor
    guard let key = d.key else { return d.title }
    return d.title + "（" + (d.shifted ? "⇧" : "") + "⌘" + key.uppercased() + "）"
  }
}

final class ReadingPDF: DeskPDFView, DeskSelectionTranslating {
  private enum InkTarget {
    case selection(PDFSelection)
    case annotation(PDFAnnotation)
  }

  private struct InkChoice {
    let ink: AnnotationInk
    let markup: InkMarkup
    let target: InkTarget
  }

  weak var library: ReadingLibrary?

  private var monitor: Any?
  private var pending: DispatchWorkItem?
  private var sentenceClick: DispatchWorkItem?
  private let sentenceIndex = PDFSentenceIndex()
  private let palette = SelectionSurface()
  private var buttons: [NSButton] = []
  private lazy var inkMenuDelegate = InkPreviewDelegate { [weak self] item in self?.previewInk(item) }
  private let inkPreview = CAShapeLayer()
  private var uiScale: CGFloat = 1
  private var releaseAnchor: (page: PDFPage, point: NSPoint)?
  private var notePopover: NSPopover?
  var displayedRevision = -1
  override var undoManager: UndoManager? { library?.pdfUndo ?? super.undoManager }

  override func draw(_ page: PDFPage, to context: CGContext) {
    guard page.displaysAnnotations, page.annotations.contains(where: { $0 is MarginNote }) else {
      super.draw(page, to: context)
      return
    }
    super.draw(page, to: context)
    context.saveGState()
    page.transform(context, for: displayBox)
    for marker in NoteMargins.on(page).markers(on: page) where context.boundingBoxOfClipPath.intersects(marker.rect) {
      MarginNote.drawBubble(in: marker.rect, context: context)
    }
    context.restoreGState()
  }

  private func annotation(at point: CGPoint, on page: PDFPage) -> PDFAnnotation? {
    if page.annotations.contains(where: { $0 is MarginNote }),
       let marker = NoteMargins.on(page).markers(on: page).last(where: { $0.rect.insetBy(dx: -0.5, dy: -0.5).contains(point) }) {
      return marker.note
    }
    let native = page.annotation(at: point)
    return native is MarginNote ? nil : native
  }

  func configure(scale: CGFloat) {
    uiScale = scale
    if buttons.isEmpty {
      let click = PDFSentenceClick(target: nil, action: nil)
      click.delaysPrimaryMouseButtonEvents = false
      click.onStart = { [weak self] in self?.sentenceClick?.cancel() }
      click.onClick = { [weak self] point, _ in self?.selectSentence(at: point) }
      addGestureRecognizer(click)
      palette.wantsLayer = true
      palette.layer?.cornerRadius = 8
      palette.layer?.borderWidth = 1
      palette.isHidden = true
      addSubview(palette)
      for action in SelectionAction.allCases {
        let d = action.descriptor
        let name = String(describing: action)
        let image = Bundle.main.url(forResource: name, withExtension: "svg", subdirectory: "ReaderIcons")
          .flatMap { NSImage(contentsOf: $0) } ?? NSImage(systemSymbolName: d.icon, accessibilityDescription: d.title)
        image?.isTemplate = true
        let button: NSButton
        if let markup = action.inkMarkup {
          let colorButton = MarkupColorButton(title: d.title, target: self, action: #selector(clicked(_:)))
          colorButton.showColors = { [weak self] button in self?.pickInk(markup, from: button) }
          button = colorButton
        } else {
          button = NSButton(title: d.title, target: self, action: #selector(clicked(_:)))
        }
        button.image = image
        button.imagePosition = .imageAbove
        button.tag = action.rawValue
        button.isHidden = action == .removeHighlight
        button.toolTip = action.hint
        button.setAccessibilityLabel(action.hint)
        buttons.append(button)
        palette.addSubview(button)
      }
    }
    updateInkButtons()
    for button in buttons {
      button.isBordered = false
      button.font = .systemFont(ofSize: 10 * scale)
      button.image?.size = NSSize(width: 17 * scale, height: 17 * scale)
    }
    layoutButtons()
  }

  private func selectSentence(at location: CGPoint) {
    guard !palette.frame.contains(location) || palette.isHidden,
          let document, let page = page(for: location, nearest: false) else { return }
    let point = convert(location, to: page)
    if let mark = annotation(at: point, on: page), mark.type != "Highlight" { return }
    let fragments = sentenceIndex.sentence(at: point, on: page, in: document)
    guard !fragments.isEmpty else { return }
    let work = DispatchWorkItem { [weak self, weak document] in
      guard let self, let document, self.document === document, !self.isHiddenOrHasHiddenAncestor,
            NSEvent.pressedMouseButtons & 1 == 0 else { return }
      let parts = PDFSentenceIndex.selections(fragments, in: document)
      guard let selection = parts.first else { return }
      for part in parts.dropFirst() { selection.add(part) }
      self.setCurrentSelection(selection, animate: false)
    }
    sentenceClick = work
    DispatchQueue.main.asyncAfter(deadline: .now() + NSEvent.doubleClickInterval, execute: work)
  }

  private func layoutButtons() {
    let visible = buttons.filter { !$0.isHidden }
    guard !visible.isEmpty else { return }
    let hasRemoval = visible.contains { $0.tag == SelectionAction.removeHighlight.rawValue }
    let width = max(1, ((hasRemoval ? 48 : 40) * uiScale).rounded())
    let height = (39 * uiScale).rounded()
    let available = min(CGFloat(visible.count), max(1, (bounds.width - 18) / width))
    let columns = Int(available)
    let rows = (visible.count + columns - 1) / columns
    palette.setFrameSize(NSSize(width: CGFloat(columns) * width + 8, height: CGFloat(rows) * height + 6))
    for (i, button) in visible.enumerated() {
      button.frame = NSRect(x: 4 + CGFloat(i % columns) * width, y: 3 + CGFloat(rows - 1 - i / columns) * height,
                            width: width, height: height)
    }
  }

  private func updateInkButtons() {
    for case let button as MarkupColorButton in buttons {
      guard let action = SelectionAction(rawValue: button.tag), let markup = action.inkMarkup else { continue }
      button.ink = library?.ink(for: markup) ?? markup.defaultInk
      button.toolTip = action.hint + " · 点小箭头选色"
      button.setAccessibilityHelp(button.toolTip)
    }
  }

  private func swatch(_ ink: AnnotationInk) -> NSImage {
    let image = NSImage(size: NSSize(width: 56, height: 18), flipped: false) { bounds in
      let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 2), xRadius: 3, yRadius: 3)
      ink.color.setFill()
      shape.fill()
      NSColor.black.withAlphaComponent(0.25).setStroke()
      shape.stroke()
      return true
    }
    image.accessibilityDescription = ink.rawValue + "色"
    return image
  }

  private func inkMenu(_ markup: InkMarkup, target: InkTarget) -> NSMenu {
    let menu = NSMenu()
    menu.delegate = inkMenuDelegate
    let currentColor: NSColor?
    switch target {
    case .annotation(let mark): currentColor = mark.color.usingColorSpace(.sRGB)
    case .selection: currentColor = library?.ink(for: markup).color
    }
    for ink in AnnotationInk.allCases {
      let item = NSMenuItem(title: "", action: #selector(changeInk(_:)), keyEquivalent: "")
      item.target = self
      item.representedObject = InkChoice(ink: ink, markup: markup, target: target)
      item.image = swatch(ink)
      #if compiler(>=6.4)
      if #available(macOS 27, *) { item.preferredImageVisibility = .visible }
      #endif
      if let color = currentColor, abs(color.redComponent - ink.color.redComponent) < 0.01,
         abs(color.greenComponent - ink.color.greenComponent) < 0.01,
         abs(color.blueComponent - ink.color.blueComponent) < 0.01 {
        item.state = .on
      }
      menu.addItem(item)
    }
    return menu
  }

  private func previewInk(_ item: NSMenuItem?) {
    inkPreview.removeFromSuperlayer()
    guard let choice = item?.representedObject as? InkChoice else { return }
    let path = CGMutablePath()
    func add(_ bounds: CGRect, on page: PDFPage) {
      guard page.document === document else { return }
      let rect = choice.markup == .underline
        ? CGRect(x: bounds.minX, y: bounds.minY, width: bounds.width, height: 0.8)
        : bounds
      path.addRect(convert(rect, from: page))
    }
    switch choice.target {
    case .annotation(let mark):
      if let page = mark.page { add(mark.bounds, on: page) }
    case .selection(let selection):
      for line in selection.selectionsByLine() {
        for page in line.pages { add(line.bounds(for: page), on: page) }
      }
    }
    guard !path.isEmpty else { return }
    let opacity: CGFloat = choice.markup == .highlight ? 0.55 : 1
    wantsLayer = true
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    inkPreview.frame = bounds
    inkPreview.path = path
    inkPreview.fillColor = choice.ink.color.withAlphaComponent(opacity).cgColor
    layer?.addSublayer(inkPreview)
    CATransaction.commit()
  }

  private func pickInk(_ markup: InkMarkup, from sender: NSButton) {
    guard let selection = currentSelection?.copy() as? PDFSelection else { return }
    let origin = NSPoint(x: 0, y: sender.isFlipped ? sender.bounds.maxY : sender.bounds.minY)
    inkMenu(markup, target: .selection(selection)).popUp(positioning: nil, at: origin, in: sender)
    inkPreview.removeFromSuperlayer()
  }

  @objc private func changeInk(_ sender: NSMenuItem) {
    guard let choice = sender.representedObject as? InkChoice, let library else { return }
    switch choice.target {
    case .annotation(let mark): library.recolor(mark, ink: choice.ink)
    case .selection(let selection):
      library.rememberInk(choice.ink, for: choice.markup)
      updateInkButtons()
      perform(choice.markup == .highlight ? .highlight : .underline, selection)
    }
  }

  override func viewDidMoveToWindow() {
    if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
    NotificationCenter.default.removeObserver(self, name: .PDFViewSelectionChanged, object: self)
    NotificationCenter.default.removeObserver(self, name: .PDFViewScaleChanged, object: self)
    super.viewDidMoveToWindow()
    if let clip = documentView?.enclosingScrollView?.contentView {
      NotificationCenter.default.removeObserver(self, name: NSView.boundsDidChangeNotification, object: clip)
      if window != nil {
        clip.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(schedule), name: NSView.boundsDidChangeNotification, object: clip)
      }
    }
    guard window != nil else { pending?.cancel(); palette.isHidden = true; return }
    for name in [Notification.Name.PDFViewSelectionChanged, .PDFViewScaleChanged] {
      NotificationCenter.default.addObserver(self, selector: #selector(schedule), name: name, object: self)
    }
    monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .leftMouseUp, .rightMouseDown]) { [weak self] event in
      guard let self, !self.isHiddenOrHasHiddenAncestor, event.window === self.window else { return event }
      if event.type != .keyDown {
        guard let root = self.window?.contentView, let hit = root.hitTest(root.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow),
              hit === self || hit.isDescendant(of: self), !hit.isDescendant(of: self.palette) else { return event }
        let point = self.convert(event.locationInWindow, from: nil)
        guard let page = self.page(for: point, nearest: true) else { return event }
        let pagePoint = self.convert(point, to: page)
        if event.type == .leftMouseUp {
          self.releaseAnchor = (page, pagePoint)
          self.schedule()
        } else if let mark = self.annotation(at: pagePoint, on: page) {
          if event.type == .leftMouseDown && mark.type == "Text" { self.openNote(mark); return nil }
          if event.type == .rightMouseDown && ["Text", "Highlight", "Underline", "StrikeOut"].contains(mark.type ?? ""),
             self.document?.allowsCommenting == true {
            let menu = NSMenu()
            if let markup = InkMarkup(annotation: mark) {
              menu.addItem(withTitle: markup.title + "颜色", action: nil, keyEquivalent: "")
                .submenu = self.inkMenu(markup, target: .annotation(mark))
            }
            let remove = menu.addItem(withTitle: "删除标记", action: #selector(self.removeMark(_:)), keyEquivalent: "")
            remove.representedObject = mark; remove.target = self
            NSMenu.popUpContextMenu(menu, with: event, for: self)
            return nil
          }
        }
        return event
      }
      guard let responder = self.window?.firstResponder as? NSView, responder === self || responder.isDescendant(of: self),
            let selection = self.currentSelection, selection.string?.isEmpty == false else { return event }
      if event.keyCode == 53 { self.pending?.cancel(); self.palette.isHidden = true; return event }
      guard let action = SelectionAction.allCases.first(where: { action in
        let d = action.descriptor
        guard let key = d.key else { return false }
        return event.charactersIgnoringModifiers?.lowercased() == key && event.modifierFlags.intersection([.command,.option,.shift,.control]) == (d.shifted ? [.command,.shift] : [.command])
      }) else { return event }
      self.perform(action, selection)
      return nil
    }
  }

  @objc private func schedule() {
    pending?.cancel()
    let task = DispatchWorkItem { [weak self] in self?.positionPalette() }
    pending = task
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: task)
  }

  private func positionPalette() {
    guard window != nil, !isHiddenOrHasHiddenAncestor, NSEvent.pressedMouseButtons & 1 == 0,
          let selection = currentSelection, selection.string?.isEmpty == false else { palette.isHidden = true; return }
    let viewport = visibleRect.insetBy(dx: 4, dy: 4)
    guard !viewport.isEmpty else { palette.isHidden = true; return }
    let last = selection.selectionsByLine().last ?? selection
    let visible = selection.pages.contains { convert(selection.bounds(for: $0), from: $0).intersects(viewport) }
    guard visible, let page = last.pages.last else { palette.isHidden = true; return }
    if let remove = buttons.first(where: { $0.tag == SelectionAction.removeHighlight.rawValue }) {
      remove.isHidden = !(library?.canRemoveHighlight(in: selection) ?? false)
    }
    layoutButtons()
    let rect = convert(last.bounds(for: page), from: page)
    var point = NSPoint(x: rect.maxX, y: isFlipped ? rect.maxY : rect.minY)
    if let anchor = releaseAnchor, selection.pages.contains(anchor.page) {
      point = convert(anchor.point, from: anchor.page)
    }
    let size = palette.frame.size
    let right = point.x + 8
    let x = right + size.width <= viewport.maxX ? right : point.x - size.width - 8
    let below = isFlipped ? point.y + 8 : point.y - size.height - 8
    let above = isFlipped ? point.y - size.height - 8 : point.y + 8
    let y = below >= viewport.minY && below + size.height <= viewport.maxY ? below : above
    palette.setFrameOrigin(NSPoint(x: max(viewport.minX, min(x, viewport.maxX - size.width)),
                                   y: max(viewport.minY, min(y, viewport.maxY - size.height))))
    for button in buttons { button.isEnabled = allowed(SelectionAction(rawValue: button.tag) ?? .highlight) }
    addSubview(palette, positioned: .above, relativeTo: nil)
    palette.isHidden = false
  }

  private func allowed(_ action: SelectionAction) -> Bool {
    switch action {
    case .translate, .copy: document?.allowsCopying == true
    default: document?.allowsCommenting == true
    }
  }
  @objc private func clicked(_ button: NSButton) {
    guard let action = SelectionAction(rawValue: button.tag), let selection = currentSelection else { return }
    perform(action, selection)
  }
  private func perform(_ action: SelectionAction, _ selection: PDFSelection) {
    guard allowed(action) else { NSSound.beep(); return }
    switch action {
    case .highlight: library?.annotate(note: nil, selection: selection)
    case .removeHighlight: library?.removeHighlight(in: selection)
    case .underline: library?.annotate(note: nil, markup: .underline, selection: selection)
    case .strike: library?.annotate(note: nil, markup: .strikeOut, selection: selection)
    case .note: showNote(selection: selection.copy() as? PDFSelection, mark: nil)
    case .translate: library?.translate(selection.string)
    case .copy: copy(nil)
    }
    pending?.cancel()
    palette.isHidden = true
  }
  @objc private func removeMark(_ item: NSMenuItem) {
    if let mark = item.representedObject as? PDFAnnotation { library?.revise(mark, note: nil) }
  }

  func openNote(_ mark: PDFAnnotation) { showNote(selection: nil, mark: mark) }
  private func showNote(selection: PDFSelection?, mark: PDFAnnotation?) {
    guard let library, let page = mark?.page ?? selection?.pages.first, page.document === document else { return }
    let marker = mark.flatMap { target in NoteMargins.on(page).markers(on: page).first { $0.note === target } }
    let bounds = marker?.rect ?? mark?.bounds ?? selection!.bounds(for: page)
    let anchor = convert(bounds, from: page).intersection(visibleRect)
    let popover = NSPopover()
    popover.behavior = .transient
    notePopover?.close()
    notePopover = popover
    popover.contentViewController = NSHostingController(rootView:
      StickyNoteEditor(text: mark?.contents ?? "", writable: document?.allowsCommenting == true) { [weak popover] text in
        if let text {
          if let mark { library.revise(mark, note: text) }
          else { library.annotate(note: text, selection: selection) }
        }
        popover?.close()
      })
    popover.show(relativeTo: anchor.isNull ? visibleRect : anchor, of: self, preferredEdge: .maxX)
  }
  @objc func translateDeskSelection(_ sender: Any?) { if let selection = currentSelection { perform(.translate, selection) } }
}

struct ReaderCanvas: NSViewRepresentable {
  let library: ReadingLibrary
  let document: PDFDocument?
  @Environment(\.colorScheme) private var scheme
  @Environment(\.deskTabActive) private var active
  @AppStorage("pdf.nightPaper") private var nightPaper = true
  @Environment(\.interfaceScale) private var scale
  static func dismantleNSView(_ view: ReadingPDF, coordinator: ()) {
    if let library = view.library, view.document === library.document { library.viewport = PDFViewport(view) }
  }
  func makeNSView(context: Context) -> ReadingPDF {
    let view = ReadingPDF()
    view.isHidden = !active
    view.autoScales = true
    view.displayMode = .singlePageContinuous
    view.backgroundColor = DeskChrome.canvasColor
    view.library = library
    library.view = view
    return view
  }
  func updateNSView(_ view: ReadingPDF, context: Context) {
    if view.isHidden == active { view.isHidden = !active }
    view.nightPaper = scheme == .dark && nightPaper
    view.configure(scale: scale)
    if view.displayedRevision != library.annotationRevision {
      view.displayedRevision = library.annotationRevision
      if view.document === document { view.redrawTiles() }
    }
    guard view.document !== document else { return }
    let n = library.page
    view.document = document
    if let p = document?.page(at: n) { view.go(to: p) }
    if let destination = library.pendingDestination, let page = destination.page, page.document === document {
      library.pendingDestination = nil
      DispatchQueue.main.async { [weak view] in if view?.document === document { view?.go(to: destination) } }
    } else if let saved = library.viewport {
      DispatchQueue.main.async { [weak view] in
        if let view, view.document === document { saved.restore(in: view) }
      }
    }
  }
}

private final class InkPreviewDelegate: NSObject, NSMenuDelegate {
  let preview: (NSMenuItem?) -> Void
  init(_ preview: @escaping (NSMenuItem?) -> Void) { self.preview = preview }
  func menu(_ menu: NSMenu, willHighlight item: NSMenuItem?) { preview(item) }
  func menuDidClose(_ menu: NSMenu) { preview(nil) }
}

private final class MarkupColorButton: NSButton {
  var ink = AnnotationInk.yellow { didSet { needsDisplay = true } }
  var showColors: ((NSButton) -> Void)?
  private var arrowWidth: CGFloat { bounds.width * 0.28 }

  override func mouseDown(with event: NSEvent) {
    let point = convert(event.locationInWindow, from: nil)
    if point.x >= bounds.maxX - arrowWidth || event.modifierFlags.contains(.control) {
      if isEnabled { showColors?(self) }
    } else { super.mouseDown(with: event) }
  }
  override func rightMouseDown(with event: NSEvent) { if isEnabled { showColors?(self) } }
  override func accessibilityPerformShowMenu() -> Bool {
    guard isEnabled else { return false }
    showColors?(self)
    return true
  }
  override func keyDown(with event: NSEvent) {
    if event.keyCode == 125 && isEnabled { showColors?(self) } else { super.keyDown(with: event) }
  }
  override func draw(_ dirtyRect: NSRect) {
    super.draw(dirtyRect)
    let scale = bounds.height / 39
    let y = bounds.midY + (isFlipped ? 0 : -2 * scale)
    ink.color.setFill()
    NSBezierPath(roundedRect: NSRect(x: bounds.midX - 7 * scale, y: y, width: 14 * scale, height: 2.5 * scale),
                 xRadius: scale, yRadius: scale).fill()
    let x = bounds.maxX - arrowWidth / 2
    let center = bounds.midY + (isFlipped ? -7 : 7) * scale
    let path = NSBezierPath()
    path.move(to: NSPoint(x: x - 2.5 * scale, y: center))
    path.line(to: NSPoint(x: x, y: center + (isFlipped ? 2.5 : -2.5) * scale))
    path.line(to: NSPoint(x: x + 2.5 * scale, y: center))
    path.lineWidth = 1.2 * scale
    NSColor.secondaryLabelColor.setStroke()
    path.stroke()
  }
}

private final class SelectionSurface: NSView {
  override var wantsUpdateLayer: Bool { true }
  override func updateLayer() {
    let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    layer?.backgroundColor = (dark ? NSColor.black : NSColor.white).cgColor
    layer?.borderColor = (dark ? NSColor.white : NSColor.black).withAlphaComponent(0.19).cgColor
  }
  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    needsDisplay = true
  }
}

private struct StickyNoteEditor: View {
  @State var text: String
  let writable: Bool
  let finish: (String?) -> Void
  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Label("便签", systemImage: "note.text").font(.headline)
      TextEditor(text: $text).font(.body).scrollContentBackground(.hidden)
        .frame(width: 240, height: 90).disabled(!writable)
      HStack {
        Spacer()
        Button("关闭") { finish(nil) }.keyboardShortcut(.cancelAction)
        if writable {
          Button("保存") { finish(text) }.keyboardShortcut(.defaultAction)
            .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
      }
    }.padding(12).foregroundStyle(.black)
      .background(Color(red: 1, green: 0.94, blue: 0.72)).environment(\.colorScheme, .light)
  }
}
