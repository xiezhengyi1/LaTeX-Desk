import SwiftUI

enum DeskPane: String, Codable, CaseIterable, Identifiable {
    case source, pdf, translation, navigation
    static let writing: [DeskPane] = [.source, .pdf, .translation]
    var id: String { rawValue }
    var title: String {
        switch self { case .source: "源码"; case .pdf: "PDF"; case .translation: "翻译"; case .navigation: "导航" }
    }
}

enum DockSide: CaseIterable {
    case left, right, top, bottom, center
    var horizontal: Bool { self == .left || self == .right }
    var first: Bool { self == .left || self == .top }
    var title: String {
        switch self { case .left: "左侧"; case .right: "右侧"; case .top: "上方"; case .bottom: "下方"; case .center: "交换位置" }
    }
}

struct DockTarget: Equatable {
    let pane: DeskPane? // nil denotes the outer edge of the workspace
    let side: DockSide
}

indirect enum DockTree: Codable, Equatable {
    case panel(DeskPane)
    case split(UUID, Bool, CGFloat, DockTree, DockTree)

    static let initial = DockTree.split(UUID(), true, 0.52,
        .split(UUID(), false, 0.66, .panel(.source), .panel(.translation)), .panel(.pdf))

    static let reading = DockTree.split(UUID(), true, 0.72, .panel(.pdf),
        .split(UUID(), false, 0.58, .panel(.navigation), .panel(.translation)))

    var panes: [DeskPane] {
        switch self {
        case .panel(let pane): [pane]
        case let .split(_, _, _, first, second): first.panes + second.panes
        }
    }
    var valid: Bool {
        switch self {
        case .panel: true
        case let .split(_, _, ratio, a, b):
            ratio.isFinite && ratio > 0 && ratio < 1 && a.valid && b.valid && Set(a.panes).isDisjoint(with: b.panes)
        }
    }
    func without(_ pane: DeskPane) -> DockTree? {
        switch self {
        case .panel(let current): return current == pane ? nil : self
        case let .split(id, axis, ratio, a, b):
            let first = a.without(pane), second = b.without(pane)
            if let first, let second { return .split(id, axis, ratio, first, second) }
            return first ?? second
        }
    }
    func mapping(_ transform: (DeskPane) -> DockTree) -> DockTree {
        switch self {
        case .panel(let pane): transform(pane)
        case let .split(id, axis, ratio, a, b): .split(id, axis, ratio, a.mapping(transform), b.mapping(transform))
        }
    }
    func placing(_ moving: DeskPane, at target: DockTarget) -> DockTree {
        guard target.pane != moving, let remaining = without(moving) else { return self }
        if target.side == .center {
            guard let other = target.pane else { return self }
            return mapping { .panel($0 == moving ? other : ($0 == other ? moving : $0)) }
        }
        func join(_ node: DockTree) -> DockTree {
            let added = DockTree.panel(moving)
            return .split(UUID(), target.side.horizontal, 0.5, target.side.first ? added : node, target.side.first ? node : added)
        }
        guard let other = target.pane else { return join(remaining) }
        return remaining.mapping { $0 == other ? join(.panel(other)) : .panel($0) }
    }
    func resizing(_ divider: UUID, fraction: CGFloat) -> DockTree {
        guard case let .split(id, axis, ratio, a, b) = self else { return self }
        if id == divider { return .split(id, axis, fraction, a, b) }
        return .split(id, axis, ratio, a.resizing(divider, fraction: fraction), b.resizing(divider, fraction: fraction))
    }
    var minimum: CGSize {
        switch self {
        case .panel(let pane):
            CGSize(width: pane == .translation ? 200 : 150, height: 95)
        case let .split(_, horizontal, _, a, b):
            horizontal ? CGSize(width: a.minimum.width + b.minimum.width + DockGeometry.gap, height: max(a.minimum.height, b.minimum.height))
                : CGSize(width: max(a.minimum.width, b.minimum.width), height: a.minimum.height + b.minimum.height + DockGeometry.gap)
        }
    }
}

