import AppKit
import PDFKit
import SwiftUI

@MainActor
final class DeskDelegate: NSObject, NSApplicationDelegate {
  let navigation = AppNavigation()
  let workspace = Workspace()
  let preferences = EditorPreferences()

  private var formatKeys: Any?
  func applicationWillFinishLaunching(_ notification: Notification) {
    formatKeys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
      guard
        let editor = (event.window ?? NSApp.keyWindow)?.firstResponder as? TeXFormattingResponder,
        let action = TeXFormat.shortcut(for: event)
      else { return event }
      editor.applyTeXFormat(action.rawValue as NSString)
      return nil
    }
  }

  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    workspace.setPreviewWindowVisible(false)
    return true
  }

  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    guard workspace.confirmClose() else { return .terminateCancel }
    guard workspace.building else { return .terminateNow }
    workspace.stopBuild()
    Task {
      while workspace.building { try? await Task.sleep(for: .milliseconds(80)) }
      sender.reply(toApplicationShouldTerminate: true)
    }
    return .terminateLater
  }

  func applicationWillTerminate(_ notification: Notification) {
    if let formatKeys { NSEvent.removeMonitor(formatKeys) }
    workspace.cleanup()
  }
}

struct LaTeXDesk: App {
  @NSApplicationDelegateAdaptor(DeskDelegate.self) private var delegate

  var body: some Scene {
    Window("LaTeX Desk", id: "workspace") {
      ApplicationShell(
        navigation: delegate.navigation, workspace: delegate.workspace,
        preferences: delegate.preferences
      )
      .onOpenURL { delegate.workspace.open($0) }
    }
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
      FileModeCommands(navigation: delegate.navigation, workspace: delegate.workspace)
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
    Window("源码", id: "source") {
      WritingPaneWindow(
        pane: .source, navigation: delegate.navigation, workspace: delegate.workspace,
        preferences: delegate.preferences)
    }
    Window("PDF 预览", id: "pdf") {
      WritingPaneWindow(
        pane: .pdf, navigation: delegate.navigation, workspace: delegate.workspace,
        preferences: delegate.preferences)
    }
    Window("翻译", id: "translation") {
      WritingPaneWindow(
        pane: .translation, navigation: delegate.navigation, workspace: delegate.workspace,
        preferences: delegate.preferences)
    }
  }
}

struct FileModeCommands: Commands {
  @ObservedObject var navigation: AppNavigation
  @ObservedObject var workspace: Workspace
  var body: some Commands {
    CommandGroup(replacing: .newItem) {
      Button(navigation.screen == .reading ? "导入 PDF…" : "打开项目文件夹…") {
        if navigation.screen == .reading {
          navigation.library.choose()
        } else {
          workspace.showOpen(.folder)
        }
      }.keyboardShortcut("o", modifiers: .command)
      if navigation.screen != .reading {
        Button("打开 .tex 文件…") { workspace.showOpen(.source) }.keyboardShortcut(
          "o", modifiers: [.command, .option])
      }
    }
    CommandGroup(replacing: .saveItem) {
      if navigation.screen == .writing {
        Button("保存并编译") { workspace.saveAndCompile() }.keyboardShortcut("s", modifiers: .command)
      }
      Button("导出 PDF…") {
        if navigation.screen == .reading {
          navigation.library.export()
        } else {
          workspace.exportPDF()
        }
      }.keyboardShortcut("e", modifiers: [.command, .shift]).disabled(navigation.screen == .home)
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
