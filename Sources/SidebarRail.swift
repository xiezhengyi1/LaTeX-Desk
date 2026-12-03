import SwiftUI

enum SidebarEntry { case files, outline, search }

struct SidebarRail: View {
    static let width: CGFloat = 46
    @Environment(\.interfaceScale) private var interfaceScale
    @ObservedObject var layout: PaneSettings
    let reveal: (SidebarEntry) -> Void
    @State private var hovered: String?
    var body: some View {
        VStack(spacing: 5) {
            icon("folder", "项目文件") { reveal(.files) }
            icon("list.bullet.indent", "章节大纲") { reveal(.outline) }
            icon("magnifyingglass", "项目搜索") { reveal(.search) }
            Divider().padding(.horizontal,10).padding(.vertical,4)
            ForEach(DeskPane.allCases) { pane in
                let image = pane == .source ? "chevron.left.forwardslash.chevron.right" : pane == .pdf ? "doc.richtext" : "character.bubble"
                let visible = layout.order.contains(pane)
                icon(image, pane.title, active: visible) { layout.toggle(pane) }
                    .disabled(layout.order == [pane])
                    .accessibilityValue(visible ? "已显示" : "已隐藏")
            }
            Spacer()
        }.padding(.top,8).frame(width: Self.width * interfaceScale)
            .background(Color(nsColor:.controlBackgroundColor))
            .accessibilityIdentifier("collapsed-sidebar")
    }

    private func icon(_ image: String, _ label: String, active: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action:action) {
            Image(systemName:image).font(.system(size:15 * interfaceScale,weight: active ? .semibold : .regular))
                .foregroundStyle(active || hovered == label ? Color.primary : .secondary)
                .frame(width: 32 * interfaceScale, height: 32 * interfaceScale)
                .background(Color.primary.opacity(hovered == label ? 0.12 : active ? 0.065 : 0),in: RoundedRectangle(cornerRadius:8))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { if $0 { hovered = label } else if hovered == label { hovered = nil } }
            .help(label).accessibilityLabel(label)
    }
}
