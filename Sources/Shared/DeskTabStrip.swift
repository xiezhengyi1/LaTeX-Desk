import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct DeskTabDrop<ID: Hashable> {
    let type: UTType
    let receive: ([NSItemProvider], ID?) -> Bool
}

struct DeskTabStrip<Item: Identifiable, Tab: View, Entry: View>: View {
    let items: [Item]
    let selected: Item.ID?
    let spacing: CGFloat
    let select: (Item) -> Void
    var drop: DeskTabDrop<Item.ID>? = nil
    @ViewBuilder let tab: (Item) -> Tab
    @ViewBuilder let entry: (Item) -> Entry

    @Environment(\.interfaceScale) private var scale
    @Namespace private var coordinates
    @State private var frames: [Item.ID: CGRect] = [:]
    @State private var contentWidth: CGFloat = 0
    @State private var stripWidth: CGFloat = 0
    @State private var viewportWidth: CGFloat = 0
    @State private var insertion: TabInsertion<Item.ID>?

    private var overflowing: Bool { stripWidth > 0 && contentWidth > stripWidth + 0.5 }

    private var hidden: [Item] {
        items.filter { item in
            guard let frame = frames[item.id] else { return true }
            return frame.minX < -0.5 || frame.maxX > viewportWidth + 0.5
        }
    }

    var body: some View {
        ScrollViewReader { proxy in
            HStack(spacing: 2) {
                dropTarget(viewport)
                if overflowing {
                    Menu {
                        ForEach(hidden) { item in
                            Button {
                                select(item)
                                proxy.scrollTo(item.id)
                            } label: { entry(item) }
                        }
                    } label: {
                        Image(systemName: "chevron.down")
                            .frame(width: 22 * scale, height: DeskChrome.tabHeight(scale))
                    }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .accessibilityLabel("隐藏的标签页")
                    .help("切换到隐藏的标签页")
                }
            }
            .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { stripWidth = $0 }
            .onChange(of: selected, initial: true) { _, id in
                if let id { proxy.scrollTo(id) }
            }
        }
        .frame(height: DeskChrome.tabHeight(scale))
        .frame(maxWidth: .infinity)
    }

    private var viewport: some View {
        ScrollView(.horizontal) {
            HStack(spacing: spacing) {
                ForEach(items) { item in
                    tab(item)
                        .background {
                            GeometryReader { view in
                                Color.clear.preference(key: DeskTabFrames<Item.ID>.self,
                                                       value: [item.id: view.frame(in: .named(coordinates))])
                            }
                        }
                        .id(item.id)
                }
            }
            .background(TabScrollWheel().allowsHitTesting(false))
            .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { contentWidth = $0 }
        }
        .scrollIndicators(.never, axes: .horizontal)
        .frame(height: DeskChrome.tabHeight(scale))
        .frame(maxWidth: .infinity)
        .coordinateSpace(name: coordinates)
        .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { viewportWidth = $0 }
        .onPreferenceChange(DeskTabFrames<Item.ID>.self) { frames = $0 }
    }

    @ViewBuilder
    private func dropTarget(_ view: some View) -> some View {
        if let drop {
            view.contentShape(Rectangle())
                .overlay {
                    if let insertion {
                        GeometryReader { view in
                            let x = min(max(edge(for: insertion), 2), max(2, view.size.width - 2))
                            RoundedRectangle(cornerRadius: 1)
                                .fill(Color.accentColor)
                                .frame(width: 2, height: max(0, view.size.height - 6))
                                .position(x: x, y: view.size.height / 2)
                        }.allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
                .onDrop(of: [drop.type], delegate: DeskTabDropDelegate(
                    type: drop.type, slot: slot(at:), hover: $insertion, receive: drop.receive
                ))
        } else {
            view
        }
    }

    private func slot(at x: CGFloat) -> TabInsertion<Item.ID> {
        for item in items {
            if let frame = frames[item.id], x < frame.midX { return .before(item.id) }
        }
        return .end
    }

    private func edge(for insertion: TabInsertion<Item.ID>) -> CGFloat {
        switch insertion {
        case .before(let id): return (frames[id]?.minX ?? 2) - 1
        case .end: return (items.last.flatMap { frames[$0.id]?.maxX } ?? 1) + 1
        }
    }
}

private struct DeskTabFrames<ID: Hashable>: PreferenceKey {
    static var defaultValue: [ID: CGRect] { [:] }

    static func reduce(value: inout [ID: CGRect], nextValue: () -> [ID: CGRect]) {
        value.merge(nextValue()) { _, new in new }
    }
}

private enum TabInsertion<ID: Hashable>: Equatable {
    case before(ID)
    case end
}

private struct DeskTabDropDelegate<ID: Hashable>: DropDelegate {
    let type: UTType
    let slot: (CGFloat) -> TabInsertion<ID>
    @Binding var hover: TabInsertion<ID>?
    let receive: ([NSItemProvider], ID?) -> Bool

    func dropEntered(info: DropInfo) {
        hover = slot(info.location.x)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        let insertion = slot(info.location.x)
        if hover != insertion { hover = insertion }
        return DropProposal(operation: .copy)
    }

    func dropExited(info: DropInfo) { hover = nil }

    func performDrop(info: DropInfo) -> Bool {
        hover = nil
        let providers = info.itemProviders(for: [type])
        switch slot(info.location.x) {
        case .before(let id): return receive(providers, id)
        case .end: return receive(providers, nil)
        }
    }
}

private struct TabScrollWheel: NSViewRepresentable {
    @Environment(\.deskTabActive) private var active

    func makeNSView(context: Context) -> Hook { Hook() }
    func updateNSView(_ view: Hook, context: Context) { view.active = active }
    static func dismantleNSView(_ view: Hook, coordinator: ()) { view.removeMonitor() }

    final class Hook: NSView {
        var active = false
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            removeMonitor()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self, self.scroll(event) else { return event }
                return nil
            }
        }

        func removeMonitor() {
            if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
        }

        private func scroll(_ event: NSEvent) -> Bool {
            guard active, let window, let eventPoint = event.scrollLocation(in: window),
                  !isHiddenOrHasHiddenAncestor, let scrollView = enclosingScrollView,
                  let offset = event.shiftedHorizontalOffset(lineStep: scrollView.horizontalLineScroll),
                  let document = scrollView.documentView else { return false }

            let clip = scrollView.contentView
            let point = clip.convert(eventPoint, from: nil)
            guard clip.visibleRect.contains(point),
                  document.frame.width > clip.bounds.width else { return false }
            return scrollView.scrollHorizontally(by: offset)
        }
    }
}
