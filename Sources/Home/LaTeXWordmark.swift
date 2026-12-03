import CoreText
import SwiftUI

struct LaTeXWordmark: View {
    static let flight = Animation.timingCurve(0.40, 0.02, 0.52, 1, duration: 0.48)
    let preparing: Bool
    let departing: Bool
    let windowSize: CGSize

    private struct Letter {
        let path: Path
        let dx: CGFloat
        let dy: CGFloat
        let angle: Double
    }

    private static let letters: [Letter] = {
        let regular = CTFontCreateWithName("Baskerville" as CFString, 100, nil)
        let small = CTFontCreateCopyWithAttributes(regular, 68, nil, nil)
        let aRise = CTFontGetCapHeight(regular) - CTFontGetCapHeight(small)
        let eDrop = -0.48 * CTFontGetXHeight(regular)
        let layout: [(text: String, font: CTFont, kern: CGFloat, rise: CGFloat, dx: CGFloat, dy: CGFloat, angle: Double)] = [
            ("L", regular, 0, 0, -0.78, 0.28, -14),
            ("A", small, -29, aRise, -0.32, -0.84, -19),
            ("T", regular, -12, 0, 0.15, -0.92, 8),
            ("E", regular, -13, eDrop, 0.28, 0.94, 15),
            ("X", regular, -1, 0, 0.82, -0.16, 18)
        ]
        var x: CGFloat = 0
        return layout.compactMap { letter in
            var character = letter.text.utf16.first!
            var glyph: CGGlyph = 0
            guard CTFontGetGlyphsForCharacters(letter.font, &character, &glyph, 1),
                  let path = CTFontCreatePathForGlyph(letter.font, glyph, nil) else { return nil }
            x += letter.kern
            let outline = Path(path).offsetBy(dx: x, dy: letter.rise)
            x += CTFontGetAdvancesForGlyphs(letter.font, .horizontal, &glyph, nil, 1)
            return Letter(path: outline, dx: letter.dx, dy: letter.dy, angle: letter.angle)
        }
    }()
    private static let bounds = letters.reduce(CGRect.null) { $0.union($1.path.boundingRect) }

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let bounds = Self.bounds
            let scale = min(size.width / bounds.width, size.height / bounds.height)
            let transform = CGAffineTransform(a: scale, b: 0, c: 0, d: -scale,
                tx: (size.width - bounds.width * scale) / 2 - bounds.minX * scale,
                ty: (size.height - bounds.height * scale) / 2 + bounds.maxY * scale)
            let distance: CGFloat = departing ? 1 : (preparing ? 0.035 : 0)
            ZStack(alignment: .topLeading) {
                ForEach(Self.letters.indices, id: \.self) { i in
                    let letter = Self.letters[i]
                    let path = letter.path.applying(transform)
                    let center = path.boundingRect
                    path.fill(.primary)
                        .rotationEffect(.degrees(distance * letter.angle),
                                        anchor: UnitPoint(x: center.midX / max(1, size.width),
                                                          y: center.midY / max(1, size.height)))
                        .offset(x: distance * letter.dx * windowSize.width,
                                y: distance * letter.dy * windowSize.height)
                }
            }
        }
        .aspectRatio(Self.bounds.width / Self.bounds.height, contentMode: .fit)
        .accessibilityHidden(true)
    }
}
