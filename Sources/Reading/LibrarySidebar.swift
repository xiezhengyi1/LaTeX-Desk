import SwiftUI
import UniformTypeIdentifiers

private enum LibraryShelf: Hashable {
  case all, recent, publications, duplicates, unfiled, trash, collection(String)
  var path: String? { if case .collection(let path) = self { return path }; return nil }
  var title: String {
    switch self {
    case .all: "我的文库"
    case .recent: "最近阅读"
    case .publications: "我的出版物"
    case .duplicates: "重复条目"
    case .unfiled: "未分类条目"
    case .trash: "回收站"
    case .collection(let path): (path as NSString).lastPathComponent
    }
  }
}

private enum LibraryColumn: String, CaseIterable, Identifiable {
  case author, year, type, publication, publisher, date, attachment, notes, added, modified, lastRead
  var id: String { rawValue }
  static let defaults: [Self] = [.author, .year, .publication, .attachment]
  var title: String {
    switch self {
    case .author: "作者"
    case .year: "年"
    case .type: "条目类型"
    case .publication: "出版物"
    case .publisher: "出版社"
    case .date: "日期"
    case .attachment: "附件"
    case .notes: "笔记"
    case .added: "添加日期"
    case .modified: "修改日期"
    case .lastRead: "最后阅读"
    }
  }
  var value: KeyPath<Paper, String> {
    switch self {
    case .author: \.creatorColumn
    case .year: \.yearColumn
    case .type: \.typeColumn
    case .publication: \.publicationColumn
    case .publisher: \.publisherColumn
    case .date: \.dateColumn
    case .attachment: \.attachmentColumn
    case .notes: \.notesColumn
    case .added: \.addedColumn
    case .modified: \.modifiedColumn
    case .lastRead: \.lastReadColumn
    }
  }
  var width: CGFloat {
    switch self {
    case .attachment, .notes, .year: 48
    case .publication, .publisher: 110
    case .author: 96
    default: 78
    }
  }
}

