import CoreText
import SwiftUI

struct LaTeXWordmark: View {
    private static let outline: Path = {
        let regular = CTFontCreateWithName("Baskerville" as CFString, 100, nil)
        let small = CTFontCreateCopyWithAttributes(regular, 68, nil, nil)
        let aRise = CTFontGetCapHeight(regular) - CTFontGetCapHeight(small)
        let eDrop = -0.48 * CTFontGetXHeight(regular)
        let letters: [(text: String, font: CTFont, kern: CGFloat, rise: CGFloat)] = [
            ("L", regular, 0, 0),
            ("A", small, -29, aRise),
            ("T", regular, -12, 0),
            ("E", regular, -13, eDrop),
            ("X", regular, 1, 0)
        ]

        let outline = CGMutablePath()
        var x: CGFloat = 0
        for letter in letters {
            var character = letter.text.utf16.first!
            var glyph: CGGlyph = 0
            guard CTFontGetGlyphsForCharacters(letter.font, &character, &glyph, 1),
                  let path = CTFontCreatePathForGlyph(letter.font, glyph, nil) else { continue }
            x += letter.kern
            outline.addPath(path, transform: CGAffineTransform(translationX: x, y: letter.rise))
            x += CTFontGetAdvancesForGlyphs(letter.font, .horizontal, &glyph, nil, 1)
        }
        return Path(outline)
    }()

    var body: some View {
        let outline = Self.outline
        let bounds = outline.boundingRect
        Canvas { context, size in
            let scale = min(size.width / bounds.width, size.height / bounds.height)
            let transform = CGAffineTransform(
                a: scale, b: 0, c: 0, d: -scale,
                tx: (size.width - bounds.width * scale) / 2 - bounds.minX * scale,
                ty: (size.height - bounds.height * scale) / 2 + bounds.maxY * scale
            )
            context.fill(outline.applying(transform), with: .color(.primary))
        }
        .aspectRatio(bounds.width / bounds.height, contentMode: .fit)
        .accessibilityHidden(true)
    }
}
