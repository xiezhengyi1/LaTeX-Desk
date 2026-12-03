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
        HStack(spacing: 10) {
            Text(title).lineLimit(1).fontWeight(.semibold).truncationMode(.middle)
            Spacer(minLength: 4)
            actions
        }.font(.system(size: 12 * scale)).buttonStyle(.borderless)
            .padding(.horizontal, 12).frame(height: max(32, 36 * scale))
    }
}
