import Combine
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

struct LibraryAttachment: Codable, Identifiable {
  var id = UUID()
  let name: String
}

struct Paper: Codable, Identifiable {
  var id = UUID()
  var filename: String?
  var title: String
  var category = "研究论文"
  var progress = "未读"
  var favorite = false
  var bookmarks = [Int]()
  var page = 0
  var record: ReferenceRecord?
  var collections: [String]?
  var tags: [String]?
  var lastRead: Date?
  var myPublication: Bool?
  var trashed: Bool?
  var managedPDF: Bool?
  var pdfSource: URL?
  var attachments: [LibraryAttachment]?
  var notes: String?
  var related: [UUID]?
  var added: Date?
  var updated: Date?
  var downloadStatus: String?
  var memberships: [String] { collections ?? [category] }
  var searchText: String {
    ([title, record?.identifier, record?.doi, record?.date, record?.publication, record?.publisher, record?.abstract, notes]
      .compactMap { $0 } + (record?.authors ?? []) + (tags ?? [])).joined(separator: " ")
  }
}

private struct LibraryCatalog: Codable {
  let version: Int
  let papers: [Paper]
  let categories: [String]
}

@MainActor
final class ReadingLibrary: ObservableObject {
  let directory: URL
  @Published private(set) var papers = [Paper]()
  @Published private(set) var current: UUID?
  let pdfUndo = UndoManager()
  private let noteDisplay = ReadingNoteDisplay()
  @Published var document: PDFDocument? {
    didSet {
      if oldValue !== document {
        noteDisplay.load(document)
        pdfUndo.removeAllActions()
        pendingDestination = nil
      }
    }
  }
  func ink(for markup: InkMarkup) -> AnnotationInk {
    UserDefaults.standard.string(forKey: markup.preferenceKey).flatMap(AnnotationInk.init) ?? markup.defaultInk
  }
  func rememberInk(_ ink: AnnotationInk, for markup: InkMarkup) {
    UserDefaults.standard.set(ink.rawValue, forKey: markup.preferenceKey)
  }
  @Published var issue = ""
  @Published private(set) var downloading = Set<UUID>()
  @Published var page = 0
  @Published private(set) var annotationRevision = 0
  var viewport: PDFViewport?
  @Published var sidebarSection = "导航"
  @Published var detached = Set<DeskPane>()
  let layout = PaneSettings(reading: true)
  weak var view: PDFView?
  let translation = Translation()
  static let defaultCategories = ["研究论文", "综述", "标准与规范", "技术报告", "书籍", "其他"]
  @Published private(set) var categories = ReadingLibrary.defaultCategories
  private static let catalogChanged = Notification.Name("ReadingLibrary.catalogChanged")
  private static let annotationsChanged = Notification.Name("ReadingLibrary.annotationsChanged")
  private var subscriptions = Set<AnyCancellable>()
  private var catalogReadable = true
  init(directory: URL = URL.applicationSupportDirectory.appending(path: "LaTeXDesk/Library")) {
    self.directory = directory
    pdfUndo.groupsByEvent = false
    do {
      try FileManager.default.createDirectory(at: documents, withIntermediateDirectories: true)
      let catalog = directory.appending(path: "catalog.json")
      if FileManager.default.fileExists(atPath: catalog.path) {
        let data = try Data(contentsOf: catalog)
        if let snapshot = try? JSONDecoder().decode(LibraryCatalog.self, from: data) {
          guard snapshot.version == 1 else { throw ProjectFileActions.error("这份文献库需要更新版本的 LaTeX Desk 打开。") }
          papers = snapshot.papers
          categories = snapshot.categories
        } else {
          papers = try JSONDecoder().decode([Paper].self, from: data)
          try loadLegacyCategories()
        }
      } else {
        try loadLegacyCategories()
      }
      for name in papers.flatMap(\.memberships) where !categories.contains(name) { categories.append(name) }
      try migrateLegacyFiles()
    } catch {
      issue = error.localizedDescription
      catalogReadable = false
    }
    NotificationCenter.default.publisher(for: Self.catalogChanged).sink { [weak self] event in
      guard let self, let other = event.object as? ReadingLibrary, other !== self, other.directory == self.directory else { return }
      let filename = self.paper?.filename
      self.papers = other.papers
      self.categories = other.categories
      guard let id = self.current else { return }
      if self.paper == nil || self.paper?.trashed == true {
        self.current = nil; self.document = nil; self.page = 0; self.translation.input = ""
      } else if self.paper?.filename != filename {
        self.document = PDFDocument(url: self.file(id))
      }
    }.store(in: &subscriptions)
    NotificationCenter.default.publisher(for: Self.annotationsChanged).sink { [weak self] event in
      guard let self, let other = event.object as? ReadingLibrary, other !== self, other.directory == self.directory,
            let id = self.current, other.current == id else { return }
      self.document = PDFDocument(url: self.file(id))
      self.annotationRevision += 1
    }.store(in: &subscriptions)
  }

