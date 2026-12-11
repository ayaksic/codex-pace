import CodexPaceCore
import SwiftUI

struct AllowanceDashboard: View {
    let snapshot: PaceSnapshot
    let history: WeeklyUsageHistory?
    let model: PaceViewModel
    let scale: CGFloat
    let advance: () -> Void

    private var timeWindow: UsageWindow { model.effectiveWeeklyWindow ?? snapshot.weeklyWindow }

    private var pace: (title: String, detail: String, position: Double?, color: Color) {
        if snapshot.weeklyWindow.usageRemainingPercent == 0 {
            let reset = model.weeklyResetTarget
            guard let reset, reset.date > model.now else {
                return ("Stopped", "Awaiting reset", nil, PaceColors.secondary)
            }
            let fields = model.remainingTimeFields(until: reset.date)
            let duration = if fields.days > 0 { "\(fields.days)d \(fields.hours)h" }
                else { DurationDisplay(fields: fields, omitSecondsWithHours: true).compactText }
            let label = reset.kind == .manualEstimate ? "Est. reset in" : "Resets in"
            return ("Stopped", "\(label) \(duration)", nil, PaceColors.secondary)
        }
        guard let position = model.weeklyPositionPoints else {
            return (model.plannedIdleSeconds > 0 && model.activeTimeRemainingSeconds == 0
                    ? "No active time" : "Pace unavailable", "", nil, PaceColors.secondary)
        }
        if position == 0 { return ("On pace", "Even pace", 0.5, PaceColors.secondary) }
        let ahead = position > 0
        let gap = abs(position).formatted(.number.precision(.fractionLength(0...1)))
        // The midpoint is even pace. A 25-point gap in either direction reaches the end.
        let needle = min(1, max(0, 0.5 - position / 50))
        return (ahead ? "Room to spend" : "Below even pace",
                "\(gap) pp \(ahead ? "above" : "below") even pace", needle,
                ahead ? PaceColors.success : PaceColors.warning)
    }

    var body: some View {
        let reading = pace
        let timeText = model.allowanceTimeRemainingPercentageText(for: timeWindow)
        let chart = AllowanceStepChart(
            series: AllowanceStepSeries(snapshot: snapshot, history: history, recent: model.recentAllowanceReadings),
            window: snapshot.weeklyWindow,
            reset: model.weeklyResetTarget?.date ?? snapshot.weeklyWindow.resetsAt,
            stoppingTime: model.plannedStoppingTime ?? snapshot.weeklyWindow.resetsAt,
            scale: scale
        )
        Button(action: advance) {
            VStack(spacing: PaceMenuLayout.creditChartGap * scale) {
                HStack(spacing: 0) {
                    let usage = snapshot.weeklyWindow.usageRemainingPercent
                    AllowanceGauge(value: usage.formatted(.number.precision(.fractionLength(0...1))) + "%",
                                   label: "Usage left", style: .level(usage, PaceColors.usage), scale: scale)
                    divider
                    AllowanceGauge(value: timeText,
                                   label: model.timeRemainingLabel,
                                   style: .level(timeWindow.timeRemainingPercent(at: model.now), PaceColors.time),
                                   scale: scale)
                    divider
                    AllowanceGauge(value: reading.title, label: reading.detail,
                                   style: usage == 0 ? .level(0, reading.color) : .pace(reading.position, reading.color),
                                   scale: scale)
                }
                .padding(.vertical, 3 * scale)
                .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 8 * scale))
                chart.padding(.horizontal, PaceMenuLayout.barInset * scale)
                if history?.isPartial == true {
                    Text("Some local readings are unavailable.")
                        .font(.system(size: 10 * scale))
                        .foregroundStyle(.secondary)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Show remaining usage and time bars")
        .accessibilityLabel("Allowance gauges")
        .accessibilityValue("\(snapshot.weeklyWindow.usageRemainingPercent.formatted()) percent usage left, "
                            + "\(timeText) \(model.timeRemainingLabel), "
                            + "\(reading.title). \(reading.detail). \(chart.accessibilitySummary)"
                            + (history?.isPartial == true ? " Some local readings are unavailable." : ""))
        .accessibilityHint("Show remaining usage and time bars")
    }

    private var divider: some View {
        Rectangle().fill(PaceColors.secondary.opacity(0.18))
            .frame(width: scale, height: 51 * scale)
            .accessibilityHidden(true)
    }
}

private struct AllowanceGauge: View {
    enum Style {
        case level(Double, Color)
        case pace(Double?, Color)