private extension Paper {
  var creatorColumn: String {
    guard let authors = record?.authors, let name = authors.first else { return "" }
    return name + (authors.count > 1 ? " 等" : "")
  }
  var yearColumn: String { dateColumn.range(of: #"\b(?:19|20)\d{2}\b"#, options: .regularExpression).map { String(dateColumn[$0]) } ?? "" }
  var typeColumn: String {
    switch record?.kind {
    case "journal-article": "期刊文章"
    case "proceedings-article": "会议论文"
    case "posted-content": "预印本"
    case "book", "monograph", "edited-book": "书籍"
    case "book-chapter": "书籍章节"
    case "standard": "标准"
    case "report": "技术报告"
    case "review": "综述"
    default: record == nil ? "PDF" : "文献"
    }
  }
  var dateColumn: String { record?.date ?? "" }
  var publicationColumn: String { record?.publication ?? "" }
  var publisherColumn: String { record?.publisher ?? "" }
  var attachmentColumn: String {
    let count = (filename == nil ? 0 : 1) + (attachments?.count ?? 0)
    return count > 0 ? String(count) : ""
  }
  var notesColumn: String { notes?.isEmpty == false ? "1" : "" }
  var addedColumn: String { added?.formatted(.iso8601.year().month().day()) ?? "" }
  var modifiedColumn: String { updated?.formatted(.iso8601.year().month().day()) ?? "" }
  var lastReadColumn: String { lastRead?.formatted(.iso8601.year().month().day()) ?? "" }
}

private enum LibraryDialog: Identifiable {
  case identifiers, category(String?), renameCategory(String), edit(UUID), notes(UUID), tags(UUID)
  var id: String {
    switch self {
    case .identifiers: "identifiers"
    case .category(let parent): "collection:" + (parent ?? "")
    case .renameCategory(let path): "rename:" + path
    case .edit(let id): "edit:" + id.uuidString
    case .notes(let id): "notes:" + id.uuidString
    case .tags(let id): "tags:" + id.uuidString
    }
  }
}

struct LibraryBrowser<Tabs: View, Reader: View>: View {
  @ObservedObject var library: ReadingLibrary
  let browsing: Bool
  @Binding var sidebarVisible: Bool
  let showLibrary: () -> Void
  let openPaper: (Paper) -> Void
  @ViewBuilder var tabs: Tabs
  @ViewBuilder var reader: Reader
  @Environment(\.interfaceScale) private var scale
  @AppStorage("reader.library.columns") private var columnOrder = LibraryColumn.defaults.map(\.rawValue).joined(separator: ",")
  @AppStorage("reader.library.inspector") private var showInspector = true
  @SceneStorage("reader.library.categoryWidth") private var categoryWidth = 183.0
  @AppStorage("reader.library.detailWidth") private var detailWidth = 295.0
  @State private var shelf = LibraryShelf.all
  @State private var showInformation = true
  @State private var query = ""
  @State private var searchScope = "所有字段"
  @State private var tag = ""
  @State private var progress = "全部"
  @State private var pdfFilter = "全部"
  @State private var selection: Set<UUID> = []
  @State private var sort = [KeyPathComparator(\Paper.title)]
  @State private var secondSort = LibraryColumn.author
  @State private var collapsed = Set<String>()
  @State private var dialog: LibraryDialog?
  @State private var erase: Paper?
  @State private var removingCategory: String?
  @State private var draft = ""
  @State private var importIssue = ""
  @State private var importTask: Task<Void, Never>?

  private var columns: [LibraryColumn] { columnOrder.split(separator: ",").compactMap { LibraryColumn(rawValue: String($0)) } }
  private var paper: Paper? { selection.count == 1 ? library.papers.first { selection.contains($0.id) } : nil }
  private var matching: [Paper] {
    let live = library.papers.filter { $0.trashed != true }
    let base: [Paper]
    switch shelf {
    case .all: base = live
    case .recent: base = live.filter { $0.lastRead != nil }
    case .publications: base = live.filter { $0.myPublication == true }
    case .duplicates:
      let duplicates = library.duplicateIDs
      base = live.filter { duplicates.contains($0.id) }
    case .unfiled: base = live.filter { $0.memberships.isEmpty }
    case .trash: base = library.papers.filter { $0.trashed == true }
    case .collection(let path): base = live.filter { $0.memberships.contains { $0 == path || $0.hasPrefix(path + "/") } }
    }
    let words = query.split(whereSeparator: \.isWhitespace)
    let filtered = base.filter { paper in
      let scope: String
      switch searchScope {
      case "标题": scope = paper.title
      case "作者": scope = paper.record?.authors.joined(separator: " ") ?? ""
      case "标识符": scope = [paper.record?.doi, paper.record?.identifier].compactMap { $0 }.joined(separator: " ")
      default: scope = paper.searchText
      }
      return words.allSatisfy { scope.localizedCaseInsensitiveContains(String($0)) } &&
        (tag.isEmpty || paper.tags?.contains(tag) == true) &&
        (progress == "全部" || progress == paper.progress || (progress == "收藏" && paper.favorite)) &&
        (pdfFilter == "全部" || (pdfFilter == "有 PDF") == library.hasPDF(paper))
    }
    return filtered.sorted(using: sort + [KeyPathComparator(secondSort.value), KeyPathComparator(\Paper.title)])
  }

  var body: some View {
    HStack(spacing: sidebarVisible ? 0 : DeskChrome.collapsedSidebarGap) {
      CollapsibleSidebar(sidebarVisible: $sidebarVisible, sidebarWidth: $categoryWidth) {
        categories
      } rail: {
        VStack(spacing: 5) {
          RailButton(image: "sidebar.left", label: sidebarVisible ? "收起分类栏" : "显示分类栏", active: sidebarVisible) {
            sidebarVisible.toggle()
          }
          RailButton(image: "books.vertical", label: "返回文献库", active: browsing, action: showLibrary)
          Spacer()
        }.padding(.top, 6).frame(maxWidth: .infinity)
      }
      VStack(spacing: 0) {
        tabs
        ZStack {
          browserContent
            .opacity(browsing ? 1 : 0).disabled(!browsing)
            .allowsHitTesting(browsing).accessibilityHidden(!browsing).zIndex(browsing ? 1 : 0)
          reader
            .opacity(browsing ? 0 : 1).allowsHitTesting(!browsing).accessibilityHidden(browsing)
        }.clipped()
      }.deskCard()
    }.padding(DeskChrome.workspaceInsets()).background(DeskChrome.base)
      .onChange(of: shelf) { _, new in
        selection.formIntersection(matching.map(\.id))
        sort = [new == .recent ? KeyPathComparator(\Paper.lastReadColumn, order: .reverse) : KeyPathComparator(\Paper.title)]
      }
      .onChange(of: matching.map(\.id)) { _, ids in selection.formIntersection(ids) }
      .sheet(item: $dialog) { item in sheet(item) }
      .alert("从文献库移除条目？", isPresented: Binding(get: { erase != nil }, set: { if !$0 { erase = nil } }), presenting: erase) { paper in
        Button("取消", role: .cancel) {}
        Button("移除", role: .destructive) { perform { try library.moveToTrash(paper.id) } }
      } message: { _ in Text("馆藏 PDF 和附件将移到 macOS 废纸篓。") }
      .confirmationDialog("移除此分类和子类？", isPresented: Binding(get: { removingCategory != nil },
                          set: { if !$0 { removingCategory = nil } }), presenting: removingCategory) { path in
        Button("移除分类", role: .destructive) {
          perform { try library.removeCategory(path); if let current = shelf.path, current == path || current.hasPrefix(path + "/") { shelf = .all } }
        }
      } message: { _ in Text("条目及其附件仍可在我的文库中访问。") }
  }

  private var browserContent: some View {
    GeometryReader { geometry in
      let width = geometry.size.width
      let gutter = PaneDivider.thickness
      let limit = 200.0...max(200, min(520, width - gutter - 270))
      let right = min(limit.upperBound, max(limit.lowerBound, detailWidth))
      HStack(spacing: 0) {
        VStack(spacing: 0) {
          toolbar
          DeskRule()
          table(matching).frame(maxHeight: .infinity)
          DeskRule()
          HStack {
            Text("\(matching.count) 条文献")
            if !selection.isEmpty { Text("已选 \(selection.count) 条") }
            Spacer()
            if !library.downloading.isEmpty { ProgressView().controlSize(.small); Text("下载 PDF · \(library.downloading.count)") }
          }.deskStatus(scale)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
        if showInspector {
          PaneDivider(axis: .horizontal, position: width - right - gutter,
                      range: (width - limit.upperBound - gutter)...(width - limit.lowerBound - gutter),
                      label: "调整详情宽度") { detailWidth = width - $0 - gutter }.frame(width: gutter)
          inspector.frame(width: right).frame(maxHeight: .infinity)
        }
      }.frame(width: width, height: geometry.size.height)
    }
  }

  private var categories: some View {
    VStack(spacing: 0) {
      PanelHeader("分类") { Button { present(.category(nil)) } label: { Image(systemName: "folder.badge.plus") }.buttonStyle(.borderless).help("新建分类") }
      DeskRule()
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 3) {
          shelfButton(.all, "books.vertical")
          shelfButton(.recent, "clock")
          ForEach(library.categories.filter { !$0.contains("/") }, id: \.self) { branch($0, depth: 0) }
          Divider().padding(.vertical, 5)
          shelfButton(.publications, "doc.text")
          shelfButton(.duplicates, "square.on.square")
          shelfButton(.unfiled, "tray")
          shelfButton(.trash, "trash")
        }.padding(7)
      }
    }
  }

  private func shelfButton(_ item: LibraryShelf, _ symbol: String) -> some View {
    Button { shelf = item; showLibrary() } label: {
      Label(item.title, systemImage: symbol).font(.system(size: 12 * scale))
        .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading).padding(6)
        .background(shelf == item ? DeskChrome.selection : .clear, in: RoundedRectangle(cornerRadius: DeskChrome.controlRadius))
        .contentShape(Rectangle())
    }.buttonStyle(.plain).accessibilityAddTraits(shelf == item ? .isSelected : [])
  }

