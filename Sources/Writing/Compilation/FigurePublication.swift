import Foundation
import CryptoKit

/// Both paths in the project registry are relative to the project root.
struct FigurePublication: Codable, Equatable {
    let pdf: String
    var sourceHash: Data?
    var pdfHash: Data?

    static func load(for root: URL) -> [String: Self] {
        guard let data = UserDefaults.standard.data(forKey: "figureLinks." + root.path) else { return [:] }
        return (try? JSONDecoder().decode([String: Self].self, from: data)) ?? [:]
    }

    static func hash(_ data: Data) -> Data { Data(SHA256.hash(data: data)) }

    static func existingHash(_ url: URL) throws -> Data? {
        do { return try hash(Data(contentsOf: url)) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return nil }
    }
}

extension Workspace {
    func figurePDF(for svg: URL) -> URL? {
        guard let link = figureLinks[relativePath(svg)] else { return nil }
        return folder?.appendingPathComponent(link.pdf)
    }

    func linkFigure(_ source: URL, to destination: URL) throws {
        let svg = source.resolvingSymlinksInPath().standardizedFileURL
        let target = destination.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL
            .appendingPathComponent(destination.lastPathComponent)
        try checkProjectLocation(svg, allowRoot: false)
        try checkFigureTarget(target)
        guard svg.pathExtension.lowercased() == "svg" else { throw ProjectFileActions.error("请选择 SVG 源文件。") }
        let key = relativePath(svg), path = relativePath(target)
        guard !figureLinks.contains(where: { $0.key != key && $0.value.pdf.caseInsensitiveCompare(path) == .orderedSame }) else {
            throw ProjectFileActions.error("这份 PDF 已关联其他 SVG。请选择另一个文件名。")
        }
        figureLinks[key] = FigurePublication(pdf: path, sourceHash: nil, pdfHash: try FigurePublication.existingHash(target))
    }

    func unlinkFigure(_ svg: URL) { figureLinks.removeValue(forKey: relativePath(svg)) }

    private func checkFigureTarget(_ url: URL) throws {
        try checkProjectLocation(url, allowRoot: false)
        try checkProjectLocation(url.deletingLastPathComponent(), allowRoot: true)
        guard url.pathExtension.lowercased() == "pdf",
              (try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)) == nil else {
            throw ProjectFileActions.error("请选择项目内的普通 PDF 文件。")
        }
    }

    func figureReference(for svg: URL) throws -> String {
        guard let pdf = figurePDF(for: svg), let main else { throw ProjectFileActions.error("请先关联插图 PDF。") }
        let dir = main.deletingLastPathComponent().standardizedFileURL.pathComponents
        let file = pdf.standardizedFileURL.pathComponents
        let common = zip(dir, file).prefix(while: { $0 == $1 }).count
        let path = (Array(repeating: "..", count: dir.count - common) + file.dropFirst(common)).joined(separator: "/")
        guard path.rangeOfCharacter(from: CharacterSet(charactersIn: "%{}\\#\"\r\n")) == nil else {
            throw ProjectFileActions.error("此路径含有 LaTeX 文件名特殊字符。请重命名后再复制引用。")
        }
        return "\\includegraphics[width=\\linewidth]{\\detokenize{\(path)}}"
    }

    func refreshFigurePublications(control: BuildControl) async throws {
        guard let root = folder else { return }
        for key in figureLinks.keys.sorted() {
            guard let link = figureLinks[key] else { continue }
            let svg = root.appendingPathComponent(key), pdf = root.appendingPathComponent(link.pdf)
            do {
                try checkProjectLocation(svg, allowRoot: false)
                try checkFigureTarget(pdf)
                let snapshot = try await Task.detached(priority: .userInitiated) { () -> (SourceFile, Data, Data?)? in
                    let source: SourceFile
                    do { source = try SourceFile(url: svg) }
                    catch let error as CocoaError where error.code == .fileReadNoSuchFile { return nil }
                    return try (source, FigurePublication.hash(source.baseline), FigurePublication.existingHash(pdf))
                }.value
                // A temporarily absent SVG can still have a usable published PDF.
                guard let (source, sourceHash, targetHash) = snapshot else { continue }
                guard !control.wasCancelled, folder == root, figureLinks[key] == link else { throw CancellationError() }
                guard targetHash == nil || targetHash == link.pdfHash else {
                    throw ProjectFileActions.error("关联的 PDF 已被其他程序修改。请重新关联以确认替换，或取消关联后使用现有 PDF。")
                }
                if sourceHash == link.sourceHash, targetHash != nil { continue }
                status = "正在更新插图 \(pdf.lastPathComponent)…"
                let data = try await SVGPrintRenderer.pdf(source.text)
                guard !control.wasCancelled, folder == root, figureLinks[key] == link else { throw CancellationError() }
                try checkProjectLocation(svg, allowRoot: false)
                try checkFigureTarget(pdf)
                guard try Data(contentsOf: svg) == source.baseline, try FigurePublication.existingHash(pdf) == targetHash else {
                    throw ProjectFileActions.error("插图在导出过程中被其他程序修改，请检查后重新编译。")
                }
                if targetHash != nil {
                    try data.write(to: pdf, options: .atomic)
                } else {
                    // Publish a complete file while preserving a destination newly created by another app.
                    let temp = pdf.deletingLastPathComponent().appendingPathComponent(".latexdesk-" + UUID().uuidString)
                    defer { try? FileManager.default.removeItem(at: temp) }
                    try data.write(to: temp, options: .withoutOverwriting)
                    try FileManager.default.moveItem(at: temp, to: pdf)
                }
                recordFigureWrite(pdf)
                figureLinks[key] = FigurePublication(pdf: link.pdf, sourceHash: sourceHash, pdfHash: FigurePublication.hash(data))
            } catch is CancellationError { throw CancellationError() }
            catch { throw ProjectFileActions.error("\(key) → \(link.pdf)\n\(error.localizedDescription)") }
        }
    }
}
