import AppKit
import CoreText
import SwiftUI

struct CreditGaugeChange {
    static let minuteStyle = Decimal.FormatStyle.number.precision(.fractionLength(2))

    static func rateStyle(_ rate: Double) -> FloatingPointFormatStyle<Double> {
        let style = FloatingPointFormatStyle<Double>.number.precision(.significantDigits(1...3))
        return rate < 0.001 || rate >= 10_000 ? style.notation(.scientific) : style
    }

    static func minute(_ current: Decimal, from previous: Decimal?) -> Self? {
        func displayed(_ value: Decimal) -> Decimal? {
            try? minuteStyle.parseStrategy.parse(value.formatted(minuteStyle))
        }
        return Self(current: displayed(current), previous: previous.flatMap(displayed))
    }

    static func rate(_ current: Double, from previous: Double?) -> Self? {
        func displayed(_ value: Double) -> Decimal? {
            let locale = Locale(identifier: "en_US_POSIX")
            let style = rateStyle(value).locale(locale).grouping(.never)
            return Decimal(string: value.formatted(style), locale: locale)
        }
        return Self(current: displayed(current), previous: previous.flatMap(displayed))
    }

    let difference: Decimal

    private init?(current: Decimal?, previous: Decimal?) {
        guard let current, let previous, current != previous else { return nil }
        difference = current - previous
    }

    var increased: Bool { difference > 0 }
    var text: String { "\(increased ? "▲" : "▼")\(amount)" }

    var amount: String {
        let magnitude = abs(difference)
        let style = Decimal.FormatStyle.number.precision(.significantDigits(1...8))
        return magnitude.formatted(magnitude < 0.001 || magnitude >= 10_000 ? style.notation(.scientific) : style)
    }

    var accessibilityLabel: String { increased ? "Up by \(amount)" : "Down by \(amount)" }
}

struct CreditDial: View {
    @Environment(\.paceContentScale) private var scale
    let label: String
    let window: String
    let value: String
    let change: CreditGaugeChange?
    let runway: DurationDisplay?
    var runwayIsEarly = false
    let peak: String
    let current: Double
    let maximum: Double
    let color: Color
    let detail: String

    var body: some View {
        CreditMetricCard(value: value, change: change, runway: runway?.compactText ?? "—") {
            Canvas { context, size in
                let center = CGPoint(x: size.width / 2, y: size.height - 5 * scale)
                let radius = size.height - 8 * scale
                func point(_ fraction: Double, radius: CGFloat) -> CGPoint {
                    let angle = (174 + 192 * fraction) * .pi / 180
                    return CGPoint(x: center.x + radius * cos(angle), y: center.y + radius * sin(angle))
                }
                let start = point(0, radius: radius)
                let end = point(1, radius: radius)
                let arc = Path { path in
                    path.addArc(center: center, radius: radius, startAngle: .degrees(174),
                                endAngle: .degrees(366), clockwise: false)
                }
                let gradient = Gradient(colors: [.green, .orange, .red])
                context.stroke(arc, with: .linearGradient(gradient, startPoint: start, endPoint: end),
                               style: StrokeStyle(lineWidth: 2 * scale, lineCap: .round))
                for index in 0...6 {
                    let fraction = Double(index) / 6
                    var tick = Path()
                    tick.move(to: point(fraction, radius: radius - 3 * scale))
                    tick.addLine(to: point(fraction, radius: radius - (index.isMultiple(of: 3) ? 6 : 5) * scale))
                    context.stroke(tick, with: .color(.secondary), lineWidth: scale)
                }
                let fraction = maximum > 0 ? min(1, max(0, current / maximum)) : 0
                let watermarkCenter = CGPoint(x: center.x, y: center.y - 10 * scale)
                let labelX = end.x + 3 * scale
                let peakLabel = context.resolve(Text(peak).font(.system(size: 7 * scale).monospacedDigit())
                    .foregroundColor(.secondary))
                let labelSize = peakLabel.measure(in: size)
                var labelContext = context
                let fit = min(1, (size.width - labelX) / max(1, labelSize.width))
                let labelY = min(end.y, size.height - labelSize.height * fit / 2 - 2 * scale)
                labelContext.translateBy(x: labelX, y: labelY)
                labelContext.scaleBy(x: fit, y: fit)
                labelContext.draw(peakLabel, at: .zero, anchor: .leading)
                var needle = Path()
                needle.move(to: center)
                needle.addLine(to: point(fraction, radius: radius - 3 * scale))
                let needleStyle = StrokeStyle(lineWidth: 2 * scale, lineCap: .round)
                context.stroke(needle, with: .color(.primary), style: needleStyle)
                let windowLabel = windowPath(centeredAt: watermarkCenter)
                if needle.strokedPath(needleStyle).cgPath.intersects(windowLabel.cgPath) {
                    context.stroke(windowLabel, with: .color(.white),
                                   style: StrokeStyle(lineWidth: 0.8 * scale, lineJoin: .round))
                    context.fill(windowLabel, with: .color(Color(white: 0.15)))
                } else {
                    context.fill(windowLabel, with: .color(.secondary))
                }
                let hub = CGRect(x: center.x - 3 * scale, y: center.y - 3 * scale, width: 6 * scale, height: 6 * scale)
                context.fill(Path(ellipseIn: hub), with: .color(color))
            }
            .frame(height: 31 * scale)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label), \(window) window, \(value)\(change.map { ", \($0.accessibilityLabel)" } ?? ""), observed peak \(peak). \(runwayDescription)")
        .help([detail, "Peak of recorded readings in the last ten minutes: \(peak).", runwayDescription].joined(separator: " "))
    }

