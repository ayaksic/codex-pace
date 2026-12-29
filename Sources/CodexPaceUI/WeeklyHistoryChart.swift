import CodexPaceCore
import SwiftUI

public enum PaceComparisonMode: CaseIterable, Sendable {
    case history, bars, timeline, upcomingDates, creditConsumption

    var title: String {
        switch self {
        case .history: "History"
        case .timeline: "One bar"
        case .bars: "Two bars"
        case .upcomingDates: "Dates"
        case .creditConsumption: "Credits"
        }
    }

    static func timelineOptions(spending: Bool) -> [Self] {
        var options: [Self] = [.timeline, .bars, .upcomingDates]
        if spending { options.append(.creditConsumption) }
        return options
    }

    var showsProjectionRows: Bool { self == .bars || self == .timeline }
}

struct PaceNavigation {
    private(set) var current: PaceComparisonMode
    private var layout: PaceComparisonMode

    init(initial: PaceComparisonMode, spending: Bool) {
        current = initial == .creditConsumption && !spending ? .history : initial
        layout = current == .history ? .timeline : current
    }

    var title: String { current == .history ? "History" : "Timeline" }
    var action: String { current == .history ? "Switch to Timeline" : "Switch to History" }

    mutating func toggle() {
        current = current == .history ? layout : .history
    }

    mutating func select(_ choice: PaceComparisonMode) {
        layout = choice
        current = choice
    }

    mutating func spendingChanged(_ spending: Bool) {
        if spending {
            select(.creditConsumption)
        } else {
            if current == .creditConsumption { current = .history }
            if layout == .creditConsumption { layout = .timeline }
        }
    }
}

@MainActor struct WeeklyHistoryChart {
    let history: WeeklyUsageHistory?
    let comparison: HistoryComparison?
    let snapshot: PaceSnapshot
    let forecast: ActiveForecast?
    let sustained: SustainedPace?
    let stoppingTime: Date
    let now: Date
    let scale: CGFloat
    let hourlyRates: PaceHourlyRates?
    let runoutAt: Date?
    let stopUntil: Date?
    let reset: ResetCountdownTarget
    let pacingTarget: ResetCountdownTarget
    let fresh: Bool
    private let countdownDate: Date?

    init(history: WeeklyUsageHistory?, snapshot: PaceSnapshot, model: PaceViewModel, scale: CGFloat,
         stopUntil: Date? = nil, comparison: HistoryComparison? = nil) {
        self.comparison = comparison ?? history.map { HistoryComparison(history: $0, window: snapshot.weeklyWindow, asOf: snapshot.fetchedAt, workload: model.pacingWorkload) }
        self.history = history
        self.snapshot = snapshot
        self.scale = scale
        forecast = model.historyForecast(using: self.comparison)
        sustained = forecast.flatMap { model.sustainedUsage.projection(through: snapshot, forecast: $0) }
        fresh = model.hasCurrentUsageReading
        now = model.now
        if let forecast {
            self.stopUntil = forecast.stop
            hourlyRates = forecast.rates
            runoutAt = forecast.runout
        } else {
            self.stopUntil = stopUntil
            hourlyRates = model.hourlyRates
            runoutAt = model.projectedRunoutAt
        }
        reset = model.weeklyResetTarget ?? ResetCountdownTarget(date: snapshot.weeklyWindow.resetsAt, kind: .natural)
        pacingTarget = model.resetCountdownTarget ?? reset
        countdownDate = model.visibleResetCountdownTargets.first?.date
        stoppingTime = model.plannedStoppingTime ?? pacingTarget.date
    }

    var idlePeriod: DateInterval? {
        guard stoppingTime < pacingTarget.date else { return nil }
        return DateInterval(start: stoppingTime, end: pacingTarget.date)
    }

    private var runoutColor: Color { .orange }

    private var axisMarkers: [(date: Date, title: String, color: Color)] {
        var markers = [(reset.date, reset.kind == .manualEstimate ? "Est. reset" : "Reset", Color.primary)]
        if let runoutAt { markers.append((runoutAt, "Runout", runoutColor)) }
        if pacingTarget.kind == .bankedResetExpiry {
            markers.append((pacingTarget.date, "Banked expiry", Color.secondary))
        }
        return markers
    }

    func axisTitle(_ title: String, at date: Date) -> String {
        if date == runoutAt { return "Runout" }
        return date == countdownDate ? title : "\(title) · \(timestamp(date))"
    }

