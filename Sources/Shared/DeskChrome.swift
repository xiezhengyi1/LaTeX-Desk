import AppKit
import SwiftUI

enum DeskChrome {
    static let collapsedSidebarGap: CGFloat = 4
    static let baseColor = adaptive(light: 0xe7ecf3, dark: 0x303844)
    static let canvasColor = adaptive(light: 0xffffff, dark: 0x141518)
    static var base: Color { Color(nsColor: baseColor) }
    static var canvas: Color { Color(nsColor: canvasColor) }
    static let tabStrip = Color(nsColor: adaptive(light: 0xf1f2f4, dark: 0x222428))
    static let inactiveTab = Color(nsColor: adaptive(light: 0xe5e7eb, dark: 0x303238))

    static func tabHeight(_ scale: CGFloat) -> CGFloat { max(27, 30 * scale) }

    static func workspaceInsets(bottom: CGFloat = 10) -> EdgeInsets {
        EdgeInsets(top: 4, leading: 10, bottom: bottom, trailing: 10)
    }

    private static func adaptive(light: UInt32, dark: UInt32) -> NSColor {
        NSColor(name: nil) { appearance in
            let value = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat((value >> 16) & 0xff) / 255,
                           green: CGFloat((value >> 8) & 0xff) / 255,
                           blue: CGFloat(value & 0xff) / 255, alpha: 1)
        }
    }
}

extension View {
    func deskCard(fill: Color = DeskChrome.canvas) -> some View {
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        return background(fill, in: shape)
            .clipShape(shape)
            .overlay { shape.strokeBorder(Color.primary.opacity(0.12), lineWidth: 1).allowsHitTesting(false) }
    }

    func deskHeader(_ scale: CGFloat, inset: CGFloat = 8, height: CGFloat? = nil) -> some View {
        font(.system(size: 12 * scale))
            .padding(.horizontal, inset * scale)
            .frame(height: height ?? max(34, 36 * scale))
    }

    func deskTab(active: Bool, scale: CGFloat) -> some View {
        foregroundStyle(active ? Color.primary : Color.secondary)
            .padding(.horizontal, 8 * scale)
            .frame(height: DeskChrome.tabHeight(scale), alignment: .center)
            .background(active ? DeskChrome.canvas : DeskChrome.inactiveTab,
                        in: UnevenRoundedRectangle(topLeadingRadius: 6, topTrailingRadius: 6))
    }

    func deskTabHeader(_ scale: CGFloat) -> some View {
        deskHeader(scale, height: DeskChrome.tabHeight(scale))
            .background(alignment: .bottom) {
                ZStack(alignment: .bottom) {
                    DeskChrome.tabStrip
                    Rectangle().fill(Color.primary.opacity(0.12)).frame(height: 1)
                }
            }
    }

    func deskStatus(_ scale: CGFloat, height: CGFloat? = nil) -> some View {
        font(.system(size: 11 * scale))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10 * scale)
            .frame(height: height ?? max(23, 25 * scale))
    }
}
