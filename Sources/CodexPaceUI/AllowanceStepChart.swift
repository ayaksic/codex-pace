import CodexPaceCore
import SwiftUI

struct AllowanceStepSeries {
    let readings: [WeeklyUsageReading]
    let latest: WeeklyUsageReading

    init(snapshot: PaceSnapshot, history: WeeklyUsageHistory?, recent: [WeeklyUsageReading]) {
        let window = snapshot.weeklyWindow
        latest = WeeklyUsageReading(date: snapshot.fetchedAt, remainingPercent: window.usageRemainingPercent,
                                    resetsAt: window.resetsAt)
        func belongsToWindow(_ reading: WeeklyUsageReading) -> Bool {
            reading.matches(window: window) && reading.date >= window.startedAt &&
                reading.date < snapshot.fetchedAt && (0...100).contains(reading.remainingPercent)
        }

        let local = Dictionary(grouping: (history?.readings ?? []).filter(belongsToWindow), by: \.date)
        var candidates = local.compactMapValues { group -> WeeklyUsageReading? in
            // An exact timestamp with conflicting logged values has no reliable ordering.
            guard let reading = group.first, group.allSatisfy({ $0.remainingPercent == reading.remainingPercent })
            else { return nil }
            return reading
        }
        for reading in recent where belongsToWindow(reading) {
            candidates[reading.date] = reading
        }
        readings = candidates.values.sorted { $0.date < $1.date } + [latest]
    }
}

struct AllowanceStepChart: View {
    let series: AllowanceStepSeries
    let window: UsageWindow
    let reset: Date
    let stoppingTime: Date
    let scale: CGFloat

    var accessibilitySummary: String {
        let count = series.readings.count
        let history = count > 1 ? "\(count) allowance readings." : "Only the latest allowance reading is available."
        let change = (series.readings.first?.remainingPercent ?? series.latest.remainingPercent) - series.latest.remainingPercent
        let trend = count > 1 ? " Change in usage \(change.formatted()) points." : ""
        return "\(history)\(trend) Dashed line shows even pace. Latest reading \(series.latest.date.formatted(.dateTime.month().day().hour().minute()))."
    }

    var body: some View {
        Canvas { context, size in
            let style = Font.system(size: 9 * scale)
            let plot = CGRect(x: 29 * scale, y: 6 * scale,
                              width: size.width - 36 * scale, height: 23 * scale)
            let start = min(window.startedAt, series.latest.date)
            let end = max(reset, series.latest.date)
            let span = max(1, end.timeIntervalSince(start))
            func x(_ date: Date) -> CGFloat {
                plot.minX + min(1, max(0, date.timeIntervalSince(start) / span)) * plot.width
            }
            func y(_ percent: Double) -> CGFloat { plot.maxY - percent / 100 * plot.height }
            func label(_ text: String, _ point: CGPoint, anchor: UnitPoint) {
                context.draw(Text(text).font(style).foregroundColor(.secondary), at: point, anchor: anchor)
            }
            let axes = Path {
                $0.move(to: CGPoint(x: plot.minX, y: plot.minY))
                $0.addLine(to: CGPoint(x: plot.minX, y: plot.maxY))
                $0.addLine(to: CGPoint(x: plot.maxX, y: plot.maxY))
            }
            context.stroke(axes, with: .color(.secondary.opacity(0.55)), lineWidth: 0.75 * scale)
            label("100%", CGPoint(x: plot.minX - 4 * scale, y: plot.minY), anchor: .trailing)
            label("0%", CGPoint(x: plot.minX - 4 * scale, y: plot.maxY), anchor: .trailing)
            let reference = Path {
                $0.move(to: CGPoint(x: x(window.startedAt), y: y(window.evenPacePercent(at: window.startedAt,
                                                                                      stoppingAt: stoppingTime))))
                $0.addLine(to: CGPoint(x: x(max(window.startedAt, stoppingTime)), y: y(0)))
                if stoppingTime < reset {
                    $0.addLine(to: CGPoint(x: x(reset), y: y(0)))
                }
            }
            let dashed = StrokeStyle(lineWidth: scale, dash: [3 * scale, 2 * scale])
            context.stroke(reference, with: .color(.secondary.opacity(0.8)), style: dashed)
            let readings = series.readings
            let steps = Path { path in
                guard let first = readings.first else { return }
                path.move(to: CGPoint(x: x(first.date), y: y(first.remainingPercent)))
                for (previous, current) in zip(readings, readings.dropFirst()) {
                    path.addLine(to: CGPoint(x: x(current.date), y: y(previous.remainingPercent)))
                    path.addLine(to: CGPoint(x: x(current.date), y: y(current.remainingPercent)))
                }
            }
            context.stroke(steps, with: .color(PaceColors.usage),
                           style: StrokeStyle(lineWidth: 1.75 * scale, lineCap: .round, lineJoin: .round))
            let latestX = x(series.latest.date)
            let endpoint = CGRect(x: latestX - 2.5 * scale, y: y(series.latest.remainingPercent) - 2.5 * scale,
                                  width: 5 * scale, height: 5 * scale)
            context.fill(Path(ellipseIn: endpoint), with: .color(PaceColors.usage))

            for day in WeeklyHistoryChart.dayTicks(from: start, through: end, calendar: .current) {
                let position = x(day.date)
                let tick = Path {
                    $0.move(to: CGPoint(x: position, y: plot.maxY))
                    $0.addLine(to: CGPoint(x: position, y: plot.maxY + 3 * scale))
                }
                context.stroke(tick, with: .color(.secondary), lineWidth: scale)
                if day.isLabeled {
                    let date = day.date.formatted(.dateTime.month(.abbreviated).day())
                    let text = context.resolve(Text(date).font(style).foregroundColor(.secondary))
                    let width = text.measure(in: size).width
                    let left = min(size.width - width, max(0, position - width / 2))
                    context.draw(text, at: CGPoint(x: left, y: plot.maxY + 4 * scale), anchor: .topLeading)
                }
            }
        }
        .frame(height: 45 * scale)
        .accessibilityHidden(true)
    }
}
