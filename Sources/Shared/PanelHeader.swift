import SwiftUI

struct PanelHeader<Actions: View>: View {
    let title: String
    let actions: Actions
    @Environment(\.interfaceScale) private var scale

    init(_ title: String, @ViewBuilder actions: () -> Actions) {
        self.title = title
        self.actions = actions()
    }

    var body: some View {
        HStack(spacing: 5 * scale) {
            Text(title).lineLimit(1).fontWeight(.semibold).minimumScaleFactor(0.85).layoutPriority(1)
            Spacer(minLength: 4)
            actions
        }.buttonStyle(.borderless)
            .deskHeader(scale, inset: 8)
    }
}
