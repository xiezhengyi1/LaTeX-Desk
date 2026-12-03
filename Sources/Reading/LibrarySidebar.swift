import SwiftUI

struct LibrarySidebar: View {
  @ObservedObject var library: ReadingLibrary
  @Environment(\.interfaceScale) private var scale
  @State private var renameTarget: Paper?
  @State private var trashTarget: Paper?
  @State private var newTitle = ""
  @State private var query = ""
  @State private var filter = "全部文献"
  @State private var collapsed: Set<String> = []
  private let types = ["研究论文", "综述", "标准与规范", "技术报告", "书籍", "其他"]
  private let progress = ["未读", "在读", "已读"]

  private var matches: [Paper] {
    library.papers.filter { paper in
      (query.isEmpty || paper.title.localizedCaseInsensitiveContains(query))
        && (filter == "全部文献" || (filter == "收藏" && paper.favorite) || filter == paper.progress)
    }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
  }

  var body: some View {
    VStack(spacing: 0) {
      PanelHeader("文献库") {
        Button {
          library.choose()
        } label: {
          Image(systemName: "plus")
        }
        .help("导入 PDF（⌘O）").accessibilityLabel("导入 PDF")
      }
      HStack(spacing: 6) {
        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
        TextField("搜索文献", text: $query).textFieldStyle(.plain)
      }.padding(7).background(.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 6))
        .padding(.horizontal, 10)
      Picker("显示文献", selection: $filter) {
        ForEach(["全部文献", "收藏"] + progress, id: \.self) { Text($0) }
      }.labelsHidden().frame(maxWidth: .infinity, alignment: .leading).padding(10)
      Divider()
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 3) {
          let papers = matches
          if papers.isEmpty {
            Text(library.papers.isEmpty ? "尚未导入文献" : "没有匹配的文献")
              .foregroundStyle(.secondary).padding(8)
          }
          ForEach(types, id: \.self) { category in
            let group = papers.filter { $0.category == category }
            if !group.isEmpty {
              DisclosureGroup(
                isExpanded: Binding(
                  get: { !collapsed.contains(category) },
                  set: { show in
                    if show { collapsed.remove(category) } else { collapsed.insert(category) }
                  })
              ) {
                ForEach(group) { paper in row(paper) }
              } label: {
                HStack {
                  Text(category)
                  Spacer()
                  Text(String(group.count)).monospacedDigit()
                }
                .font(.system(size: 11 * scale, weight: .medium)).foregroundStyle(.secondary)
              }.padding(.vertical, 4)
            }
          }
        }.padding(10)
      }
    }.background(Color(nsColor: .controlBackgroundColor))
      .sheet(item: $renameTarget) { paper in
        VStack(alignment: .leading, spacing: 12) {
          Text("重命名文献").font(.headline)
          TextField("文献名称", text: $newTitle)
          HStack {
            Spacer()
            Button("取消") { renameTarget = nil }.keyboardShortcut(.cancelAction)
            Button("保存") {
              do { try library.rename(paper.id, to: newTitle) } catch {
                library.issue = error.localizedDescription
              }
              renameTarget = nil
            }.keyboardShortcut(.defaultAction).disabled(
              newTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
          }
        }.padding(20).frame(width: 320)
      }
      .alert(
        "移除馆藏副本？",
        isPresented: Binding(get: { trashTarget != nil }, set: { if !$0 { trashTarget = nil } }),
        presenting: trashTarget
      ) { paper in
        Button("取消", role: .cancel) {}
        Button("移到废纸篓", role: .destructive) {
          do { try library.moveToTrash(paper.id) } catch {
            library.issue = error.localizedDescription
          }
        }
      } message: { paper in
        Text("“" + paper.title + "”的馆藏副本及其 PDF 批注将移到废纸篓。")
      }

  }

  private func row(_ paper: Paper) -> some View {
    Button {
      library.open(paper)
    } label: {
      HStack(spacing: 6) {
        Image(systemName: "doc.richtext").foregroundStyle(.secondary)
        Text(paper.title).lineLimit(2).truncationMode(.middle)
        Spacer(minLength: 0)
        if paper.favorite { Image(systemName: "star.fill").imageScale(.small) }
      }.font(.system(size: 12 * scale)).padding(6)
        .background(
          Color.primary.opacity(library.current == paper.id ? 0.12 : 0),
          in: RoundedRectangle(cornerRadius: 5)
        )
        .contentShape(Rectangle())
    }.buttonStyle(.plain).help(paper.title + " · " + paper.progress)
      .contextMenu {
        Button(paper.favorite ? "取消收藏" : "收藏") { library.update(paper.id) { $0.favorite.toggle() } }
        Menu("文献类型") {
          ForEach(types, id: \.self) { type in
            Button {
              library.update(paper.id) { $0.category = type }
            } label: {
              if paper.category == type {
                Label(type, systemImage: "checkmark")
              } else {
                Text(type)
              }
            }
          }
        }
        Menu("阅读进度") {
          ForEach(progress, id: \.self) { state in
            Button {
              library.update(paper.id) { $0.progress = state }
            } label: {
              if paper.progress == state {
                Label(state, systemImage: "checkmark")
              } else {
                Text(state)
              }
            }
          }
        }
        Divider()
        Button("重命名…") {
          newTitle = paper.title
          renameTarget = paper
        }
        Button("在 Finder 中显示") {
          NSWorkspace.shared.activateFileViewerSelecting([library.file(paper.id)])
        }
        Button("移到废纸篓…", role: .destructive) { trashTarget = paper }
      }
  }
}
