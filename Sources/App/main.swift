import AppKit
import PDFKit
import SwiftUI

@MainActor
final class DeskDelegate: NSObject, NSApplicationDelegate {
  var allWorkspaces: [Workspace] { DeskWindows.shared.windows.flatMap { $0.tabs.map(\.workspace) } }
  let preferences = EditorPreferences()

  var openWindow: OpenWindowAction?

  // Finder can deliver several files in a single event, including before any window exists.
  func application(_ application: NSApplication, open urls: [URL]) {
    guard let openWindow else { return }
    func create(_ request: WorkspaceWindowRequest) { openWindow(id: "workspace", value: request) }
    for url in urls where url.isFileURL {
      if let active = DeskWindows.shared.active {
        active.openDocument(url, external: true, newWindow: create)
      } else {
        create(WorkspaceWindowRequest(url))
      }
    }
  }

  private var formatKeys: Any?
  func applicationWillFinishLaunching(_ notification: Notification) {
    formatKeys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
      if let window = event.window ?? NSApp.keyWindow, window.attachedSheet == nil,
         let files = window.firstResponder as? ProjectFileTable, files.handleShortcut(event) { return nil }
      if let window = event.window ?? NSApp.keyWindow, window.attachedSheet == nil,
         let editor = window.firstResponder as? SourceCommandResponder, editor.handleSourceKey(event) { return nil }
      let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
      if event.keyCode == 100, flags.isEmpty || flags == .shift,
         let window = event.window ?? NSApp.keyWindow, window.attachedSheet == nil,
         let workspace = DeskWindows.shared.writingWorkspace(for: window), workspace.result != nil, !workspace.building {
        workspace.stepDiagnostic(backwards: flags == .shift)
        return nil
      }
      if flags == .command, event.charactersIgnoringModifiers == "\r",
         let window = event.window ?? NSApp.keyWindow, window.attachedSheet == nil,
         MarkdownWebView.focused(in: window)?.finishFormula() == true { return nil }
      if flags == .command, event.charactersIgnoringModifiers?.lowercased() == "s",
         let window = event.window ?? NSApp.keyWindow, window.attachedSheet == nil,
         let workspace = DeskWindows.shared.writingWorkspace(for: window), workspace.folder != nil {
        if !event.isARepeat { workspace.saveFromKeyboard() }
        return nil
      }
      if event.charactersIgnoringModifiers?.lowercased() == "z", flags == .command || flags == [.command, .shift],
         let model = DeskWindows.shared.active, let window = event.window, window === model.nativeWindow,
         window.attachedSheet == nil, model.current.navigation.screen == .reading,
         (window.firstResponder as? NSTextView)?.isEditable != true {
        let history = model.current.navigation.library.pdfUndo
        if flags.contains(.shift), history.canRedo { history.redo(); return nil }
        if !flags.contains(.shift), history.canUndo { history.undo(); return nil }
      }
      if let model = DeskWindows.shared.active, model.nativeWindow === event.window, model.nativeWindow?.attachedSheet == nil, model.tabs.count > 1,
         event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command,
         event.charactersIgnoringModifiers?.lowercased() == "w" {
        model.close(model.current)
        return nil
      }
      if let window = event.window ?? NSApp.keyWindow, window.attachedSheet == nil,
         let shortcut = MarkdownShortcut.match(event) {
        if MarkdownWebView.focused(in: window)?.runShortcut?(shortcut) == true { return nil }
        if let mode = MarkdownMode(rawValue: shortcut.id),
           (window.firstResponder as? MarkdownModeResponder)?.selectMarkdownMode(mode) == true { return nil }
      }
      guard
        let window = event.window ?? NSApp.keyWindow, window.attachedSheet == nil,
        let editor = window.firstResponder as? TeXFormattingResponder,
        (editor as? NSObject)?.responds(to: #selector(TeXFormattingResponder.applyTeXFormat(_:))) == true,
        let action = TeXFormat.shortcut(for: event)
      else { return event }
      editor.applyTeXFormat(action.rawValue as NSString)
      return nil
    }
  }

  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    true
  }

  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    guard allWorkspaces.allSatisfy({ $0.confirmClose() }) else { return .terminateCancel }
    let building = allWorkspaces.filter(\.building)
    guard !building.isEmpty else { return .terminateNow }
    building.forEach { $0.stopBuild() }
    Task {
      while building.contains(where: \.building) { try? await Task.sleep(for: .milliseconds(80)) }
      sender.reply(toApplicationShouldTerminate: true)
    }
    return .terminateLater
  }

  func applicationWillTerminate(_ notification: Notification) {
    if let formatKeys { NSEvent.removeMonitor(formatKeys) }
    LocalTranslation.shared.shutdown()
    allWorkspaces.forEach { $0.cleanup() }
  }
}

