import PDFKit
import SwiftUI

struct ReadingWorkspace: View {
  let libraryTab: DeskTab
  @ObservedObject var library: ReadingLibrary
  @ObservedObject var model: DeskWindow
  @Environment(\.deskTabActive) private var active
  @Environment(\.interfaceScale) private var scale
  @SceneStorage("reader.sidebar.visible") private var sidebarVisible = true

  private var browsing: Bool { model.selected == libraryTab.id }
  private var currentPaper: DeskTab? { model.paperTabs.first { $0.id == model.selected } }
  private var readerTitle: some View { Text("LaTeX Desk").fontWeight(.semibold) }

  var body: some View {
      LibraryBrowser(library: library, browsing: browsing, sidebarVisible: $sidebarVisible,
                     showLibrary: { model.showLibrary() }, openPaper: model.openPaper) {
        ReadingTabs(model: model, libraryTab: libraryTab)
          .deskTabHeader(scale)
      } reader: {
        ZStack {
          ForEach(model.paperTabs) { tab in
            let selected = model.selected == tab.id
            ReadingView(library: tab.navigation.library, tabID: tab.id)
              .environment(\.deskTabActive, active && selected)
              .opacity(selected ? 1 : 0).disabled(!selected)
              .allowsHitTesting(selected).accessibilityHidden(!selected).zIndex(selected ? 1 : 0)
          }
        }
      }.onChange(of: library.papers.filter { $0.trashed != true }.map(\.id)) { _, ids in
        let available = Set(ids)
        for tab in model.paperTabs where tab.paperID.map(available.contains) == false { model.close(tab) }
      }
      .frame(minWidth: 720, minHeight: 450)
      .toolbar {
        if active {
          ToolbarItem(placement: .navigation) {
            Button { sidebarVisible.toggle() } label: {
              Image(systemName: "sidebar.left").symbolVariant(sidebarVisible ? .fill : .none)
            }.keyboardShortcut("1", modifiers: [.command, .option])
              .help(sidebarVisible ? "收起分类栏（⌘⌥1）" : "显示分类栏（⌘⌥1）")
              .accessibilityLabel(sidebarVisible ? "收起分类栏" : "显示分类栏")
          }
          ToolbarItemGroup(placement: .primaryAction) {
            if let tab = currentPaper {
              LayoutMenu(settings: tab.navigation.library.layout, owner: tab.id)
            }
            Menu {
              Button("导入 PDF…") { model.importReadingPDFs() }
              if let reader = currentPaper?.navigation.library {
                Button("导出 PDF…") { reader.export() }.disabled(reader.document == nil)
                Divider()
                Button("撤销 PDF 修改") { reader.pdfUndo.undo() }.disabled(!reader.pdfUndo.canUndo)
                Button("重做 PDF 修改") { reader.pdfUndo.redo() }.disabled(!reader.pdfUndo.canRedo)
              }
              Divider()
              DeskSettingsButton(page: .reading)
            } label: { Image(systemName: "ellipsis") }
              .help("阅读操作与设置").accessibilityLabel("更多操作")
          }
          #if compiler(>=6.2)
          if #available(macOS 26.0, *) {
            ToolbarItem(placement: .principal) { readerTitle }.sharedBackgroundVisibility(.hidden)
          } else {
            ToolbarItem(placement: .principal) { readerTitle }
          }
          #else
          ToolbarItem(placement: .principal) { readerTitle }
          #endif
        }
      }
      .readingIssue(library)
  }
}

struct ReadingView: View {
  @ObservedObject var library: ReadingLibrary
  var tabID: UUID? = nil
  var isolated: DeskPane? = nil
  @Environment(\.dismissWindow) private var dismissWindow
  @Environment(\.interfaceScale) private var scale
  @Environment(\.deskTabActive) private var active
  @State private var confirmingCleanup = false
  private var section: String { library.sidebarSection }

  private var workspace: some View {
    PaneLayout(settings: library.layout) { pane in
      if library.detached.contains(pane), let tabID {
        Button("收回" + pane.title + "面板") { dismissWindow(id: "reading-" + pane.rawValue, value: tabID) }
      } else { panel(pane) }
    }.clipped()
  }

