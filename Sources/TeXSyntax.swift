import AppKit

enum TeXSyntax {
    // Escaped symbols are consumed before the equivalent unescaped token.
    private static let lexer = try? NSRegularExpression(
        pattern: #"\\[A-Za-z@]+\*?|\\[^\r\n]|%[^\r\n]*|[$]{1,2}|[{}\[\]]"#
    )
    private static let command = color("TeXCommand", light: 0x733EC2, dark: 0xC5A5FF)
    private static let structure = color("TeXStructure", light: 0x5B5784, dark: 0xB3ABDC)
    private static let math = color("TeXMath", light: 0x0F7A53, dark: 0x9AD9B7)
    private static let comment = color("TeXComment", light: 0x6A7380, dark: 0x9CA7B6)

    static func highlight(_ source: String, using layout: NSLayoutManager) {
        let text = source as NSString
        let full = NSRange(location: 0, length: text.length)
        layout.removeTemporaryAttribute(.foregroundColor, forCharacterRange: full)
        guard text.length <= 350_000, let lexer else { return }

        let tokens = lexer.matches(in: source, range: full).map { ($0.range, text.substring(with: $0.range)) }
        var opening: (range: NSRange, endToken: String)?
        for (range, token) in tokens {
            if let current = opening {
                if token == current.endToken {
                    apply(math, to: NSUnionRange(current.range, range), using: layout)
                    opening = nil
                }
            } else {
                switch token {
                case "$", "$$": opening = (range, token)
                case #"\("#: opening = (range, #"\)"#)
                case #"\["#: opening = (range, #"\]"#)
                default: break
                }
            }
        }

        for (range, token) in tokens {
            if token.hasPrefix("%") {
                apply(comment, to: range, using: layout)
            } else if token.hasPrefix("\\") {
                // Keep the delimiters of mathematical expressions consistent with their contents.
                let delimiters = [#"\("#, #"\)"#, #"\["#, #"\]"#]
                apply(delimiters.contains(token) ? math : command, to: range, using: layout)
            } else {
                apply(token.hasPrefix("$") ? math : structure, to: range, using: layout)
            }
        }
    }

    private static func apply(_ color: NSColor, to range: NSRange, using layout: NSLayoutManager) {
        layout.addTemporaryAttribute(.foregroundColor, value: color, forCharacterRange: range)
    }

    private static func color(_ name: String, light: UInt32, dark: UInt32) -> NSColor {
        NSColor(name: NSColor.Name(name)) { appearance in
            let match = appearance.bestMatch(from: [.aqua, .darkAqua])
            let rgb = match == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat((rgb >> 16) & 255) / 255,
                           green: CGFloat((rgb >> 8) & 255) / 255,
                           blue: CGFloat(rgb & 255) / 255, alpha: 1)
        }
    }
}
