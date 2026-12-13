import CodexPaceCore
import SwiftUI

struct AllowanceDashboard: View {
    let snapshot: PaceSnapshot
    let history: WeeklyUsageHistory?
    @ObservedObject var model: PaceViewModel
    let scale: CGFloat
    let advance: () -> Void

    var body: some View {
        let gauges = AllowanceGaugeRow(snapshot: snapshot, model: model, scale: scale)
        let chart = AllowanceStepChart(
            series: AllowanceStepSeries(snapshot: snapshot, history: history, recent: model.recentAllowanceReadings),
            window: snapshot.weeklyWindow,
            reset: model.weeklyResetTarget?.date ?? snapshot.weeklyWindow.resetsAt,
            stoppingTime: model.plannedStoppingTime ?? snapshot.weeklyWindow.resetsAt,
            scale: scale
        )
        Button(action: advance) {
            VStack(spacing: PaceMenuLayout.creditChartGap * scale) {
                gauges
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
        .accessibilityValue("\(gauges.summary). \(chart.accessibilitySummary)"
                            + (history?.isPartial == true ? " Some local readings are unavailable." : ""))
        .accessibilityHint("Show remaining usage and time bars")
    }
}

struct AllowanceGaugeRow: View {
    let snapshot: PaceSnapshot
    @ObservedObject var model: PaceViewModel
    let scale: CGFloat

    var forecast: ActiveForecast? = nil
    var horizontal = false

    private var positionPoints: Double? {
        if let forecast { return forecast.position }
        return model.weeklyPositionPoints
    }

    private var timeLabel: String {
        if forecast?.hours.adaptive != nil { return "Target left" }
        return forecast == nil ? model.timeRemainingLabel : "Active time left"
    }
    private var timeWindow: UsageWindow { model.effectiveWeeklyWindow ?? snapshot.weeklyWindow }

    private var pace: (title: String, detail: String, position: Double?, color: Color) {
        if snapshot.weeklyWindow.usageRemainingPercent == 0 {
            let reset = model.weeklyResetTarget
            guard let reset, reset.date > model.now else {
                return ("Stopped", "Awaiting reset", 0, PaceColors.secondary)
            }
            let fields = model.remainingTimeFields(until: reset.date)
            let duration = if fields.days > 0 { "\(fields.days)d \(fields.hours)h" }
                else { DurationDisplay(fields: fields, omitSecondsWithHours: true).compactText }
            let label = reset.kind == .manualEstimate ? "Est. reset in" : "Resets in"
            return ("Stopped", "\(label) \(duration)", 0, PaceColors.secondary)
        }
        guard let position = positionPoints else {
            return (forecast?.remaining == 0 || model.plannedIdleSeconds > 0 && model.activeTimeRemainingSeconds == 0
                    ? "No active time" : "Pace unavailable", "", nil, PaceColors.secondary)
        }
        if position == 0 { return ("0%", "On pace", 0.5, PaceColors.secondary) }
        let ahead = position > 0
        let gap = position.formatted(.number.sign(strategy: .always()).precision(.fractionLength(0...1)))
        let label = forecast?.hours.adaptive != nil
            ? (ahead ? "Above target" : "Below target")
            : (ahead ? "Room to spend" : "Slow down")
        return (gap + "%", label,
                Self.needlePosition(for: position), ahead ? PaceColors.success : PaceColors.warning)
    }

    static func needlePosition(for points: Double) -> Double {
        // Give small gaps more travel while keeping ±25 points at the stops.
        let travel = asinh(points) / asinh(25.0)
        return min(1, max(0, (1 + travel) / 2))
    }

    private var timeText: String {
        if let forecast {
            let value = forecast.hours.percent(at: model.now)
            if forecast.hours.adaptive != nil {
                return value.formatted(.number.precision(.fractionLength(4)).locale(Locale(identifier: "en_US_POSIX"))) + "%"
            }
            return UsageWindow.formattedTimeRemainingPercent(value)
        }
        return model.allowanceTimeRemainingPercentageText(for: timeWindow)
    }

    var summary: String {
        let reading = pace
        let description = positionPoints.map { points in
            let direction = points > 0 ? "above" : "below"
            return points == 0 ? "On pace" :
                "\(abs(points).formatted()) percentage points \(direction) \(forecast?.hours.adaptive == nil ? "even pace" : "adaptive target"). \(reading.detail)"
        } ?? "\(reading.title). \(reading.detail)"
        return "\(snapshot.weeklyWindow.usageRemainingPercent.formatted()) percent usage left, "
            + "\(timeText) \(timeLabel), "
            + description
    }

    var body: some View {
        let reading = pace
        HStack(spacing: 0) {
            let usage = snapshot.weeklyWindow.usageRemainingPercent
            AllowanceGauge(value: usage.formatted(.number.precision(.fractionLength(0...1))) + "%",
                           label: "Usage left", style: .usage(usage), scale: scale)
            divider
            AllowanceGauge(value: timeText,
                           label: timeLabel,
                           style: .time(forecast?.hours.percent(at: model.now) ?? timeWindow.timeRemainingPercent(at: model.now)),
                           scale: scale, rollingWeek: forecast == nil ? model.rollingWeekWindow : nil,
                           rollingTarget: forecast?.hours.adaptive != nil ? forecast?.hours : nil,
                           liveClock: model.hasLiveClock)
            divider
            AllowanceGauge(value: reading.title, label: reading.position == nil || usage == 0 || reading.position == 0.5 ? reading.detail :
                            ((reading.position ?? 0) < 0.5 ? "Below " : "Above ") + (forecast?.hours.adaptive == nil ? "pace" : "target"),
                           style: .pace(reading.position, reading.color),
                           scale: scale)
        }
        .environment(\.horizontalDials, horizontal)
        .padding(.vertical, 3 * scale)
        .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 8 * scale))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Allowance gauges")
        .accessibilityValue(summary)
    }

