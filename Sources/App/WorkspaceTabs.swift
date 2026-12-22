import AppKit
import Combine
import SwiftUI

private struct ActiveDeskTabKey: EnvironmentKey { static let defaultValue = true }
extension EnvironmentValues {
  var deskTabActive: Bool {
    get { self[ActiveDeskTabKey.self] }
    set { self[ActiveDeskTabKey.self] = newValue }
  }
}

@MainActor
final class DeskTab: Identifiable {
  let workspace = Workspace()
  let navigation: AppNavigation
  let paperID: UUID?
  nonisolated let id: UUID
  private var opened: AnyCancellable?
  var returnOnCancel: UUID?
  init(paperID: UUID? = nil, libraryDirectory: URL? = nil) {
    self.paperID = paperID
    navigation = AppNavigation(libraryDirectory: libraryDirectory)
    id = workspace.id
    opened = workspace.didOpenProject.sink { [weak self] in self?.navigation.screen = .writing; self?.returnOnCancel = nil }
  }
}

// A distinct identity per open action keeps repeated opens out of existing windows.
struct WorkspaceWindowRequest: Codable, Hashable {
  let id: UUID
  let url: URL

  init(_ url: URL) {
    self.id = UUID()
    self.url = url
  }
}

@MainActor
final class DeskWindow: ObservableObject {
  @Published private(set) var tabs: [DeskTab]
  @Published var selected: UUID {
    didSet { if current.navigation.screen == .reading { lastReading = selected } }
  }
  private(set) var libraryTab: DeskTab?
  private var lastReading: UUID?
  private let libraryDirectory: URL?
  weak var nativeWindow: NSWindow?
  var current: DeskTab { tabs.first { $0.id == selected } ?? tabs[0] }
  var paperTabs: [DeskTab] { tabs.filter { $0.paperID != nil } }
  init(libraryDirectory: URL? = nil) {
    self.libraryDirectory = libraryDirectory
    let home = DeskTab(libraryDirectory: libraryDirectory)
    tabs = [home]; selected = home.id
  }
  func openDocument(_ url: URL, external: Bool = false, newWindow: (WorkspaceWindowRequest) -> Void) {
    let home = current.navigation.screen == .home && current.workspace.folder == nil
      && !current.workspace.openingProject
    if url.isFileURL && !url.hasDirectoryPath && url.pathExtension.lowercased() == "tex" {
      if !external && home && tabs.count == 1 { current.workspace.open(url) }
      else { newWindow(WorkspaceWindowRequest(url)) }
    } else {
      let tab = external && !home ? add(.home) : current
      tab.workspace.open(url)
    }
  }

  @discardableResult func add(_ mode: DeskScreen) -> DeskTab {
    if mode == .reading { return showLibrary() }
    let tab = DeskTab(libraryDirectory: libraryDirectory)
    if mode == .writing { tab.returnOnCancel = selected }
    tabs.append(tab); selected = tab.id
    if mode == .writing { tab.workspace.showOpen(.folder) }
    return tab
  }
  @discardableResult func showLibrary(reusingHome: Bool = false) -> DeskTab {
    if let libraryTab {
      selected = libraryTab.id
      return libraryTab
    }
    let tab = reusingHome && current.navigation.screen == .home && current.workspace.folder == nil
      ? current : DeskTab(libraryDirectory: libraryDirectory)
    libraryTab = tab
    tab.navigation.screen = .reading
    if !tabs.contains(where: { $0 === tab }) { tabs.append(tab) }
    selected = tab.id
    return tab
  }
  func switchTo(_ mode: DeskScreen) {
    if mode == .reading {
      if let lastReading, tabs.contains(where: { $0.id == lastReading }) { selected = lastReading }
      else { showLibrary(reusingHome: true) }
    } else if let tab = tabs.first(where: { $0.navigation.screen == mode }) { selected = tab.id }
    else { add(mode) }
  }
  func openPaper(_ paper: Paper) {
    let catalog = libraryTab ?? showLibrary()
    guard let item = catalog.navigation.library.papers.first(where: { $0.id == paper.id && $0.trashed != true }),
          catalog.navigation.library.hasPDF(item) else { return }
    if let tab = paperTabs.first(where: { $0.paperID == item.id }) {
      selected = tab.id
      return
    }
    let tab = DeskTab(paperID: item.id, libraryDirectory: libraryDirectory)
    guard tab.navigation.library.open(item) else {
      catalog.navigation.library.issue = tab.navigation.library.issue
      selected = catalog.id
      return
    }
    tab.navigation.screen = .reading
    tabs.append(tab)
    selected = tab.id
  }
  func importReadingPDFs() {
    let catalog = libraryTab ?? showLibrary()
    for paper in catalog.navigation.library.choose() { openPaper(paper) }
  }
  func cancelProjectPicker(_ workspace: Workspace) {
    guard let tab = tabs.first(where: { $0.workspace === workspace }),
          let previous = tab.returnOnCancel, tabs.contains(where: { $0.id == previous }) else { return }
    selected = previous
    close(tab)
  }
  func close(_ tab: DeskTab) {
    guard tab !== libraryTab, tab.workspace.confirmClose(), let i = tabs.firstIndex(where: { $0 === tab }) else { return }
    if tabs.count == 1 { add(.home) }
    if selected == tab.id {
      let neighbors = Array(tabs[..<i].reversed()) + Array(tabs.dropFirst(i + 1))
      if tab.paperID != nil, let libraryTab {
        selected = (neighbors.first { $0.paperID != nil } ?? libraryTab).id
      } else {
        selected = (neighbors.first { $0.navigation.screen == tab.navigation.screen } ?? neighbors[0]).id
      }
    }
    if lastReading == tab.id { lastReading = libraryTab?.id }
    tabs.remove(at: i)
    tab.workspace.endSession()
  }
}

