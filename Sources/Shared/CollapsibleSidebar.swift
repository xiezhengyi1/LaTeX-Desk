import SwiftUI

struct CollapsibleSidebar<Expanded: View, Rail: View>: View {
  @Binding var sidebarVisible: Bool
  @Binding var sidebarWidth: Double
  @ViewBuilder var expanded: Expanded
  @ViewBuilder var rail: Rail
  @Environment(\.interfaceScale) private var interfaceScale
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var initialSidebarWidth: Double?

  private var sidebarDivider: some View {
    Color.clear
      .frame(width: 7)
      .frame(maxHeight: .infinity)
      .overlay(alignment: .leading) {
        Rectangle().fill(.separator).frame(width: 1)
      }
      .contentShape(Rectangle())
      .gesture(
        DragGesture(minimumDistance: 1, coordinateSpace: .global)
          .onChanged { value in
            if initialSidebarWidth == nil { initialSidebarWidth = sidebarWidth }
            let origin = initialSidebarWidth ?? sidebarWidth
            sidebarWidth = min(350, max(148, origin + value.translation.width))
          }
          .onEnded { _ in initialSidebarWidth = nil }
      )
      .onHover { over in
        if over { NSCursor.resizeLeftRight.set() } else { NSCursor.arrow.set() }
      }
  }

  var body: some View {
    ZStack(alignment: .leading) {
      if sidebarVisible {
        HStack(spacing: 0) {
          expanded
            .frame(width: sidebarWidth)
          sidebarDivider
        }
        .transition(.offset(x: -24).combined(with: .opacity))
      } else {
        rail
          .transition(.opacity)
      }
    }
    .frame(
      width: sidebarVisible ? sidebarWidth + 7 : SidebarRail.width * interfaceScale,
      alignment: .leading
    )
    .clipped()
    .overlay(alignment: .trailing) { if !sidebarVisible { Divider() } }
    .animation(reduceMotion ? nil : .smooth(duration: 0.25), value: sidebarVisible)
  }

}