        var position: Double? {
            switch self {
            case let .level(value, _): min(1, max(0, value / 100))
            case let .pace(position, _): position
            }
        }

        var labelColor: Color {
            switch self {
            case let .level(_, color), let .pace(_, color): color
            }
        }
    }

    let value: String
    let label: String
    let style: Style
    let scale: CGFloat

    var body: some View {
        VStack(spacing: 2 * scale) {
            Canvas { context, size in
                let radius = size.height - 7 * scale
                let center = CGPoint(x: size.width / 2, y: size.height - 3 * scale)
                func point(_ fraction: Double, radius: CGFloat) -> CGPoint {
                    let angle = (.pi * (1 + fraction))
                    return CGPoint(x: center.x + radius * cos(angle), y: center.y + radius * sin(angle))
                }
                func arc(through fraction: Double) -> Path {
                    Path { $0.addArc(center: center, radius: radius, startAngle: .degrees(180),
                                     endAngle: .degrees(180 + 180 * fraction), clockwise: false) }
                }
                let stroke = StrokeStyle(lineWidth: 2.5 * scale, lineCap: .round)
                context.stroke(arc(through: 1), with: .color(.secondary.opacity(0.4)), style: stroke)
                switch style {
                case let .level(value, color):
                    if value > 0 {
                        context.stroke(arc(through: value / 100), with: .color(color), style: stroke)
                    } else {
                        let start = point(0, radius: radius)
                        let dot = CGRect(x: start.x - 1.25 * scale, y: start.y - 1.25 * scale,
                                         width: 2.5 * scale, height: 2.5 * scale)
                        context.fill(Path(ellipseIn: dot), with: .color(color))
                    }
                case .pace(.some, _):
                    let gradient = Gradient(colors: [PaceColors.success, PaceColors.secondary, PaceColors.warning])
                    context.stroke(arc(through: 1),
                                   with: .linearGradient(gradient, startPoint: point(0, radius: radius),
                                                         endPoint: point(1, radius: radius)), style: stroke)
                case .pace(nil, _):
                    break
                }
                for tick in 0...6 {
                    let fraction = Double(tick) / 6
                    let mark = Path {
                        $0.move(to: point(fraction, radius: radius - 4 * scale))
                        $0.addLine(to: point(fraction, radius: radius - (tick == 3 ? 8 : 7) * scale))
                    }
                    context.stroke(mark, with: .color(.secondary), lineWidth: scale)
                }
                if let position = style.position {
                    let needle = Path {
                        $0.move(to: center)
                        $0.addLine(to: point(position, radius: radius - 3 * scale))
                    }
                    context.stroke(needle, with: .color(.primary), style: StrokeStyle(lineWidth: 2 * scale, lineCap: .round))
                }
                let hub = CGRect(x: center.x - 3 * scale, y: center.y - 3 * scale,
                                 width: 6 * scale, height: 6 * scale)
                context.fill(Path(ellipseIn: hub), with: .color(style.labelColor))
            }
            .frame(height: 29 * scale)
            .accessibilityHidden(true)
            Text(value)
                .font(.system(size: 17 * scale, weight: .semibold).monospacedDigit())
                .frame(height: 20 * scale)
            Text(label.isEmpty ? " " : label)
                .font(.system(size: 10 * scale, weight: .medium).monospacedDigit())
                .foregroundStyle(style.labelColor)
                .frame(height: 12 * scale)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .padding(.horizontal, 3 * scale)
        .frame(maxWidth: .infinity)
    }
}
