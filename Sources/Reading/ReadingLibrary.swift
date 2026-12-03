import PDFKit
import SwiftUI
import UniformTypeIdentifiers

struct Paper: Codable, Identifiable {
  var id = UUID()
  var filename: String?
  var title: String
  var category = "研究论文"
  var progress = "未读"
  var favorite = false
  var bookmarks = [Int]()
  var page = 0
}

@MainActor
final class ReadingLibrary: ObservableObject {
  let directory: URL
  @Published private(set) var papers = [Paper]()
  @Published private(set) var current: UUID?
  @Published var document: PDFDocument?
  @Published var issue = ""
  @Published var page = 0
  @Published private(set) var annotationRevision = 0
  weak var view: PDFView?
  let translation = Translation()
  private var catalogReadable = true
  init(directory: URL = URL.applicationSupportDirectory.appending(path: "LaTeXDesk/Library")) {
    self.directory = directory
    do {
      try FileManager.default.createDirectory(at: documents, withIntermediateDirectories: true)
      let catalog = directory.appending(path: "catalog.json")
      if FileManager.default.fileExists(atPath: catalog.path) {
        papers = try JSONDecoder().decode([Paper].self, from: Data(contentsOf: catalog))
      }
      try migrateLegacyFiles()
      if let item = papers.first(where: {
        $0.id.uuidString == UserDefaults.standard.string(forKey: "reader.lastPaper")
      }) {
        open(item)
      }
    } catch {
      issue = error.localizedDescription
      catalogReadable = false
    }
  }
  var paper: Paper? { papers.first { $0.id == current } }
  var documents: URL { directory.appending(path: "Documents", directoryHint: .isDirectory) }

  func file(_ id: UUID) -> URL {
    if let name = papers.first(where: { $0.id == id })?.filename,
      name == (name as NSString).lastPathComponent, name.lowercased().hasSuffix(".pdf")
    {
      return documents.appending(path: name)
    }
    return directory.appending(path: id.uuidString + ".pdf")
  }

  private func availableFile(for title: String) -> URL {
    let forbidden = CharacterSet(charactersIn: "/:").union(.controlCharacters)
    var stem = title.components(separatedBy: forbidden).joined(separator: "-")
      .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
    while stem.utf8.count > 220 { stem.removeLast() }
    if stem.isEmpty { stem = "文献" }
    var number = 1
    var candidate = documents.appending(path: stem + ".pdf")
    while FileManager.default.fileExists(atPath: candidate.path) {
      number += 1
      candidate = documents.appending(path: stem + " (\(number)).pdf")
    }
    return candidate
  }

  private func migrateLegacyFiles() throws {
    var items = papers
    let fm = FileManager.default
    var copies: [(source: URL, target: URL)] = []
    do {
      for i in items.indices where items[i].filename == nil {
        let source = file(items[i].id)
        guard fm.fileExists(atPath: source.path) else { continue }
        let target = availableFile(for: items[i].title)
        try fm.copyItem(at: source, to: target)
        copies.append((source, target))
        items[i].filename = target.lastPathComponent
      }
      if !copies.isEmpty { try persist(items) }
    } catch {
      for copy in copies { try? fm.removeItem(at: copy.target) }
      throw error
    }
    for copy in copies { try? fm.removeItem(at: copy.source) }
  }

  func update(_ id: UUID, edit: (inout Paper) -> Void) {
    guard let index = papers.firstIndex(where: { $0.id == id }) else { return }
    var items = papers
    edit(&items[index])
    do { try persist(items) } catch { issue = error.localizedDescription }
  }
  private func persist(_ items: [Paper]) throws {
    guard catalogReadable else { throw ProjectFileActions.error("文献目录无法读取。") }
    try JSONEncoder().encode(items).write(
      to: directory.appending(path: "catalog.json"), options: .atomic)
    papers = items
  }
  func update(_ edit: (inout Paper) -> Void) {
    if let current { update(current, edit: edit) }
  }
  func open(_ item: Paper) {
    if current == item.id && document != nil { return }
    guard let doc = PDFDocument(url: file(item.id)), !doc.isLocked else {
      issue = "无法打开这份 PDF。"
      return
    }
    translation.input = ""
    UserDefaults.standard.set(item.id.uuidString, forKey: "reader.lastPaper")
    current = item.id
    page = item.page
    document = doc
  }
  func add(_ url: URL) throws {
    let title = url.deletingPathExtension().lastPathComponent
    let target = availableFile(for: title)
    let item = Paper(filename: target.lastPathComponent, title: title)
    guard let doc = PDFDocument(url: url), !doc.isLocked, doc.pageCount > 0 else {
      throw ProjectFileActions.error("无法导入 \(url.lastPathComponent)，请检查文件或先解锁。")
    }
    try FileManager.default.copyItem(at: url, to: target)
    do { try persist(papers + [item]) } catch {
      try? FileManager.default.removeItem(at: target)
      throw error
    }
    open(item)
  }
  func rename(_ id: UUID, to proposed: String) throws {
    let title = proposed.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !title.isEmpty else { throw ProjectFileActions.error("请输入文献名称。") }
    guard let index = papers.firstIndex(where: { $0.id == id }), papers[index].title != title else {
      return
    }
    let source = file(id)
    let target = availableFile(for: title)
    var items = papers
    items[index].title = title
    items[index].filename = target.lastPathComponent
    try FileManager.default.copyItem(at: source, to: target)
    do { try persist(items) } catch {
      try? FileManager.default.removeItem(at: target)
      throw error
    }
    if current == id, let newDocument = PDFDocument(url: target) { document = newDocument }
    try FileManager.default.removeItem(at: source)
  }