  private func branch(_ path: String, depth: Int) -> AnyView {
    let children = library.categories.filter { ($0 as NSString).deletingLastPathComponent == path }
    return AnyView(VStack(alignment: .leading, spacing: 2) {
      HStack(spacing: 2) {
        if !children.isEmpty {
          Button { if !collapsed.insert(path).inserted { collapsed.remove(path) } } label: {
            Image(systemName: collapsed.contains(path) ? "chevron.right" : "chevron.down").font(.caption2).frame(width: 12)
          }.buttonStyle(.plain).help(collapsed.contains(path) ? "展开分类" : "收起分类")
        }
        shelfButton(.collection(path), "folder")
      }.padding(.leading, CGFloat(depth) * 11)
        .contextMenu {
          Button("新建子类…") { present(.category(path)) }
          Button("重命名分类…") { present(.renameCategory(path)) }
          Button("移除分类…", role: .destructive) { removingCategory = path }
        }
        .dropDestination(for: String.self) { values, _ in
          let ids = values.compactMap(UUID.init(uuidString:))
          library.setMembership(ids, path: path, included: true)
          return !ids.isEmpty
        }
      if !collapsed.contains(path) { ForEach(children, id: \.self) { branch($0, depth: depth + 1) } }
    })
  }

  private var toolbar: some View {
    HStack(spacing: 7) {
      Menu {
        Button("通过标识符添加…") { present(.identifiers) }
        Button("导入本地 PDF…") { library.choose(in: shelf.path) }
        Button("手动新建条目…") {
          perform {
            let id = try library.addManual(in: shelf.path)
            if shelf.path == nil { shelf = .all }
            selection = [id]; present(.edit(id))
          }
        }
        Divider()
        Button("导出当前列表为 BibTeX…") { library.exportBibliography(matching) }
        Button("备份文献库…") { library.backup() }
        Button("在 Finder 中打开馆藏") { NSWorkspace.shared.open(library.documents) }
      } label: { Image(systemName: "plus") }
      Button { present(.identifiers) } label: { Image(systemName: "wand.and.stars") }.help("通过标识符添加")
      Spacer(minLength: 3)
      TextField("搜索文献", text: $query).textFieldStyle(.roundedBorder).frame(idealWidth: 190, maxWidth: 265)
      Menu {
        Picker("搜索范围", selection: $searchScope) { ForEach(["所有字段", "标题", "作者", "标识符"], id: \.self) { Text($0) } }
        Picker("进度", selection: $progress) { ForEach(["全部", "收藏", "未读", "在读", "已读"], id: \.self) { Text($0) } }
        Picker("附件", selection: $pdfFilter) { ForEach(["全部", "有 PDF", "缺少 PDF"], id: \.self) { Text($0) } }
        Picker("标签", selection: $tag) {
          Text("所有标签").tag("")
          ForEach(Set(library.papers.flatMap { $0.tags ?? [] }).sorted(), id: \.self) { Text($0).tag($0) }
        }
      } label: { Image(systemName: "line.3.horizontal.decrease.circle").symbolVariant(progress != "全部" || pdfFilter != "全部" || !tag.isEmpty ? .fill : .none) }.help("搜索范围与筛选")
      columnMenu
      Button { showInspector.toggle() } label: { Image(systemName: "sidebar.right").symbolVariant(showInspector ? .fill : .none) }.help("显示或收起详情")
    }.menuStyle(.borderlessButton).menuIndicator(.hidden).buttonStyle(.borderless)
      .deskHeader(scale)
  }