  @ViewBuilder private func panel(_ pane: DeskPane) -> some View {
    switch pane {
    case .pdf: pdfPanel
    case .navigation: navigationPanel
    case .translation: TranslationPane(docked: isolated == nil, model: library.translation)
    case .source: EmptyView()
    }
  }

  private var pdfPanel: some View {
    VStack(spacing: 0) {
      HStack(spacing: 4) {
        DockGrip(pane: .pdf)
        Text("PDF").fontWeight(.medium)
        Spacer(minLength: 4)
        if let doc = library.document {
          Button {
            let n = library.page
            library.update { paper in
              if paper.bookmarks.contains(n) { paper.bookmarks.removeAll { $0 == n } }
              else { paper.bookmarks.append(n) }
            }
          } label: { Image(systemName: library.paper?.bookmarks.contains(library.page) == true ? "bookmark.fill" : "bookmark") }.help("切换本页书签")
          Button { library.export() } label: { Image(systemName: "square.and.arrow.up") }.help("导出 PDF（⇧⌘E）")
          Text("第 \(library.page + 1) / \(doc.pageCount) 页").foregroundStyle(.secondary)
            .monospacedDigit()
        }
      }.buttonStyle(.borderless)
        .deskHeader(scale)
        .modifier(PaneHeaderMenu(pane: .pdf))
      DeskRule()
      if library.document != nil {
        ReaderCanvas(library: library, document: library.document)
      } else {
        DeskPlaceholder(symbol: "doc.richtext", title: "PDF 无法读取")
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      }
    }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
  }

  private var navigationPanel: some View {
    VStack(spacing: 0) {
      HStack(spacing: 6 * scale) {
        DockGrip(pane: .navigation)
        ForEach(["导航", "批注", "书签"], id: \.self) { item in
          Button {
            library.sidebarSection = item
          } label: {
            Text(item)
              .font(.system(size: 12 * scale, weight: section == item ? .semibold : .regular))
              .foregroundStyle(section == item ? Color.primary : .secondary)
              .padding(.horizontal, 6 * scale)
              .frame(height: EditorToolStrip.controlHeight(scale))
              .background(section == item ? DeskChrome.selection : .clear,
                          in: RoundedRectangle(cornerRadius: DeskChrome.controlRadius))
              .contentShape(Rectangle())
          }.buttonStyle(.plain).accessibilityAddTraits(section == item ? .isSelected : [])
        }
        Spacer(minLength: 0)
      }.deskHeader(scale)
        .modifier(PaneHeaderMenu(pane: .navigation))
      DeskRule()
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 4) {
          if section == "导航" {
            if let root = library.document?.outlineRoot, root.numberOfChildren > 0 {
              OutlineRows(root: root, library: library).id(ObjectIdentifier(root))
            } else {
              ForEach(0..<(library.document?.pageCount ?? 0), id: \.self) { n in
                Button("第 \(n+1) 页") { library.go(n) }.padding(.vertical, 4)
              }
            }
          } else if section == "批注" {
            if library.document != nil {
              Menu("便签选项") {
                Button("清理与原文相同的旧高亮气泡…") { confirmingCleanup = true }
              }.fixedSize().padding(.vertical, 4)
            }
            ForEach(0..<(library.document?.pageCount ?? 0), id: \.self) { n in
              let notes = library.document?.page(at: n)?.annotations.filter { $0.type == "Text" } ?? []
              ForEach(notes, id: \.self) { mark in
                HStack(alignment: .top) {
                  Button {
                    library.go(n)
                    (library.view as? ReadingPDF)?.openNote(mark)
                  } label: {
                    VStack(alignment: .leading, spacing: 4) {
                      Label("第 \(n+1) 页", systemImage: "note.text").font(.caption)
                      Text(mark.contents ?? "").lineLimit(4).multilineTextAlignment(.leading)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                  }
                  Button { library.revise(mark, note: nil) } label: { Image(systemName: "trash") }.help("删除便签")
                }.padding(9).foregroundStyle(.black)
                  .background(Color(red: 1, green: 0.93, blue: 0.68), in: RoundedRectangle(cornerRadius: 5))
              }
            }
          } else {
            ForEach(library.paper?.bookmarks.sorted() ?? [], id: \.self) { n in
              if let page = library.document?.page(at: n) {
                BookmarkRow(page: page, number: n, revision: library.annotationRevision,
                            go: { library.go(n) }, remove: { library.update { $0.bookmarks.removeAll { $0 == n } } })
              }
            }
          }
        }.padding(8)
      }.buttonStyle(.plain).frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay {
          if section == "书签", library.paper?.bookmarks.isEmpty != false {
            DeskPlaceholder(symbol: "bookmark", title: "暂无书签", hint: "点击 PDF 顶部的书签按钮添加")
          }
        }
    }.frame(minHeight: 100).background(DeskChrome.canvas)
  }

  var body: some View {
    Group {
      if let isolated { panel(isolated).frame(minWidth: 260, minHeight: 200) }
      else { workspace }
    }
      .onReceive(NotificationCenter.default.publisher(for: .PDFViewPageChanged)) { event in
        guard active, let view = event.object as? PDFView, view === library.view, let doc = view.document,
          doc === library.document, let p = view.currentPage
        else { return }
        let n = doc.index(for: p)
        DispatchQueue.main.async {
          guard library.document === doc, view.currentPage === p, library.page != n else {
            return
          }
          library.page = n
          library.update(stamp: false) { $0.page = n }
        }
      }
      .confirmationDialog("清理旧高亮附带的原文？", isPresented: $confirmingCleanup) {
        Button("清理旧高亮气泡") { library.cleanLegacyHighlights() }
      } message: { Text("只清理未署名或由本机用户署名、且内容与选中文字完全相同的气泡。高亮颜色会保留，可按 ⌘Z 撤销。") }
      .readingIssue(library, active: active)
  }
}