struct LaTeXDesk: App {
  @NSApplicationDelegateAdaptor(DeskDelegate.self) private var delegate
  @Environment(\.openWindow) private var openWindow

  var body: some Scene {
    // Leave file events to the delegate in every group. Otherwise SwiftUI may
    // also create an empty detached pane for each URL in the batch.
    let _ = delegate.openWindow = openWindow
    WindowGroup("LaTeX Desk", id: "workspace", for: WorkspaceWindowRequest.self) { $request in
      WorkspaceTabs(request: request, preferences: delegate.preferences)
    }
    .handlesExternalEvents(matching: [])
    .defaultSize(width: 1220, height: 790)
    .windowToolbarStyle(.unifiedCompact(showsTitle: false))
    .commands {
      EditorDisplayCommands(preferences: delegate.preferences)
      CommandMenu("排版") {
        ForEach(TeXFormat.allCases) { action in
          Button(action.title) {
            NSApp.sendAction(
              #selector(TeXFormattingResponder.applyTeXFormat(_:)), to: nil,
              from: action.rawValue as NSString)
          }.keyboardShortcut(action.key, modifiers: action.modifiers)
        }
      }
      WindowFileCommands()
      CommandGroup(after: .textEditing) {
        Button("翻译选中文字") {
          if !NSApp.sendAction(
            #selector(DeskSelectionTranslating.translateDeskSelection(_:)), to: nil, from: nil)
          {
            NSSound.beep()
          }
        }.keyboardShortcut("t", modifiers: .command)
      }

    }
    detached(.source)
    detached(.pdf)
    detached(.translation)
    detachedReader(.pdf)
    detachedReader(.navigation)
    detachedReader(.translation)
    Settings { DeskSettings(preferences: delegate.preferences) }
  }
  private func detachedReader(_ pane: DeskPane) -> some Scene {
    WindowGroup(pane.title, id: "reading-" + pane.rawValue, for: UUID.self) { $id in
      if let tab = DeskWindows.shared.tab(id) {
        ReadingPaneWindow(tab: tab, navigation: tab.navigation, pane: pane)
          .environment(\.interfaceScale, delegate.preferences.interfaceScale)
      }
    }
    .handlesExternalEvents(matching: [])
    .defaultSize(width: pane == .pdf ? 720 : 360, height: 640)
  }
  private func detached(_ pane: DeskPane) -> some Scene {
    WindowGroup(pane.title, id: pane.rawValue, for: UUID.self) { $id in
      if let tab = DeskWindows.shared.tab(id) {
        WritingPaneWindow(pane: pane, navigation: tab.navigation, workspace: tab.workspace, preferences: delegate.preferences)
      }
    }
    .handlesExternalEvents(matching: [])
  }

}

struct WindowFileCommands: Commands {
  @ObservedObject var windows = DeskWindows.shared
  @Environment(\.openWindow) private var openWindow
  var body: some Commands {
    CommandGroup(replacing: .newItem) {
      Button("新建窗口") { openWindow(id: "workspace") }.keyboardShortcut("n")
      if let model = windows.active { ActiveWindowCommands(model: model) }
    }
    CommandGroup(replacing: .saveItem) {
      if let model = windows.active { SaveTabCommands(model: model) }
    }
  }
}
private struct ActiveWindowCommands: View {
  @ObservedObject var model: DeskWindow
  @FocusedValue(\.projectFileFilter) private var filterProjectFiles
  var body: some View {
    Button("新建标签页") { model.add(.home) }.keyboardShortcut("t", modifiers: [.option, .command])
    Button("关闭标签页") { model.close(model.current) }.keyboardShortcut("w", modifiers: [.option, .command])
      .disabled(model.current === model.libraryTab)
    OpenFileCommands(navigation: model.current.navigation, workspace: model.current.workspace, importPDFs: model.importReadingPDFs)
    if let filterProjectFiles {
      Button("筛选项目文件", action: filterProjectFiles).keyboardShortcut("f", modifiers: [.command, .shift])
    }
  }
}
private struct SaveTabCommands: View {
  @ObservedObject var model: DeskWindow
  var body: some View { SaveFileCommands(navigation: model.current.navigation, workspace: model.current.workspace) }
}
struct OpenFileCommands: View {
  @ObservedObject var navigation: AppNavigation
  @ObservedObject var workspace: Workspace
  let importPDFs: () -> Void
  var body: some View {
    Group {
      Button(navigation.screen == .reading ? "导入 PDF…" : "打开项目文件夹…") {
        if navigation.screen == .reading {
          importPDFs()
        } else {
          workspace.showOpen(.folder)
        }
      }.keyboardShortcut("o", modifiers: .command)
      if navigation.screen != .reading {
        Button("打开 TeX 或 Markdown 文件…") { workspace.showOpen(.source) }.keyboardShortcut(
          "o", modifiers: [.command, .option])
      }
    }
  }
}
struct SaveFileCommands: View {
  @ObservedObject var navigation: AppNavigation
  @ObservedObject var workspace: Workspace
  var body: some View {
    Group {
      if navigation.screen == .writing {
        Button(workspace.editingMarkdown ? "保存" : "保存并编译") { workspace.saveFromKeyboard() }
          .keyboardShortcut("s", modifiers: .command)
      }
      Button(workspace.editingMarkdown && navigation.screen == .writing ? "导出 Markdown 为 PDF…" : "导出 PDF…") {
        if navigation.screen == .reading {
          navigation.library.export()
        } else if workspace.editingMarkdown {
          workspace.exportMarkdown(.pdf)
        } else {
          workspace.exportPDF()
        }
      }.keyboardShortcut("e", modifiers: [.command, .shift])
        .disabled(navigation.screen == .home || (navigation.screen == .reading && navigation.library.document == nil))
      if navigation.screen == .writing, workspace.editingMarkdown {
        Button("导出 Markdown 为 Word…") { workspace.exportMarkdown(.word) }
      }
    }
  }
}

if CommandLine.arguments.dropFirst().first == "--check" {
  guard CommandLine.arguments.count == 4 else {
    fputs("Usage: LaTeXDesk --check main.tex output-directory\n", stderr)
    exit(64)
  }
  do {
    let filename = URL(fileURLWithPath: CommandLine.arguments[2]).standardizedFileURL
    let output = URL(fileURLWithPath: CommandLine.arguments[3], isDirectory: true)
      .standardizedFileURL
    let result = try TeXCompiler.compile(main: filename, output: output)
    print(result.log)
    for item in result.diagnostics {
      if let source = item.source, let line = item.line {
        print("diagnostic: \(source.path):\(line) [\(item.level.rawValue)] \(item.message)")
      }
    }
    guard let pdfURL = result.pdf, let pdf = PDFDocument(url: pdfURL), pdf.pageCount > 0 else {
      exit(1)
    }
    print("PDF: \(pdf.pageCount) pages")
  } catch {
    fputs(error.localizedDescription + "\n", stderr)
    exit(1)
  }
} else {
  LaTeXDesk.main()
}
