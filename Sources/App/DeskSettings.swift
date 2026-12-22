import SwiftUI

enum DeskSettingsPage: String, CaseIterable, Identifiable {
    case appearance = "外观", editor = "编辑器", build = "编译", reading = "阅读", translation = "翻译"
    var id: Self { self }
    var symbol: String {
        switch self {
        case .appearance: "circle.lefthalf.filled"
        case .editor: "square.and.pencil"
        case .build: "play.rectangle"
        case .reading: "book"
        case .translation: "character.bubble"
        }
    }
}

@MainActor
final class DeskSettingsNavigation: ObservableObject {
    static let shared = DeskSettingsNavigation()
    @Published var page = DeskSettingsPage.appearance
}

struct DeskSettingsButton: View {
    @Environment(\.openSettings) private var openSettings
    var page: DeskSettingsPage = .appearance

    var body: some View {
        Button {
            DeskSettingsNavigation.shared.page = page
            openSettings()
        } label: {
            Label("设置…", systemImage: "gearshape")
        }
        .help("打开设置")
        .accessibilityLabel("设置")
    }
}

struct DeskSettings: View {
    @ObservedObject var preferences: EditorPreferences
    @ObservedObject private var navigation = DeskSettingsNavigation.shared
    @AppStorage("pdf.nightPaper") private var nightPaper = true
    @AppStorage("build.afterSave") private var autoBuild = false
    @AppStorage("reader.library.inspector") private var libraryInspector = true
    @AppStorage("reader.highlightInk") private var highlight = InkMarkup.highlight.defaultInk
    @AppStorage("reader.underlineInk") private var underline = InkMarkup.underline.defaultInk
    @AppStorage("markdown.columnWidth") private var markdownWidth = 890
    @AppStorage("markdown.fullWidth") private var markdownFullWidth = false