private extension View {
  func readingIssue(_ library: ReadingLibrary, active: Bool = true) -> some View {
    alert("阅读视图", isPresented: Binding(
      get: { active && !library.issue.isEmpty }, set: { if !$0 { library.issue = "" } }
    )) {
      Button("好") { library.issue = "" }
    } message: {
      Text(library.issue)
    }
  }
}

private struct BookmarkRow: View {
  let page: PDFPage
  let number: Int
  let revision: Int
  let go: () -> Void
  let remove: () -> Void
  @State private var thumbnail: NSImage?
  var body: some View {
    VStack(alignment: .leading, spacing: 5) {
      Button(action: go) {
        if let thumbnail {
          Image(nsImage: thumbnail).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: 152)
        }
      }.accessibilityLabel("跳到第 \(number + 1) 页")
      HStack {
        Button("第 \(number + 1) 页", action: go)
        Spacer()
        Button(action: remove) { Image(systemName: "bookmark.slash") }.help("移除书签")
      }.font(.caption)
    }.padding(6).id(ObjectIdentifier(page))
      .task(id: ThumbnailKey(page: ObjectIdentifier(page), revision: revision)) {
        thumbnail = page.thumbnail(of: CGSize(width: 280, height: 300), for: .cropBox)
      }
  }
  private struct ThumbnailKey: Equatable { let page: ObjectIdentifier; let revision: Int }
}

private struct OutlineRows: View {
  let root: PDFOutline
  let library: ReadingLibrary
  var prefix: [Int] = []
  @State private var folded = Set<Int>()
  var body: some View {
    ForEach(0..<root.numberOfChildren, id: \.self) { index in
      if let child = root.child(at: index) {
        let path = prefix + [index + 1]
        let label = child.label ?? "章节"
        let numbered = label.range(of: #"^\s*(?:\d+(?:\.\d+)*(?:[.、:)\s]|$)|(?:[IVXLCDM]+|[A-Z])[.、:)][\s\u00a0]*|第[一二三四五六七八九十百零\d]+[章节])"#, options: .regularExpression) != nil
        let title = numbered ? label : path.map(String.init).joined(separator: ".") + "  " + label
        let destination = child.destination ?? (child.action as? PDFActionGoTo)?.destination
        OutlineHeadingRow(title: title, depth: prefix.count, hasChildren: child.numberOfChildren > 0,
                          folded: folded.contains(index), isCurrent: false, hint: title) {
          if folded.contains(index) { folded.remove(index) } else { folded.insert(index) }
        } activate: { if let destination { library.go(to: destination) } }
        if child.numberOfChildren > 0 && !folded.contains(index) {
          OutlineRows(root: child, library: library, prefix: path)
        }
      }
    }
  }
}
