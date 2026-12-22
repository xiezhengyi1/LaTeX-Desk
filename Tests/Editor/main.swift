import AppKit
import SwiftUI

// A vertical bar marks the caret, or a pair marks a selection.
func decode(_ marked: String) -> (String, NSRange) {
    let parts = marked.components(separatedBy: "|")
    precondition((2...3).contains(parts.count))
    return (parts.joined(), NSRange(location: parts[0].utf16.count, length: parts.count == 3 ? parts[1].utf16.count : 0))
}
var cases = 0
func check(_ action: LineAction?, _ marked: String, _ expected: String) {
    let (source, range) = decode(marked)
    let (target, selection) = decode(expected)
    let ns = source as NSString
    let edit = action == nil ? SourceTyping.newline(in: ns, caret: range.location) : action?.edit(in: ns, selection: range)
    let actual = edit.map { ns.replacingCharacters(in: $0.range, with: $0.text) } ?? source
    let after = edit?.selection ?? range
    guard after == selection, actual == target else {
        print("Failure", marked.debugDescription, "=>", actual.debugDescription, after, "expected", expected.debugDescription, selection)
        exit(1)
    }
    cases += 1
}
check(.comment, "|", "% |")
check(.comment, "  x|yz", "  % x|yz")
check(.comment, "  % x|yz", "  x|yz")
check(.comment, "\t|\\% 5", "\t% |\\% 5")
check(.comment, "|A\nB\n|C", "|% A\n% B\n|C")
check(.comment, "|A\r\n\t% B\r\n\r\n|C", "|% A\r\n\t% % B\r\n\r\n|C")
check(.comment, "|% A\r\n\t% % B\r\n\r\n|C", "|A\r\n\t% B\r\n\r\n|C")
check(.comment, "|%中文\n  % 😀|", "|中文\n  😀|")
check(.comment, "甲|乙\n  丙|丁", "% 甲|乙\n  % 丙|丁")
check(.comment, "A\n|", "A\n% |")
check(.outdent, "|  A\n\tB\n C|", "|A\nB\nC|")
check(.indent, "|A\n\nB\n|C", "|  A\n\n  B\n|C")
check(.moveUp, "甲\r\n乙|😀", "乙|😀\r\n甲")
check(.moveDown, "|A\r\nB\r\n|C", "C\r\n|A\r\nB|")
check(.moveDown, "A|\n", "A|\n")
check(.moveUp, "|A", "|A")
check(.copyDown, "A\r\nB|", "A\r\nB\r\nB|")
check(.copyUp, "A\n|B\nC|\n", "A\n|B\nC|\nB\nC\n")
check(.delete, "A\r\nB|", "A|")
check(.delete, "A\n|B\n|C", "A\n|C")
check(.select, "A|\nB\n", "|A\n|B\n")
check(.select, "|A\n|B\n", "|A\nB\n|")
check(nil, "  \\begin{figure}|\\end{figure}", "  \\begin{figure}\n    |\n  \\end{figure}")
check(nil, "\t\\item 内容|", "\t\\item 内容\n\t\\item |")
check(nil, "A\r\n  B|", "A\r\n  B\r\n  |")
print("Passed \(cases) edit and selection cases")

