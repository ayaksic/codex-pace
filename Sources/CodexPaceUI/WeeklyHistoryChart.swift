import CodexPaceCore
import SwiftUI

public enum PaceComparisonMode {
    case bars, timeline, history, upcomingDates

    var next: Self {
        switch self {
        case .bars: .timeline
        case .timeline: .history
        case .history: .upcomingDates
        case .upcomingDates: .bars
        }
    }
}

struct WeeklyHistoryChart: View {
    let history: WeeklyUsageHistory?
    let snapshot: PaceSnapshot
    let reference: UsageWindow
    let scale: CGFloat

    private var end: Date { max(reference.resetsAt, snapshot.fetchedAt) }
    private var start: Date { end.addingTimeInterval(-Double(reference.durationMinutes) * 60) }
    private var readings: [WeeklyUsageReading] {
        let interval = start...end
        return history?.readings.filter { interval.contains($0.date) } ?? []
    }

    var body: some View {
        let points = readings
        let start = self.start
        VStack(alignment: .leading, spacing: PaceMenuLayout.pairGap * scale) {
            HStack(spacing: 9 * scale) {
                Text("History").fontWeight(.semibold)
                Label("Other windows", systemImage: "square.fill").foregroundStyle(PaceColors.secondary)
                Label("Current", systemImage: "circle.fill").foregroundStyle(PaceColors.usage)
                Label("Even pace", systemImage: "line.diagonal").foregroundStyle(PaceColors.time)
            }
            Canvas { context, size in
                let chart = CGRect(x: 27 * scale, y: 12 * scale,
                    width: size.width - 58 * scale, height: size.height - 27 * scale)
                let duration = max(1, end.timeIntervalSince(start))
                func x(_ date: Date) -> CGFloat {
                    chart.minX + date.timeIntervalSince(start) / duration * chart.width
                }
                func y(_ value: Double) -> CGFloat { chart.maxY - value / 100 * chart.height }
                func line(_ a: CGPoint, _ b: CGPoint, _ color: Color, dashed: Bool = false) {
                    var path = Path()
                    path.move(to: a)
                    path.addLine(to: b)
                    context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: scale,
                        dash: dashed ? [3 * scale, 2 * scale] : []))
                }
                func label(_ text: String, _ point: CGPoint, anchor: UnitPoint, color: Color = .secondary) {
                    context.draw(Text(text).font(.system(size: 10 * scale)).foregroundColor(color),
                                 at: point, anchor: anchor)
                }
                for value in [0.0, 50, 100] {
                    line(CGPoint(x: chart.minX, y: y(value)), CGPoint(x: chart.maxX, y: y(value)), .secondary.opacity(0.25))
                    label("\(Int(value))%", CGPoint(x: chart.minX - 3 * scale, y: y(value)), anchor: .trailing)
                }
                for fraction in [0.0, 0.5, 1] {
                    let date = start.addingTimeInterval(fraction * duration)
                    label(date.formatted(.dateTime.month(.abbreviated).day()), CGPoint(x: x(date), y: chart.maxY + 4 * scale),
                          anchor: fraction == 0 ? .topLeading : fraction == 1 ? .topTrailing : .top)
                }
                let baselineEnd = min(end, max(start, reference.resetsAt))
                line(CGPoint(x: chart.minX, y: y(reference.timeRemainingPercent(at: start))),
                     CGPoint(x: x(baselineEnd), y: y(0)), PaceColors.time, dashed: true)
                if baselineEnd < end {
                    line(CGPoint(x: x(baselineEnd), y: y(0)), CGPoint(x: chart.maxX, y: y(0)), PaceColors.time, dashed: true)
                }
                var current = Path()
                var other = Path()
                var firstCurrent: Date?
                var lastOther: Date?
                for point in points {
                    let rect = CGRect(x: x(point.date) - scale, y: y(point.remainingPercent) - scale,
                                      width: 2 * scale, height: 2 * scale)
                    if point.matches(window: snapshot.weeklyWindow) {
                        current.addEllipse(in: rect)
                        firstCurrent = firstCurrent ?? point.date
                    } else {
                        lastOther = point.date
                        other.addRect(rect)
                    }
                }
                // Interleaved local windows do not establish a reset boundary.
                if let firstCurrent, let lastOther, lastOther < firstCurrent {
                    let marker = x(firstCurrent)
                    line(CGPoint(x: marker, y: chart.minY), CGPoint(x: marker, y: chart.maxY), .secondary.opacity(0.6), dashed: true)
                    label("Window change", CGPoint(x: min(chart.maxX - 38 * scale, max(chart.minX + 38 * scale, marker)),
                                                    y: chart.minY - scale), anchor: .bottom)
                }
                context.fill(other, with: .color(PaceColors.secondary))
                context.fill(current, with: .color(PaceColors.usage))
                if snapshot.fetchedAt >= start {
                    let percent = snapshot.weeklyWindow.usageRemainingPercent
                    let evenPace = reference.timeRemainingPercent(at: snapshot.fetchedAt)
                    let referencePoint = CGRect(x: x(snapshot.fetchedAt) - 2 * scale, y: y(evenPace) - 2 * scale,
                                                width: 4 * scale, height: 4 * scale)
                    context.fill(Path(ellipseIn: referencePoint), with: .color(PaceColors.time))
                    if abs(y(evenPace) - y(percent)) >= 12 * scale {
                        label(evenPace.formatted(.number.precision(.fractionLength(0...1))) + "%",
                              CGPoint(x: chart.maxX + 3 * scale, y: y(evenPace)),
                              anchor: .leading, color: PaceColors.time)
                    }
                    let endpoint = CGRect(x: x(snapshot.fetchedAt) - 2.5 * scale, y: y(percent) - 2.5 * scale,
                                          width: 5 * scale, height: 5 * scale)
                    context.fill(Path(ellipseIn: endpoint), with: .color(PaceColors.usage))
                    label("\(Int(percent.rounded()))%", CGPoint(x: chart.maxX + 3 * scale, y: y(percent)),
                          anchor: .leading, color: PaceColors.usage)
                }
            }
            .frame(height: 90 * scale)
            if let message = status(hasReadings: !points.isEmpty) {
                Text(message).foregroundStyle(.secondary)
            }
        }
        .font(.system(size: 10 * scale))
    }

    private func status(hasReadings: Bool) -> String? {
        guard let history else { return "Loading local readings…" }
        if history.isPartial { return "Some local session logs could not be read." }
        return hasReadings ? nil : "No local history in this interval."
    }

    var accessibilitySummary: String {
        let points = readings
        let summary = status(hasReadings: !points.isEmpty) ?? "\(points.count) local readings."
        return "\(summary) \(Int(snapshot.weeklyWindow.usageRemainingPercent.rounded()))% remaining at the latest refresh."
    }
}
