import Foundation

struct ProjectItem: Identifiable {
    let url: URL
    // A present but empty array represents an empty folder.
    let children: [ProjectItem]?

    var id: URL { url }
    var isDirectory: Bool { children != nil }
    var name: String { url.lastPathComponent }
    var fileURLs: [URL] { children?.flatMap(\.fileURLs) ?? [url] }
}

enum ProjectTree {
    static func matching(_ query: String, in items: [ProjectItem]) -> [ProjectItem] {
        guard !query.isEmpty else { return items }
        return items.compactMap { item in
            if item.name.localizedCaseInsensitiveContains(query) { return item }
            guard let children = item.children else { return nil }
            let matches = matching(query, in: children)
            return matches.isEmpty ? nil : ProjectItem(url: item.url, children: matches)
        }
    }

    static func read(_ directory: URL) -> [ProjectItem] {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isPackageKey, .isRegularFileKey, .isSymbolicLinkKey]
        guard let items = try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles
        ) else { return [] }

        return items.compactMap { item -> ProjectItem? in
            guard let info = try? item.resourceValues(forKeys: keys) else { return nil }
            let url = item.standardizedFileURL
            if info.isDirectory == true, info.isPackage != true, info.isSymbolicLink != true {
                return ProjectItem(url: url, children: read(url))
            }
            if info.isRegularFile == true || info.isPackage == true {
                return ProjectItem(url: url, children: nil)
            }
            return nil
        }.sorted { lhs, rhs in
            if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }
}