@MainActor
final class DeskWindows: ObservableObject {
  static let shared = DeskWindows()
  private(set) var windows: [DeskWindow] = []
  @Published var active: DeskWindow?
  private let detachedWriters = NSMapTable<NSWindow, Workspace>.weakToWeakObjects()

  func registerWriter(_ workspace: Workspace, in window: NSWindow) {
    detachedWriters.setObject(workspace, forKey: window)
  }

  func writingWorkspace(for window: NSWindow) -> Workspace? {
    if let tab = windows.first(where: { $0.nativeWindow === window })?.current {
      return tab.navigation.screen == .writing ? tab.workspace : nil
    }
    guard let workspace = detachedWriters.object(forKey: window),
          tab(workspace.id)?.navigation.screen == .writing else { return nil }
    return workspace
  }
  func register(_ model: DeskWindow, window: NSWindow) {
    model.nativeWindow = window
    window.titlebarSeparatorStyle = .none
    window.backgroundColor = DeskChrome.baseColor
    if !windows.contains(where: { $0 === model }) { windows.append(model) }
    if window.isKeyWindow || active == nil { active = model }
  }
  func unregister(_ model: DeskWindow) {
    windows.removeAll { $0 === model }
    if active === model { active = windows.first }
    for tab in model.tabs { tab.workspace.endSession() }
  }
  func tab(_ id: UUID?) -> DeskTab? {
    windows.lazy.flatMap(\.tabs).first { $0.id == id }
  }
}

struct WindowRegistration: NSViewRepresentable {
  let model: DeskWindow
  final class Marker: NSView {
    var attach: ((NSWindow) -> Void)?
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); if let window { attach?(window) } }
  }
  final class Coordinator: NSObject, NSWindowDelegate {
    let model: DeskWindow
    weak var original: NSWindowDelegate?
    init(_ model: DeskWindow) { self.model = model }
    @MainActor func register(_ window: NSWindow) {
      guard window.delegate !== self else { return }
      original = window.delegate
      window.delegate = self
      window.tabbingMode = .disallowed
      DeskWindows.shared.register(model, window: window)
    }
    override func responds(to selector: Selector!) -> Bool { super.responds(to: selector) || original?.responds(to: selector) == true }
    override func forwardingTarget(for selector: Selector!) -> Any? { original }
    func windowDidBecomeKey(_ n: Notification) {
      DeskWindows.shared.active = model
      original?.windowDidBecomeKey?(n)
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
      model.tabs.allSatisfy { $0.workspace.confirmClose() } && (original?.windowShouldClose?(sender) ?? true)
    }
    func windowWillClose(_ n: Notification) {
      DeskWindows.shared.unregister(model)
      original?.windowWillClose?(n)
    }
  }
  func makeCoordinator() -> Coordinator { Coordinator(model) }
  func makeNSView(context: Context) -> Marker {
    let marker = Marker()
    marker.attach = { [weak coordinator = context.coordinator] window in coordinator?.register(window) }
    return marker
  }
  func updateNSView(_ view: Marker, context: Context) {}
}

struct WorkspaceTabs: View {
  @StateObject private var model = DeskWindow()
  let request: WorkspaceWindowRequest?
  @ObservedObject var preferences: EditorPreferences
  var body: some View {
      ZStack {
        ForEach(model.tabs.filter { $0.paperID == nil }) { tab in
          let active = model.selected == tab.id || (tab === model.libraryTab && model.current.paperID != nil)
          ApplicationShell(navigation: tab.navigation, workspace: tab.workspace, preferences: preferences, windowModel: model)
            .environment(\.deskTabActive, active)
            .opacity(active ? 1 : 0).disabled(!active)
            .allowsHitTesting(active).accessibilityHidden(!active).zIndex(active ? 1 : 0)
        }
      }.onChange(of: model.selected) { _, _ in model.nativeWindow?.makeFirstResponder(nil) }
    .preferredColorScheme(preferences.theme.colorScheme)
    .background(WindowRegistration(model: model))
    .onChange(of: request, initial: true) { _, request in
      if let request { model.current.workspace.open(request.url) }
    }
  }
}

