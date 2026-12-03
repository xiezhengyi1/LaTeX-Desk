import SwiftUI
import UniformTypeIdentifiers

enum DeskScreen { case home, writing, reading }

@MainActor
final class AppNavigation: ObservableObject {
  @Published var screen = DeskScreen.home
  lazy var library = ReadingLibrary()
}

struct ApplicationShell: View {
  @ObservedObject var navigation: AppNavigation
  @ObservedObject var workspace: Workspace
  @ObservedObject var preferences: EditorPreferences
  @Environment(\.dismissWindow) private var dismissWindow
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var showHome = true
  @State private var departing = false
  var body: some View {
    ZStack {
      switch navigation.screen {
      case .home: Color(nsColor: .textBackgroundColor)
      case .writing: WritingView(workspace: workspace, preferences: preferences)
      case .reading: ReadingView(library: navigation.library)
      }
      if showHome {
        WelcomeView(
          choosing: workspace.choosingFile, opening: workspace.openingProject, departing: departing,
          openFolder: { workspace.showOpen(.folder) },
          enterWriting: {
            if workspace.folder == nil {
              workspace.showOpen(.folder)
            } else {
              navigation.screen = .writing
            }
          }, enterReading: { navigation.screen = .reading }, openProject: workspace.open
        )
        .allowsHitTesting(!departing && !workspace.openingProject)
        .background(Color(nsColor: .textBackgroundColor).opacity(departing ? 0 : 1))
      }
    }
    .frame(minWidth: 690, minHeight: 510)
    .font(.system(size: NSFont.systemFontSize * preferences.interfaceScale))
    .environment(\.interfaceScale, preferences.interfaceScale)
    .tint(.primary)
    .preferredColorScheme(preferences.theme.colorScheme)
    .onChange(of: preferences.theme, initial: true) { _, theme in
      NSApplication.shared.appearance = theme.appearance
    }
    .toolbar {
      if navigation.screen != .home {
        ToolbarItem(placement: .navigation) {
          Button {
            navigation.screen = .home
          } label: {
            Image(systemName: "house")
          }
          .help("返回首页").accessibilityLabel("返回首页")
        }
      }
    }
    .onReceive(workspace.didOpenProject) { navigation.screen = .writing }
    .onChange(of: navigation.screen, initial: true) { previous, screen in
      if previous == .writing && screen != .writing {
        workspace.setPreviewWindowVisible(false)
        for pane in DeskPane.allCases { dismissWindow(id: pane.rawValue) }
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
    .onDisappear { workspace.setPreviewWindowVisible(false) }
    .fileImporter(
      isPresented: $workspace.choosingFile,
      allowedContentTypes: workspace.openTarget == .folder
        ? [.folder]
        : [UTType(filenameExtension: "tex") ?? .data],
      allowsMultipleSelection: false
    ) { selection in
      workspace.completeOpen(selection)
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
    } else {
      Color.clear.onAppear { dismissWindow(id: pane.rawValue) }
    }
  }
}