@MainActor func nativeCheck() {
    _ = NSApplication.shared
    let target = FormatTarget()
    let text = "论文 😀\n下一行"
    var updated = text
    let editor = SourceEditor(formatTarget: target, source: text, fontSize: 13, showsLineNumbers: true,
                              focusLine: nil, foldedBlocks: [], errorLines: [], completions: { _ in [] },
                              onTranslate: { _ in }, onForward: { _ in }, onEdit: { updated = $0 },
                              onLine: { _,_ in }, onFold: { _ in }, onFocus: {}, visible: true,
                              dropTarget: WritingDropTarget(feedback: WritingDropFeedback(), accept: { _ in }))
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 540, height: 360),
                          styleMask: [.titled], backing: .buffered, defer: false)
    let host = NSHostingView(rootView: editor)
    window.contentView = host
    host.layoutSubtreeIfNeeded()
    RunLoop.current.run(until: Date().addingTimeInterval(0.1))
    guard let view = target.view, let commands = view as? SourceCommandResponder else { fatalError("No text view") }
    window.makeFirstResponder(view)
    view.setSelectedRange(NSRange(location: 0, length: 6))
    let key = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                               timestamp: 0, windowNumber: window.windowNumber, context: nil,
                               characters: "/", charactersIgnoringModifiers: "/", isARepeat: false, keyCode: 44)!
    precondition(commands.handleSourceKey(key))
    precondition(updated == "% 论文 😀\n下一行", updated)
    view.undoManager?.undo()
    precondition(updated == text, "Undo failed: " + updated)
    view.undoManager?.redo()
    precondition(updated.hasPrefix("% 论文"))
    view.setSelectedRange(NSRange(location: 0, length: 8))
    commands.performSourceCommand(.line(.comment))
    precondition(updated == text)
    let heading = "\\section{论文}" as NSString
    let level = TeXFormat.subsection.edit(in: heading, range: heading.range(of: "论文"))
    precondition(level.text == "\\subsection{论文}")
    precondition(TeXFormat.subsection.edit(in: level.text as NSString, range: level.selection).text == "论文")
    let view2 = FormatTarget()
    let other = SourceEditor(formatTarget: view2, source: "other", fontSize: 13, showsLineNumbers: true,
                             focusLine: nil, foldedBlocks: [], errorLines: [], completions: { _ in [] },
                             onTranslate: { _ in }, onForward: { _ in }, onEdit: { _ in },
                             onLine: { _,_ in }, onFold: { _ in }, onFocus: {}, visible: true,
                             dropTarget: WritingDropTarget(feedback: WritingDropFeedback(), accept: { _ in }))
    let second = NSHostingView(rootView: other)
    host.addSubview(second)
    second.layoutSubtreeIfNeeded()
    RunLoop.current.run(until: Date().addingTimeInterval(0.1))
    precondition(view2.view != nil && view2.view?.undoManager !== view.undoManager)
    precondition(Set(SourceCommand.bindings.map(\.hint)).count == SourceCommand.bindings.count)
    print("Native editor shortcut, mutation, undo and redo passed")
}
MainActor.assumeIsolated { nativeCheck() }

@MainActor
func singleFileCheck() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        .resolvingSymlinksInPath()
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let chosen = root.appendingPathComponent("paper (1).tex")
    let other = root.appendingPathComponent("main.tex")
    try "\\section{Chosen}".write(to: chosen, atomically: true, encoding: .utf8)
    try "\\documentclass{article}".write(to: other, atomically: true, encoding: .utf8)
    let standalone = try ProjectToOpen(chosen)
    precondition(standalone.main == chosen && standalone.singleFile == chosen && standalone.root.path == root.path)
    precondition(standalone.items.flatMap(\.fileURLs) == [chosen])
    let project = try ProjectToOpen(root)
    precondition(project.singleFile == nil && project.main == other && project.items.count == 2)

    var draft = standalone.source
    draft.text = "chosen draft"
    defer {
        DraftStore.remove(chosen, root: root)
        DraftStore.remove(other, root: root)
    }
    try DraftStore.update(chosen, source: draft, root: root)
    try DraftStore.update(other, source: draft, root: root)
    precondition(DraftStore.read(root: root, only: chosen).map(\.path) == [chosen.path])
    precondition(DraftStore.read(root: root).count == 2)
    draft.text = "% !TeX root = main.tex\n\\section{Chosen}"
    let explicitRoot = try TeXRoot.resolve(selected: chosen, current: chosen, files: [chosen], sources: [chosen: draft])
    precondition(explicitRoot == other)

    let monitor = ProjectMonitor()
    let first = await monitor.poll(root, only: chosen, editable: ["tex"])
    precondition(Set(first.index.keys) == [chosen])
    try "unrelated".write(to: other, atomically: true, encoding: .utf8)
    let second = await monitor.poll(root, only: chosen, editable: ["tex"])
    precondition(second.items == nil && second.changes.isEmpty)
    try "external edit".write(to: chosen, atomically: true, encoding: .utf8)
    let third = await monitor.poll(root, only: chosen, editable: ["tex"])
    precondition(third.changes == [chosen])

    let model = DeskWindow(libraryDirectory: root)
    var fromFinder: WorkspaceWindowRequest?
    model.openDocument(chosen, external: true) { fromFinder = $0 }
    precondition(fromFinder?.url == chosen && !model.current.workspace.openingProject)
    model.current.navigation.screen = .writing
    let original = model.selected
    var requests = [WorkspaceWindowRequest]()
    for file in [chosen, other, chosen] {
        model.openDocument(file, external: true) { requests.append($0) }
    }
    precondition(requests.map(\.url) == [chosen, other, chosen] && Set(requests).count == 3)
    precondition(model.tabs.count == 1 && model.selected == original && !model.current.workspace.openingProject)
    print("Single-file launch, project opening, drafts, explicit root, window isolation and monitoring passed")
}
Task { @MainActor in
    do { try await singleFileCheck(); exit(0) }
    catch { fatalError(error.localizedDescription) }
}
RunLoop.main.run()