  private func loadLegacyCategories() throws {
    let file = directory.appending(path: "categories.json")
    if FileManager.default.fileExists(atPath: file.path) {
      categories = try JSONDecoder().decode([String].self, from: Data(contentsOf: file))
    }
  }

  private func categoryName(_ value: String) throws -> String {
    let name = value.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !name.isEmpty, !name.contains("/"), !name.contains(where: { $0.isNewline }) else {
      throw ProjectFileActions.error("请输入有效的分类名称，名称中不能含有 /。")
    }
    return name
  }

  func createCategory(_ value: String, under parent: String?) throws {
    let name = try categoryName(value)
    guard parent.map(categories.contains) ?? true else { throw ProjectFileActions.error("上级分类已移除。") }
    let path = parent.map { $0 + "/" + name } ?? name
    guard !categories.contains(where: { $0.localizedCaseInsensitiveCompare(path) == .orderedSame }) else {
      throw ProjectFileActions.error("该位置已有同名分类。")
    }
    try persist(papers, categories: categories + [path])
  }

  func renameCategory(_ path: String, to value: String) throws -> String {
    let name = try categoryName(value)
    let parent = (path as NSString).deletingLastPathComponent
    let target = parent.isEmpty ? name : parent + "/" + name
    guard path != target else { return path }
    guard categories.contains(path), !categories.contains(where: {
      $0 != path && $0.localizedCaseInsensitiveCompare(target) == .orderedSame
    }) else { throw ProjectFileActions.error("该位置已有同名分类。") }
    func relocate(_ old: String) -> String {
      old == path || old.hasPrefix(path + "/") ? target + old.dropFirst(path.count) : old
    }
    var items = papers
    for i in items.indices {
      let locations = items[i].memberships.map(relocate)
      if locations != items[i].memberships { items[i].collections = locations }
    }
    try persist(items, categories: categories.map(relocate))
    return target
  }

