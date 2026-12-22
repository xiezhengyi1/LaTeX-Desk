import SwiftUI
import UniformTypeIdentifiers

enum DeskScreen { case home, writing, reading }

@MainActor
final class AppNavigation: ObservableObject {
  @Published var screen = DeskScreen.home
  private let libraryDirectory: URL?
  lazy var library = libraryDirectory.map { ReadingLibrary(directory: $0) } ?? ReadingLibrary()
  init(libraryDirectory: URL? = nil) { self.libraryDirectory = libraryDirectory }
}

struct ApplicationShell: View {
  @ObservedObject var navigation: AppNavigation
  @ObservedObject var workspace: Workspace
  @ObservedObject var preferences: EditorPreferences
  @Environment(\.dismissWindow) private var dismissWindow
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.deskTabActive) private var active
  @Environment(\.openWindow) private var openWindow
  let windowModel: DeskWindow
  @State private var showHome = false
  @State private var departing = false
  var body: some View {
    ZStack {
      switch navigation.screen {
      case .home: DeskChrome.canvas
      case .writing: WritingView(workspace: workspace, preferences: preferences, windowModel: windowModel)
      case .reading:
        if let tab = windowModel.libraryTab {
          ReadingWorkspace(libraryTab: tab, library: navigation.library, model: windowModel)
        }
      }
      if showHome {
        WelcomeView(
          choosing: workspace.choosingFile, opening: workspace.openingProject, departing: departing,
          openFolder: { workspace.showOpen(.folder) },
          enterWriting: { switchMode(.writing) }, enterReading: { switchMode(.reading) }, openProject: openDocument
        )
        .allowsHitTesting(!departing && !workspace.openingProject)
        .background(DeskChrome.canvas.opacity(departing ? 0 : 1))
      }
    }
    .frame(minWidth: 690, minHeight: 510)
    .font(.system(size: NSFont.systemFontSize * preferences.interfaceScale))
    .environment(\.interfaceScale, preferences.interfaceScale)
    .tint(.primary)
    .toolbarBackground(navigation.screen == .home ? DeskChrome.canvas : DeskChrome.base,
                       for: .windowToolbar)
    .preferredColorScheme(preferences.theme.colorScheme)
    .onChange(of: preferences.theme, initial: true) { _, theme in
      NSApplication.shared.appearance = theme.appearance
    }
    .toolbar {
      if active && navigation.screen == .home {
        ToolbarItem(placement: .navigation) { TabSwitcherMenu(model: windowModel) }
      }
      if active && navigation.screen != .home {
        ToolbarItem(placement: .navigation) {
          Picker("工作模式", selection: Binding(get: { navigation.screen }, set: switchMode)) {
            Text("写稿").tag(DeskScreen.writing)
            Text("阅读").tag(DeskScreen.reading)
          }.pickerStyle(.segmented).labelsHidden().fixedSize()
        }
        ToolbarItem(placement: .navigation) {
          Button {
            windowModel.switchTo(.home)
          } label: {
            Image(systemName: "house")
          }
          .help("返回首页").accessibilityLabel("返回首页")
        }
      }
    }

    .onChange(of: navigation.screen, initial: true) { previous, screen in
      if previous == .writing && screen != .writing {
        workspace.setPreviewWindowVisible(false)
        for pane in DeskPane.writing { dismissWindow(id: pane.rawValue, value: workspace.id) }
      }
      if screen == .home {
        departing = false
        showHome = true
      } else if showHome {
        if reduceMotion {
          showHome = false
          departing = false
        } else {
          withAnimation(LaTeXWordmark.flight, completionCriteria: .removed) {
            departing = true
          } completion: {
            if navigation.screen != .home {
              showHome = false
              departing = false
            }
          }
        }
      }
    }

    .fileImporter(
      isPresented: $workspace.choosingFile,
      allowedContentTypes: workspace.openTarget == .folder
        ? [.folder]
        : ["tex", "md", "markdown"].compactMap { UTType(filenameExtension: $0) },
      allowsMultipleSelection: false
    ) { selection in
      switch selection {
      case .success(let urls):
        if let url = urls.first { openDocument(url) }
      case .failure(let error):
        let nsError = error as NSError
        if nsError.domain == NSCocoaErrorDomain && nsError.code == NSUserCancelledError {
          windowModel.cancelProjectPicker(workspace)
        } else {
          workspace.alert = error.localizedDescription
        }
      }
    }
    .alert(
      "LaTeX Desk",
      isPresented: Binding(
        get: { workspace.alert != nil },
        set: { if !$0 { workspace.alert = nil } }
      )
    ) {
      Button("好", role: .cancel) {}
    } message: {
      Text(workspace.alert ?? "")
    }
  }
  private func openDocument(_ url: URL) {
    windowModel.openDocument(url) { openWindow(id: "workspace", value: $0) }
  }

  private func switchMode(_ screen: DeskScreen) {
    if screen == .reading || (navigation.screen != .home && screen != navigation.screen) {
      windowModel.switchTo(screen)
    } else if screen == .writing && workspace.folder == nil {
      workspace.showOpen(.folder)
    } else {
      navigation.screen = screen
    }
  }
}

struct WritingPaneWindow: View {
  let pane: DeskPane
  @ObservedObject var navigation: AppNavigation
  let workspace: Workspace
  let preferences: EditorPreferences
  @Environment(\.dismissWindow) private var dismissWindow

  var body: some View {
    if navigation.screen == .writing {
      WritingView(workspace: workspace, preferences: preferences, isolated: pane)
        .environment(\.dismissPaneWindow, { dismissWindow(id: pane.rawValue, value: workspace.id) })
        .background(DetachedWriterRegistration(workspace: workspace))
        .onReceive(workspace.willEnd) { dismissWindow(id: pane.rawValue, value: workspace.id) }
    } else {
      Color.clear.onAppear { dismissWindow(id: pane.rawValue, value: workspace.id) }
    }
  }
}

private struct DetachedWriterRegistration: NSViewRepresentable {
  let workspace: Workspace

  func makeNSView(context: Context) -> WindowRegistration.Marker {
    let view = WindowRegistration.Marker()
    view.attach = { [weak workspace] window in
      if let workspace { DeskWindows.shared.registerWriter(workspace, in: window) }
    }
    return view
  }

  func updateNSView(_ view: WindowRegistration.Marker, context: Context) {}
}

struct ReadingPaneWindow: View {
  let tab: DeskTab
  @ObservedObject var navigation: AppNavigation
  let pane: DeskPane
  @Environment(\.dismissWindow) private var dismissWindow
  var body: some View {
    ReadingView(library: navigation.library, isolated: pane)
      .environment(\.dismissPaneWindow, { dismissWindow(id: "reading-" + pane.rawValue, value: tab.id) })
      .onAppear { navigation.library.detached.insert(pane) }
      .onDisappear { navigation.library.detached.remove(pane) }
      .onReceive(tab.workspace.willEnd) { dismissWindow(id: "reading-" + pane.rawValue, value: tab.id) }
      .onChange(of: navigation.screen, initial: true) { _, screen in
        if screen != .reading { dismissWindow(id: "reading-" + pane.rawValue, value: tab.id) }
      }
  }
}
