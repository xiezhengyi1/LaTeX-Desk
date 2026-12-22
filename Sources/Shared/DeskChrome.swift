import AppKit
import SwiftUI

enum DeskChrome {
    static let collapsedSidebarGap: CGFloat = 4
    static let baseColor = adaptive(light: 0xe7ecf3, dark: 0x303844)
    static let canvasColor = adaptive(light: 0xffffff, dark: 0x141518)
    static var base: Color { Color(nsColor: baseColor) }
    static var canvas: Color { Color(nsColor: canvasColor) }
    static let tabStripColor = adaptive(light: 0xf1f2f4, dark: 0x222428)
    static let tabStrip = Color(nsColor: tabStripColor)
    static let inactiveTab = Color(nsColor: adaptive(light: 0xe5e7eb, dark: 0x303238))

    // Surface edges and inner rules have different contrast, including in dark mode.
    static let border = Color(nsColor: adaptive(light: 0xc1cad6, dark: 0x505968))
    static let ruleColor = adaptive(light: 0xdde1e7, dark: 0x393e47)
    static let rule = Color(nsColor: ruleColor)
    static let muted = Color(nsColor: adaptive(light: 0x535d6b, dark: 0xb6bfcd))
    static let hover = Color.primary.opacity(0.075)
    static let selection = Color.primary.opacity(0.12)
    static let panelRadius: CGFloat = 10
    static let controlRadius: CGFloat = 5
    static let tabSpacing: CGFloat = 2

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
        let shape = RoundedRectangle(cornerRadius: DeskChrome.panelRadius, style: .continuous)
        return background(fill, in: shape)
            .clipShape(shape)
            .overlay { shape.strokeBorder(DeskChrome.border, lineWidth: 1).allowsHitTesting(false) }
    }

    func deskHeader(_ scale: CGFloat, inset: CGFloat = 8, height: CGFloat? = nil) -> some View {
        font(.system(size: 12 * scale))
            .padding(.horizontal, inset * scale)
            .frame(height: height ?? DeskChrome.tabHeight(scale))
    }

    func deskTab(active: Bool, scale: CGFloat) -> some View {
        modifier(DeskTabStyle(active: active, scale: scale))
    }

    func deskTabHeader(_ scale: CGFloat) -> some View {
        deskHeader(scale, height: DeskChrome.tabHeight(scale))
            .background(alignment: .bottom) {
                ZStack(alignment: .bottom) {
                    DeskChrome.tabStrip
                    DeskRule()
                }
            }
    }

    func deskStatus(_ scale: CGFloat, height: CGFloat? = nil) -> some View {
        font(.system(size: 11 * scale))
            .foregroundStyle(DeskChrome.muted)
            .padding(.horizontal, 10 * scale)
            .frame(height: height ?? max(18, 20 * scale))
    }
}

struct DeskRule: View {
    var body: some View {
        Rectangle().fill(DeskChrome.rule).frame(height: 1)
            .allowsHitTesting(false).accessibilityHidden(true)
    }
}

private struct DeskTabStyle: ViewModifier {
    let active: Bool
    let scale: CGFloat
    @State private var hovered = false

    func body(content: Content) -> some View {
        content
            .foregroundStyle(active ? Color.primary : DeskChrome.muted)
            .fontWeight(.medium)
            .padding(.horizontal, 8 * scale)
            .frame(height: DeskChrome.tabHeight(scale))
            .background {
                let shape = UnevenRoundedRectangle(topLeadingRadius: 6, topTrailingRadius: 6)
                shape.fill(active ? DeskChrome.canvas : DeskChrome.inactiveTab)
                    .overlay { if hovered && !active { shape.fill(DeskChrome.hover) } }
            }
            .onHover { hovered = $0 }
    }
}

struct DeskTabClose: View {
    let title: String
    let action: () -> Void
    @Environment(\.interfaceScale) private var scale
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 9 * scale, weight: .medium))
                .foregroundStyle(hovered ? Color.primary : DeskChrome.muted)
                .frame(width: 17 * scale, height: 17 * scale)
                .background(hovered ? DeskChrome.selection : .clear, in: RoundedRectangle(cornerRadius: 4))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hovered = $0 }
        .help(title).accessibilityLabel(title)
    }
}

/// Shared by docked and detached panes. It must never intercept drops or clicks.
struct DeskPlaceholder: View {
    let symbol: String
    let title: String
    var hint: String? = nil
    var shortcut: String? = nil
    @Environment(\.interfaceScale) private var scale

    private var caption: some View {
        Text(title).font(.system(size: 13 * scale, weight: .medium))
    }

    @ViewBuilder private var keys: some View {
        if let shortcut {
            Text(shortcut).font(.system(size: 11 * scale, weight: .medium, design: .monospaced))
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(DeskChrome.tabStrip, in: RoundedRectangle(cornerRadius: 4))
                .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(DeskChrome.rule) }
        }
    }

    var body: some View {
        ViewThatFits(in: .vertical) {
            VStack(spacing: 7 * scale) {
                Image(systemName: symbol)
                    .font(.system(size: 26 * scale, weight: .light))
                    .accessibilityHidden(true).padding(.bottom, 3 * scale)
                caption
                if let hint { Text(hint).font(.system(size: 12 * scale)) }
                keys
            }.padding(.vertical, 12)
            VStack(spacing: 6) {
                caption
                if let hint { Text(hint).font(.system(size: 12 * scale)) }
                keys
            }.padding(.vertical, 6)
            HStack { caption; keys }
        }
        .multilineTextAlignment(.center)
        .foregroundStyle(DeskChrome.muted)
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped().allowsHitTesting(false).accessibilityElement(children: .combine)
    }
}
