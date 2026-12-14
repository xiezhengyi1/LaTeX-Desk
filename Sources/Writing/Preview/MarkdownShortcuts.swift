import AppKit

struct MarkdownShortcut: Decodable {
    let id: String
    let label: String?
    let key: String
    var control: Bool?
    var option: Bool?
    var shift: Bool?

    private struct Catalog: Decodable {
        let styles: [MarkdownShortcut]
        let formats: [MarkdownShortcut]
        let context: [MarkdownShortcut]
        let modes: [MarkdownShortcut]
        let aliases: [MarkdownShortcut]
    }

    private static let bindings: [MarkdownShortcut] = {
        guard let file = Bundle.main.url(forResource: "shortcuts", withExtension: "json", subdirectory: "Markdown"),
              let data = try? Data(contentsOf: file),
              let catalog = try? JSONDecoder().decode(Catalog.self, from: data) else { return [] }
        return catalog.styles + catalog.formats + catalog.context + catalog.modes + catalog.aliases
    }()

    static func binding(for id: String) -> MarkdownShortcut? { bindings.first { $0.id == id } }

    var flags: NSEvent.ModifierFlags {
        var result: NSEvent.ModifierFlags = .command
        if control == true { result.insert(.control) }
        if option == true { result.insert(.option) }
        if shift == true { result.insert(.shift) }
        return result
    }

    static func match(_ event: NSEvent) -> MarkdownShortcut? {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        guard flags.contains(.command), let key = event.charactersIgnoringModifiers?.lowercased() else { return nil }
        return bindings.first { $0.key == key && flags == $0.flags }
    }
}