struct DockGeometry {
    struct DividerBox: Identifiable {
        let id: UUID
        let box: CGRect
        let horizontal: Bool
        let frame: CGRect
        let limits: ClosedRange<CGFloat>
        var position: CGFloat { horizontal ? frame.minX - box.minX : frame.minY - box.minY }
        var available: CGFloat { horizontal ? box.width - frame.width : box.height - frame.height }
        var range: ClosedRange<CGFloat> { (limits.lowerBound * available)...(limits.upperBound * available) }
    }
    static let gap = PaneDivider.thickness
    var leaves: [DeskPane: CGRect] = [:]
    var dividers: [DividerBox] = []
    let bounds: CGRect
    init(_ tree: DockTree, size: CGSize) {
        bounds = CGRect(origin: .zero, size: size)
        arrange(tree, box: bounds)
    }
    private mutating func arrange(_ tree: DockTree, box: CGRect) {
        switch tree {
        case .panel(let pane): leaves[pane] = box
        case let .split(id, horizontal, ratio, a, b):
            let length = horizontal ? box.width : box.height
            let gap = min(length, Self.gap), available = max(0, length - gap)
            let left = horizontal ? a.minimum.width : a.minimum.height
            let right = horizontal ? b.minimum.width : b.minimum.height
            let scale = min(1, available / (left + right))
            let low = left * scale / max(1, available)
            let high = max(low, 1 - right * scale / max(1, available))
            let limits = low...high
            let first = (available * min(high, max(low, ratio))).rounded()
            let edge: CGRectEdge = horizontal ? .minXEdge : .minYEdge
            let (aa, rest) = box.divided(atDistance: first, from: edge)
            let (handle, bb) = rest.divided(atDistance: gap, from: edge)
            dividers.append(DividerBox(id: id, box: box, horizontal: horizontal, frame: handle, limits: limits))
            arrange(a, box: aa); arrange(b, box: bb)
        }
    }
    func target(_ point: CGPoint, moving: DeskPane) -> DockTarget? {
        guard bounds.contains(point) else { return nil }
        let edgeDistances: [(DockSide, CGFloat)] = [(.left, point.x), (.right, bounds.maxX - point.x),
            (.top, point.y), (.bottom, bounds.maxY - point.y)]
        if let outer = edgeDistances.min(by: { $0.1 < $1.1 }), outer.1 < 14 {
            return DockTarget(pane: nil, side: outer.0)
        }
        guard let (pane, rect) = leaves.first(where: { $0.value.contains(point) }), pane != moving else { return nil }
        let x = (point.x - rect.minX) / rect.width, y = (point.y - rect.minY) / rect.height
        let sides: [(DockSide, CGFloat)] = [(.left,x),(.right,1-x),(.top,y),(.bottom,1-y)]
        let closest = sides.min { $0.1 < $1.1 }!
        return DockTarget(pane: pane, side: closest.1 < 0.28 ? closest.0 : .center)
    }
}

@MainActor
final class PaneSettings: ObservableObject {
    private let key: String
    let initial: DockTree
    let available: [DeskPane]
    let reading: Bool
    @Published var tree: DockTree {
        didSet { if let data = try? JSONEncoder().encode(tree) { UserDefaults.standard.set(data, forKey: key) } }
    }
    var order: [DeskPane] { tree.panes }
    init(reading: Bool = false) {
        self.reading = reading
        key = reading ? "reader.dock.tree" : "workspace.dock.tree"
        initial = reading ? .reading : .initial
        available = reading ? [.pdf, .navigation, .translation] : DeskPane.writing
        if let data = UserDefaults.standard.data(forKey: key),
           let saved = try? JSONDecoder().decode(DockTree.self, from: data), saved.valid, Set(saved.panes).isSubset(of: available) { tree = saved }
        else { tree = initial }
    }
    func show(_ pane: DeskPane) {
        if available.contains(pane), !order.contains(pane) { tree = tree.placing(pane, at: DockTarget(pane: nil, side: .right)) }
    }
    func hide(_ pane: DeskPane) {
        if order.contains(pane), let rest = tree.without(pane) { tree = rest }
    }
    func toggle(_ pane: DeskPane) {
        if order.contains(pane) { hide(pane) }
        else { show(pane) }
    }
}

private struct DockSettingsKey: EnvironmentKey {
    static let defaultValue: PaneSettings? = nil
}
private struct DismissPaneWindowKey: EnvironmentKey {
    static let defaultValue: (() -> Void)? = nil
}
private extension EnvironmentValues {
    var dockSettings: PaneSettings? {
        get { self[DockSettingsKey.self] }
        set { self[DockSettingsKey.self] = newValue }
    }
}
extension EnvironmentValues {
    var dismissPaneWindow: (() -> Void)? {
        get { self[DismissPaneWindowKey.self] }
        set { self[DismissPaneWindowKey.self] = newValue }
    }
}