struct ReadingTabs: View {
  @ObservedObject var model: DeskWindow
  let libraryTab: DeskTab
  @Environment(\.interfaceScale) private var scale
  var body: some View {
    HStack(spacing: 5 * scale) {
      Button { model.showLibrary() } label: {
        Label("文献库", systemImage: "books.vertical").fixedSize()
          .deskTab(active: model.selected == libraryTab.id, scale: scale)
          .contentShape(Rectangle())
      }.buttonStyle(.plain).help("返回文献库，保留当前阅读位置")
        .accessibilityAddTraits(model.selected == libraryTab.id ? .isSelected : [])
        .accessibilityIdentifier("reading-library-tab")
      Divider().frame(height: 17 * scale)
      DeskTabStrip(items: model.paperTabs, selected: model.selected, spacing: DeskChrome.tabSpacing,
                   select: { model.selected = $0.id }) { tab in
        DeskTabButton(tab: tab, model: model, navigation: tab.navigation, workspace: tab.workspace)
      } entry: { tab in
        TabLabel(navigation: tab.navigation, workspace: tab.workspace)
      }
      Button { model.importReadingPDFs() } label: { Image(systemName: "plus") }
        .buttonStyle(.plain).help("导入 PDF 到阅读标签页（⌘O）")
        .accessibilityLabel("导入 PDF 到阅读标签页")
    }.accessibilityIdentifier("reading-tabs")
  }
}

struct TabSwitcherMenu: View {
  var mode: DeskScreen? = nil
  @ObservedObject var model: DeskWindow
  var body: some View {
    Menu {
      ForEach(model.tabs.filter { mode == nil || $0.navigation.screen == mode }) { tab in
        Button { model.selected = tab.id } label: {
          if tab === model.libraryTab { Label("文献库", systemImage: "books.vertical") }
          else { TabLabel(navigation: tab.navigation, workspace: tab.workspace) }
        }
      }
      Divider()
      NewTabActions(model: model)
      Button("关闭当前标签页") { model.close(model.current) }
        .disabled(model.current === model.libraryTab)
    } label: { Image(systemName: "square.on.square") }
      .help("标签页").accessibilityLabel("标签页")
  }
}

private struct NewTabActions: View {
  let model: DeskWindow
  var body: some View {
    Button("新建写稿标签页") { model.add(.writing) }
    Button("打开文献库") { model.showLibrary() }
  }
}

private struct DeskTabButton: View {
  let tab: DeskTab
  @ObservedObject var model: DeskWindow
  @ObservedObject var navigation: AppNavigation
  @ObservedObject var workspace: Workspace
  @Environment(\.interfaceScale) private var scale
  var body: some View {
    HStack(spacing: 6) {
      Button { model.selected = tab.id } label: {
        TabLabel(navigation: navigation, workspace: workspace)
          .lineLimit(1).frame(maxWidth: 230 * scale).fixedSize(horizontal: true, vertical: false)
          .contentShape(Rectangle())

      }.accessibilityAddTraits(model.selected == tab.id ? .isSelected : [])
      DeskTabClose(title: "关闭标签页") { model.close(tab) }
    }.buttonStyle(.plain)
      .deskTab(active: model.selected == tab.id, scale: scale)
  }
}
private struct TabLabel: View {
  @ObservedObject var navigation: AppNavigation
  @ObservedObject var workspace: Workspace
  var body: some View {
    switch navigation.screen {
    case .home: Label("首页", systemImage: "house")
    case .reading: Label { ReadingTabTitle(library: navigation.library) } icon: { Image(systemName: "book") }
    case .writing:
      let file = workspace.selected ?? workspace.main
      HStack(spacing: 5) {
        Label(file?.lastPathComponent ?? "写稿", systemImage: file.map(ProjectItem.fileSymbol) ?? "square.and.pencil")
        if let file, workspace.sources[file]?.isDirty == true {
          Circle().frame(width: 5, height: 5).accessibilityLabel("未保存")
        }
      }.help(file.map(workspace.relativePath) ?? "写稿")
    }
  }
}
private struct ReadingTabTitle: View {
  @ObservedObject var library: ReadingLibrary
  var body: some View {
    let title = library.paper?.title ?? "阅读"
    Text(title).help(title)
  }
}
