import AppKit
import SwiftUI

struct HourlyRateLabel: View {
    var title: String = ""
    // The rate formatter supplies the trailing percent sign.
    let percent: String
    let scale: CGFloat

    var body: some View {
        let prefix = title.isEmpty ? "" : title + " "
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(verbatim: prefix + percent.dropLast())
            if let glyph = Self.glyph {
                glyph.path
                    .applying(.init(scaleX: scale, y: scale))
                    .fill()
                    .frame(width: glyph.width * scale, height: glyph.height * scale)
                    .alignmentGuide(.firstTextBaseline) { $0[.bottom] }
            } else {
                Text(verbatim: "%/h")
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: prefix + percent + " per hour"))
    }

    // Build the mark once from the legend font, keeping its percent sign's
    // upper ring, diagonal, and advance width.
    private static let glyph: (path: Path, width: CGFloat, height: CGFloat)? = {
        let font = NSFont.systemFont(ofSize: PaceMenuLayout.historyLabelSize) as CTFont
        func outline(_ scalar: Unicode.Scalar) -> (CGGlyph, CGPath)? {
            var character = UniChar(scalar.value)
            var glyph: CGGlyph = 0
            guard CTFontGetGlyphsForCharacters(font, &character, &glyph, 1),
                  let path = CTFontCreatePathForGlyph(font, glyph, nil) else { return nil }
            return (glyph, path)
        }
        guard let (percentGlyph, percent) = outline("%"),
              let (_, h) = outline("h") else { return nil }
        let parts = percent.componentsSeparated(using: .winding)
        guard parts.count == 3, let lowerRing = parts.max(by: {
            $0.boundingBoxOfPath.minX < $1.boundingBoxOfPath.minX
        }) else { return nil }

        let ring = lowerRing.boundingBoxOfPath
        let letter = h.boundingBoxOfPath
        let mark = CGMutablePath()
        for part in parts where part !== lowerRing { mark.addPath(part) }
        let letterScale = ring.height / letter.height
        mark.addPath(h, transform: CGAffineTransform(translationX: ring.midX, y: 0)
            .scaledBy(x: letterScale, y: letterScale)
            .translatedBy(x: -letter.midX, y: -letter.minY))

        var glyph = percentGlyph
        let width = CTFontGetAdvancesForGlyphs(font, .horizontal, &glyph, nil, 1)
        let height = mark.boundingBoxOfPath.maxY
        let path = Path(mark).applying(.init(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: height))
        return (path, width, height)
    }()
}