  func removeCategory(_ path: String) throws {
    func keep(_ category: String) -> Bool { category != path && !category.hasPrefix(path + "/") }
    var items = papers
    for i in items.indices {
      let remaining = items[i].memberships.filter(keep)
      if remaining != items[i].memberships { items[i].collections = remaining }
    }
    try persist(items, categories: categories.filter(keep))
  }
  var duplicateIDs: Set<UUID> {
    var groups: [String: [UUID]] = [:]
    for paper in papers where paper.trashed != true {
      for key in [paper.record?.identifier, paper.record?.doi, paper.title]
        .compactMap({ $0?.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) }) where !key.isEmpty {
        groups[key, default: []].append(paper.id)
      }
    }
    return Set(groups.values.filter { Set($0).count > 1 }.flatMap { $0 })
  }
  var paper: Paper? { papers.first { $0.id == current } }
  var documents: URL { directory.appending(path: "Documents", directoryHint: .isDirectory) }

  func file(_ id: UUID) -> URL {
    if let paper = papers.first(where: { $0.id == id }), let name = paper.filename,
      name == (name as NSString).lastPathComponent, name.lowercased().hasSuffix(".pdf")
    {
      return (paper.managedPDF == true ? itemDirectory(id) : documents).appending(path: name)
    }
    return directory.appending(path: id.uuidString + ".pdf")
  }

  private func availableFile(for title: String, in folder: URL? = nil) -> URL {
    let storage = folder ?? documents
    let forbidden = CharacterSet(charactersIn: "/:").union(.controlCharacters)
    var stem = title.components(separatedBy: forbidden).joined(separator: "-")
      .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
    while stem.utf8.count > 220 { stem.removeLast() }
    if stem.isEmpty { stem = "文献" }
    var number = 1
    var candidate = storage.appending(path: stem + ".pdf")
    while FileManager.default.fileExists(atPath: candidate.path) {
      number += 1
      candidate = storage.appending(path: stem + " (\(number)).pdf")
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

  func update(_ id: UUID, stamp: Bool = true, edit: (inout Paper) -> Void) {
    guard let index = papers.firstIndex(where: { $0.id == id }) else { return }
    var items = papers
    edit(&items[index])
    if stamp { items[index].updated = Date() }
    do { try persist(items) } catch { issue = error.localizedDescription }
  }
  private func persist(_ items: [Paper], categories newCategories: [String]? = nil) throws {
    guard catalogReadable else { throw ProjectFileActions.error("文献目录无法读取。") }
    let snapshot = LibraryCatalog(version: 1, papers: items, categories: newCategories ?? categories)
    try JSONEncoder().encode(snapshot).write(
      to: directory.appending(path: "catalog.json"), options: .atomic)
    if let newCategories { categories = newCategories }
    papers = items
    NotificationCenter.default.post(name: Self.catalogChanged, object: self)
  }
  func update(stamp: Bool = true, _ edit: (inout Paper) -> Void) {
    if let current { update(current, stamp: stamp, edit: edit) }
  }
  @discardableResult
  func open(_ item: Paper) -> Bool {
    guard item.trashed != true else { return false }
    if current == item.id, document != nil { return true }
    guard let doc = PDFDocument(url: file(item.id)), !doc.isLocked, doc.pageCount > 0 else {
      issue = "无法打开这份 PDF。"
      return false
    }
    viewport = nil
    translation.input = ""
    current = item.id
    page = min(max(item.page, 0), doc.pageCount - 1)
    document = doc
    update(stamp: false) { $0.lastRead = Date() }
    return true
  }
  @discardableResult
  func add(_ url: URL, in category: String? = nil) throws -> Paper {
    guard let doc = PDFDocument(url: url), !doc.isLocked, doc.pageCount > 0 else {
      throw ProjectFileActions.error("无法导入 \(url.lastPathComponent)，请检查文件或先解锁。")
    }
    let metadata = doc.documentAttributes
    let embedded = (metadata?[PDFDocumentAttribute.titleAttribute] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
    let title = embedded.flatMap { $0.isEmpty ? nil : $0 } ?? url.deletingPathExtension().lastPathComponent
    var item = Paper(title: title)
    if let author = metadata?[PDFDocumentAttribute.authorAttribute] as? String, !author.isEmpty {
      item.record = ReferenceRecord(identifier: "", title: title, authors: [author])
    }
    item.added = Date(); item.updated = item.added
    item.collections = category.map { [$0] } ?? []
    let folder = itemDirectory(item.id)
    let target = availableFile(for: title, in: folder)
    item.filename = target.lastPathComponent; item.managedPDF = true
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    do {
      try FileManager.default.copyItem(at: url, to: target)
      try persist(papers + [item])
    } catch {
      try? FileManager.default.removeItem(at: folder); throw error
    }
    return item
  }
  @discardableResult
  func addReference(_ record: ReferenceRecord, in category: String?) throws -> UUID {
    let category = category.flatMap { categories.contains($0) ? $0 : nil } ?? record.suggestedCollection
    if !categories.contains(category) { try createCategory(category, under: nil) }
    if let existing = papers.first(where: { paper in
      paper.record?.identifier.caseInsensitiveCompare(record.identifier) == .orderedSame ||
      (record.doi != nil && paper.record?.doi?.caseInsensitiveCompare(record.doi!) == .orderedSame)
    }) {
      var items = papers
      let i = items.firstIndex { $0.id == existing.id }!
      items[i].trashed = false
      if !items[i].memberships.contains(category) { items[i].collections = items[i].memberships + [category] }
      try persist(items); return existing.id
    }
    var item = Paper(title: record.title)
    item.record = record; item.collections = [category]
    item.tags = Array(Set(record.subjects ?? [])).sorted()
    item.added = Date(); item.updated = item.added
    try persist(papers + [item]); return item.id
  }

  func addManual(in category: String?) throws -> UUID {
    var item = Paper(title: "未命名文献")
    item.collections = category.map { [$0] } ?? []
    item.added = Date(); item.updated = item.added
    try persist(papers + [item])
    return item.id
  }

  func setMembership(_ ids: [UUID], path: String, included: Bool) {
    guard categories.contains(path) else { return }
    let selection = Set(ids)
    var items = papers
    for i in items.indices where selection.contains(items[i].id) && items[i].trashed != true {
      items[i].collections = items[i].memberships.filter { $0 != path } + (included ? [path] : [])
      items[i].updated = Date()
    }
    do { try persist(items) } catch { issue = error.localizedDescription }
  }

  func relate(_ first: UUID, _ second: UUID, included: Bool) {
    guard first != second, let a = papers.firstIndex(where: { $0.id == first }),
          let b = papers.firstIndex(where: { $0.id == second }) else { return }
    var items = papers
    for (index, other) in [(a, second), (b, first)] {
      items[index].related = (items[index].related ?? []).filter { $0 != other } + (included ? [other] : [])
      items[index].updated = Date()
    }
    do { try persist(items) } catch { issue = error.localizedDescription }
  }

  func downloadPDF(_ id: UUID) async {
    guard let paper = papers.first(where: { $0.id == id && $0.trashed != true }),
          !hasPDF(paper), let record = paper.record, downloading.insert(id).inserted else { return }
    defer { downloading.remove(id) }
    do {
      guard let (data, source) = try await ReferenceIdentifier.downloadPDF(for: record) else {
        update(id) { $0.downloadStatus = "暂未找到可直接下载的 PDF。可重试或关联本地文件。" }
        return
      }
      try Task.checkCancellation()
      guard let item = papers.first(where: { $0.id == id && $0.trashed != true }), !hasPDF(item) else { return }
      try storePDF(data, for: id, source: source)
    } catch is CancellationError {
      return
    } catch {
      update(id) { $0.downloadStatus = "PDF 下载失败。\(error.localizedDescription)" }
    }
  }

  func hasPDF(_ paper: Paper) -> Bool {
    FileManager.default.fileExists(atPath: file(paper.id).path)
  }

  private func itemDirectory(_ id: UUID) -> URL {
    documents.appending(path: id.uuidString, directoryHint: .isDirectory)
  }

  func attachmentURL(_ attachment: LibraryAttachment, for id: UUID) -> URL? {
    guard attachment.name == (attachment.name as NSString).lastPathComponent,
          attachment.name.lowercased().hasSuffix(".pdf") else { return nil }
    return itemDirectory(id).appending(path: attachment.id.uuidString).appending(path: attachment.name)
  }

  private func storePDF(_ data: Data, for id: UUID, source: URL? = nil) throws {
    guard let i = papers.firstIndex(where: { $0.id == id && $0.trashed != true }),
          let pdf = PDFDocument(data: data), !pdf.isLocked, pdf.pageCount > 0 else {
      throw ProjectFileActions.error("该文件不是可读取的 PDF。")
    }
    let directory = itemDirectory(id)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let target = availableFile(for: papers[i].title, in: directory)
    try data.write(to: target, options: .atomic)
    var items = papers
    items[i].filename = target.lastPathComponent; items[i].managedPDF = true
    items[i].pdfSource = source; items[i].downloadStatus = nil; items[i].updated = Date()
    do { try persist(items) } catch { try? FileManager.default.removeItem(at: target); throw error }
    if current == id { document = PDFDocument(url: target) }
  }

  func attachPDF(to targetID: UUID? = nil) {
    guard let id = targetID ?? current, let item = papers.first(where: { $0.id == id && $0.trashed != true }) else { return }
    let panel = NSOpenPanel(); panel.allowedContentTypes = [.pdf]
    guard panel.runModal() == .OK, let url = panel.url else { return }
    do {
      guard hasPDF(item) else { try storePDF(Data(contentsOf: url), for: id); return }
      guard let pdf = PDFDocument(url: url), !pdf.isLocked, pdf.pageCount > 0 else { throw ProjectFileActions.error("无法读取 PDF。") }
      let attachment = LibraryAttachment(name: url.lastPathComponent)
      guard let target = attachmentURL(attachment, for: id), let i = papers.firstIndex(where: { $0.id == id }) else { return }
      let folder = target.deletingLastPathComponent()
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      do {
        try FileManager.default.copyItem(at: url, to: target)
        var items = papers
        items[i].attachments = (items[i].attachments ?? []) + [attachment]; items[i].updated = Date()
        try persist(items)
      } catch { try? FileManager.default.removeItem(at: folder); throw error }
    } catch { issue = error.localizedDescription }
  }

  func rename(_ id: UUID, to proposed: String) throws {
    let title = proposed.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !title.isEmpty else { throw ProjectFileActions.error("请输入文献名称。") }
    guard let index = papers.firstIndex(where: { $0.id == id }), papers[index].title != title else {
      return
    }
    if papers[index].managedPDF == true || !hasPDF(papers[index]) {
      var items = papers; items[index].title = title; items[index].updated = Date(); try persist(items); return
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

  func trash(_ paper: Paper) {
    update(paper.id) { $0.trashed = true }
    if current == paper.id && self.paper?.trashed == true { current = nil; document = nil; page = 0; translation.input = "" }
  }
  func moveToTrash(_ id: UUID) throws {
    let previous = papers
    guard previous.contains(where: { $0.id == id }) else { return }
    let source = file(id)
    let folder = itemDirectory(id)
    try persist(previous.filter { $0.id != id })
    do {
      let files = previous.first(where: { $0.id == id })?.managedPDF == true ? [folder] : [source, folder]
      for url in files where FileManager.default.fileExists(atPath: url.path) {
        try FileManager.default.trashItem(at: url, resultingItemURL: nil)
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
    }
  }

  func backup() {
    let panel = NSSavePanel()
    panel.nameFieldStringValue = "LaTeX Desk 文献库备份"
    guard panel.runModal() == .OK, let destination = panel.url else { return }
    let stage = destination.deletingLastPathComponent().appending(path: ".LaTeXDesk-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: stage) }
    do {
      guard catalogReadable, destination != directory, !ProjectFileActions.contains(directory, destination) else {
        throw ProjectFileActions.error("请选择文献库以外的位置来存储备份。")
      }
      try FileManager.default.copyItem(at: directory, to: stage)
      try FileManager.default.moveItem(at: stage, to: destination)
    } catch { issue = error.localizedDescription }
  }

  func exportBibliography(_ items: [Paper]) {
    let references = items.filter { $0.trashed != true }
    guard !references.isEmpty else { return }
    let panel = NSSavePanel()
    panel.nameFieldStringValue = "references.bib"
    guard panel.runModal() == .OK, let url = panel.url else { return }
    var keys = Set<String>()
    func escape(_ value: String) -> String {
      let symbols: [Character: String] = ["\\": #"\textbackslash{}"#, "{": #"\{"#, "}": #"\}"#, "&": #"\&"#,
        "%": #"\%"#, "#": #"\#"#, "_": #"\_"#, "$": #"\$"#, "~": #"\textasciitilde{}"#, "^": #"\textasciicircum{}"#]
      return value.split(whereSeparator: \.isWhitespace).joined(separator: " ").map { symbols[$0] ?? String($0) }.joined()
    }
    let records = references.map { paper -> String in
      let ref = paper.record
      let date = ref?.date ?? ""
      let year = date.range(of: #"\b\d{4}\b"#, options: .regularExpression).map { String(date[$0]) }
      let author = ref?.authors.first ?? ""
      let name = author.range(of: ",").map { String(author[..<$0.lowerBound]) }
        ?? author.split(whereSeparator: \.isWhitespace).last.map(String.init) ?? "ref"
      let word = paper.title.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? ""
      let stem = (name + (year ?? "") + word).folding(options: .diacriticInsensitive, locale: .current).lowercased()
        .filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
      let base = stem.isEmpty ? "reference" : stem
      var key = base, suffix = 1
      while !keys.insert(key).inserted { suffix += 1; key = base + String(suffix) }
      let type: String
      switch ref?.kind {
      case "journal-article", "review": type = "article"
      case "proceedings-article": type = "inproceedings"
      case "book", "monograph", "edited-book": type = "book"
      case "book-chapter": type = "incollection"
      case "report": type = "techreport"
      default: type = "misc"
      }
      let fields: [(String, String?)] = [
        ("title", paper.title), ("author", ref?.authors.joined(separator: " and ")), ("year", year),
        (type == "inproceedings" || type == "incollection" ? "booktitle" : "journal", ref?.publication),
        ("publisher", ref?.publisher), ("volume", ref?.volume), ("number", ref?.issue), ("pages", ref?.pages),
        ("doi", ref?.doi), ("url", ref?.source?.absoluteString)
      ]
      let body = fields.compactMap { name, value in
        value.flatMap { $0.isEmpty ? nil : "  " + name + " = {" + escape($0) + "}" }
      }.joined(separator: ",\n")
      return "@" + type + "{" + key + ",\n" + body + "\n}"
    }
    do { try (records.joined(separator: "\n\n") + "\n").write(to: url, atomically: true, encoding: .utf8) }
    catch { issue = error.localizedDescription }
  }

  @discardableResult
  func choose(in category: String? = nil) -> [Paper] {
    let p = NSOpenPanel()
    p.allowedContentTypes = [.pdf]
    p.allowsMultipleSelection = true
    guard p.runModal() == .OK else { return [] }
    var imported: [Paper] = []
    var errors: [String] = []
    for url in p.urls {
      do { imported.append(try add(url, in: category)) }
      catch { errors.append(error.localizedDescription) }
    }
    if !errors.isEmpty { issue = errors.joined(separator: "\n") }
    return imported
  }
  var pendingDestination: PDFDestination?
  func go(_ n: Int) {
    guard let p = document?.page(at: n) else { return }
    go(to: PDFDestination(page: p, at: CGPoint(x: p.bounds(for: .cropBox).minX, y: p.bounds(for: .cropBox).maxY)))
  }
  func go(to destination: PDFDestination) {
    guard let target = destination.page, target.document === document else { return }
    if !detached.contains(.pdf) { layout.show(.pdf) }
    if let view, view.window != nil, view.document === document { view.go(to: destination) }
    else { pendingDestination = destination }
  }
  func saveAnnotations() throws {
    guard let current, let doc = document, let bytes = noteDisplay.data(for: doc) else {
      throw ProjectFileActions.error("无法保存 PDF。")
    }
    try bytes.write(to: file(current), options: .atomic)
    annotationRevision += 1
    NotificationCenter.default.post(name: Self.annotationsChanged, object: self)
  }
  func annotate(note: String?, markup: PDFAnnotationSubtype = .highlight, selection requested: PDFSelection? = nil) {
    guard let doc = document, let currentPage = view?.currentPage, doc.allowsCommenting else {
      issue = "此 PDF 不允许批注。"
      return
    }
    let selection = requested ?? view?.currentSelection
    if let selection, !selection.pages.allSatisfy({ $0.document === doc }) { return }
    var changes = [(PDFPage, PDFAnnotation)]()
    if let note {
      let p = selection?.pages.first ?? currentPage
      let line = selection?.selectionsByLine().first { $0.pages.contains(p) }
      let selected = line?.bounds(for: p) ?? selection?.bounds(for: p) ?? p.bounds(for: .cropBox)
      let anchor = CGPoint(x: selected.maxX + 2, y: selected.maxY)
      let margins = NoteMargins.on(p)
      let rect = margins.freeRect(near: anchor, avoiding: margins.markers(on: p).map(\.rect))
      let a = MarginNote(bounds: rect ?? CGRect(x: selected.minX, y: selected.midY, width: 1, height: 1),
                         forType: .text, withProperties: nil)
      a.createdHere = true
      a.color = AnnotationInk.yellow.color
      a.iconType = .comment
      if rect == nil { a.shouldDisplay = false; a.shouldPrint = false }
      a.contents = note
      noteDisplay.prepare(a)
      changes.append((p, a))
    } else {
      for line in selection?.selectionsByLine() ?? [] {
        for p in line.pages {
          let a = PDFAnnotation(
            bounds: line.bounds(for: p), forType: markup, withProperties: nil)
          switch markup {
          case .highlight: a.color = ink(for: .highlight).color
          case .underline: a.color = ink(for: .underline).color
          default: a.color = .systemRed
          }
          changes.append((p, a))
        }
      }
    }
    guard !changes.isEmpty else {
      issue = "请先在 PDF 中选择文字。"
      return
    }
    let title = note != nil ? "添加便签" : markup == .highlight ? "高亮" : markup == .underline ? "下划线" : "删除线"
    editPDF(title, apply: { for (page, mark) in changes { page.addAnnotation(mark) } },
            reverse: { for (page, mark) in changes { page.removeAnnotation(mark) } })
  }

  private func editPDF(_ title: String, apply: @escaping () -> Void, reverse: @escaping () -> Void) {
    apply()
    do { try saveAnnotations() } catch {
      reverse()
      issue = error.localizedDescription
      view?.needsDisplay = true
      return
    }
    let group = !pdfUndo.isUndoing && !pdfUndo.isRedoing && pdfUndo.groupingLevel == 0
    if group { pdfUndo.beginUndoGrouping() }
    pdfUndo.registerUndo(withTarget: self) { library in
      library.editPDF(title, apply: reverse, reverse: apply)
    }
    pdfUndo.setActionName(title)
    if group { pdfUndo.endUndoGrouping() }
    view?.needsDisplay = true
  }

  func revise(_ annotation: PDFAnnotation, note: String?) {
    guard let page = annotation.page, page.document === document, document?.allowsCommenting == true else { return }
    if let note {
      let old = annotation.contents
      guard old != note else { return }
      editPDF("编辑便签", apply: { annotation.contents = note }, reverse: { annotation.contents = old })
    } else {
      editPDF("删除标记", apply: { page.removeAnnotation(annotation) }, reverse: { page.addAnnotation(annotation) })
    }
  }

  func recolor(_ mark: PDFAnnotation, ink: AnnotationInk) {
    guard let markup = InkMarkup(annotation: mark), let page = mark.page, page.document === document,
          document?.allowsCommenting == true else { return }
    let old = mark.color
    editPDF("更改" + markup.title + "颜色", apply: { mark.color = ink.color }, reverse: { mark.color = old })
  }

  func canRemoveHighlight(in selection: PDFSelection) -> Bool {
    guard let document, document.allowsCommenting else { return false }
    return !PDFHighlightRemoval.edits(in: document, selection: selection).isEmpty
  }

  func removeHighlight(in selection: PDFSelection) {
    guard let document, document.allowsCommenting else { return }
    let changes = PDFHighlightRemoval.edits(in: document, selection: selection).map { ($0, $0.replacement()) }
    guard !changes.isEmpty else { return }
    editPDF("取消高亮", apply: {
      for (edit, remaining) in changes {
        edit.page.removeAnnotation(edit.original)
        if let remaining { edit.page.addAnnotation(remaining) }
      }
    }, reverse: {
      for (edit, remaining) in changes {
        if let remaining { edit.page.removeAnnotation(remaining) }
        edit.page.addAnnotation(edit.original)
      }
    })
  }

  func cleanLegacyHighlights() {
    guard let document, document.allowsCommenting else { return }
    var matches: [(PDFAnnotation, String)] = []
    for index in 0..<document.pageCount {
      guard let page = document.page(at: index) else { continue }
      for mark in page.annotations where mark.type == "Highlight" {
        guard mark.userName.map({ $0.isEmpty || $0 == NSUserName() || $0 == NSFullUserName() }) ?? true,
              let text = mark.contents, !text.isEmpty, mark.popup?.contents?.isEmpty != false,
              page.selection(for: mark.bounds)?.string?.trimmingCharacters(in: .whitespacesAndNewlines) ==
                text.trimmingCharacters(in: .whitespacesAndNewlines) else { continue }
        matches.append((mark, text))
      }
    }
    guard !matches.isEmpty else { issue = "没有找到与原文逐字相同的旧高亮气泡。"; return }
    editPDF("清理旧高亮气泡", apply: { for (mark, _) in matches { mark.contents = nil } },
            reverse: { for (mark, text) in matches { mark.contents = text } })
  }
  func export() {
    guard let current, let paper, document != nil else { return }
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
    let text = PDFSentences.translationText(text ?? "")
    guard !text.isEmpty else {
      issue = "请先选择 PDF 文字。"
      return
    }
    if !detached.contains(.translation) { layout.show(.translation) }
    translation.input = text
    translation.translate()
  }
}
