import PDFKit
import SwiftUI

struct ReadingView: View {
  @ObservedObject var library: ReadingLibrary
  @AppStorage("reader.sidebar.visible") private var sidebarVisible = true
  @AppStorage("reader.sidebar.width") private var sidebarWidth = 214.0
  @Environment(\.interfaceScale) private var scale
  @State private var note = ""
  @State private var addingNote = false
  @State private var editingNote: PDFAnnotation?
  var body: some View {
    HStack(spacing: 0) {
      CollapsibleSidebar(sidebarVisible: $sidebarVisible, sidebarWidth: $sidebarWidth) {
        LibrarySidebar(library: library)
      } rail: {
        VStack(spacing: 5) {
          RailButton(image: "books.vertical", label: "显示文献库") { sidebarVisible = true }
          RailButton(image: "plus", label: "导入 PDF") { library.choose() }
          Spacer()
        }.padding(.top, 8).frame(maxWidth: .infinity)
          .background(Color(nsColor: .controlBackgroundColor))
      }
      HSplitView {
        VStack(spacing: 0) {
          PanelHeader(library.paper?.title ?? "PDF") {
            if let doc = library.document {
              Text("第 \(library.page + 1) / \(doc.pageCount) 页").foregroundStyle(.secondary)
                .monospacedDigit()
            }
          }
          Divider()
          if library.document != nil {
            HStack {
              Button("高亮") { library.annotate(note: nil) }
              Button("批注") {
                editingNote = nil
                note = ""
                addingNote = true
              }
              Button("书签") {
                let n = library.page
                library.update { p in if !p.bookmarks.contains(n) { p.bookmarks.append(n) } }
              }
              Button("翻译") { library.translate(library.view?.currentSelection?.string) }
              Spacer()
              Button("导出 PDF") { library.export() }
            }.buttonStyle(.borderless).padding(.horizontal, 10).frame(height: 32 * scale)
            Divider()
            ReaderCanvas(library: library, document: library.document)
          } else {
            ContentUnavailableView {
              Label("打开文献", systemImage: "doc.richtext")
            } actions: {
              Button("导入 PDF…") { library.choose() }
            }
          }
        }.frame(minWidth: 300, maxWidth: .infinity, maxHeight: .infinity)
        VSplitView {
          VStack(spacing: 0) {
            PanelHeader("导航") { EmptyView() }
            Divider()
            List {
              Section("目录") {
                if let root = library.document?.outlineRoot, root.numberOfChildren > 0 {
                  OutlineRows(root: root, library: library)
                } else {
                  ForEach(0..<(library.document?.pageCount ?? 0), id: \.self) { n in
                    Button("第 \(n+1) 页") { library.go(n) }
                  }
                }
              }
              Section("本页批注") {
                ForEach(
                  library.document?.page(at: library.page)?.annotations.filter {
                    ["Text", "Highlight"].contains($0.type ?? "")
                  } ?? [], id: \.self
                ) { a in
                  HStack {
                    Button(
                      (a.contents?.isEmpty == false ? a.contents : nil)
                        ?? (a.type == "Highlight" ? "高亮" : "批注")
                    ) {
                      editingNote = a
                      note = a.contents ?? ""
                      addingNote = true
                    }.lineLimit(2)
                    Spacer()
                    Button {
                      library.revise(a, note: nil)
                    } label: {
                      Image(systemName: "trash")
                    }.help("删除标记")
                  }
                }
              }
              Section("书签") {
                ForEach(library.paper?.bookmarks.sorted() ?? [], id: \.self) { n in
                  HStack {
                    Button("第 \(n+1) 页") { library.go(n) }
                    Spacer()
                    Button {
                      library.update { $0.bookmarks.removeAll { $0 == n } }
                    } label: {
                      Image(systemName: "minus.circle")
                    }
                  }
                }
              }
            }.listStyle(.sidebar).buttonStyle(.plain)
          }.frame(minHeight: 100)
          TranslationPane(docked: false, model: library.translation).frame(minHeight: 110)
        }.frame(minWidth: 160, idealWidth: 215, maxWidth: 400)
      }
    }.background(Color(nsColor: .textBackgroundColor))
      .frame(minWidth: sidebarVisible ? sidebarWidth + 512 : 690, minHeight: 450)
      .toolbar {
        ToolbarItem(placement: .navigation) {
          Button {
            sidebarVisible.toggle()
          } label: {
            Image(systemName: "sidebar.left").symbolVariant(sidebarVisible ? .fill : .none)
          }.keyboardShortcut("1", modifiers: [.command, .option])
            .help(sidebarVisible ? "收起文献侧栏（⌘⌥1）" : "显示文献侧栏（⌘⌥1）")
            .accessibilityLabel(sidebarVisible ? "收起文献侧栏" : "显示文献侧栏")
        }
        ToolbarItem(placement: .principal) { Text("阅读").fontWeight(.semibold) }
      }
      .onReceive(NotificationCenter.default.publisher(for: .PDFViewPageChanged)) { event in
        guard let view = event.object as? PDFView, view === library.view, let doc = view.document,
          doc === library.document, let p = view.currentPage
        else { return }
        let n = doc.index(for: p)
        DispatchQueue.main.async {
          guard library.document === doc, view.currentPage === p, library.paper?.page != n else {
            return
          }
          library.page = n
          library.update { $0.page = n }
        }
      }
      .sheet(isPresented: $addingNote) {
        VStack(alignment: .leading) {
          Text("PDF 批注").font(.headline)
          TextEditor(text: $note).frame(width: 340, height: 100)
          HStack {
            Spacer()
            Button("取消") { addingNote = false }
            Button("保存") {
              if let editingNote {
                library.revise(editingNote, note: note)
              } else {
                library.annotate(note: note)
              }
              addingNote = false
            }.disabled(note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
          }
        }.padding()
      }
      .alert(
        "阅读视图",
        isPresented: Binding(
          get: { !library.issue.isEmpty }, set: { if !$0 { library.issue = "" } })
      ) {
        Button("好") { library.issue = "" }
      } message: {
        Text(library.issue)
      }
  }
}
private struct OutlineRows: View {
  let root: PDFOutline
  let library: ReadingLibrary
  var body: some View {
    ForEach(0..<root.numberOfChildren, id: \.self) { i in
      if let child = root.child(at: i) {
        let link = Button(child.label ?? "章节") {
          if let d = child.destination ?? (child.action as? PDFActionGoTo)?.destination {
            library.view?.go(to: d)
          }
        }
        if child.numberOfChildren > 0 {
          DisclosureGroup {
            OutlineRows(root: child, library: library)
          } label: {
            link
          }
        } else {
          link
        }
      }
    }
  }
}
