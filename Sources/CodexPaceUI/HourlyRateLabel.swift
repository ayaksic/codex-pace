import AppKit
import SwiftUI

struct HourlyRateLabel: View {
    var title: String = ""
    // The rate formatter supplies the trailing percent sign.
    let percent: String
    let fontSize: CGFloat

    static func sustained(_ pace: SustainedPace, fontSize: CGFloat) -> Self {
        let percent = pace.perHour.formatted(.number.precision(.fractionLength(0...2))) + "%"
        return Self(title: pace.isTapered ? "Tapering from" : "Sustained pace ·", percent: percent, fontSize: fontSize)
    }

    private var prefix: String { title.isEmpty ? "" : title + " " }
    var spokenText: String { prefix + percent + " per hour" }

    // Canvas resolves Text directly, so the hover label can use the same vector
    // mark, baseline and foreground color as the legend and Forecast details.
    var text: Text {
        guard let unit = Self.unit(at: fontSize) else { return Text(verbatim: spokenText) }
        return Text("\(prefix + percent.dropLast())\(unit)")
    }

    var body: some View { text.accessibilityLabel(Text(verbatim: spokenText)) }

    // The system font changes proportions at larger sizes. Keep the actual
    // percent sign's upper ring, diagonal and advance at each optical size.
    private static var units = [CGFloat: Image]()

    private static func unit(at size: CGFloat) -> Image? {
        if let cached = units[size] { return cached }
        let font = NSFont.systemFont(ofSize: size) as CTFont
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
        let unit = Image(size: CGSize(width: width, height: height), label: Text("percent per hour")) { context in
            context.fill(path, with: .foreground)
        }.renderingMode(.template)
        // The window can be resized continuously.
        if units.count >= 8 { units.removeAll(keepingCapacity: true) }
        units[size] = unit
        return unit
    }
}
