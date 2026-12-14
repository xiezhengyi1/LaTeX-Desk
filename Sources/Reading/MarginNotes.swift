import PDFKit

/// Keep the original PDF annotation and its comment. The reader draws a smaller
/// marker in page space so an imported note can move visually without rewriting it.
final class MarginNote: PDFAnnotation {
  var shownInReader = false
  var createdHere = false

  override func draw(with box: PDFDisplayBox, in context: CGContext) {
    if createdHere { Self.drawBubble(in: bounds, context: context) }
    else { super.draw(with: box, in: context) }
  }

  static func drawBubble(in rect: CGRect, context: CGContext) {
    guard !rect.isEmpty else { return }
    context.saveGState()
    defer { context.restoreGState() }
    context.translateBy(x: rect.minX, y: rect.minY)
    context.scaleBy(x: rect.width / 12, y: rect.height / 11)
    let body = CGPath(roundedRect: CGRect(x: 0, y: 2, width: 12, height: 9),
                      cornerWidth: 2.4, cornerHeight: 2.4, transform: nil)
    context.setFillColor(red: 1, green: 0.79, blue: 0, alpha: 1)
    context.addPath(body)
    context.move(to: CGPoint(x: 2.4, y: 2.8))
    context.addLine(to: CGPoint(x: 2.4, y: 0))
    context.addLine(to: CGPoint(x: 5.8, y: 2.8))
    context.closePath()
    context.fillPath()
    context.setStrokeColor(gray: 0.08, alpha: 1)
    context.setLineCap(.round)
    context.setLineWidth(0.76)
    for (y, end) in [(7.6, 8.9), (5.3, 7.0)] {
      context.move(to: CGPoint(x: 3, y: y))
      context.addLine(to: CGPoint(x: end, y: y))
    }
    context.strokePath()
  }
}

final class ReadingAnnotationDelegate: NSObject, PDFDocumentDelegate {
  static let shared = ReadingAnnotationDelegate()
  func `class`(forAnnotationType type: String) -> AnyClass {
    type == "Text" ? MarginNote.self : PDFAnnotation.self
  }
}

/// PDFKit paints an additional interactive icon above the page tiles. Keep its
/// display flag off in the reader, restoring it while writing the standard PDF.
final class ReadingNoteDisplay {
  private let suppressed = NSHashTable<MarginNote>.weakObjects()

  func load(_ document: PDFDocument?) {
    suppressed.removeAllObjects()
    guard let document else { return }
    document.delegate = ReadingAnnotationDelegate.shared
    for index in 0..<document.pageCount {
      guard let page = document.page(at: index) else { continue }
      for case let note as MarginNote in page.annotations { prepare(note) }
    }
  }

  func prepare(_ note: MarginNote) {
    guard note.shouldDisplay else { return }
    note.shownInReader = true
    note.shouldDisplay = false
    suppressed.add(note)
  }

  func data(for document: PDFDocument) -> Data? {
    let notes = suppressed.allObjects.filter { $0.page?.document === document }
    for note in notes { note.shouldDisplay = true }
    defer { for note in notes { note.shouldDisplay = false } }
    return document.dataRepresentation()
  }
}

final class NoteMargins {
  private static let pages = NSCache<PDFPage, NoteMargins>()
  static func on(_ page: PDFPage) -> NoteMargins {
    if let cached = pages.object(forKey: page) { return cached }
    let layout = NoteMargins(page)
    pages.countLimit = 24
    pages.setObject(layout, forKey: page)
    return layout
  }

  private let crop: CGRect
  private let obstacles: [CGRect]
  private let textRuns: [CGRect]
  private struct NotePosition: Equatable {
    let note: MarginNote
    let bounds: CGRect
  }
  private var positions = [NotePosition]()
  private var placed = [(note: MarginNote, rect: CGRect)]()
  private let lock = NSLock()
  private let size = CGSize(width: 11, height: 10)

