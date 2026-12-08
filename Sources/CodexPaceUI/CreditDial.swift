import SwiftUI

struct CreditDial: View {
    @Environment(\.paceContentScale) private var scale
    let label: String
    let window: String
    let value: String
    let peak: String
    let current: Double
    let maximum: Double
    let color: Color
    let detail: String

    var body: some View {
        CreditMetricCard(value: value) {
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
                let watermark = Text(window).font(.system(size: 4.4 * scale, weight: .medium))
                    .foregroundColor(.secondary.opacity(0.7))
                let watermarkCenter = CGPoint(x: center.x, y: center.y - 10 * scale)
                context.draw(watermark, at: watermarkCenter)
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
                // Keep the window readable as the needle crosses its lettering.
                let textSize = context.resolve(watermark).measure(in: size)
                let textBounds = CGRect(x: watermarkCenter.x - textSize.width / 2,
                                        y: watermarkCenter.y - textSize.height / 2,
                                        width: textSize.width, height: textSize.height)
                var needleContext = context
                needleContext.clip(to: Path(textBounds), options: .inverse)
                needleContext.stroke(needle, with: .color(.primary), style: StrokeStyle(lineWidth: 2 * scale, lineCap: .round))
                let hub = CGRect(x: center.x - 3 * scale, y: center.y - 3 * scale, width: 6 * scale, height: 6 * scale)
                context.fill(Path(ellipseIn: hub), with: .color(color))
            }
            .frame(height: 31 * scale)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label), \(window) window, \(value), observed peak \(peak)")
        .help([detail, "Peak of recorded readings in the last ten minutes: \(peak)."].filter { !$0.isEmpty }.joined(separator: " "))
    }
}

/// Center each card's context and reading together within the shared row height.
struct CreditMetricCard<Context: View>: View {
    @Environment(\.paceContentScale) private var scale
    let value: String
    var spacing: CGFloat = 2
    var opticalOffset: CGFloat = 1
    @ViewBuilder let context: () -> Context

    var body: some View {
        VStack(spacing: spacing * scale) {
            context()
                .frame(maxWidth: .infinity)
            Text(value)
                .font(.system(size: 18 * scale, weight: .semibold).monospacedDigit())
                .lineLimit(1).minimumScaleFactor(0.60)
                .frame(height: 22 * scale)
        }
        // Balance the visible marks within their SwiftUI layout bounds.
        .offset(y: opticalOffset * scale)
        .padding(.horizontal, 3 * scale)
        .frame(maxWidth: .infinity, minHeight: 55 * scale, maxHeight: 55 * scale)
    }
}
