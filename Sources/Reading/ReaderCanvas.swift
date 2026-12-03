import PDFKit
import SwiftUI

final class ReadingPDF: PDFView, DeskSelectionTranslating {
  weak var library: ReadingLibrary?
  @objc func translateDeskSelection(_ sender: Any?) { library?.translate(currentSelection?.string) }
}
struct ReaderCanvas: NSViewRepresentable {
  let library: ReadingLibrary
  let document: PDFDocument?
  func makeNSView(context: Context) -> ReadingPDF {
    let view = ReadingPDF()
    view.autoScales = true
    view.displayMode = .singlePageContinuous
    view.library = library
    library.view = view
    return view
  }
  func updateNSView(_ view: ReadingPDF, context: Context) {
    guard view.document !== document else { return }
    let n = library.paper?.page ?? 0
    view.document = document
    if let p = document?.page(at: n) { view.go(to: p) }
  }
}