  private init(_ page: PDFPage) {
    crop = page.bounds(for: .cropBox).insetBy(dx: 1, dy: 1)
    var runs: [CGRect] = []
    let text = (page.string ?? "") as NSString
    // PDFKit sometimes groups both columns into a single selection line. Retain
    // contiguous runs of glyphs so the real column gutter remains available.
    var run = CGRect.null
    for i in 0..<page.numberOfCharacters {
      if i < text.length, let scalar = Unicode.Scalar(text.character(at: i)),
         CharacterSet.whitespacesAndNewlines.contains(scalar) { continue }
      let glyph = page.characterBounds(at: i).standardized
      guard !glyph.isEmpty, !glyph.isInfinite, glyph.width.isFinite else { continue }
      if !run.isNull, abs(glyph.midY - run.midY) <= min(glyph.height, run.height) * 0.4,
         run.insetBy(dx: -4, dy: 0).intersects(glyph) {
        run = run.union(glyph)
      } else {
        if !run.isNull { runs.append(run) }
        run = glyph
      }
    }
    if !run.isNull { runs.append(run) }
    textRuns = runs
    let blocks = runs + pageImagePaths(page).map(\.boundingBoxOfPath)
    obstacles = blocks.map { $0.insetBy(dx: -1.5, dy: -0.8) }
  }

  /// The anchor is the preferred top-left corner in PDF coordinates.
  func freeRect(near anchor: CGPoint, avoiding markers: [CGRect]) -> CGRect? {
    guard crop.width >= size.width, crop.height >= size.height else { return nil }
    // Align with the end of the actual line even when just one word was selected.
    let row = textRuns.filter {
      $0.minX <= anchor.x && anchor.x < $0.maxX &&
      $0.minY < anchor.y && $0.maxY > anchor.y - size.height
    }.min { abs($0.midY - (anchor.y - size.height / 2)) < abs($1.midY - (anchor.y - size.height / 2)) }
    let preferredX = row.map { $0.maxX + 2 } ?? anchor.x
    let obstacles = obstacles + markers.map { $0.insetBy(dx: -1.5, dy: -1) }
    let baseY = min(max(crop.minY, anchor.y - size.height), crop.maxY - size.height)
    // A free interval can start/end at an obstacle edge. Searching those rows
    // also finds small gaps missed by a fixed vertical grid.
    let upper = crop.maxY - size.height
    var candidates: Set<CGFloat> = [baseY, crop.minY, upper]
    for rect in obstacles {
      let below = rect.minY - size.height
      if below >= crop.minY && below <= upper { candidates.insert(below) }
      if rect.maxY >= crop.minY && rect.maxY <= upper { candidates.insert(rect.maxY) }
    }
    let rows = candidates.sorted { a, b in
      let da = abs(a - baseY), db = abs(b - baseY)
      return da == db ? a > b : da < db
    }
    var best: CGRect?
    var cost = CGFloat.infinity
    for y in rows {
      let dy = abs(y - baseY)
      if dy > cost { break }
      var left = crop.minX
      func consider(_ right: CGFloat) {
        guard right - left >= size.width else { return }
        let x = min(max(left, preferredX), right - size.width)
        let score = 2 * abs(x - preferredX) + dy + (x + size.width <= preferredX ? 3 : 0)
        if score < cost { cost = score; best = CGRect(origin: CGPoint(x: x, y: y), size: size) }
      }
      let blocked = obstacles.filter { $0.minY < y + size.height && $0.maxY > y }
        .sorted { $0.minX < $1.minX }
      for rect in blocked {
        consider(min(rect.minX, crop.maxX))
        left = max(left, rect.maxX)
        if left >= crop.maxX { break }
      }
      consider(crop.maxX)
      if cost == 0 { break }
    }
    return best
  }

  func markers(on page: PDFPage) -> [(note: MarginNote, rect: CGRect)] {
    let notes = page.annotations.compactMap { mark -> NotePosition? in
      guard let note = mark as? MarginNote, note.shownInReader else { return nil }
      return NotePosition(note: note, bounds: note.bounds)
    }
    lock.lock()
    defer { lock.unlock() }
    if positions == notes { return placed }
    positions = notes
    placed.removeAll(keepingCapacity: true)
    for item in notes {
      let anchor = CGPoint(x: item.bounds.minX, y: item.bounds.maxY)
      if let rect = freeRect(near: anchor, avoiding: placed.map(\.rect)) { placed.append((item.note, rect)) }
    }
    return placed
  }
}
