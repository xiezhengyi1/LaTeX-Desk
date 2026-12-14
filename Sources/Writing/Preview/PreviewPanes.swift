import SwiftUI
import AppKit
import PDFKit
import Quartz

struct PDFPane: NSViewRepresentable {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.deskTabActive) private var active
    @AppStorage("pdf.nightPaper") private var nightPaper = true
    let url: URL
    var visible = true
    var temporary = false
    var index: PreviewIndex?
    var target: PDFPoint?
    var onReverse: ((PDFPoint, String?) -> Void)?
    var onTranslate: ((String) -> Void)?

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> PDFView {
        let view = NavigablePDFView()
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        view.autoScales = true
        view.backgroundColor = DeskChrome.canvasColor
        view.isHidden = !active || !visible
        return view
    }

    func updateNSView(_ view: PDFView, context: Context) {
        let coordinator = context.coordinator
        if let navigable = view as? NavigablePDFView {
            navigable.setPaneVisible(active && visible)
            navigable.nightPaper = scheme == .dark && nightPaper
            navigable.reverse = onReverse
            navigable.translate = onTranslate
        }
        if coordinator.current != url { load(url, view: view, coordinator: coordinator) }
        if let target, coordinator.target != target.id,
           let page = view.document?.page(at: target.page - 1) {
            coordinator.target = target.id
            let box = page.bounds(for: .mediaBox)
            let point = CGPoint(x: box.minX + target.x, y: box.maxY - target.y)
            view.go(to: CGRect(x: point.x - 12, y: point.y - 15, width: 80, height: 40), on: page)
            if let word = page.selectionForWord(at: point) { view.setCurrentSelection(word, animate: true) }
        }
    }

    private func load(_ url: URL, view: PDFView, coordinator: Coordinator) {
        let previous = coordinator.index
        if let previous, let index, view.document != nil, previous.equivalent(to: index) {
            coordinator.current = url
            coordinator.index = index
            return
        }
        let data = temporary ? try? Data(contentsOf:url, options:.mappedIfSafe) : nil
        guard let next = data.flatMap(PDFDocument.init(data:)) ?? PDFDocument(url:url) else { return }
        coordinator.current = url
        coordinator.index = index
        let anchor = PDFViewport(view)
        if let current = view.document, let previous, let index,
           previous.patchable, index.patchable, previous.catalog == index.catalog,
           current.pageCount == previous.pages.count,
           patch(current, from:next, previous:previous, index:index, view:view) {
            anchor?.restore(in:view)
            return
        }
        (view as? NavigablePDFView)?.resetReading()
        view.document = next
        if let anchor {
            view.autoScales = false
            view.layoutDocumentView()
            anchor.restore(in:view)
        } else {
            view.autoScales = true
            view.layoutDocumentView()
            let fit = view.scaleFactorForSizeToFit
            if fit.isFinite && fit > 0 { view.autoScales = false; view.scaleFactor = fit }
        }
    }

    private func patch(_ current: PDFDocument, from next: PDFDocument, previous: PreviewIndex,
                       index: PreviewIndex, view: PDFView) -> Bool {
        let changes = index.pages.difference(from:previous.pages)
        guard changes.removals.count < current.pageCount else { return false }
        let removed = changes.removals.compactMap { change -> Int? in
            if case .remove(let i,_,_) = change { return i }; return nil
        }
        let inserted = changes.insertions.compactMap { change -> (Int, PDFPage)? in
            guard case .insert(let i,_,_) = change, let page = next.page(at:i) else { return nil }
            return (i,page)
        }
        guard inserted.count == changes.insertions.count else { return false }
        let retired = Set(removed.compactMap { current.page(at:$0).map(ObjectIdentifier.init) })
        let selection = view.currentSelection
        let keepSelection = selection?.pages.allSatisfy { !retired.contains(ObjectIdentifier($0)) } == true
        if selection != nil && !keepSelection { view.clearSelection() }
        (view as? NavigablePDFView)?.retire(retired)
        for i in removed.sorted(by:>) { current.removePage(at:i) }
        for (i,page) in inserted { current.insert(page,at:i) }

        // Imported pages, and links on retained pages, must target pages in the displayed document.
        for (i, links) in index.links.enumerated() where !links.isEmpty {
            guard let page = current.page(at:i) else { return false }
            let annotations = page.annotations
            for (n, target) in links {
                guard annotations.indices.contains(n), let dest = target.resolved(in:current) else { return false }
                annotations[n].action = PDFActionGoTo(destination:dest)
            }
        }
        if let outline = current.outlineRoot {
            var n = 0
            func rebind(_ item: PDFOutline) {
                if n < index.outline.count, let target = index.outline[n] { item.destination = target.resolved(in:current) }
                n += 1
                for i in 0..<item.numberOfChildren { if let child = item.child(at:i) { rebind(child) } }
            }
            rebind(outline)
        }
        if !changes.isEmpty { view.layoutDocumentView() }
        if let selection, keepSelection, view.currentSelection !== selection { view.setCurrentSelection(selection,animate:false) }
        return true
    }

    final class Coordinator {
        var current: URL?
        var target: UUID?
        var index: PreviewIndex?
    }
}

struct AssetPreview: NSViewRepresentable {
    @Environment(\.deskTabActive) private var active
    let url: URL
    var visible = true

    func makeNSView(context: Context) -> QLPreviewView {
        let view: QLPreviewView = QLPreviewView(frame: .zero, style: .normal)
        view.isHidden = !active || !visible
        return view
    }

    func updateNSView(_ view: QLPreviewView, context: Context) {
        let hidden = !active || !visible
        if view.isHidden != hidden { view.isHidden = hidden }
        if view.previewItem?.previewItemURL != url {
            view.previewItem = url as NSURL
        }
    }

    static func dismantleNSView(_ view: QLPreviewView, coordinator: ()) {
        view.close()
    }
}
