import AppKit
import WebKit

@MainActor
final class MarkdownContextMenu: NSObject {
    private weak var view: WKWebView?
    private let selected: Bool
    private let applied: Set<String>
    private let table: [String: Any]?

    init(view: WKWebView, state: [String: Any]) {
        self.view = view
        selected = state["selected"] as? Bool == true
        applied = Set(state["applied"] as? [String] ?? [])
        table = state["table"] as? [String: Any]
    }

    func open(at point: CGPoint) {
        guard let view, view.bounds.contains(point), view.window != nil else { return }
        _ = withExtendedLifetime(self) { makeMenu().popUp(positioning: nil, at: point, in: view) }
    }

    func makeMenu() -> NSMenu {
        let clipboard = NSPasteboard.general.availableType(from: [.string, .html]) != nil
        let root = menu([
            item("cut", "剪切", letter: "x", enabled: selected),
            item("copy", "拷贝", letter: "c", enabled: selected),
            item("paste", "粘贴", letter: "v", enabled: clipboard),
            group("复制与粘贴格式", [
                item("copy-markdown", "复制为 Markdown", enabled: selected),
                item("copy-html", "复制为 HTML 代码", enabled: selected),
                item("copy-rich", "复制内容并简化格式", enabled: selected),
                item("copy-plain", "复制为纯文本", enabled: selected),
                .separator(),
                item("paste-plain", "粘贴为纯文本", enabled: NSPasteboard.general.availableType(from: [.string]) != nil)
            ]),
            .separator(),
            group("段落", (1...6).map { item("heading-\($0)") } + [
                .separator(), item("quote"), item("ordered-list"), item("bullet-list"), item("task-list"),
                .separator(), item("heading-0")
            ]),
            group("格式", [
                item("bold"), item("italic"), item("underline"), item("code"), item("math-inline"), item("strikethrough"), item("highlight"),
                .separator(), item("link", "超链接"), .separator(), item("clear-format")
            ]),
            group("插入", [
                item("image"), item("code-block", "插入代码块"), item("math"), item("table", table == nil ? "插入表格…" : "调整表格行列…"),
                .separator(), item("hr", "水平分隔线"), item("paragraph-above", "在上方插入段落"), item("paragraph-below", "在下方插入段落")
            ])
        ])
        if let table {
            let alignment = table["alignment"] as? String
            root.addItem(group("表格", [
                item("table", "调整表格行列…"), .separator(),
                item("align-left", "左对齐当前列", checked: alignment == "left"),
                item("align-center", "居中对齐当前列", checked: alignment == "center"),
                item("align-right", "右对齐当前列", checked: alignment == "right"), .separator(),
                item("row-before", "在上方插入行", enabled: table["afterHeader"] as? Bool == true), item("row-after", "在下方插入行"),
                item("column-before", "在左侧插入列"), item("column-after", "在右侧插入列"),
                .separator(), item("row-delete", "删除行", enabled: table["canDeleteRow"] as? Bool == true),
                item("column-delete", "删除列", enabled: table["canDeleteColumn"] as? Bool == true),
                item("table-delete", "删除表格")
            ]))
        }
        return root
    }

    private func menu(_ items: [NSMenuItem]) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        items.forEach(menu.addItem)
        return menu
    }

    private func group(_ title: String, _ items: [NSMenuItem]) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = menu(items)
        return item
    }

    private func item(_ id: String, _ title: String? = nil, letter: String? = nil, enabled: Bool = true, checked: Bool = false) -> NSMenuItem {
        let binding = MarkdownShortcut.binding(for: id)
        let item = NSMenuItem(title: title ?? binding?.label ?? id, action: #selector(performMarkdownAction(_:)),
                              keyEquivalent: binding?.key ?? letter ?? "")
        item.target = self
        item.representedObject = id
        item.keyEquivalentModifierMask = binding?.flags ?? .command
        item.state = checked || applied.contains(id) ? .on : .off
        item.isEnabled = enabled
        return item
    }

    @objc private func performMarkdownAction(_ item: NSMenuItem) {
        guard let id = item.representedObject as? String, let view else { return }
        let pasteboard = NSPasteboard.general
        if id == "paste" || id == "paste-plain" {
            let text = pasteboard.string(forType: .string) ?? ""
            let html = id == "paste" ? pasteboard.string(forType: .html) ?? "" : ""
            view.callAsyncJavaScript("window.pasteMarkdownContent(text, html, plain)",
                                     arguments: ["text": text, "html": html, "plain": id == "paste-plain"],
                                     in: nil, in: .page, completionHandler: nil)
        } else if id == "cut" || id == "copy" || id.hasPrefix("copy-") {
            let format = id == "cut" || id == "copy" ? "rich" : String(id.dropFirst(5))
            view.callAsyncJavaScript("return window.copyMarkdownSelection(format, cutting)",
                                     arguments: ["format": format, "cutting": id == "cut"],
                                     in: nil, in: .page) { [weak view] result in
                guard case .success(let value) = result, let payload = value as? [String: String],
                      let text = payload["text"] else { return }
                let entry = NSPasteboardItem()
                entry.setString(text, forType: .string)
                if let html = payload["html"] { entry.setString(html, forType: .html) }
                pasteboard.clearContents()
                if pasteboard.writeObjects([entry]), id == "cut" {
                    view?.callAsyncJavaScript("window.deleteMarkdownSelection()", arguments: [:],
                                              in: nil, in: .page, completionHandler: nil)
                }
            }
        } else {
            view.callAsyncJavaScript("window.runMarkdownFormat(action)", arguments: ["action": id],
                                     in: nil, in: .page, completionHandler: nil)
        }
    }
}
