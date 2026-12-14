import PDFKit

enum PDFHighlightRemoval {
  struct Edit {
    let page: PDFPage
    let original: PDFAnnotation
    fileprivate let remaining: [Quad]

    func replacement() -> PDFAnnotation? {
      guard !remaining.isEmpty else { return nil }
      let bounds = remaining.reduce(CGRect.null) { $0.union($1.bounds) }
      var properties = original.annotationKeyValues
      for key in [PDFAnnotationKey.rect, .quadPoints, .appearanceDictionary, .appearanceState, .page] {
        properties.removeValue(forKey: key.rawValue)
      }
      let mark = PDFAnnotation(bounds: bounds, forType: .highlight, withProperties: properties)
      mark.quadrilateralPoints = remaining.flatMap { quad in
        quad.points.map { NSValue(point: CGPoint(x: $0.x - bounds.minX, y: $0.y - bounds.minY)) }
      }
      return mark
    }
  }

  static func edits(in document: PDFDocument, selection: PDFSelection) -> [Edit] {
    selection.pages.flatMap { page -> [Edit] in
      guard page.document === document else { return [] }
      let lines = (0..<selection.numberOfTextRanges(on: page)).flatMap { index -> [CGRect] in
        let range = selection.range(at: index, on: page)
        guard range.location != NSNotFound, range.length > 0,
              let selected = page.selection(for: range) else { return [] }
        return selected.selectionsByLine().map { $0.bounds(for: page) }.filter { !$0.isEmpty }
      }
      guard !lines.isEmpty else { return [] }
      return page.annotations.compactMap { mark in
        guard mark.type == "Highlight", lines.contains(where: { $0.intersects(mark.bounds) }) else { return nil }
        var changed = false
        let remaining = Quad.from(mark).flatMap { quad -> [Quad] in
          guard let pieces = quad.subtracting(lines) else { return [quad] }
          changed = true
          return pieces
        }
        return changed ? Edit(page: page, original: mark, remaining: remaining) : nil
      }
    }
  }

  fileprivate struct Quad {
    let points: [CGPoint] // PDFKit Z order: upper left, upper right, lower left, lower right.

    var bounds: CGRect {
      let x = points.map(\.x), y = points.map(\.y)
      return CGRect(x: x.min()!, y: y.min()!, width: x.max()! - x.min()!, height: y.max()! - y.min()!)
    }

    static func from(_ mark: PDFAnnotation) -> [Self] {
      let box = mark.bounds
      guard let points = mark.quadrilateralPoints, !points.isEmpty, points.count % 4 == 0 else {
        return [Self(points: corners(of: box))]
      }
      return stride(from: 0, to: points.count, by: 4).map { offset in
        Self(points: points[offset..<(offset + 4)].map {
          let point = $0.pointValue
          return CGPoint(x: point.x + box.minX, y: point.y + box.minY)
        })
      }
    }

    // Clip along the direction of the text, keeping each surviving part of a quad.
    // The cross-axis overlap check avoids trimming a highlight on a neighboring line.
    func subtracting(_ lines: [CGRect]) -> [Self]? {
      let start = midpoint(points[0], points[2]), end = midpoint(points[1], points[3])
      let length = hypot(end.x - start.x, end.y - start.y)
      guard length.isFinite, length > 0 else { return nil }
      let x = (end.x - start.x) / length, y = (end.y - start.y) / length
      func along(_ point: CGPoint) -> CGFloat { (point.x - start.x) * x + (point.y - start.y) * y }
      func across(_ point: CGPoint) -> CGFloat { (point.y - start.y) * x - (point.x - start.x) * y }
      let sides = points.map(across)
      let minSide = sides.min()!, maxSide = sides.max()!
      let cuts: [Range<CGFloat>] = lines.compactMap { line in
        let corners = Self.corners(of: line)
        let span = corners.map(across)
        let near = span.min()!, far = span.max()!
        let overlap = min(maxSide, far) - max(minSide, near)
        guard overlap > 0, overlap >= 0.5 * min(maxSide - minSide, far - near) else { return nil }
        let ends = corners.map(along)
        let lower = max(0, ends.min()!), upper = min(length, ends.max()!)
        return upper - lower > 0.2 ? lower..<upper : nil
      }.sorted { $0.lowerBound < $1.lowerBound }
      guard !cuts.isEmpty else { return nil }
      var rest = [Self]()
      var startOfRest: CGFloat = 0
      for cut in cuts {
        if cut.lowerBound - startOfRest > 0.2 { rest.append(piece(startOfRest / length, cut.lowerBound / length)) }
        startOfRest = max(startOfRest, cut.upperBound)
      }
      if length - startOfRest > 0.2 { rest.append(piece(startOfRest / length, 1)) }
      return rest
    }

    private func piece(_ first: CGFloat, _ last: CGFloat) -> Self {
      func at(_ t: CGFloat, between a: CGPoint, and b: CGPoint) -> CGPoint {
        CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
      }
      return Self(points: [
        at(first, between: points[0], and: points[1]), at(last, between: points[0], and: points[1]),
        at(first, between: points[2], and: points[3]), at(last, between: points[2], and: points[3])
      ])
    }

    private func midpoint(_ a: CGPoint, _ b: CGPoint) -> CGPoint {
      CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
    }

    private static func corners(of rect: CGRect) -> [CGPoint] {
      [CGPoint(x: rect.minX, y: rect.maxY), CGPoint(x: rect.maxX, y: rect.maxY),
       CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY)]
    }
  }
}
