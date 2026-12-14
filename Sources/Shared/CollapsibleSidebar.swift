import SwiftUI

struct CollapsibleSidebar<Expanded: View, Rail: View>: View {
  @Binding var sidebarVisible: Bool
  @Binding var sidebarWidth: Double
  @ViewBuilder var expanded: Expanded
  @ViewBuilder var rail: Rail
  @Environment(\.interfaceScale) private var interfaceScale
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  private let resizeGutter = PaneDivider.thickness / 2

  var body: some View {
    HStack(spacing: 0) {
      rail
        .frame(width: SidebarRail.width * interfaceScale)
        .layoutPriority(1)
      if sidebarVisible {
        HStack(spacing: 0) {
          expanded
            .frame(width: sidebarWidth)
            .deskCard(fill: DeskChrome.base)
          PaneDivider(axis: .horizontal, position: sidebarWidth, range: 148...350, label: "调整侧栏宽度", showsLine: false) {
            sidebarWidth = $0
          }.frame(width: resizeGutter)
        }
        .transition(.opacity)
      }
    }
    .frame(
      width: SidebarRail.width * interfaceScale + (sidebarVisible ? sidebarWidth + resizeGutter : 0),
      alignment: .leading
    )
    .clipped()
    .animation(reduceMotion ? nil : .smooth(duration: 0.25), value: sidebarVisible)
  }

}
