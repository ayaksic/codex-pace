import CodexPaceCore
import SwiftUI

public enum PaceComparisonMode {
    case bars, timeline, history, upcomingDates

    var showsProjectionRows: Bool { self == .bars || self == .timeline }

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
    var runoutAt: Date?
    var stopUntil: Date?

    private var projections: [HistoryProjection] {
        [runoutAt.map { HistoryProjection(kind: .runout, date: $0) },
         stopUntil.map { HistoryProjection(kind: .stop, date: $0) }].compactMap { $0 }
    }

    func evenPacePercent(at date: Date) -> Double {
        snapshot.weeklyWindow.evenPacePercent(at: date, stoppingAt: stoppingTime)
    }

    private var evenPaceText: String {
        UsageWindow.formattedTimeRemainingPercent(evenPacePercent(at: now))
    }

    private var end: Date {
        max(stoppingTime, snapshot.fetchedAt, now, runoutAt ?? stoppingTime)
    }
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
        let duration = max(1, end.timeIntervalSince(start))
        let windowStart = snapshot.weeklyWindow.startedAt
        VStack(alignment: .leading, spacing: PaceMenuLayout.pairGap * scale) {
            legend.zIndex(1)
            Canvas { context, size in
                let tickFont = Font.system(size: 10 * scale)
                let chart = plotBounds(in: context, size: size)
                let x = { (date: Date) in chart.minX + date.timeIntervalSince(start) / duration * chart.width }
                let y = { (value: Double) in chart.maxY - value / 100 * chart.height }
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
                    let tracks = projectionTracks(in: chart, start: start, duration: duration)
                    for track in tracks {
                        line(track.origin, track.bend, PaceColors.usage, dashed: true)
                        if track.bend != track.endpoint {
                            line(track.bend, track.endpoint, PaceColors.time, dashed: true)
                        }
                        let radius = 2 * scale
                        let dot = Path(ellipseIn: CGRect(x: track.endpoint.x - radius, y: track.endpoint.y - radius,
                                                        width: 2 * radius, height: 2 * radius))
                        context.fill(dot, with: .color(PaceColors.usage))
                        if track.projection.kind == .stop {
                            context.stroke(dot, with: .color(PaceColors.time), lineWidth: scale)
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
            .overlay {
                if !projections.isEmpty {
                    HistoryHoverLayer { context, size, point in
                        let chart = plotBounds(in: context, size: size)
                        let tracks = projectionTracks(in: chart, start: start, duration: duration)
                        let hits = HistoryProjectionTrack.hovered(at: point, tracks: tracks, scale: scale)
                        if !hits.isEmpty { drawHover(hits, at: point, in: chart, context: context) }
                    }
                }
            }
            if let message = status(hasReadings: !points.isEmpty) {
                Text(message).foregroundStyle(.secondary)
            }
        }
        .font(.system(size: 10 * scale))
    }

    private func plotBounds(in context: GraphicsContext, size: CGSize) -> CGRect {
        let tick = context.resolve(Text("100%").font(.system(size: 10 * scale)))
        let tickWidth = tick.measure(in: CGSize(width: CGFloat.infinity, height: CGFloat.infinity)).width
        let left = ceil(tickWidth) + 5 * scale
        return CGRect(x: left, y: 12 * scale, width: size.width - left - 39 * scale, height: size.height - 27 * scale)
    }

    private func projectionTracks(in chart: CGRect, start: Date, duration: TimeInterval) -> [HistoryProjectionTrack] {
        func point(_ date: Date, _ percent: Double) -> CGPoint {
            CGPoint(x: chart.minX + date.timeIntervalSince(start) / duration * chart.width,
                    y: chart.maxY - percent / 100 * chart.height)
        }
        let origin = point(snapshot.fetchedAt, snapshot.weeklyWindow.usageRemainingPercent)
        return projections.map { projection in
            let percent = projection.kind == .runout ? 0 : evenPacePercent(at: projection.date)
            return HistoryProjectionTrack(projection: projection, origin: origin, endpoint: point(projection.date, percent))
        }
    }

    private func drawHover(_ projections: [HistoryProjection], at pointer: CGPoint, in chart: CGRect,
                           context: GraphicsContext) {
        let text = projections.map { $0.description(at: now) }.joined(separator: "\n")
        let label = context.resolve(Text(text).font(.system(size: 10 * scale)).foregroundColor(.primary))
        let size = label.measure(in: CGSize(width: CGFloat.infinity, height: CGFloat.infinity))
        let inset = 4 * scale
        let width = size.width + 2 * inset
        let height = size.height + 2 * inset
        let left = max(chart.minX, min(pointer.x - width / 2, chart.maxX - width))
        let top = pointer.y > chart.midY ? chart.minY : chart.maxY - height
        let rect = CGRect(x: left, y: top, width: width, height: height)
        let box = Path(roundedRect: rect, cornerRadius: inset)
        context.fill(box, with: .color(Color(nsColor: .windowBackgroundColor)))
        context.stroke(box, with: .color(.secondary), lineWidth: 0.5 * scale)
        context.draw(label, at: CGPoint(x: left + inset, y: top + inset), anchor: .topLeading)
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
        .help("Show Upcoming Dates")
    }

    @ViewBuilder private var legend: some View {
        if let hourlyRates {
            let rates = HStack(spacing: 6 * scale) {
                RecentRateLegend(rates: hourlyRates, scale: scale)
                HourlyRateLabel(title: "Remaining", percent: hourlyRates.remainingPercent, scale: scale)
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
        for projection in projections { description += "\n" + projection.description(at: now) }
        return description
    }
}

private struct RecentRateLegend: View {
    let rates: PaceHourlyRates
    let scale: CGFloat
    @State private var hovering = false

    var body: some View {
        HourlyRateLabel(title: "Recent", percent: rates.recentLegendPercent, scale: scale)
            .onHover { hovering = $0 }
            .overlay(alignment: .top) {
                if hovering {
                    HourlyRateLabel(percent: rates.recentPercent, scale: scale)
                        .fixedSize()
                        .padding(4 * scale)
                        .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 4 * scale))
                        .overlay { RoundedRectangle(cornerRadius: 4 * scale).stroke(.secondary, lineWidth: 0.5 * scale) }
                        .offset(y: 15 * scale)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
    }
}
