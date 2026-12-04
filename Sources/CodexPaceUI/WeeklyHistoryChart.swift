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
    let stoppingTime: Date
    let now: Date
    let scale: CGFloat
    let hourlyRates: PaceHourlyRates?

    func evenPacePercent(at date: Date) -> Double {
        snapshot.weeklyWindow.evenPacePercent(at: date, stoppingAt: stoppingTime)
    }

    private var evenPaceText: String {
        UsageWindow.formattedTimeRemainingPercent(evenPacePercent(at: now))
    }

    private var end: Date { max(stoppingTime, snapshot.fetchedAt, now) }
    private var start: Date {
        let fullWeekStart = end.addingTimeInterval(-Double(snapshot.weeklyWindow.durationMinutes) * 60)
        return min(fullWeekStart, history?.readings.first?.date ?? end, snapshot.weeklyWindow.startedAt)
    }
    private var readings: [WeeklyUsageReading] {
        let interval = start...end
        return history?.readings.filter { interval.contains($0.date) } ?? []
    }

    static func dayTicks(from start: Date, through end: Date, calendar: Calendar) -> [(date: Date, isLabeled: Bool)] {
        var days: [Date] = []
        var day = calendar.startOfDay(for: start)
        while day <= end {
            if day >= start { days.append(day) }
            guard let nextDay = calendar.dateInterval(of: .day, for: day)?.end else { break }
            day = nextDay
        }
        return days.enumerated().map { index, date in
            (date, index == 0 || index == days.count / 2 || index == days.count - 1)
        }
    }

    var body: some View {
        let points = readings
        let start = self.start
        let windowStart = snapshot.weeklyWindow.startedAt
        VStack(alignment: .leading, spacing: PaceMenuLayout.pairGap * scale) {
            legend
            Canvas { context, size in
                let tickFont = Font.system(size: 10 * scale)
                let widestTick = context.resolve(Text("100%").font(tickFont))
                let tickWidth = widestTick.measure(in: CGSize(width: CGFloat.infinity, height: CGFloat.infinity)).width
                let leftInset = ceil(tickWidth) + 5 * scale
                let chart = CGRect(x: leftInset, y: 12 * scale,
                    width: size.width - leftInset - 39 * scale, height: size.height - 27 * scale)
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
                    context.draw(Text(text).font(tickFont).foregroundColor(color),
                                 at: point, anchor: anchor)
                }
                for value in [0.0, 50, 100] {
                    line(CGPoint(x: chart.minX, y: y(value)), CGPoint(x: chart.maxX, y: y(value)), .secondary.opacity(0.25))
                    label("\(Int(value))%", CGPoint(x: chart.minX - 3 * scale, y: y(value)), anchor: .trailing)
                }
                for day in Self.dayTicks(from: start, through: end, calendar: .current) {
                    let tick = x(day.date)
                    line(CGPoint(x: tick, y: chart.maxY), CGPoint(x: tick, y: chart.maxY + 3 * scale),
                         .secondary.opacity(0.6))
                    if day.isLabeled {
                        label(day.date.formatted(.dateTime.month(.abbreviated).day()),
                              CGPoint(x: tick, y: chart.maxY + 4 * scale), anchor: .top)
                    }
                }
                if windowStart <= end {
                    let marker = x(windowStart)
                    let deadline = max(windowStart, stoppingTime)
                    line(CGPoint(x: marker, y: y(evenPacePercent(at: windowStart))),
                         CGPoint(x: x(deadline), y: y(0)), PaceColors.time, dashed: true)
                    if deadline < end {
                        line(CGPoint(x: x(deadline), y: y(0)), CGPoint(x: x(end), y: y(0)),
                             PaceColors.time, dashed: true)
                    }
                    if marker > chart.minX + 3 * scale {
                        line(CGPoint(x: marker, y: chart.minY), CGPoint(x: marker, y: chart.maxY),
                             .secondary.opacity(0.6), dashed: true)
                    }
                }
                var current = Path()
                var other = Path()
                for point in points {
                    let rect = CGRect(x: x(point.date) - scale, y: y(point.remainingPercent) - scale,
                                      width: 2 * scale, height: 2 * scale)
                    if point.matches(window: snapshot.weeklyWindow) {
                        current.addEllipse(in: rect)
                    } else {
                        other.addRect(rect)
                    }
                }
                context.fill(other, with: .color(PaceColors.secondary))
                context.fill(current, with: .color(PaceColors.usage))
                if snapshot.fetchedAt >= start {
                    let percent = snapshot.weeklyWindow.usageRemainingPercent
                    if now >= windowStart {
                        let evenPace = evenPacePercent(at: now)
                        let referencePoint = CGRect(x: x(now) - 2 * scale, y: y(evenPace) - 2 * scale,
                                                    width: 4 * scale, height: 4 * scale)
                        context.fill(Path(ellipseIn: referencePoint), with: .color(PaceColors.time))
                        if abs(y(evenPace) - y(percent)) >= 12 * scale {
                            label(evenPaceText,
                                  CGPoint(x: chart.maxX + 3 * scale, y: y(evenPace)),
                                  anchor: .leading, color: PaceColors.time)
                        }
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

    private func legendKey(_ title: String, symbol: String, color: Color) -> some View {
        HStack(spacing: 2 * scale) {
            Image(systemName: symbol)
            Text(title)
        }
        .foregroundStyle(color)
    }

    private var legendKeys: some View {
        HStack(spacing: 5 * scale) {
            Text("History").fontWeight(.semibold)
            legendKey("Previous", symbol: "square.fill", color: PaceColors.secondary)
            legendKey("Current", symbol: "circle.fill", color: PaceColors.usage)
            legendKey("Even pace \(evenPaceText)", symbol: "line.diagonal", color: PaceColors.time)
        }
    }

    @ViewBuilder private var legend: some View {
        if let hourlyRates {
            let rates = HStack(spacing: 6 * scale) {
                Text("Recent \(hourlyRates.recentPercent)/h")
                Text("Remaining \(hourlyRates.remainingPercent)/h")
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6 * scale) {
                    legendKeys
                    rates
                }
                VStack(alignment: .leading, spacing: PaceMenuLayout.pairGap * scale) {
                    legendKeys
                    rates
                }
            }
        } else {
            legendKeys
        }
    }

    private func status(hasReadings: Bool) -> String? {
        guard let history else { return "Loading local readings…" }
        if history.isPartial { return "Some local session logs could not be read." }
        return hasReadings ? nil : "No local history in this interval."
    }

    var accessibilitySummary: String {
        let points = readings
        let summary = status(hasReadings: !points.isEmpty) ?? "\(points.count) local readings."
        var description = "\(summary) \(Int(snapshot.weeklyWindow.usageRemainingPercent.rounded()))% remaining at the latest refresh."
        if now >= snapshot.weeklyWindow.startedAt {
            description += " Even pace: \(evenPaceText)."
        }
        if let hourlyRates { description += " " + hourlyRates.summary }
        return description
    }
}