    private var divider: some View {
        Rectangle().fill(PaceColors.secondary.opacity(0.18))
            .frame(width: scale, height: 51 * scale)
            .accessibilityHidden(true)
    }
}

private extension EnvironmentValues {
    @Entry var horizontalDials = false
}

private struct AllowanceGauge: View {
    @Environment(\.horizontalDials) private var horizontal
    enum Style {
        case usage(Double)
        case time(Double)
        case pace(Double?, Color)

        var position: Double? {
            switch self {
            case let .usage(value), let .time(value): min(1, max(0, value / 100))
            case let .pace(position, _): position
            }
        }

        var labelColor: Color {
            switch self {
            case .usage: PaceColors.usage
            case .time: PaceColors.time
            case let .pace(_, color): color
            }
        }
    }

    let value: String
    let label: String
    let style: Style
    let scale: CGFloat
    var rollingWeek: UsageWindow? = nil
    var rollingTarget: ActiveHours? = nil
    var liveClock = false

    var body: some View {
        let layout = horizontal ? AnyLayout(HStackLayout(spacing: 4 * scale))
                                : AnyLayout(VStackLayout(spacing: 2 * scale))
        layout {
            Canvas { context, size in
                let radius = size.height - 7 * scale
                let center = CGPoint(x: size.width / 2, y: size.height - 3 * scale)
                func point(_ fraction: Double, radius: CGFloat) -> CGPoint {
                    let angle = (.pi * (1 + fraction))
                    return CGPoint(x: center.x + radius * cos(angle), y: center.y + radius * sin(angle))
                }
                let arc = Path {
                    $0.addArc(center: center, radius: radius, startAngle: .degrees(180),
                              endAngle: .degrees(360), clockwise: false)
                }
                context.stroke(arc, with: .linearGradient(PaceColors.dialGradient,
                    startPoint: point(1, radius: radius), endPoint: point(0, radius: radius)),
                    style: StrokeStyle(lineWidth: 2.5 * scale, lineCap: .round))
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
            .frame(width: horizontal ? 68 * scale : nil, height: (horizontal ? 39 : 29) * scale)
            .accessibilityHidden(true)
            VStack(spacing: 2 * scale) {
                RollingWeekPercentage(value: value, window: rollingWeek,
                                      fontSize: (horizontal && (rollingWeek != nil || rollingTarget != nil) ? 13 : 17) * scale,
                                      target: liveClock ? rollingTarget : nil)
                    .frame(height: 20 * scale)
                Text(label.isEmpty ? " " : label)
                    .font(.system(size: (horizontal ? 9 : 10) * scale, weight: .medium).monospacedDigit())
                    .foregroundStyle(style.labelColor)
                    .frame(height: 12 * scale)
            }
            .frame(maxWidth: .infinity)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .padding(.horizontal, 3 * scale)
        .frame(maxWidth: .infinity, minHeight: horizontal ? 51 * scale : nil)
    }
}
