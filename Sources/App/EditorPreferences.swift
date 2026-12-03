import AppKit
import SwiftUI

enum EditorTheme: String, CaseIterable, Identifiable {
    case system, light, dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: "跟随系统"
        case .light: "浅色"
        case .dark: "深色"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }

    var appearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

@MainActor
final class EditorPreferences: ObservableObject {
    static let fontSizes = 10...28
    static let defaultFontSize = 14
    static let interfaceSizes = 80...160
    static let defaultInterfaceSize = 100
    private let defaults: UserDefaults

    @Published var theme: EditorTheme {
        didSet { defaults.set(theme.rawValue, forKey: "editor.theme") }
    }
    @Published private(set) var fontSize: Int {
        didSet { defaults.set(fontSize, forKey: "editor.fontSize") }
    }
    @Published private(set) var interfacePercent: Int {
        didSet { defaults.set(interfacePercent, forKey: "interface.fontPercent") }
    }
    var interfaceScale: CGFloat { CGFloat(interfacePercent) / 100 }
    @Published var showsLineNumbers: Bool {
        didSet { defaults.set(showsLineNumbers, forKey: "editor.lineNumbers") }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        theme = EditorTheme(rawValue: defaults.string(forKey: "editor.theme") ?? "") ?? .system
        let size = defaults.integer(forKey: "editor.fontSize")
        fontSize = Self.fontSizes.contains(size) ? size : Self.defaultFontSize
        let percent = defaults.integer(forKey: "interface.fontPercent")
        interfacePercent = Self.interfaceSizes.contains(percent) ? percent : Self.defaultInterfaceSize
        showsLineNumbers = defaults.object(forKey: "editor.lineNumbers") as? Bool ?? true
    }

    func setFontSize(_ value: Int) {
        fontSize = min(Self.fontSizes.upperBound, max(Self.fontSizes.lowerBound, value))
    }

    func setInterfacePercent(_ value: Int) {
        interfacePercent = min(Self.interfaceSizes.upperBound, max(Self.interfaceSizes.lowerBound, value))
    }
}

private struct InterfaceScaleKey: EnvironmentKey {
    static let defaultValue: CGFloat = 1
}

extension EnvironmentValues {
    var interfaceScale: CGFloat {
        get { self[InterfaceScaleKey.self] }
        set { self[InterfaceScaleKey.self] = newValue }
    }
}

enum Monochrome {
    static let selectedBackground = shade("EditorSelection", light: 0.82, dark: 0.34)
    static let ruler = shade("EditorRuler", light: 0.975, dark: 0.14)
    static let rulerNumber = shade("EditorRulerNumber", light: 0.35, dark: 0.64)

    private static func shade(_ name: String, light: CGFloat, dark: CGFloat) -> NSColor {
        NSColor(name: NSColor.Name(name)) { appearance in
            let match = appearance.bestMatch(from: [.aqua, .darkAqua])
            return NSColor(white: match == .darkAqua ? dark : light, alpha: 1)
        }
    }
}

struct EditorDisplayControls: View {
    @ObservedObject var preferences: EditorPreferences

    var body: some View {
        Picker("主题", selection: $preferences.theme) {
            ForEach(EditorTheme.allCases) { theme in
                Text(theme.title).tag(theme)
            }
        }
        Menu("界面字号（\(preferences.interfacePercent)%）") {
            Button("放大界面文字") { preferences.setInterfacePercent(preferences.interfacePercent + 10) }
                .keyboardShortcut("=", modifiers: [.control, .command])
                .disabled(preferences.interfacePercent >= EditorPreferences.interfaceSizes.upperBound)
            Button("缩小界面文字") { preferences.setInterfacePercent(preferences.interfacePercent - 10) }
                .keyboardShortcut("-", modifiers: [.control, .command])
                .disabled(preferences.interfacePercent <= EditorPreferences.interfaceSizes.lowerBound)
            Button("恢复为 100%") { preferences.setInterfacePercent(EditorPreferences.defaultInterfaceSize) }
                .keyboardShortcut("0", modifiers: [.control, .command])
        }
        Menu("源码字号（\(preferences.fontSize) pt）") {
            Button("增大字号") { preferences.setFontSize(preferences.fontSize + 1) }
                .disabled(preferences.fontSize >= EditorPreferences.fontSizes.upperBound)
            Button("减小字号") { preferences.setFontSize(preferences.fontSize - 1) }
                .disabled(preferences.fontSize <= EditorPreferences.fontSizes.lowerBound)
            Button("恢复默认字号") { preferences.setFontSize(EditorPreferences.defaultFontSize) }
        }
        Toggle("显示行号", isOn: $preferences.showsLineNumbers)
    }
}

struct EditorDisplayCommands: Commands {
    @ObservedObject var preferences: EditorPreferences

    var body: some Commands {
        CommandMenu("编辑器") {
            EditorDisplayControls(preferences: preferences)
            Divider()
            Button("放大源码") { preferences.setFontSize(preferences.fontSize + 1) }
                .keyboardShortcut("=", modifiers: .command)
                .disabled(preferences.fontSize >= EditorPreferences.fontSizes.upperBound)
            Button("缩小源码") { preferences.setFontSize(preferences.fontSize - 1) }
                .keyboardShortcut("-", modifiers: .command)
                .disabled(preferences.fontSize <= EditorPreferences.fontSizes.lowerBound)
            Button("重置源码字号") { preferences.setFontSize(EditorPreferences.defaultFontSize) }
                .keyboardShortcut("0", modifiers: .command)
        }
    }
}