  func moveToTrash(_ id: UUID) throws {
    let previous = papers
    guard previous.contains(where: { $0.id == id }) else { return }
    let source = file(id)
    try persist(previous.filter { $0.id != id })
    do {
      if FileManager.default.fileExists(atPath: source.path) {
        try FileManager.default.trashItem(at: source, resultingItemURL: nil)
      }
    } catch {
      try persist(previous)
      throw error
    }
    if current == id {
      current = nil
      document = nil
      page = 0
      translation.input = ""
      UserDefaults.standard.removeObject(forKey: "reader.lastPaper")
    }
  }

  func choose() {
    let p = NSOpenPanel()
    p.allowedContentTypes = [.pdf]
    p.allowsMultipleSelection = true
    guard p.runModal() == .OK else { return }
    for url in p.urls {
      do { try add(url) } catch {
        issue = error.localizedDescription
        return
      }
    }
  }
  func go(_ n: Int) { if let p = document?.page(at: n) { view?.go(to: p) } }
  func saveAnnotations() throws {
    guard let current, let doc = document, let bytes = doc.dataRepresentation() else {
      throw ProjectFileActions.error("无法保存 PDF。")
    }
    try bytes.write(to: file(current), options: .atomic)
    annotationRevision += 1
  }
  func annotate(note: String?) {
    guard let doc = document, let currentPage = view?.currentPage, doc.allowsCommenting else {
      issue = "此 PDF 不允许批注。"
      return
    }
    var changes = [(PDFPage, PDFAnnotation)]()
    if let note {
      let selection = view?.currentSelection
      let p = selection?.pages.first ?? currentPage
      let r =
        selection?.bounds(for: p)
        ?? view!.convert(view!.visibleRect, to: p).intersection(p.bounds(for: .cropBox))
      let pageBounds = p.bounds(for: .cropBox)
      let bounds = CGRect(
        x: max(pageBounds.minX, min(r.minX, pageBounds.maxX - 22)),
        y: max(pageBounds.minY, min(r.maxY - 22, pageBounds.maxY - 22)), width: 22, height: 22)
      let a = PDFAnnotation(bounds: bounds, forType: .text, withProperties: nil)
      a.contents = note
      changes.append((p, a))
    } else {
      for line in view?.currentSelection?.selectionsByLine() ?? [] {
        for p in line.pages {
          let a = PDFAnnotation(
            bounds: line.bounds(for: p), forType: .highlight, withProperties: nil)
          a.color = NSColor.systemYellow.withAlphaComponent(0.45)
          changes.append((p, a))
        }
      }
    }
    guard !changes.isEmpty else {
      issue = "请先在 PDF 中选择要高亮的文字。"
      return
    }
    for (p, a) in changes { p.addAnnotation(a) }
    do { try saveAnnotations() } catch {
      for (p, a) in changes { p.removeAnnotation(a) }
      issue = error.localizedDescription
    }
    view?.needsDisplay = true
  }
  func revise(_ annotation: PDFAnnotation, note: String?) {
    guard let p = annotation.page, p.document === document, document?.allowsCommenting == true
    else { return }
    let old = annotation.contents
    if let note { annotation.contents = note } else { p.removeAnnotation(annotation) }
    do { try saveAnnotations() } catch {
      if note != nil { annotation.contents = old } else { p.addAnnotation(annotation) }
      issue = error.localizedDescription
    }
    view?.needsDisplay = true
  }
  func export() {
    guard let current, let paper else { return }
    let p = NSSavePanel()
    p.allowedContentTypes = [.pdf]
    p.nameFieldStringValue = paper.title + ".pdf"
    if p.runModal() == .OK, let dest = p.url {
      do { try Data(contentsOf: file(current)).write(to: dest, options: .atomic) } catch {
        issue = error.localizedDescription
      }
    }
  }
  func translate(_ text: String?) {
    guard let text, !text.isEmpty else {
      issue = "请先选择 PDF 文字。"
      return
    }
    translation.input = text
    translation.translate()
  }
}
