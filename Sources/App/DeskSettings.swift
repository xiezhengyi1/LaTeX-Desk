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
                            .padding(.horizontal, 10).padding(.vertical, 9)
                            .contentShape(Rectangle())
                            .background(selected ? Color.accentColor.opacity(0.15) : .clear,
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
            .background(Color(nsColor: .controlBackgroundColor))
            Divider()
            VStack(alignment: .leading, spacing: 0) {
                Text(navigation.page.rawValue)
                    .font(.system(size: 21 * scale, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                    .padding(.horizontal, 22).padding(.vertical, 16)
                Divider()
                if navigation.page == .translation {
                    TranslationSettings()
                } else {
                    ScrollView {
                        preferencesPage.padding(22).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .font(.system(size: 13 * scale))
        .environment(\.interfaceScale, scale)
        .background(Color(nsColor: .windowBackgroundColor))
        .frame(width: 722 + 75 * max(0, scale - 1), height: 535 + 142 * max(0, scale - 1))
        .preferredColorScheme(preferences.theme.colorScheme)
    }

    @ViewBuilder private var preferencesPage: some View {
        VStack(alignment: .leading, spacing: 14) {
            switch navigation.page {
            case .appearance:
                Picker("主题", selection: $preferences.theme) {
                    ForEach(EditorTheme.allCases) { Text($0.title).tag($0) }
                }.pickerStyle(.segmented)
                Divider()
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
                Divider()
                Toggle("显示行号", isOn: $preferences.showsLineNumbers).toggleStyle(.switch)
                Divider()
                row("Markdown 正文最大宽度") {
                    Stepper("\(markdownWidth) pt", value: $markdownWidth, in: 450...1690, step: 40)
                        .monospacedDigit().disabled(markdownFullWidth)
                }
                Toggle("Markdown 正文铺满分栏", isOn: $markdownFullWidth).toggleStyle(.switch)
            case .build:
                Toggle("外部源码或图片变化后编译", isOn: $autoBuild).toggleStyle(.switch)
                Text("在外部工具保存项目文件或更新插图后，自动重编译 PDF。")
                    .foregroundStyle(.secondary)
                Divider()
                TeXResourceSettings()
            case .reading:
                Toggle("深色模式下反转 PDF 纸面", isOn: $nightPaper).toggleStyle(.switch)
                Toggle("显示文献库详情栏", isOn: $libraryInspector).toggleStyle(.switch)
                Divider()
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
