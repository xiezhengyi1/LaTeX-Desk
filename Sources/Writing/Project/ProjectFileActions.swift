import AppKit

enum NewProjectItem: String, CaseIterable {
    case directory = "新建文件夹", tex = "新建 TeX 文件", markdown = "新建 Markdown 文件", svg = "新建 SVG 文件", file = "新建其他文件"

    var icon: String {
        switch self {
        case .directory: "folder.badge.plus"
        case .tex: "doc.text"
        case .markdown: "doc.richtext"
        case .svg: "photo.artframe"
        case .file: "doc.badge.plus"
        }
    }
}

enum ProjectFileActions {
    static func error(_ message: String) -> NSError {
        NSError(domain: "LaTeXDesk.Files", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }

    static func destination(name: String, in directory: URL, folder: Bool = false) throws -> URL {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !name.hasPrefix("."), !name.contains("/"), !name.contains(":"),
              !name.contains("\0") else { throw error("请输入有效的名称。") }
        return directory.appendingPathComponent(name, isDirectory: folder)
    }

    static func contains(_ item: URL, _ url: URL) -> Bool {
        item.path == url.path || url.path.hasPrefix(item.path + "/")
    }

    static func topLevel(_ urls: [URL]) -> [URL] {
        var paths = Set<String>()
        let entries = urls.map(\.standardizedFileURL).filter { paths.insert($0.path).inserted }
        return entries.filter { entry in
            !entries.contains { $0.path != entry.path && contains($0, entry) }
        }
    }

    static func copy(_ sources: [URL], into directory: URL, asDuplicate: Bool) throws -> [URL] {
        let manager = FileManager.default
        for source in sources where contains(source.resolvingSymlinksInPath(), directory.resolvingSymlinksInPath()) {
            throw error("请选择原文件夹以外的粘贴位置。")
        }
        // Finish copying before exposing any new item in the project tree.
        let stage = directory.appendingPathComponent(".latexdesk-copy-" + UUID().uuidString, isDirectory: true)
        try manager.createDirectory(at: stage, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: stage) }
        var finished: [URL] = []
        for (i, source) in sources.enumerated() {
            try manager.copyItem(at: source, to: stage.appendingPathComponent(String(i)))
        }
        for (i, source) in sources.enumerated() {
            let folder = try source.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true
            let ext = folder ? "" : source.pathExtension
            let stem = ext.isEmpty ? source.lastPathComponent : source.deletingPathExtension().lastPathComponent
            var destination = directory.appendingPathComponent(source.lastPathComponent, isDirectory: folder)
            var count = 0
            while (asDuplicate && count == 0) || manager.fileExists(atPath: destination.path) {
                count += 1
                let name = stem + (count == 1 ? " 副本" : " 副本 \(count)") + (ext.isEmpty ? "" : "." + ext)
                destination = directory.appendingPathComponent(name, isDirectory: folder)
            }
            try manager.moveItem(at: stage.appendingPathComponent(String(i)), to: destination)
            finished.append(destination)
        }
        return finished
    }

    @MainActor static func copyToClipboard(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        let board = NSPasteboard.general
        board.clearContents()
        board.writeObjects(urls.map { $0 as NSURL })
    }

    @MainActor static func copyPath(_ path: String) {
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(path, forType: .string)
    }

    @MainActor static var clipboardFiles: [URL] {
        files(in: .general)
    }

    @MainActor static func files(in board: NSPasteboard) -> [URL] {
        (board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
    }
}