    private var scale: CGFloat { preferences.interfaceScale }

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text("LaTeX Desk")
                    .font(.system(size: 12 * scale, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.leading, 10).padding(.bottom, 8)
                ForEach(DeskSettingsPage.allCases) { page in
                    let selected = page == navigation.page
                    Button { navigation.page = page } label: {
                        Label(page.rawValue, systemImage: page.symbol)
                            .fontWeight(selected ? .semibold : .regular)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 10).frame(height: DeskChrome.tabHeight(scale))
                            .contentShape(Rectangle())
                            .background(selected ? DeskChrome.selection : .clear,
                                        in: RoundedRectangle(cornerRadius: 7))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .accessibilityIdentifier("settings-" + page.symbol)
                }
                Spacer(minLength: 0)
            }
            .padding(12).padding(.top, 7)
            .frame(width: 164 + 64 * max(0, scale - 1))
            .background(DeskChrome.base)
            VStack(alignment: .leading, spacing: 0) {
                Text(navigation.page.rawValue)
                    .font(.system(size: 17 * scale, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                    .padding(.horizontal, 22).padding(.vertical, 16)
                DeskRule()
                if navigation.page == .translation {
                    TranslationSettings()
                } else {
                    ScrollView {
                        preferencesPage.padding(22).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .deskCard()
        }
        .padding(.trailing, 10).padding(.vertical, 8)
        .font(.system(size: 13 * scale))
        .environment(\.interfaceScale, scale)
        .background(DeskChrome.base)
        .frame(width: 722 + 75 * max(0, scale - 1), height: 535 + 142 * max(0, scale - 1))
        .preferredColorScheme(preferences.theme.colorScheme)
    }

    @ViewBuilder private var preferencesPage: some View {
        VStack(alignment: .leading, spacing: 14) {
            switch navigation.page {
            case .appearance:
                Text("主题").fontWeight(.medium)
                HStack(spacing: 12) {
                    ForEach(EditorTheme.allCases) { theme in
                        ThemeChoice(theme: theme, selected: theme == preferences.theme) {
                            preferences.theme = theme
                        }
                    }
                }
                DeskRule()
                row("界面字号") {
                    Stepper("\(preferences.interfacePercent)%", value: Binding(
                        get: { preferences.interfacePercent }, set: preferences.setInterfacePercent
                    ), in: EditorPreferences.interfaceSizes, step: 10).monospacedDigit()
                }
            case .editor:
                row("源码字号") {
                    Stepper("\(preferences.fontSize) pt", value: Binding(
                        get: { preferences.fontSize }, set: preferences.setFontSize
                    ), in: EditorPreferences.fontSizes).monospacedDigit()
                }
                DeskRule()
                Toggle("显示行号", isOn: $preferences.showsLineNumbers).toggleStyle(.switch)
                DeskRule()
                row("Markdown 正文最大宽度") {
                    Stepper("\(markdownWidth) pt", value: $markdownWidth, in: 450...1690, step: 40)
                        .monospacedDigit().disabled(markdownFullWidth)
                }
                Toggle("Markdown 正文铺满分栏", isOn: $markdownFullWidth).toggleStyle(.switch)
            case .build:
                Toggle("外部源码或图片变化后编译", isOn: $autoBuild).toggleStyle(.switch)
                Text("在外部工具保存项目文件或更新插图后，自动重编译 PDF。")
                    .foregroundStyle(.secondary)
                DeskRule()
                TeXResourceSettings()
            case .reading:
                Toggle("深色模式下反转 PDF 纸面", isOn: $nightPaper).toggleStyle(.switch)
                Toggle("显示文献库详情栏", isOn: $libraryInspector).toggleStyle(.switch)
                DeskRule()
                row("默认高亮颜色") { inkPicker($highlight) }
                row("默认下划线颜色") { inkPicker($underline) }
            case .translation:
                EmptyView()
            }
        }
    }

    private func row<Value: View>(_ title: String, @ViewBuilder value: () -> Value) -> some View {
        HStack {
            Text(title)
            Spacer(minLength: 12)
            value()
        }
    }

    private func inkPicker(_ selection: Binding<AnnotationInk>) -> some View {
        HStack(spacing: 6) {
            ForEach(AnnotationInk.allCases, id: \.self) { ink in
                let selected = selection.wrappedValue == ink
                Button { selection.wrappedValue = ink } label: {
                    Circle()
                        .fill(Color(nsColor: ink.color))
                        .frame(width: 16 * scale, height: 16 * scale)
                        .padding(4)
                        .overlay { Circle().strokeBorder(selected ? Color.primary : .clear) }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(ink.rawValue + "色")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }
}

private struct ThemeChoice: View {
    let theme: EditorTheme
    let selected: Bool
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                preview
                    .environment(\.colorScheme, theme.colorScheme ?? .light)
                    .overlay {
                        if theme == .system {
                            preview.environment(\.colorScheme, .dark)
                                .mask { HStack(spacing: 0) { Color.clear; Color.black } }
                        }
                    }
                    .frame(height: 78)
                    .clipShape(RoundedRectangle(cornerRadius: 7))
                    .overlay {
                        RoundedRectangle(cornerRadius: 7)
                            .strokeBorder(selected ? Color.primary : hovered ? DeskChrome.muted : DeskChrome.border,
                                          lineWidth: selected ? 2 : 1)
                    }
                HStack(spacing: 4) {
                    if selected { Image(systemName: "checkmark").imageScale(.small) }
                    Text(theme.title).fontWeight(selected ? .semibold : .regular)
                }
            }.contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityLabel(theme.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var preview: some View {
        HStack(spacing: 6) {
            VStack(spacing: 6) {
                ForEach(0..<3, id: \.self) { _ in Capsule().fill(DeskChrome.muted.opacity(0.55)).frame(height: 3) }
                Spacer()
            }.frame(width: 20).padding(.top, 6)
            VStack(spacing: 0) {
                HStack(spacing: 2) {
                    DeskChrome.canvas.frame(width: 28)
                    DeskChrome.inactiveTab
                }.frame(height: 11).background(DeskChrome.tabStrip)
                VStack(alignment: .leading, spacing: 5) {
                    Capsule().fill(DeskChrome.muted).frame(width: 32, height: 4)
                    Capsule().fill(DeskChrome.muted.opacity(0.55)).frame(height: 3)
                    Capsule().fill(DeskChrome.muted.opacity(0.55)).frame(height: 3).padding(.trailing, 13)
                    Spacer(minLength: 0)
                }.padding(8)
            }.background(DeskChrome.canvas).clipShape(RoundedRectangle(cornerRadius: 4))
        }.padding(8).background(DeskChrome.base).accessibilityHidden(true)
    }
}