  private var columnMenu: some View {
    Menu {
      ForEach(LibraryColumn.allCases) { column in
        Toggle(column.title, isOn: Binding(get: { columns.contains(column) }, set: { visible in
          columnOrder = (columns.filter { $0 != column } + (visible ? [column] : [])).map(\.rawValue).joined(separator: ",")
        }))
      }
      Divider()
      Picker("二次排序", selection: $secondSort) { ForEach(LibraryColumn.allCases) { Text($0.title).tag($0) } }
      Menu("将列移至最左侧") {
        ForEach(columns) { column in
          Button(column.title) { columnOrder = ([column] + columns.filter { $0 != column }).map(\.rawValue).joined(separator: ",") }
        }
      }
      Button("恢复默认列") { columnOrder = LibraryColumn.defaults.map(\.rawValue).joined(separator: ",") }
    } label: { Image(systemName: "tablecells") }.help("文献列表列设置")
  }

  @ViewBuilder private func table(_ papers: [Paper]) -> some View {
    Group {
      if #available(macOS 14.4, *) {
        Table(papers, selection: $selection, sortOrder: $sort) {
          TableColumn("标题", value: \.title) { titleCell($0) }.width(min: 135, ideal: 215)
          TableColumnForEach(columns) { column in
            TableColumn(column.title, value: column.value) { item in
              Text(item[keyPath: column.value]).lineLimit(1).help(item[keyPath: column.value])
            }.width(min: 40, ideal: column.width)
          }
        }
      } else {
        Table(papers, selection: $selection, sortOrder: $sort) {
          TableColumn("标题", value: \.title) { titleCell($0) }
          TableColumn("作者", value: \.creatorColumn)
          TableColumn("年", value: \.yearColumn)
          TableColumn("附件", value: \.attachmentColumn)
        }
      }
    }.scrollContentBackground(.hidden).alternatingRowBackgrounds(.disabled).contextMenu(forSelectionType: UUID.self) { ids in
      rowMenu(ids)
    } primaryAction: { ids in
      guard ids.count == 1, let id = ids.first,
            let paper = library.papers.first(where: { $0.id == id && $0.trashed != true }) else { return }
      activate(paper)
    }.overlay {
      if papers.isEmpty {
        if library.papers.isEmpty {
          DeskPlaceholder(symbol: "books.vertical", title: "文献库为空", hint: "拖入 PDF 或通过标识符添加文献")
        } else {
          DeskPlaceholder(symbol: "magnifyingglass", title: "没有匹配的文献", hint: "切换分类或调整筛选条件")
        }
      }
    }.dropDestination(for: URL.self) { files, _ in
      let localPDFs = files.filter { $0.isFileURL && $0.pathExtension.lowercased() == "pdf" }
      for file in localPDFs { perform { try library.add(file, in: shelf.path) } }
      return !localPDFs.isEmpty
    }
  }

  private func activate(_ paper: Paper) {
    selection = [paper.id]
    if library.hasPDF(paper) { openPaper(paper) }
    else { showInspector = true }
  }

  private func titleCell(_ item: Paper) -> some View {
    Label(item.title, systemImage: item.filename == nil ? "doc.text" : "doc.richtext")
      .lineLimit(1).help(item.title).draggable(item.id.uuidString)
  }

  @ViewBuilder private func rowMenu(_ ids: Set<UUID>) -> some View {
    let items = library.papers.filter { ids.contains($0.id) }
    if shelf == .trash {
      Button("恢复到文库") { for item in items { library.update(item.id) { $0.trashed = false } } }
      if items.count == 1 { Button("从文库移除…", role: .destructive) { erase = items.first } }
    } else {
      if items.count == 1, let item = items.first {
        Button(library.hasPDF(item) ? "打开 PDF" : "查看文献详情") { activate(item) }
        Button("编辑书目信息…") { present(.edit(item.id)) }
        Button("添加本地 PDF…") { library.attachPDF(to: item.id) }
        Button("查找并下载 PDF") { Task { await library.downloadPDF(item.id) } }.disabled(item.record == nil || library.hasPDF(item))
        if library.hasPDF(item) {
          Button("在 Finder 中显示 PDF") { NSWorkspace.shared.activateFileViewerSelecting([library.file(item.id)]) }
        }
      }
      Menu("加入分类") {
        ForEach(library.categories, id: \.self) { path in
          Button(path.replacingOccurrences(of: "/", with: " › ")) { library.setMembership(Array(ids), path: path, included: true) }
        }
      }
      if let path = shelf.path { Button("移出当前分类") { library.setMembership(Array(ids), path: path, included: false) } }
      if !ids.isEmpty {
        Button("导出所选为 BibTeX…") { library.exportBibliography(items) }
        Button("移到回收站", role: .destructive) { for item in items { library.trash(item) } }
      }
    }
  }

  @ViewBuilder private var inspector: some View {
    if let paper {
      ScrollView {
        VStack(alignment: .leading, spacing: 14) {
          Text(paper.title).font(.headline).textSelection(.enabled)
          if paper.trashed != true {
            HStack {
              Button("打开 PDF") { openPaper(paper) }.disabled(!library.hasPDF(paper))
              Button("编辑信息") { present(.edit(paper.id)) }
            }
          }
          Divider()
          DisclosureGroup("书目信息", isExpanded: $showInformation) {
            VStack(alignment: .leading, spacing: 8) {
              row("条目类型", paper.typeColumn)
              row("作者", paper.record?.authors.joined(separator: "\n"))
              row("出版物", paper.record?.publication)
              row("出版社", paper.record?.publisher)
              row("日期", paper.record?.date)
              row("卷", paper.record?.volume); row("期", paper.record?.issue); row("页码", paper.record?.pages)
              row("DOI", paper.record?.doi); row("标识符", paper.record?.identifier)
              row("添加", paper.addedColumn); row("修改", paper.modifiedColumn)
              if let source = paper.record?.source, source.scheme == "https" { Link("访问文献来源 ↗", destination: source) }
            }.padding(.top, 7)
          }
          if let abstract = paper.record?.abstract, !abstract.isEmpty {
            Divider()
            DisclosureGroup("摘要") { Text(abstract).textSelection(.enabled).padding(.vertical, 6) }
          }
          Divider()
          attachmentSection(paper)
          Divider()
          VStack(alignment: .leading, spacing: 7) {
            HStack {
              Label("笔记", systemImage: "note.text")
              Spacer()
              if paper.trashed != true { Button(paper.notes?.isEmpty == false ? "编辑" : "添加") { present(.notes(paper.id)) }.buttonStyle(.borderless) }
            }
            if let notes = paper.notes, !notes.isEmpty { Text(notes).textSelection(.enabled) }
          }
          Divider()
          HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 6) {
              Label("标签", systemImage: "tag")
              if let tags = paper.tags, !tags.isEmpty { Text(tags.joined(separator: " · ")).foregroundStyle(.secondary) }
            }
            Spacer()
            if paper.trashed != true { Button("编辑") { present(.tags(paper.id)) }.buttonStyle(.borderless) }
          }
          Divider()
          HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 6) {
              Label("所属分类", systemImage: "folder")
              ForEach(paper.memberships, id: \.self) { path in
                Button(path.replacingOccurrences(of: "/", with: " › ")) { shelf = .collection(path) }.buttonStyle(.link)
              }
            }
            Spacer()
            if paper.trashed != true { collectionMenu(paper) }
          }
          Divider()
          relatedSection(paper)
          if paper.trashed != true {
            Divider()
            Toggle("收藏", isOn: Binding(get: { paper.favorite }, set: { value in library.update(paper.id) { $0.favorite = value } }))
            Toggle("我的出版物", isOn: Binding(get: { paper.myPublication == true }, set: { value in library.update(paper.id) { $0.myPublication = value } }))
            Picker("阅读进度", selection: Binding(get: { paper.progress }, set: { value in library.update(paper.id) { $0.progress = value } })) {
              ForEach(["未读","在读","已读"], id: \.self) { Text($0) }
            }
          }
        }.font(.system(size: 12 * scale)).padding(14).frame(maxWidth: .infinity, alignment: .leading)
      }.background(DeskChrome.canvas)
    } else {
      DeskPlaceholder(symbol: "doc.text.magnifyingglass",
                      title: selection.isEmpty ? "选择文献查看详情" : "已选择 \(selection.count) 条文献")
    }
  }

  private func attachmentSection(_ paper: Paper) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack {
        Label("附件", systemImage: "paperclip"); Spacer()
        if paper.trashed != true {
          Button { library.attachPDF(to: paper.id) } label: { Image(systemName: "plus") }.buttonStyle(.borderless).help("添加本地 PDF")
        }
      }
      if library.hasPDF(paper) {
        HStack {
          Button("馆藏 PDF") { openPaper(paper) }.buttonStyle(.link).disabled(paper.trashed == true)
          Spacer()
          Button { NSWorkspace.shared.activateFileViewerSelecting([library.file(paper.id)]) } label: { Image(systemName: "folder") }
            .buttonStyle(.borderless).help("在 Finder 中显示")
        }
        if let url = paper.pdfSource { Text(url.host() ?? "").foregroundStyle(.secondary).help(url.absoluteString) }
      } else if paper.trashed != true, paper.record != nil {
        if library.downloading.contains(paper.id) { ProgressView("正在查找 PDF…").controlSize(.small) }
        else {
          Text(paper.downloadStatus ?? "缺少本地 PDF").foregroundStyle(.secondary)
          Button("查找并下载 PDF") { Task { await library.downloadPDF(paper.id) } }
        }
      }
      ForEach(paper.attachments ?? []) { attachment in
        if let url = library.attachmentURL(attachment, for: paper.id) {
          Button(attachment.name) { NSWorkspace.shared.open(url) }.buttonStyle(.link).lineLimit(1)
        }
      }
    }
  }

  private func collectionMenu(_ paper: Paper) -> some View {
    Menu {
      ForEach(library.categories, id: \.self) { path in
        Toggle(path.replacingOccurrences(of: "/", with: " › "), isOn: Binding(get: { paper.memberships.contains(path) }, set: {
          library.setMembership([paper.id], path: path, included: $0)
        }))
      }
    } label: { Image(systemName: "plus") }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
  }

  private func relatedSection(_ paper: Paper) -> some View {
    VStack(alignment: .leading, spacing: 7) {
      HStack {
        Label("相关文献", systemImage: "link"); Spacer()
        if paper.trashed != true {
          Menu {
            ForEach(library.papers.filter { $0.id != paper.id && $0.trashed != true }) { item in
              Toggle(item.title, isOn: Binding(get: { paper.related?.contains(item.id) == true }, set: { library.relate(paper.id, item.id, included: $0) }))
            }
          } label: { Image(systemName: "plus") }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        }
      }
      ForEach(library.papers.filter { paper.related?.contains($0.id) == true && $0.trashed != true }) { item in
        Button(item.title) { shelf = .all; query = ""; tag = ""; progress = "全部"; pdfFilter = "全部"; selection = [item.id] }
          .buttonStyle(.link).lineLimit(2)
      }
    }
  }

  @ViewBuilder private func row(_ label: String, _ value: String?) -> some View {
    if let value, !value.isEmpty {
      HStack(alignment: .top, spacing: 8) {
        Text(label).foregroundStyle(.secondary).frame(width: 55, alignment: .trailing)
        Text(value).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
      }
    }
  }

  private func perform(_ action: () throws -> Void) {
    do { try action() } catch { library.issue = error.localizedDescription }
  }
  private func present(_ item: LibraryDialog) {
    importIssue = ""; draft = ""
    switch item {
    case .notes(let id): draft = library.papers.first { $0.id == id }?.notes ?? ""
    case .tags(let id): draft = library.papers.first { $0.id == id }?.tags?.joined(separator: ", ") ?? ""
    case .renameCategory(let path): draft = (path as NSString).lastPathComponent
    default: break
    }
    dialog = item
  }

  @ViewBuilder private func sheet(_ item: LibraryDialog) -> some View {
    if case .edit(let id) = item, let paper = library.papers.first(where: { $0.id == id }) {
      LibraryMetadataEditor(paper: paper, library: library) { dialog = nil }
    } else {
      VStack(alignment: .leading, spacing: 12) {
        switch item {
        case .identifiers:
          Text("通过标识符添加文献").font(.headline)
          Text("DOI、ISBN、PMID、arXiv ID 或 ADS Bibcode。每行输入一个。").foregroundStyle(.secondary)
          TextEditor(text: $draft).font(.body.monospaced()).frame(height: 95).border(.quaternary)
        case .category(let path):
          Text(path == nil ? "新建分类" : "新建子类").font(.headline)
          TextField("分类名称", text: $draft)
        case .renameCategory:
          Text("重命名分类").font(.headline)
          TextField("分类名称", text: $draft)
        case .notes:
          Text("文献笔记").font(.headline)
          TextEditor(text: $draft).frame(minHeight: 155).border(.quaternary)
        case .tags:
          Text("标签").font(.headline)
          TextField("用逗号分隔标签", text: $draft)
        case .edit: EmptyView()
        }
        if !importIssue.isEmpty { Text(importIssue).font(.callout).foregroundStyle(.secondary).textSelection(.enabled) }
        HStack {
          if importTask != nil { ProgressView().controlSize(.small) }
          Spacer()
          Button(importIssue.isEmpty ? "取消" : "关闭") { importTask?.cancel(); importTask = nil; dialog = nil }.keyboardShortcut(.cancelAction)
          Button("确定") { submit(item) }.keyboardShortcut(.defaultAction).disabled(importTask != nil)
        }
      }.padding(20).frame(width: 440)
    }
  }

  private func submit(_ item: LibraryDialog) {
    do {
      switch item {
      case .identifiers:
        let values = draft.split(whereSeparator: \.isNewline).map(String.init)
        guard !values.isEmpty else { return }
        let category = shelf.path
        importTask = Task {
          defer { importTask = nil }
          var imported = Set<UUID>(), failures: [String] = []
          for value in values {
            do {
              let record = try await ReferenceIdentifier(value).lookup()
              try Task.checkCancellation()
              let id = try library.addReference(record, in: category)
              imported.insert(id)
              Task { await library.downloadPDF(id) }
            } catch {
              if Task.isCancelled { return }
              failures.append(value + " · " + error.localizedDescription)
            }
          }
          if !imported.isEmpty {
            if category == nil { shelf = .all }
            query = ""; tag = ""; progress = "全部"; pdfFilter = "全部"
            selection = imported
          }
          if failures.isEmpty { dialog = nil }
          else { importIssue = failures.joined(separator: "\n") }
        }
      case .category(let parent):
        try library.createCategory(draft, under: parent)
        if let parent { collapsed.remove(parent) }
        let name = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        shelf = .collection(parent.map { $0 + "/" + name } ?? name)
        dialog = nil
      case .notes(let id):
        library.update(id) { $0.notes = draft }; dialog = nil
      case .renameCategory(let path):
        let renamed = try library.renameCategory(path, to: draft)
        if let current = shelf.path, current == path || current.hasPrefix(path + "/") {
          shelf = .collection(renamed + current.dropFirst(path.count))
        }
        dialog = nil
      case .tags(let id):
        let tags = draft.components(separatedBy: CharacterSet(charactersIn: ",，")).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        library.update(id) { $0.tags = Set(tags.filter { !$0.isEmpty }).sorted() }; dialog = nil
      case .edit: break
      }
    } catch { importIssue = error.localizedDescription }
  }
}

