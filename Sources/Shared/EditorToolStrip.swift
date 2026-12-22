import SwiftUI

enum EditorToolStrip {
    private static let minimumHeight: CGFloat = 22
    private static let standardHeight: CGFloat = 24
    private static let standardControlHeight: CGFloat = 21

    static func height(_ scale: CGFloat) -> CGFloat { max(minimumHeight, standardHeight * scale) }
    static func controlWidth(_ scale: CGFloat) -> CGFloat { 27 * scale }
    static func controlHeight(_ scale: CGFloat) -> CGFloat { standardControlHeight * scale }
    static func inset(_ scale: CGFloat) -> CGFloat { 8 * scale }
    static func gap(_ scale: CGFloat) -> CGFloat { 2 * scale }
    static func font(_ scale: CGFloat) -> CGFloat { 12 * scale }
    static func glyph(_ scale: CGFloat) -> CGFloat { 15 * scale }
    static func radius(_ scale: CGFloat) -> CGFloat { 5 * scale }

    static let webBootstrap: String = {
        func resource(_ name: String, _ ext: String) -> String? {
            Bundle.main.url(forResource: name, withExtension: ext, subdirectory: "EditorToolbar")
                .flatMap { try? String(contentsOf: $0, encoding: .utf8) }
        }
        let metrics = """
        :root {
          --tool-height: max(\(minimumHeight)px, calc(\(standardHeight)px * var(--editor-scale, 1)));
          --tool-control-height: calc(\(standardControlHeight)px * var(--editor-scale, 1));
        }
        """
        guard let css = resource("style", "css"), let hints = resource("hints", "js"),
              let data = try? JSONEncoder().encode(css + "\n" + metrics) else { return "" }
        return """
        (() => {
          const sheet = document.createElement("style");
          sheet.textContent = \(String(decoding: data, as: UTF8.self));
          document.head.append(sheet);
        })();
        \(hints)
        """
    }()
}