struct PaneHeaderMenu: ViewModifier {
    let pane: DeskPane
    @Environment(\.dockSettings) private var settings
    @Environment(\.dismissPaneWindow) private var dismissWindow

    func body(content: Content) -> some View {
        if let dismissWindow {
            content.contentShape(Rectangle()).contextMenu {
                Button("隐藏面板", systemImage: "eye.slash", action: dismissWindow)
            }
        } else if let settings {
            content.contentShape(Rectangle()).contextMenu {
                Button("隐藏面板", systemImage: "eye.slash") { settings.hide(pane) }
                    .disabled(settings.order.count < 2)
            }
        } else { content }
    }
}

private struct DockDragKey: EnvironmentKey {
    static let defaultValue: ((DeskPane, CGPoint, Bool) -> Void)? = nil
}
extension EnvironmentValues {
    fileprivate var dockDrag: ((DeskPane, CGPoint, Bool) -> Void)? {
        get { self[DockDragKey.self] }
        set { self[DockDragKey.self] = newValue }
    }
}

struct DockGrabRegion: ViewModifier {
    let pane: DeskPane
    @Environment(\.dockDrag) private var drag
    func body(content: Content) -> some View {
        if let drag {
            content.contentShape(Rectangle())
                .onHover { over in if over { NSCursor.openHand.set() } else { NSCursor.arrow.set() } }
                .gesture(DragGesture(minimumDistance: 4, coordinateSpace: .named("desk-docking"))
                    .onChanged { value in NSCursor.closedHand.set(); drag(pane, value.location, false) }
                    .onEnded { value in NSCursor.arrow.set(); drag(pane, value.location, true) })
                .help("拖动\(pane.title)面板：边缘拼接，中央交换")
        } else { content }
    }
}

private final class DockCoordinates: ObservableObject {
    weak var surface: NSView?
}
private struct DockCoordinatesKey: EnvironmentKey {
    static let defaultValue: DockCoordinates? = nil
}
private extension EnvironmentValues {
    var dockCoordinates: DockCoordinates? {
        get { self[DockCoordinatesKey.self] }
        set { self[DockCoordinatesKey.self] = newValue }
    }
}
private struct DockSurface: NSViewRepresentable {
    let coordinates: DockCoordinates
    final class Surface: NSView {
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
    func makeNSView(context: Context) -> Surface {
        let surface = Surface()
        coordinates.surface = surface
        return surface
    }
    func updateNSView(_ view: Surface, context: Context) {}
}

private struct NativeGrip: NSViewRepresentable {
    let pane: DeskPane
    let coordinates: DockCoordinates
    let drag: (DeskPane, CGPoint, Bool) -> Void
    func makeNSView(context: Context) -> DockHandle { DockHandle() }
    func updateNSView(_ view: DockHandle, context: Context) {
        view.pane = pane
        view.surface = coordinates
        view.drag = drag
        view.toolTip = "拖动\(pane.title)面板：边缘拼接，中央交换"
        view.setAccessibilityLabel("拖动\(pane.title)面板")
    }
}

final class DockHandle: NSView {
    fileprivate var pane = DeskPane.source
    fileprivate weak var surface: DockCoordinates?
    fileprivate var drag: ((DeskPane, CGPoint, Bool) -> Void)?
    private var start: CGPoint?
    private var dragging = false
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.secondaryLabelColor.setFill()
        for row in 0..<3 {
            for col in 0..<2 {
                let rect = CGRect(x: bounds.midX - 3.5 + CGFloat(col) * 4.5, y: bounds.midY - 6 + CGFloat(row) * 4.6, width: 2.7, height: 2.7)
                NSBezierPath(ovalIn: rect).fill()
            }
        }
    }
    override func mouseDown(with event: NSEvent) { start = event.locationInWindow; dragging = false }
    override func mouseDragged(with event: NSEvent) {
        guard let start, let view = surface?.surface else { return }
        let point = event.locationInWindow
        if !dragging && hypot(start.x - point.x, start.y - point.y) < 4 { return }
        dragging = true
        NSCursor.closedHand.set()
        drag?(pane, view.convert(point, from: nil), false)
    }
    override func mouseUp(with event: NSEvent) {
        if dragging, let view = surface?.surface { drag?(pane, view.convert(event.locationInWindow, from: nil), true) }
        start = nil; dragging = false
        NSCursor.arrow.set()
    }
}