    private func timestamp(_ date: Date) -> String {
        date.paceTimestamp
    }

    private var projections: [HistoryProjection] {
        var result = [HistoryProjection]()
        if let sustained {
            result.append(HistoryProjection(kind: .sustained(balance: sustained.balance, perHour: sustained.perHour),
                                            date: sustained.date))
        }
        if let forecast, forecast.hours.adaptive != nil, runoutAt == nil, let amount = forecast.projectedBalance {
            result.append(HistoryProjection(kind: .balance(amount), date: forecast.hours.deadline))
        } else {
            if let runoutAt { result.append(HistoryProjection(kind: .runout, date: runoutAt)) }
            if let stopUntil { result.append(HistoryProjection(kind: .stop, date: stopUntil)) }
        }
        return result
    }

    func evenPacePercent(at date: Date) -> Double {
        forecast?.hours.percent(at: date) ?? snapshot.weeklyWindow.evenPacePercent(at: date, stoppingAt: stoppingTime)
    }

    var evenPaceText: String {
        UsageWindow.formattedTimeRemainingPercent(evenPacePercent(at: now))
    }

    private var end: Date {
        max(reset.date, snapshot.fetchedAt, now)
    }
    private var start: Date {
        snapshot.weeklyWindow.startedAt
    }
    var readings: [WeeklyUsageReading] {
        comparison?.points ?? []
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

    func dashboard<Countdowns: View>(showForecast: @escaping () -> Void,
                                     @ViewBuilder countdowns: () -> Countdowns) -> some View {
        VStack(spacing: PaceMenuLayout.pairGap * scale) {
            ViewThatFits(in: .horizontal) {
                summaryRow(size: 11)
                summaryRow(size: PaceMenuLayout.historyLabelSize)
                VStack(alignment: .trailing, spacing: PaceMenuLayout.pairGap * scale) {
                    legendKeys.frame(maxWidth: .infinity, alignment: .leading)
                    projectionSummary(size: 11)
                }
            }
            .lineLimit(1)
            if let sustained {
                sustainedSummary(sustained, scale: scale, fontSize: 11 * scale)
                    .font(.system(size: 11 * scale, weight: .medium))
            }
            HStack(spacing: 5 * scale) {
                plot
                    .contentShape(Rectangle())
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Weekly usage history")
                    .accessibilityValue(accessibilitySummary)
                    .accessibilityAction(named: "Forecast details", showForecast)
                    .contextMenu { Button("Forecast details", action: showForecast) }
                Divider()
                VStack(spacing: PaceMenuLayout.pairGap * scale) {
                    budgetColumn
                    Divider()
                    countdowns()
                }
                .frame(width: 132 * scale)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(.system(size: PaceMenuLayout.historyLabelSize * scale))
    }

    private func summaryRow(size: CGFloat) -> some View {
        HStack(spacing: 7 * scale) {
            legendKeys.fixedSize()
            projectionSummary(size: size)
        }
    }

    private func sustainedStroke(_ scale: CGFloat) -> StrokeStyle {
        StrokeStyle(lineWidth: scale, dash: [5 * scale, 2 * scale])
    }

    func sustainedSummary(_ pace: SustainedPace, scale: CGFloat, fontSize: CGFloat) -> some View {
        HStack(spacing: 5 * scale) {
            Path { path in
                path.move(to: .zero)
                path.addLine(to: CGPoint(x: 19 * scale, y: 0))
            }
            .stroke(style: sustainedStroke(scale))
            .frame(width: 19 * scale, height: scale)
            .accessibilityHidden(true)
            HourlyRateLabel.sustained(pace.perHour, fontSize: fontSize)
            Spacer(minLength: 0)
            Text(pace.balance == 0 ? "Runout \(timestamp(pace.date))"
                 : "≈\(percent(pace.balance)) left at \(stoppingTime == reset.date ? "reset" : "stop")")
                .fontWeight(.semibold)
        }
        .foregroundStyle(PaceColors.sustained)
        .monospacedDigit()
        .accessibilityElement(children: .combine)
        .help("What if your last two hours of use continue through active hours? Quiet hours and planned idle time still apply.")
    }

    private func projectionSummary(size: CGFloat) -> some View {
        HStack(spacing: 7 * scale) {
            Text(outcome).foregroundStyle(runoutAt == nil ? Color.primary : runoutColor)
                .fixedSize()
                .frame(maxWidth: .infinity, alignment: runoutAt == nil ? .trailing : .center)
            if let stopUntil {
                let duration = Duration.seconds(max(0, stopUntil.timeIntervalSince(now))).formatted(.units(allowed: [.hours, .minutes], width: .narrow))
                Text("Pause \(duration)").foregroundStyle(PaceColors.secondary).fixedSize()
                    .help("Pause until \(timestamp(stopUntil)) to return to target")
            }
        }
        .font(.system(size: size * scale, weight: .semibold))
    }

    var outcome: String {
        if snapshot.weeklyWindow.usageRemainingPercent == 0 { return "Allowance exhausted" }
        guard fresh else { return "Waiting for fresh usage" }
        if let runoutAt { return "Runout \(timestamp(runoutAt))" }
        if let forecast, case .adaptive(nil) = forecast.basis, forecast.rates?.recentPerHour == 0 {
            return "Forecast unavailable · Limited history"
        }
        if let amount = forecast?.projectedBalance {
            let prefix = forecast?.hours.adaptive == nil ? "At this rate" : "Forecast"
            return "\(prefix) · ≈\(percent(amount)) left at \(stoppingTime == reset.date ? "reset" : "stop")"
        }
        return hourlyRates == nil ? "Forecast unavailable" : "On track through \(stoppingTime == reset.date ? "reset" : "stop")"
    }

    func percent(_ amount: Double) -> String {
        if amount > 0 && amount < 0.01 { return "<0.01%" }
        return amount.formatted(.number.precision(.fractionLength(0...2))) + "%"
    }

    var outlook: WorkloadOutlook? {
        guard fresh else { return nil }
        return WorkloadOutlook(snapshot: snapshot, deadline: stoppingTime, hours: forecast?.hours,
                               rate: hourlyRates?.recentPerHour, forecast: forecast)
    }

    func forecastHelp(_ plan: WorkloadOutlook) -> String {
        let span = "over the next \(plan.span) hours"
        guard let amount = plan.projected else {
            let reason = forecast?.rates?.recentPerHour == 0
                ? "Recent usage is zero and there isn’t enough history to estimate future use."
                : "Pace needs a recent usage rate."
            return "Expected weekly allowance use \(span) is unavailable. \(reason)"
        }
        var lines = ["Expected to use \(percent(amount)) of your weekly allowance \(span)."]
        let left = max(0, snapshot.weeklyWindow.usageRemainingPercent - amount)
        lines.append("Budget \(percent(plan.budget)) · Expected balance \(percent(left))")
        if let forecast, !forecast.forecastExplanation.isEmpty {
            lines.append(forecast.forecastExplanation)
            if forecast.hours.adaptive != nil { lines.append("Pace adjusts for your usual activity by time of day.") }
        } else {
            lines.append("Assumes your recent usage rate continues.")
        }
        if let hours = forecast?.hours, hours.quiet.hasBreak {
            let end = snapshot.fetchedAt.addingTimeInterval(Double(plan.span) * 3600)
            let breaks = hours.quiet.intervals(from: snapshot.fetchedAt, to: end)
            for pause in breaks {
                lines.append("Quiet time from \(timestamp(pause.start)) to \(timestamp(pause.end)).")
            }
            if hours.quiet.weekdays.isEmpty && breaks.isEmpty {
                lines.append("Quiet hours (\(hours.quiet.label)).")
            }
        }
        return lines.joined(separator: "\n")
    }

    private var budgetColumn: some View {
        let plan = outlook
        return VStack(spacing: 3 * scale) {
            metric("Recent", hourlyRates?.recentPercent, hourly: true)
            metric("1h budget", plan.map { percent($0.next) })
            if let plan, plan.span > 0 {
                metric("\(plan.span)h budget", percent(plan.budget))
                metric("\(plan.span)h forecast", plan.projected.map(percent),
                       warning: (plan.projected ?? 0) > plan.budget)
                    .contentShape(Rectangle())
                    .help(forecastHelp(plan))
            }
        }
    }

    private func metric(_ title: String, _ amount: String?, hourly: Bool = false, warning: Bool = false) -> some View {
        HStack(spacing: 2 * scale) {
            Text(title).foregroundStyle(PaceColors.secondary)
            Spacer(minLength: 0)
            Group {
                if hourly, let amount {
                    HourlyRateLabel(percent: amount, fontSize: PaceMenuLayout.historyLabelSize * scale)
                } else {
                    Text(amount ?? "—")
                }
            }
            .monospacedDigit()
            .fontWeight(.semibold)
            .foregroundStyle(warning ? Color.orange : Color.primary)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.85)
    }

    private var plot: some View {
        let points = readings
        let start = self.start
        let duration = max(1, end.timeIntervalSince(start))
        let windowStart = snapshot.weeklyWindow.startedAt
        let breaks = forecast?.hours.breaks ?? []
        func quietBands(in chart: CGRect) -> [HistoryQuietBand] {
            breaks.map { HistoryQuietBand($0, chart: chart, start: start, duration: duration) }
        }
        return VStack(alignment: .leading, spacing: PaceMenuLayout.pairGap * scale) {
            Canvas { context, size in
                let tickFont = Font.system(size: PaceMenuLayout.historyLabelSize * scale)
                let chart = plotBounds(in: context, size: size, start: start, duration: duration)
                let x = { (date: Date) in chart.minX + CGFloat(date.timeIntervalSince(start) / duration) * chart.width }
                let y = { (value: Double) in chart.maxY - value / 100 * chart.height }
                func line(_ a: CGPoint, _ b: CGPoint, _ color: Color, dashed: Bool = false) {
                    var path = Path()
                    path.move(to: a)
                    path.addLine(to: b)
                    context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 0.75 * scale,
                        dash: dashed ? [3 * scale, 2 * scale] : []))
                }
                func dashedPath(_ points: [CGPoint], _ color: Color) {
                    var path = Path()
                    path.addLines(points)
                    context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 0.75 * scale,
                        dash: [3 * scale, 2 * scale]))
                }
                func label(_ text: String, _ point: CGPoint, anchor: UnitPoint, color: Color = .secondary) {
                    context.draw(Text(text).font(tickFont).foregroundColor(color),
                                 at: point, anchor: anchor)
                }
                // Quiet hours are time references across the whole pacing window.
                for band in quietBands(in: chart) {
                    context.fill(Path(band.rect), with: .color(.secondary.opacity(0.14)))
                }
                if let idlePeriod {
                    let from = max(chart.minX, x(idlePeriod.start))
                    let to = x(idlePeriod.end)
                    if to > from {
                        let band = CGRect(x: from, y: chart.minY, width: to - from, height: chart.height)
                        context.fill(Path(band), with: .color(.secondary.opacity(0.18)))
                        line(CGPoint(x: from, y: chart.minY), CGPoint(x: from, y: chart.maxY), .secondary, dashed: true)
                        line(CGPoint(x: from, y: chart.minY - 2 * scale), CGPoint(x: to, y: chart.minY - 2 * scale), .secondary)
                        let duration = Duration.seconds(idlePeriod.duration).formatted(.units(allowed: [.hours, .minutes], width: .narrow))
                        let caption = "Planned idle · \(duration) from \(timestamp(idlePeriod.start))"
                        let text = context.resolve(Text(caption).font(tickFont).foregroundColor(.secondary))
                        let width = text.measure(in: size).width
                        let center = min(size.width - width / 2, max(width / 2, band.midX))
                        context.draw(text, at: CGPoint(x: center, y: chart.minY - 4 * scale), anchor: .bottom)
                    }
                }
                for value in [25.0, 75.0] {
                    line(CGPoint(x: chart.minX - 4 * scale, y: y(value)),
                         CGPoint(x: chart.minX, y: y(value)), .secondary)
                }
                for value in [0.0, 50.0, 100.0] {
                    line(CGPoint(x: chart.minX, y: y(value)), CGPoint(x: chart.maxX, y: y(value)), .secondary.opacity(0.25))
                    label("\(Int(value))%", CGPoint(x: chart.minX - 3 * scale, y: y(value)), anchor: .trailing)
                }
                drawDateAxis(in: context, chart: chart, canvasWidth: size.width, start: start, x: x)
                if windowStart <= end {
                    let marker = x(windowStart)
                    let deadline = max(windowStart, stoppingTime)
                    let turns = forecast?.hours.boundaries(from: windowStart, to: deadline) ?? []
                    let target = ([windowStart] + turns + [deadline]).map { date in
                        CGPoint(x: x(date), y: y(evenPacePercent(at: date)))
                    }
                    dashedPath(target, PaceColors.time)
                    if deadline < pacingTarget.date {
                        line(CGPoint(x: x(deadline), y: y(0)), CGPoint(x: x(pacingTarget.date), y: y(0)),
                             PaceColors.time, dashed: true)
                    }
                    if marker > chart.minX + 3 * scale {
                        line(CGPoint(x: marker, y: chart.minY), CGPoint(x: marker, y: chart.maxY),
                             .secondary.opacity(0.6), dashed: true)
                    }
                }
                var current = HistoryTrace(scale: scale)
                var other = HistoryTrace(scale: scale)
                for point in points where point.date <= end {
                    let position = CGPoint(x: x(point.date), y: y(point.remainingPercent))
                    if point.matches(window: snapshot.weeklyWindow) {
                        current.append(position, at: point.date)
                    } else {
                        other.append(position, at: point.date)
                    }
                }
                let traceStyle = StrokeStyle(lineWidth: 1.65 * scale, lineCap: .round, lineJoin: .round)
                context.stroke(other.finish(), with: .color(PaceColors.secondary), style: traceStyle)
                if let matched = comparison?.ghost(at: snapshot.fetchedAt) {
                    let center = CGPoint(x: x(snapshot.fetchedAt), y: y(matched))
                    let bottom = CGPoint(x: center.x, y: y(snapshot.weeklyWindow.usageRemainingPercent))
                    line(center, bottom, PaceColors.secondary, dashed: true)
                    context.fill(Path(CGRect(x: center.x - 2 * scale, y: center.y - 2 * scale,
                                             width: 4 * scale, height: 4 * scale)), with: .color(PaceColors.secondary))
                }
                context.stroke(current.finish(), with: .color(PaceColors.usage), style: traceStyle)
                if snapshot.fetchedAt >= start {
                    let percent = snapshot.weeklyWindow.usageRemainingPercent
                    if now >= windowStart {
                        let evenPace = evenPacePercent(at: now)
                        let referencePoint = CGRect(x: x(now) - 2 * scale, y: y(evenPace) - 2 * scale,
                                                    width: 4 * scale, height: 4 * scale)
                        context.fill(Path(ellipseIn: referencePoint), with: .color(PaceColors.time))
                    }
                    let tracks = projectionTracks(in: chart, start: start, duration: duration)
                    for track in tracks {
                        if case .sustained = track.projection.kind {
                            var path = Path()
                            path.addLines(track.pathPoints)
                            context.stroke(path, with: .color(PaceColors.sustained), style: sustainedStroke(scale))
                            let end = track.endpoint
                            let radius = 2.5 * scale
                            var diamond = Path()
                            diamond.addLines([CGPoint(x: end.x, y: end.y - radius), CGPoint(x: end.x + radius, y: end.y),
                                              CGPoint(x: end.x, y: end.y + radius), CGPoint(x: end.x - radius, y: end.y)])
                            diamond.closeSubpath()
                            context.fill(diamond, with: .color(PaceColors.sustained))
                            continue
                        }
                        let color = track.projection.kind == .runout ? runoutColor : PaceColors.usage
                        dashedPath([track.origin] + track.waypoints + [track.bend], color)
                        if track.bend != track.endpoint {
                            line(track.bend, track.endpoint, PaceColors.time, dashed: true)
                        }
                        let radius = 2 * scale
                        let dot = Path(ellipseIn: CGRect(x: track.endpoint.x - radius, y: track.endpoint.y - radius,
                                                        width: 2 * radius, height: 2 * radius))
                        context.fill(dot, with: .color(color))
                        if track.projection.kind == .stop {
                            context.stroke(dot, with: .color(PaceColors.time), lineWidth: scale)
                        }
                    }
                    let endpoint = CGRect(x: x(snapshot.fetchedAt) - 2.5 * scale, y: y(percent) - 2.5 * scale,
                                          width: 5 * scale, height: 5 * scale)
                    context.fill(Path(ellipseIn: endpoint), with: .color(PaceColors.usage))
                }
            }
            .frame(minHeight: (29 + axisHeight + topInset) * scale,
                   idealHeight: (75 + axisHeight + topInset) * scale,
                   maxHeight: .infinity)
            .overlay {
                HistoryHoverLayer { context, size, point in
                    let chart = plotBounds(in: context, size: size, start: start, duration: duration)
                    let tracks = projectionTracks(in: chart, start: start, duration: duration)
                    let hits = HistoryProjectionTrack.hovered(at: point, tracks: tracks, scale: scale)
                    var lines = [Text]()
                    if chart.contains(point), chart.width > 0 {
                        let date = start.addingTimeInterval(duration * (point.x - chart.minX) / chart.width)
                        let dx = date.timeIntervalSince(snapshot.fetchedAt) * chart.width / duration
                        let dotY = chart.maxY - snapshot.weeklyWindow.usageRemainingPercent / 100 * chart.height
                        let snap = hypot(dx, point.y - dotY) <= 4 * scale
                        lines.append(Text(verbatim: hoverValues(at: snap ? snapshot.fetchedAt : date)))
                    }
                    lines += hits.map { $0.hoverText(at: now, scale: scale) }
                    if let band = quietBands(in: chart).first(where: { $0.rect.contains(point) }) {
                        lines.append(Text(verbatim: band.label))
                    }
                    if let first = lines.first {
                        let text = lines.dropFirst().reduce(first) { Text("\($0)\n\($1)") }
                        drawHover(text, at: point, in: chart, context: context)
                    }
                }
            }
            if let message = status(hasReadings: !points.isEmpty) {
                Text(message).foregroundStyle(.secondary)
            }
        }
        .font(.system(size: PaceMenuLayout.historyLabelSize * scale))
    }

    private var topInset: CGFloat { idlePeriod == nil ? 7 : 20 }

    // Each event has a row available if its timestamp collides with another event.
    private var axisHeight: CGFloat { 5 + CGFloat(axisMarkers.count - (runoutAt == nil ? 0 : 1)) * 13 }

    private func axisLabelRect(width: CGFloat, size: CGSize, x: CGFloat, y: CGFloat) -> CGRect {
        CGRect(x: min(width - size.width, max(0, x - size.width / 2)), y: y,
               width: size.width, height: size.height)
    }

    private func drawDateAxis(in context: GraphicsContext, chart: CGRect, canvasWidth: CGFloat,
                              start: Date, x: (Date) -> CGFloat) {
        let font = Font.system(size: PaceMenuLayout.historyLabelSize * scale)
        var occupied: [CGRect] = []
        func tick(_ x: CGFloat, from: CGFloat, to: CGFloat, color: Color) {
            var path = Path()
            path.move(to: CGPoint(x: x, y: from))
            path.addLine(to: CGPoint(x: x, y: to))
            context.stroke(path, with: .color(color), lineWidth: 0.75 * scale)
        }
        func draw(_ title: String, at position: CGFloat, color: Color, required: Bool) {
            let text = context.resolve(Text(title).font(font).foregroundColor(color))
            let size = text.measure(in: CGSize(width: CGFloat.infinity, height: CGFloat.infinity))
            var rect = axisLabelRect(width: canvasWidth, size: size, x: position, y: chart.maxY + 5 * scale)
            while occupied.contains(where: { $0.intersects(rect.insetBy(dx: -3 * scale, dy: 0)) }) {
                guard required else { return }
                rect.origin.y += 13 * scale
            }
            occupied.append(rect)
            context.draw(text, at: rect.origin, anchor: .topLeading)
        }
        for marker in axisMarkers {
            let position = x(marker.date)
            let top = marker.date == runoutAt ? chart.maxY : chart.minY
            tick(position, from: top, to: chart.maxY + 4 * scale, color: marker.color.opacity(0.7))
            draw(axisTitle(marker.title, at: marker.date), at: position, color: marker.color, required: marker.date != runoutAt)
        }
        for day in Self.dayTicks(from: start, through: end, calendar: .current) {
            let position = x(day.date)
            tick(position, from: chart.maxY, to: chart.maxY + 3 * scale, color: .secondary.opacity(0.6))
            if day.isLabeled {
                draw(day.date.formatted(.dateTime.month(.abbreviated).day()), at: position, color: .secondary, required: false)
            }
        }
    }

    private func plotBounds(in context: GraphicsContext, size: CGSize, start: Date, duration: TimeInterval) -> CGRect {
        let font = Font.system(size: PaceMenuLayout.historyLabelSize * scale)
        let unlimited = CGSize(width: CGFloat.infinity, height: CGFloat.infinity)
        let left = ceil(context.resolve(Text("100%").font(font)).measure(in: unlimited).width) + 5 * scale
        let width = size.width - left - (forecast?.hours.adaptive == nil ? 0.5 : 2.5) * scale
        // Use the same label positions for the plot and hover layer. Only
        // overlapping event timestamps need another line below the axis.
        var labels: [CGRect] = []
        for marker in axisMarkers where marker.date != runoutAt {
            let x = left + marker.date.timeIntervalSince(start) / duration * width
            let title = axisTitle(marker.title, at: marker.date)
            let measured = context.resolve(Text(title).font(font)).measure(in: unlimited)
            var label = axisLabelRect(width: size.width, size: measured, x: x, y: 0)
            while labels.contains(where: { $0.intersects(label.insetBy(dx: -3 * scale, dy: 0)) }) {
                label.origin.y += 13 * scale
            }
            labels.append(label)
        }
        let bottom = (5 + 13) * scale + (labels.map(\.minY).max() ?? 0)
        return CGRect(x: left, y: topInset * scale, width: width,
                      height: size.height - topInset * scale - bottom)
    }

    func projectionTracks(in chart: CGRect, start: Date, duration: TimeInterval) -> [HistoryProjectionTrack] {
        func point(_ date: Date, _ percent: Double) -> CGPoint {
            CGPoint(x: chart.minX + date.timeIntervalSince(start) / duration * chart.width,
                    y: chart.maxY - percent / 100 * chart.height)
        }
        let origin = point(snapshot.fetchedAt, snapshot.weeklyWindow.usageRemainingPercent)
        return projections.map { projection in
            let percent = switch projection.kind {
            case .runout: 0.0
            case .stop: evenPacePercent(at: projection.date)
            case .balance(let amount): amount
            case .sustained(let balance, _): balance
            }
            var track = HistoryProjectionTrack(projection: projection, origin: origin, endpoint: point(projection.date, percent))
            if case .sustained(_, let rate) = projection.kind, let hours = forecast?.hours {
                let from = snapshot.fetchedAt
                track.waypoints = hours.breaks.flatMap { [$0.start, $0.end] }
                    .filter { from < $0 && $0 < projection.date }
                    .map { date in
                        let used = rate * hours.seconds(from: from, to: date) / 3600
                        return point(date, snapshot.weeklyWindow.usageRemainingPercent - used)
                    }
            } else if projection.kind != .stop, let forecast, forecast.projectedRate != nil {
                let from = snapshot.fetchedAt
                var dates = forecast.hours.boundaries(from: from, to: projection.date)
                let transition = from.addingTimeInterval(3600)
                if case .adaptive(.some) = forecast.basis, transition < projection.date {
                    dates.append(transition)
                    dates.sort()
                }
                track.waypoints = dates.compactMap { date in
                    guard let used = forecast.projectedUse(units: forecast.hours.units(from: from, to: date)) else { return nil }
                    return point(date, snapshot.weeklyWindow.usageRemainingPercent - used)
                }
            }
            return track
        }
    }

    func hoverValues(at date: Date) -> String {
        let current = date == snapshot.fetchedAt ? snapshot.weeklyWindow.usageRemainingPercent
            : comparison?.recorded(at: date, ghost: false)
        let ghost = date == snapshot.fetchedAt ? comparison?.ghost(at: date)
            : comparison?.recorded(at: date, ghost: true)
        let target = date <= pacingTarget.date ? percent(evenPacePercent(at: date)) : "—"
        return "\(timestamp(date))\nCurrent \(current.map(percent) ?? "—")   Ghost \(ghost.map(percent) ?? "—")   Target \(target)"
    }

    private func drawHover(_ text: Text, at pointer: CGPoint, in chart: CGRect,
                           context: GraphicsContext) {
        let label = context.resolve(text.font(.system(size: PaceMenuLayout.historyLabelSize * scale)).foregroundColor(.primary))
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
            Image(systemName: symbol).imageScale(.small).foregroundStyle(color)
            Text(title)
        }
        .foregroundStyle(.primary)
    }

    var nextBudgetText: String {
        guard let amount = forecast?.nextHourBudget else { return "—" }
        return amount.formatted(.number.precision(.significantDigits(1...3))) + "%"
    }

    var ghostLabel: String? {
        guard let value = comparison?.ghost(at: snapshot.fetchedAt) else { return nil }
        return "Ghost \(Int(value.rounded()))%"
    }

    var targetLabel: String { forecast?.hours.adaptive == nil ? "Even pace" : "Target" }

    private var currentLabel: String {
        let window = snapshot.weeklyWindow
        let label = "Current \(Int(window.usageRemainingPercent.rounded()))%"
        guard fresh, let duration = comparison?.currentDuration(window: window, now: now) else { return label }
        return "\(label) (\(duration))"
    }

    private var legendKeys: some View {
        HStack(spacing: 5 * scale) {
            if let ghostLabel { legendKey(ghostLabel, symbol: "square.fill", color: PaceColors.secondary) }
            legendKey(currentLabel, symbol: "circle.fill", color: PaceColors.usage)
            legendKey("\(targetLabel) \(evenPaceText)", symbol: "line.diagonal", color: PaceColors.time)
        }
    }

    func status(hasReadings: Bool) -> String? {
        guard let history else { return "Loading local readings…" }
        if history.isPartial { return "Some local session logs could not be read." }
        return hasReadings ? nil : "No history in this interval."
    }

    var accessibilitySummary: String {
        let points = readings
        let summary = status(hasReadings: !points.isEmpty) ?? "\(points.count) history readings."
        var description = "\(summary) \(Int(snapshot.weeklyWindow.usageRemainingPercent.rounded()))% remaining at the latest refresh."
        if let ghostLabel {
            description += " \(ghostLabel) at the same elapsed time in the previous observed period."
        }
        if now >= snapshot.weeklyWindow.startedAt {
            description += " \(targetLabel): \(evenPaceText)."
        }
        if let forecast { description += " Quiet schedule. \(forecast.hours.quiet.label)." }
        if let idlePeriod {
            description += " Planned idle from \(timestamp(idlePeriod.start)) to \(timestamp(idlePeriod.end))."
        }
        for marker in axisMarkers where marker.date != runoutAt {
            description += " \(marker.title): \(timestamp(marker.date))."
        }
        if let hourlyRates {
            if forecast?.hours.adaptive != nil {
                description += " Adaptive. Recent: \(hourlyRates.recentPercent) per hour. 1h budget: \(nextBudgetText)."
            } else { description += " " + hourlyRates.summary }
        }
        description += " " + outcome + "."
        if let forecast, !forecast.forecastExplanation.isEmpty { description += " " + forecast.forecastExplanation }
        if let plan = outlook, plan.span > 0 {
            description += " \(plan.span) hour budget \(percent(plan.budget))."
            if let amount = plan.projected { description += " Forecast \(percent(amount))." }
        }
        for projection in projections { description += "\n" + projection.description(at: now) }
        return description
    }
}

