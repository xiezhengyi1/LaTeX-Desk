import SwiftUI

enum SidebarEntry: Equatable { case files, outline, search }

struct SidebarRail: View {
    static let width: CGFloat = 42
    @Environment(\.interfaceScale) private var interfaceScale
    @ObservedObject var layout: PaneSettings
    let entry: SidebarEntry?
    var standalone = false
    let reveal: (SidebarEntry) -> Void
    var body: some View {
        VStack(spacing: 5) {
            if !standalone { icon("folder", "项目文件", active: entry == .files) { reveal(.files) } }
            icon("list.bullet.indent", "章节大纲", active: entry == .outline) { reveal(.outline) }
            icon("magnifyingglass", standalone ? "文件搜索" : "项目搜索", active: entry == .search) { reveal(.search) }
            Divider().padding(.horizontal,10).padding(.vertical,4)
            ForEach(layout.available) { pane in
                let image = pane == .source ? "chevron.left.forwardslash.chevron.right" : pane == .pdf ? "doc.richtext" : "character.bubble"
                let visible = layout.order.contains(pane)
                icon(image, pane.title, active: visible) { layout.toggle(pane) }
                    .disabled(layout.order == [pane])
                    .accessibilityValue(visible ? "已显示" : "已隐藏")
            }
            Spacer()
        }.padding(.top, 6).frame(width: Self.width * interfaceScale)
            .accessibilityIdentifier(entry == nil ? "collapsed-sidebar" : "workspace-rail")
    }

    private func icon(_ image: String, _ label: String, active: Bool = false, action: @escaping () -> Void) -> some View {
        RailButton(image: image, label: label, active: active, action: action)
    }
}

struct RailButton: View {
    let image: String
    let label: String
    var active = false
    let action: () -> Void
    @State private var hovered = false
    @Environment(\.interfaceScale) private var interfaceScale

    var body: some View {
        Button(action:action) {
            Image(systemName:image).font(.system(size:15 * interfaceScale,weight: active ? .semibold : .regular))
                .foregroundStyle(active || hovered ? Color.primary : .secondary)
                .frame(width: 32 * interfaceScale, height: 32 * interfaceScale)
                .background(active ? DeskChrome.selection : hovered ? DeskChrome.hover : .clear, in: RoundedRectangle(cornerRadius: DeskChrome.controlRadius))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { hovered = $0 }
            .help(label).accessibilityLabel(label)
    }
}
