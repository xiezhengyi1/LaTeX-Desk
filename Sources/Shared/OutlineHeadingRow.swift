import SwiftUI

struct OutlineHeadingRow: View {
    @Environment(\.interfaceScale) private var interfaceScale
    let title: String
    let depth: Int
    let hasChildren: Bool
    let folded: Bool
    let isCurrent: Bool
    let hint: String
    let toggle: () -> Void
    let activate: () -> Void

    var body: some View {
        let size = depth == 0 ? 13.0 : depth == 1 ? 12.0 : 11.5
        let weight: Font.Weight = depth == 0 ? .semibold : depth == 1 ? .medium : .regular
        let action = folded ? "展开子标题" : "收起子标题"
        return HStack(spacing: 1) {
            if hasChildren {
                Button(action: toggle) {
                    Image(systemName: folded ? "chevron.right" : "chevron.down")
                        .font(.system(size: 9 * interfaceScale, weight: .semibold))
                        .frame(width: 20 * interfaceScale, height: 24 * interfaceScale).contentShape(Rectangle())
                }.buttonStyle(.plain).foregroundStyle(.secondary).help(action)
                    .accessibilityLabel(action + "，" + title)
            } else { Color.clear.frame(width: 20 * interfaceScale, height: 1).accessibilityHidden(true) }
            Button(action: activate) {
                Text(title).font(.system(size: size * interfaceScale, weight: weight))
                    .foregroundStyle(depth > 1 ? Color.secondary : Color.primary)
                    .lineLimit(2).multilineTextAlignment(.leading)
                    .padding(.vertical, (depth == 0 ? 6 : 4) * interfaceScale)
                    .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain).help(hint)
        }
        .padding(.leading, CGFloat(depth) * 12 * interfaceScale)
        .background(isCurrent ? Color.primary.opacity(0.09) : .clear, in: RoundedRectangle(cornerRadius: 5))
        .padding(.top, (depth == 0 ? 5 : 1) * interfaceScale)
    }
}
