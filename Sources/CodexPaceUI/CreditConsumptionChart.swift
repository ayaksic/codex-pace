import SwiftUI

struct CreditConsumptionChart: View {
    @State private var hoverPosition: CGFloat?
    let history: CreditConsumptionHistory
    let scale: CGFloat
    let advance: () -> Void

    private var labelRowHeight: CGFloat { 10 * scale }

    private var hoveredMeasurement: CreditConsumptionHistory.Measurement? {
        guard let hoverPosition else { return nil }
        let date = history.start.addingTimeInterval(hoverPosition * RecentCreditConsumption.lookback)
        if date == history.anchor { return history.latest }
        return history.measurements.first { $0.start <= date && date < $0.end }
    }

    private var reading: String {
        let measurement = hoverPosition == nil ? history.latest : hoveredMeasurement
        guard let measurement else { return "No balance measurement" }
        let duration = Duration.seconds(Int(measurement.duration.rounded()))
            .formatted(.units(allowed: [.minutes, .seconds], width: .abbreviated))
        let amount = "\(measurement.amount.formatted()) credits"
        return measurement.spansGap ? "\(amount) over \(duration) · Poll gap" : "\(amount) in \(duration)"
    }

    var body: some View {
        Button(action: advance) {
            VStack(spacing: 2 * scale) {
                GeometryReader { geometry in
                    bars
                        .contentShape(Rectangle())
                        .onContinuousHover { phase in
                            switch phase {
                            case .active(let point):
                                let width = geometry.size.width
                                guard width > 0 else { return }
                                hoverPosition = min(1, max(0, point.x / width))
                            case .ended:
                                hoverPosition = nil
                            }
                        }
                }
                .frame(height: 32 * scale)
                HStack {
                    Text("10m ago")
                    Spacer()
                    Text("Latest")
                }
                .frame(height: labelRowHeight)
                .overlay {
                    Text(reading)
                        .font(.system(size: 8 * scale, weight: .medium).monospacedDigit())
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .padding(.horizontal, 5 * scale)
                        .frame(height: labelRowHeight)
                        .background(.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 4 * scale))
                        .allowsHitTesting(false)
                }
            }
            .font(.system(size: 5.5 * scale))
            .foregroundStyle(.secondary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Show allowance gauges")
        .accessibilityLabel("Credit consumption")
        .accessibilityValue(reading)
        .accessibilityHint("Show allowance gauges")
    }

    private var bars: some View {
        Canvas { context, size in
            let maximum = history.measurements.map(\.amount).max().map { NSDecimalNumber(decimal: $0).doubleValue } ?? 0
            func column(for measurement: CreditConsumptionHistory.Measurement) -> CGRect {
                let pointsPerSecond = size.width / RecentCreditConsumption.lookback
                let left = max(0, measurement.start.timeIntervalSince(history.start)) * pointsPerSecond
                let right = measurement.end.timeIntervalSince(history.start) * pointsPerSecond
                return CGRect(x: left, y: 0, width: right - left, height: size.height)
            }
            let baseline = CGRect(x: 0, y: size.height - scale, width: size.width, height: scale)
            context.fill(Path(baseline), with: .color(.secondary.opacity(0.22)))
            if let hoveredMeasurement {
                let column = column(for: hoveredMeasurement)
                context.fill(Path(roundedRect: column, cornerRadius: scale), with: .color(.primary.opacity(0.13)))
            }
            for measurement in history.measurements {
                let column = column(for: measurement)
                let amount = NSDecimalNumber(decimal: measurement.amount).doubleValue
                let height = maximum > 0 ? max(scale, size.height * amount / maximum) : scale
                let gap = min(2 * scale, column.width / 3)
                let rect = CGRect(x: column.minX + gap / 2, y: size.height - height,
                                  width: column.width - gap, height: height)
                let color = measurement.spansGap ? Color.orange : amount > 0 ? PaceColors.usage : .secondary.opacity(0.65)
                context.fill(Path(roundedRect: rect, cornerRadius: min(scale, height / 2)), with: .color(color))
            }
        }
    }
}
