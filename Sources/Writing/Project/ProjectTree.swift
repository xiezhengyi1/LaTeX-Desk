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

struct ProjectFileFilter {
    static let noExtension = "∅"
    var name = ""
    var type = ""
    var isActive: Bool { !name.isEmpty || !type.isEmpty }

    static func fileType(_ url: URL) -> String {
        let ext = url.pathExtension.lowercased()
        return ext.isEmpty ? noExtension : ext
    }
}

enum ProjectTree {
    static func fileTypes(in items: [ProjectItem]) -> [String] {
        Set(items.flatMap(\.fileURLs).map(ProjectFileFilter.fileType)).sorted()
    }

    static func matching(_ filter: ProjectFileFilter, in items: [ProjectItem], parentMatches: Bool = false) -> [ProjectItem] {
        return items.compactMap { item in
            let nameMatches = parentMatches || filter.name.isEmpty || item.name.localizedCaseInsensitiveContains(filter.name)
            if let children = item.children {
                if nameMatches && filter.type.isEmpty { return item }
                let matches = matching(filter, in: children, parentMatches: nameMatches)
                return matches.isEmpty ? nil : ProjectItem(url: item.url, children: matches)
            }
            let typeMatches = filter.type.isEmpty || filter.type == ProjectFileFilter.fileType(item.url)
            return nameMatches && typeMatches ? item : nil
        }
    }

    static func read(_ directory: URL, only file: URL? = nil) -> [ProjectItem] {
        if let file { return [ProjectItem(url: file, children: nil)] }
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
