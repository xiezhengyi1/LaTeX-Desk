import SwiftUI
import UniformTypeIdentifiers

enum WritingPaneTab: Codable, Hashable, Identifiable {
    case file(URL), preview, translation

    var id: Self { self }

    var file: URL? {
        if case .file(let url) = self { return url }
        return nil
    }
}

enum WritingTabInsertion: Equatable {
    case before(WritingPaneTab)
    case end
}

struct WritingPaneTabs {
    private(set) var items: [WritingPaneTab]
    private(set) var selected: WritingPaneTab?

    init(_ initial: WritingPaneTab? = nil) {
        items = initial.map { [$0] } ?? []
        selected = initial
    }

    mutating func open(_ tab: WritingPaneTab, at insertion: WritingTabInsertion? = nil) {
        if let insertion { insert(tab, at: insertion) }
        else if !items.contains(tab) { items.append(tab) }
        selected = tab
    }

    mutating func insert(_ tab: WritingPaneTab, at insertion: WritingTabInsertion) {
        if insertion == .before(tab), items.contains(tab) { return }
        items.removeAll { $0 == tab }
        let index: Int
        switch insertion {
        case .before(let neighbor): index = items.firstIndex(of: neighbor) ?? items.endIndex
        case .end: index = items.endIndex
        }
        items.insert(tab, at: index)
    }

    mutating func close(_ tab: WritingPaneTab) {
        guard let index = items.firstIndex(of: tab) else { return }
        items.remove(at: index)
        if selected == tab {
            selected = items.isEmpty ? nil : items[min(index, items.count - 1)]
        }
    }

    mutating func remapFiles(_ map: (URL) -> URL?) {
        func remap(_ tab: WritingPaneTab) -> WritingPaneTab? {
            guard let file = tab.file else { return tab }
            return map(file).map(WritingPaneTab.file)
        }
        var seen = Set<WritingPaneTab>()
        items = items.compactMap(remap).filter { seen.insert($0).inserted }
        selected = selected.flatMap(remap) ?? items.first
    }
}

enum WritingTabDrag: Codable {
    case projectFile(URL)
    case openTab(workspace: UUID, pane: DeskPane, tab: WritingPaneTab)

    static let type = UTType(exportedAs: "local.aitool.latexdesk.project-file", conformingTo: .data)

    static var pasteboardType: NSPasteboard.PasteboardType { NSPasteboard.PasteboardType(type.identifier) }

    func provider(named name: String) -> NSItemProvider {
        let provider = NSItemProvider()
        provider.suggestedName = name
        provider.registerDataRepresentation(forTypeIdentifier: Self.type.identifier, visibility: .ownProcess) { handler in
            do { handler(try JSONEncoder().encode(self), nil) }
            catch { handler(nil, error) }
            return nil
        }
        return provider
    }
}

@MainActor
final class WritingDropFeedback: ObservableObject {
    @Published private(set) var isTargeted = false
    private var native = false
    private(set) var hosting = false

    func update(_ active: Bool, native: Bool) {
        if native { self.native = active } else { hosting = active }
        let targeted = self.native || hosting
        if targeted != isTargeted { isTargeted = targeted }
    }
}

struct WritingDropTarget {
    let feedback: WritingDropFeedback
    let accept: (WritingTabDrag) -> Void

    func recognizes(_ sender: NSDraggingInfo) -> Bool {
        sender.draggingPasteboard.types?.contains(WritingTabDrag.pasteboardType) == true
    }

    @MainActor func receive(_ sender: NSDraggingInfo) -> Bool {
        feedback.update(false, native: true)
        guard let data = sender.draggingPasteboard.data(forType: WritingTabDrag.pasteboardType),
              let tab = try? JSONDecoder().decode(WritingTabDrag.self, from: data) else { return false }
        DispatchQueue.main.async { accept(tab) }
        return true
    }
}
