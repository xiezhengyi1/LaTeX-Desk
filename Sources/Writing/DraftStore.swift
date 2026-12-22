import SwiftUI
import CryptoKit

struct Draft: Codable {
    let path: String
    let text: String
    let baseline: Data
    let encoding: UInt
}

enum DraftStore {
    private static func hash(_ path: String) -> String {
        SHA256.hash(data: Data(path.utf8)).map { String(format: "%02x", $0) }.joined()
    }
    private static func directory(_ root: URL) -> URL {
        URL.applicationSupportDirectory.appending(path: "LaTeXDesk/Drafts/" + hash(root.path), directoryHint: .isDirectory)
    }
    static func update(_ file: URL, source: SourceFile, root: URL) throws {
        let dir = directory(root), record = dir.appendingPathComponent(hash(file.path) + ".json")
        if source.isDirty {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try JSONEncoder().encode(Draft(path: file.path, text: source.text, baseline: source.baseline,
                                           encoding: source.encoding.rawValue)).write(to: record, options: .atomic)
        } else { remove(file, root: root) }
    }
    static func remove(_ file: URL, root: URL) {
        let dir = directory(root)
        try? FileManager.default.removeItem(at: dir.appendingPathComponent(hash(file.path) + ".json"))
        if let items = try? FileManager.default.contentsOfDirectory(atPath: dir.path), items.isEmpty {
            try? FileManager.default.removeItem(at: dir)
        }
    }
    static func read(root: URL, only file: URL? = nil) -> [Draft] {
        let dir = directory(root)
        let urls = file.map { [dir.appendingPathComponent(hash($0.path) + ".json")] }
            ?? (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        return urls.compactMap { try? JSONDecoder().decode(Draft.self, from: Data(contentsOf: $0)) }
    }
}

struct DiskConflict: Identifiable {
    let id = UUID()
    let url: URL
    let disk: SourceFile?
    let local: String
}

struct ConflictSheet: View {
    @Environment(\.interfaceScale) private var interfaceScale
    let conflict: DiskConflict
    let resolve: (Bool) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var changesOnly = true
    private struct Change: Identifiable {
        let sign: String
        let line: Int
        let text: String
        var id: String { sign + String(line) }
    }
    private var changes: [Change] {
        let old = (conflict.disk?.text ?? "").components(separatedBy: .newlines)
        let local = conflict.local.components(separatedBy: .newlines)
        let diff = local.difference(from: old)
        var rows: [Change] = []
        var deleted = Set<Int>(), added = Set<Int>()
        for change in diff {
            switch change {
            case .remove(let index, _, _): deleted.insert(index)
            case .insert(let index, _, _): added.insert(index)
            }
        }
        var a = 0, b = 0
        while a < old.count || b < local.count {
            if deleted.contains(a) { rows.append(Change(sign: "−", line: a + 1, text: old[a])); a += 1 }
            else if added.contains(b) { rows.append(Change(sign: "+", line: b + 1, text: local[b])); b += 1 }
            else { a += 1; b += 1 }
        }
        return rows
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(conflict.url.lastPathComponent).font(.system(size: 13 * interfaceScale, weight: .bold))
            Text(conflict.disk == nil ? "磁盘文件已移除或无法读取。" : "此文件在编辑期间被其他程序修改。")
            Picker("比较方式", selection: $changesOnly) {
                Text("仅看差异").tag(true)
                Text("全文对照").tag(false)
            }.pickerStyle(.segmented).frame(width: 220 * interfaceScale)
            if changesOnly {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 5) {
                        ForEach(changes) { row in
                            HStack(alignment: .top) {
                                Text("\(row.sign) \(row.line)").foregroundStyle(.secondary)
                                Text(verbatim: row.text).textSelection(.enabled)
                            }.font(.system(size: 10 * interfaceScale, design: .monospaced))
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                HSplitView {
                    column("编辑中的版本", conflict.local)
                    column("磁盘版本", conflict.disk?.text ?? "")
                }
            }
            HStack {
                Button("稍后处理") { dismiss() }
                Spacer()
                Button("采用磁盘版本") { resolve(false) }.disabled(conflict.disk == nil)
                Button("保留我的编辑") { resolve(true) }
            }
        }.padding(18).frame(minWidth: 630, minHeight: 390)
    }
    private func column(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading) {
            Text(title).font(.system(size: 11 * interfaceScale, weight: .bold))
            ScrollView { Text(verbatim: text).textSelection(.enabled).font(.system(size: 10 * interfaceScale, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading) }
        }.frame(minWidth: 200)
    }
}
