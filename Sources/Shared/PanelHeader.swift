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
        HStack(spacing: 8 * scale) {
            Text(title).lineLimit(1).fontWeight(.semibold).truncationMode(.middle)
            Spacer(minLength: 4)
            actions
        }.buttonStyle(.borderless)
            .deskHeader(scale, inset: 10, height: DeskChrome.tabHeight(scale))
    }
}