private struct LibraryMetadataEditor: View {
  let paper: Paper
  let library: ReadingLibrary
  let finish: () -> Void
  @State private var title: String
  @State private var authors: String
  @State private var record: ReferenceRecord

  init(paper: Paper, library: ReadingLibrary, finish: @escaping () -> Void) {
    self.paper = paper; self.library = library; self.finish = finish
    _title = State(initialValue: paper.title)
    _authors = State(initialValue: paper.record?.authors.joined(separator: "; ") ?? "")
    _record = State(initialValue: paper.record ?? ReferenceRecord(identifier: "", title: paper.title))
  }

  var body: some View {
    VStack(spacing: 12) {
      Form {
        TextField("标题", text: $title)
        TextField("作者（以分号分隔）", text: $authors)
        TextField("类型", text: field(\.kind))
        TextField("出版物", text: field(\.publication))
        TextField("出版社", text: field(\.publisher))
        TextField("日期", text: $record.date)
        TextField("卷", text: field(\.volume)); TextField("期", text: field(\.issue)); TextField("页码", text: field(\.pages))
        TextField("DOI", text: field(\.doi))
        TextField("语言", text: field(\.language))
        TextField("摘要", text: field(\.abstract), axis: .vertical).lineLimit(2...5)
      }.formStyle(.grouped)
      HStack {
        Spacer()
        Button("取消", action: finish).keyboardShortcut(.cancelAction)
        Button("保存") {
          let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
          guard !name.isEmpty else { return }
          record.title = name
          record.authors = authors.components(separatedBy: CharacterSet(charactersIn: ";；\n"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
          library.update(paper.id) { $0.title = name; $0.record = record }
          finish()
        }.keyboardShortcut(.defaultAction).disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
      }.padding(.horizontal)
    }.padding(.bottom, 14).frame(width: 470, height: 530)
  }
  private func field(_ key: WritableKeyPath<ReferenceRecord, String?>) -> Binding<String> {
    Binding(get: { record[keyPath: key] ?? "" }, set: { record[keyPath: key] = $0.isEmpty ? nil : $0 })
  }
}