/// Screen-space geometry only. Keep the original readings for comparisons and forecasts.
struct HistoryTrace {
    let scale: CGFloat
    private var path = Path()
    private var lastDate: Date?
    private var vertex: CGPoint?
    private var first: CGPoint?
    private var last: CGPoint?

    init(scale: CGFloat) { self.scale = scale }

    mutating func append(_ point: CGPoint, at date: Date) {
        if let lastDate, date.timeIntervalSince(lastDate) > HistoryComparison.segmentLimit {
            closeSegment()
        }
        if let last, last.y != point.y {
            emitPlateau(final: false)
            first = point
        }
        if first == nil { first = point }
        last = point
        lastDate = date
    }

    // Collapse repeated integer readings to their midpoint. Preserve both ends
    // of long flats, so a short change cannot become a long diagonal.
    private mutating func emitPlateau(final: Bool) {
        guard let first, let last else { return }
        let start = vertex == nil
        let inset = min((last.x - first.x) / 2, scale)
        let left = CGPoint(x: start ? first.x : first.x + inset, y: first.y)
        let right = CGPoint(x: final ? last.x : last.x - inset, y: last.y)
        addVertex(left)
        if right != left { addVertex(right) }
    }

    // Each curve stays inside its neighboring readings. Limit rounding to
    // two display points on either side so long plateaus stay level.
    private mutating func addVertex(_ next: CGPoint) {
        defer { vertex = next }
        guard let vertex else { path.move(to: next); return }
        let dx = next.x - vertex.x
        let dy = next.y - vertex.y
        let fraction = min(0.5, 2 * scale / max(scale, hypot(dx, dy)))
        let exit = CGPoint(x: vertex.x + fraction * dx, y: vertex.y + fraction * dy)
        path.addQuadCurve(to: exit, control: vertex)
        if fraction < 0.5 {
            path.addLine(to: CGPoint(x: next.x - fraction * dx, y: next.y - fraction * dy))
        }
    }

    private mutating func closeSegment() {
        emitPlateau(final: true)
        first = nil
        last = nil
        lastDate = nil
        if let vertex { path.addLine(to: vertex) }
        vertex = nil
    }

    mutating func finish() -> Path {
        closeSegment()
        return path
    }
}
