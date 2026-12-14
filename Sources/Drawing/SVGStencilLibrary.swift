import Foundation

@MainActor
final class SVGStencilLibrary {
    static let shared = SVGStencilLibrary()
    static let changed = Notification.Name("SVGStencilLibrary.changed")

    private struct Stencil: Codable {
        let id: UUID
        var name: String
        let svg: String
    }

    private let url: URL

    init(directory: URL = URL.applicationSupportDirectory.appending(path: "LaTeXDesk/Drawing")) {
        url = directory.appending(path: "Stencils.json")
    }

    private func read() throws -> [Stencil] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        return try JSONDecoder().decode([Stencil].self, from: Data(contentsOf: url))
    }

    func catalog() throws -> String {
        guard FileManager.default.fileExists(atPath: url.path) else { return "[]" }
        return try String(contentsOf: url, encoding: .utf8)
    }

    func update(_ message: [String: Any]) throws {
        var entries = try read()
        let name = (message["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if let rawID = message["id"] as? String {
            guard let id = UUID(uuidString: rawID), let index = entries.firstIndex(where: { $0.id == id }) else {
                throw ProjectFileActions.error("这份图形已从图形库移除。")
            }
            if message["kind"] as? String == "removeStencil" {
                entries.remove(at: index)
            } else {
                guard !name.isEmpty else { return }
                entries[index].name = name
            }
        } else {
            guard !name.isEmpty, let svg = message["svg"] as? String, !svg.isEmpty else { return }
            entries.insert(Stencil(id: UUID(), name: name, svg: svg), at: 0)
        }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(entries).write(to: url, options: .atomic)
        NotificationCenter.default.post(name: Self.changed, object: nil)
    }
}