    private var runwayDescription: String {
        guard let runway else { return "Credit runway at this pace is unavailable." }
        let estimate = runwayIsEarly ? "Early estimate" : "Estimated credit runway"
        return "\(estimate) at this pace: \(runway.accessibilityLabel)."
    }

    private func windowPath(centeredAt center: CGPoint) -> Path {
        let systemFont = NSFont.systemFont(ofSize: 6 * scale, weight: .semibold)
        let font = CTFontCreateWithName(systemFont.fontName as CFString, systemFont.pointSize, nil)
        let characters = Array(window.utf16)
        var glyphs = [CGGlyph](repeating: 0, count: characters.count)
        var advances = [CGSize](repeating: .zero, count: characters.count)
        CTFontGetGlyphsForCharacters(font, characters, &glyphs, glyphs.count)
        CTFontGetAdvancesForGlyphs(font, .horizontal, glyphs, &advances, glyphs.count)
        var lettering = Path()
        var x: CGFloat = 0
        for (glyph, advance) in zip(glyphs, advances) {
            if let outline = CTFontCreatePathForGlyph(font, glyph, nil) {
                lettering.addPath(Path(outline), transform: CGAffineTransform(translationX: x, y: 0))
            }
            x += advance.width
        }
        let bounds = lettering.boundingRect
        let translation = CGAffineTransform(translationX: center.x - bounds.midX, y: center.y + bounds.midY)
        return lettering.applying(translation.scaledBy(x: 1, y: -1))
    }
}

/// Center each card's context and reading together within the shared row height.
struct CreditMetricCard<Context: View>: View {
    @Environment(\.paceContentScale) private var scale
    @Environment(\.colorScheme) private var colorScheme
    let value: String
    var change: CreditGaugeChange? = nil
    var runway: String? = nil
    var spacing: CGFloat = 2
    var opticalOffset: CGFloat = 1
    @ViewBuilder let context: () -> Context

    var body: some View {
        VStack(spacing: spacing * scale) {
            context()
                .frame(maxWidth: .infinity)
            Group {
                if let runway {
                    CreditDialReadingLayout(gap: 4 * scale) {
                        primaryValue
                        VStack(alignment: .leading, spacing: scale) {
                            Text(change?.text ?? " ")
                                .foregroundStyle(changeColor(increased: change?.increased == true))
                            Text(runway)
                                .foregroundStyle(PaceColors.warning)
                        }
                        .font(.system(size: 8 * scale, weight: .semibold).monospacedDigit())
                    }
                } else {
                    primaryValue
                }
            }
            .lineLimit(1).minimumScaleFactor(0.60)
            .frame(height: 22 * scale)
        }
        // Balance the visible marks within their SwiftUI layout bounds.
        .offset(y: opticalOffset * scale)
        .padding(.horizontal, 3 * scale)
        .frame(maxWidth: .infinity, minHeight: 55 * scale, maxHeight: 55 * scale)
    }

    private var primaryValue: some View {
        Text(value).font(.system(size: 18 * scale, weight: .semibold).monospacedDigit())
    }

    private func changeColor(increased: Bool) -> Color {
        if colorScheme == .dark { return increased ? .red : .green }
        return increased ? Color(red: 0.76, green: 0.12, blue: 0.13)
            : Color(red: 0.06, green: 0.47, blue: 0.19)
    }
}

/// Place the primary reading on the dial's centerline regardless of the side readings.
private struct CreditDialReadingLayout: Layout {
    let gap: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let primary = subviews[0].sizeThatFits(.unspecified)
        let side = subviews[1].sizeThatFits(.unspecified)
        return CGSize(width: proposal.width ?? primary.width + 2 * (gap + side.width),
                      height: max(primary.height, side.height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let minimumSideWidth = min(subviews[1].sizeThatFits(.unspecified).width, bounds.width / 4)
        let primaryProposal = ProposedViewSize(width: max(0, bounds.width - 2 * (gap + minimumSideWidth)), height: nil)
        let primaryWidth = subviews[0].sizeThatFits(primaryProposal).width
        subviews[0].place(at: CGPoint(x: bounds.midX, y: bounds.midY), anchor: .center, proposal: primaryProposal)

        let sideX = bounds.midX + primaryWidth / 2 + gap
        subviews[1].place(at: CGPoint(x: sideX, y: bounds.midY), anchor: .leading,
                          proposal: ProposedViewSize(width: max(0, bounds.maxX - sideX), height: nil))
    }
}