struct DockGrip: View {
    let pane: DeskPane
    var height: CGFloat? = nil
    @Environment(\.interfaceScale) private var scale
    @Environment(\.dockDrag) private var drag
    @Environment(\.dockCoordinates) private var coordinates
    var body: some View {
        if let drag, let coordinates {
            NativeGrip(pane: pane, coordinates: coordinates, drag: drag).frame(width: 20, height: height ?? DeskChrome.tabHeight(scale))
        }
    }
}

struct PaneLayout<Content: View>: View {
    @Environment(\.interfaceScale) private var interfaceScale
    @ObservedObject var settings: PaneSettings
    @ViewBuilder let content: (DeskPane) -> Content
    @StateObject private var coordinates = DockCoordinates()
    @State private var hover: DockTarget?
    @State private var moving: DeskPane?
    var body: some View {
        GeometryReader { geo in
            let layout = DockGeometry(settings.tree, size: geo.size)
            ZStack(alignment: .topLeading) {
                // Stable leaf identities preserve the editor and PDF view as the split tree changes.
                ForEach(DeskPane.allCases.filter { layout.leaves[$0] != nil }) { pane in
                    if let rect = layout.leaves[pane] {
                        content(pane).environment(\.dockCoordinates, coordinates).environment(\.dockDrag, { movingPane, point, ended in
                            let target = layout.target(point, moving: movingPane)
                            if ended {
                                if let target { settings.tree = settings.tree.placing(movingPane, at: target) }
                                moving = nil; hover = nil
                            } else {
                                moving = movingPane; hover = target
                            }
                        }).environment(\.dockSettings, settings)
                            .frame(width: rect.width, height: rect.height).clipped()
                            .position(x: rect.midX, y: rect.midY)
                    }
                }
                ForEach(layout.dividers) { divider in
                    PaneDivider(axis: divider.horizontal ? .horizontal : .vertical, position: divider.position,
                                range: divider.range, label: divider.horizontal ? "调整分栏宽度" : "调整分栏高度") { position in
                        guard divider.available > 0 else { return }
                        settings.tree = settings.tree.resizing(divider.id, fraction: position / divider.available)
                    }
                    .frame(width: divider.frame.width, height: divider.frame.height)
                    .position(x: divider.frame.midX, y: divider.frame.midY)
                }
                if let moving, let hover,
                   let rect = DockGeometry(settings.tree.placing(moving, at: hover), size: geo.size).leaves[moving] {
                    RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(0.12))
                        .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(Color.primary.opacity(0.6), style: StrokeStyle(lineWidth: 2, dash: [6, 4])) }
                        .overlay { Text(hover.side == .center ? "交换位置" : "\(hover.side.title)拼接")
                                .font(.system(size: 10 * interfaceScale, weight: .medium)).padding(6).background(.regularMaterial, in: Capsule()) }
                        .padding(3).frame(width: rect.width, height: rect.height)
                        .position(x: rect.midX, y: rect.midY).allowsHitTesting(false).accessibilityHidden(true)
                }
            }.background(DockSurface(coordinates: coordinates)).coordinateSpace(name: "desk-docking")
        }
    }
}

struct LayoutMenu: View {
    @ObservedObject var settings: PaneSettings
    let owner: UUID
    @Environment(\.openWindow) var openWindow
    var body: some View {
        Menu {
            ForEach(settings.available) { pane in
                Toggle(pane.title, isOn: Binding(
                    get: { settings.order.contains(pane) },
                    set: { visible in
                        if visible { settings.show(pane) }
                        else { settings.hide(pane) }
                    }
                )).disabled(settings.order == [pane])
            }
            Divider()
            Menu("移动面板") {
                ForEach(settings.order) { pane in
                    Menu(pane.title) {
                        ForEach(settings.order.filter { $0 != pane }) { other in
                            Menu(other.title) {
                                ForEach(DockSide.allCases, id: \.self) { side in
                                    Button(side.title) { settings.tree = settings.tree.placing(pane, at: DockTarget(pane: other, side: side)) }
                                }
                            }
                        }
                    }
                }
            }
            Menu("在独立窗口打开") {
                ForEach(settings.available) { pane in Button(pane.title) { openWindow(id: settings.reading ? "reading-" + pane.rawValue : pane.rawValue, value: owner) } }
            }
            Button("恢复初始布局") { settings.tree = settings.initial }
        } label: { Image(systemName: "rectangle.split.3x1") }
        .help("面板布局与独立窗口").accessibilityLabel("面板布局")
    }
}
