import CodexPaceCore
import SwiftUI

struct UpcomingDateSchedule {
    static let week: TimeInterval = 7 * 86_400

    struct Event {
        enum Kind { case now, reset, estimate, banked, credits, apiCredits }
        let date: Date
        let kind: Kind
        let label: String

        var timestamp: String { date.formatted(.dateTime.month(.abbreviated).day().hour().minute()) }
    }

    let anchor: Date?
    let currentWeek: DateInterval?
    let events: [Event]
    let start: Date
    let end: Date
    let weekCount: Int

    @MainActor init(model: PaceViewModel) {
        let reset = model.weeklyResetTarget
        let futureReset = reset.flatMap { $0.date > model.now ? $0 : nil }
        anchor = futureReset?.date
        var dated: [Event] = []
        if let futureReset, let window = model.snapshot?.weeklyWindow, window.startedAt <= model.now {
            currentWeek = DateInterval(start: window.startedAt, end: futureReset.date)
            dated.append(Event(date: model.now, kind: .now, label: "Now"))
        } else {
            currentWeek = nil
        }
        if let futureReset {
            let estimated = futureReset.kind == .manualEstimate
            dated.append(Event(date: futureReset.date, kind: estimated ? .estimate : .reset,
                               label: estimated ? "Estimated reset" : "Weekly reset"))
        }
        if model.availableBankedResetCount > 0 {
            let expirations = model.availableBankedResetCredits.compactMap(\.expiresAt)
            for (date, group) in Dictionary(grouping: expirations, by: { $0 }) {
                dated.append(Event(date: date, kind: .banked,
                                   label: group.count == 1 ? "Banked reset expires" : "\(group.count) banked resets expire"))
            }
        }
        if let expiration = model.creditExpirationAt, expiration > model.now {
            let label = model.apiCredit == nil ? "Credits expire" : "Codex credits expire"
            dated.append(Event(date: expiration, kind: .credits, label: label))
        }
        if let record = model.apiCredit, let expiry = record.expiration?.midnight(), expiry > model.now {
            dated.append(Event(date: expiry, kind: .apiCredits, label: "API credits expire"))
        }
        events = dated.sorted { $0.date < $1.date }
        start = currentWeek?.start ?? events.first?.date ?? model.now
        let last = events.last?.date ?? start
        if let anchor {
            // An event exactly on a boundary belongs to the week starting there.
            weekCount = Int(last.timeIntervalSince(anchor) / Self.week) + 1
            end = anchor.addingTimeInterval(Double(weekCount) * Self.week)
        } else {
            weekCount = 0
            end = max(start.addingTimeInterval(1), last)
        }
    }

    var summary: String {
        guard !events.isEmpty else { return "No upcoming dates available." }
        var descriptions = currentWeek.map { ["Current week, \(Self.weekLabel(from: $0.start, to: $0.end))"] } ?? []
        descriptions += events.map { event in
            var value = "\(event.label), \(event.timestamp)"
            if let anchor, event.date >= anchor {
                let week = Int(event.date.timeIntervalSince(anchor) / Self.week) + 1
                value += ", projected week \(week)"
            }
            return value
        }
        return descriptions.joined(separator: ". ")
    }

    static func weekLabel(from start: Date, to end: Date) -> String {
        let startLabel = start.formatted(.dateTime.month(.abbreviated).day())
        let endLabel = Calendar.current.isDate(start, equalTo: end, toGranularity: .month)
            ? end.formatted(.dateTime.day()) : end.formatted(.dateTime.month(.abbreviated).day())
        return "\(startLabel)–\(endLabel)"
    }
}

struct UpcomingDatesChart: View {
    let schedule: UpcomingDateSchedule
    let scale: CGFloat
    let advance: () -> Void
    let editAPICredits: () -> Void

    // Both menu and window use the same fixed content width before magnification.
    private let width = PaceMenuLayout.width - 2 * (PaceMenuLayout.horizontalPadding + PaceMenuLayout.barInset)
    private let inset: CGFloat = 4
    private let laneHeight: CGFloat = 30
    private let bandHeight: CGFloat = 18

    private func x(_ date: Date) -> CGFloat {
        inset + date.timeIntervalSince(schedule.start) / schedule.end.timeIntervalSince(schedule.start) * (width - 2 * inset)
    }

    private struct Marker {
        let event: UpcomingDateSchedule.Event
        let x: CGFloat
        let labelX: CGFloat
        let lane: Int
        let labelWidth: CGFloat
    }

    private func placeMarkers() -> [Marker] {
        // Alternate above and below the axis. Use extra lanes only for labels that collide.
        var occupiedUntil: [CGFloat] = []
        return schedule.events.enumerated().map { index, event in
            let labelFont = NSFont.systemFont(ofSize: 10, weight: .semibold)
            let stampFont = NSFont.systemFont(ofSize: 10)
            let labelWidth = max((event.label as NSString).size(withAttributes: [.font: labelFont]).width,
                                 (event.timestamp as NSString).size(withAttributes: [.font: stampFont]).width).rounded(.up) + 2
            let markerX = x(event.date)
            let left = min(max(0, markerX - labelWidth / 2), width - labelWidth)
            let preferred = index % 2
            let lane: Int
            if preferred == occupiedUntil.count || occupiedUntil[preferred] + 5 <= left {
                lane = preferred
            } else {
                lane = occupiedUntil.indices.first { occupiedUntil[$0] + 5 <= left } ?? occupiedUntil.count
            }
            if lane == occupiedUntil.count { occupiedUntil.append(0) }
            occupiedUntil[lane] = left + labelWidth
            return Marker(event: event, x: markerX, labelX: left + labelWidth / 2, lane: lane, labelWidth: labelWidth)
        }
    }

    var body: some View {
        if schedule.events.isEmpty {
            Button(action: advance) {
                Text("No upcoming dates available.").foregroundStyle(.secondary)
                    .font(.system(size: 11 * scale)).padding(.vertical, 8 * scale)
                    .frame(maxWidth: .infinity).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Show remaining usage and time bars")
        } else {
            let markers = placeMarkers()
            let lanes = (markers.map(\.lane).max() ?? 0) + 1
            let top = CGFloat((lanes + 1) / 2) * laneHeight + 4
            let band = schedule.anchor == nil ? 0 : bandHeight
            ZStack(alignment: .topLeading) {
                Button(action: advance) {
                    Canvas { context, _ in
                        context.scaleBy(x: scale, y: scale)
                        if let currentWeek = schedule.currentWeek {
                            drawCurrentWeek(currentWeek, in: context, top: top)
                        } else {
                            let y = top + band / 2
                            var rail = Path()
                            rail.move(to: CGPoint(x: inset, y: y))
                            rail.addLine(to: CGPoint(x: schedule.anchor.map(x) ?? width - inset, y: y))
                            context.stroke(rail, with: .color(.secondary), lineWidth: 1)
                        }
                        if let anchor = schedule.anchor {
                            drawWeeks(context, from: anchor, top: top)
                        }
                        // A leader for a distant lane can pass through a nearer label.
                        // Clip the leaders to the space between the label rectangles.
                        var leaders = context
                        var clearSpace = Path(CGRect(x: 0, y: 0, width: width,
                                                     height: CGFloat(lanes) * laneHeight + band + 8))
                        for marker in markers {
                            clearSpace.addRect(CGRect(x: marker.labelX - marker.labelWidth / 2,
                                                      y: labelCenter(marker, top: top, band: band) - 12,
                                                      width: marker.labelWidth, height: 24))
                        }
                        leaders.clip(to: clearSpace, style: FillStyle(eoFill: true))
                        for marker in markers {
                            drawMarker(marker, in: context, leaders: leaders, top: top, band: band)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Upcoming Dates")
                .accessibilityValue(schedule.summary)
                .accessibilityHint("Show remaining usage and time bars")
                .help("Show remaining usage and time bars")
                if let marker = markers.first(where: { $0.event.kind == .apiCredits }) {
                    let edge = marker.lane.isMultiple(of: 2) ? top : top + band
                    Button(action: editAPICredits) {
                        Color.clear.frame(width: marker.labelWidth * scale, height: 25 * scale)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Update API credits")
                    .help("Show API balance and last check")
                    .position(x: marker.labelX * scale, y: labelCenter(marker, top: top, band: band) * scale)
                    Color.clear.frame(width: 10 * scale, height: 10 * scale)
                        .contentShape(Rectangle())
                        .onTapGesture(perform: editAPICredits)
                        .position(x: marker.x * scale, y: edge * scale)
                        .accessibilityHidden(true)
                }
            }
            .frame(width: width * scale, height: (CGFloat(lanes) * laneHeight + band + 8) * scale)
        }
    }

    private func drawCurrentWeek(_ week: DateInterval, in context: GraphicsContext, top: CGFloat) {
        let left = x(week.start)
        let span = x(week.end) - left
        let rect = CGRect(x: left, y: top, width: span, height: bandHeight)
        context.fill(Path(rect), with: .color(.secondary.opacity(0.22)))
        for title in [UpcomingDateSchedule.weekLabel(from: week.start, to: week.end), "Current"] {
            let label = context.resolve(Text(title).font(.system(size: 10, weight: .medium)))
            guard label.measure(in: CGSize(width: CGFloat.infinity, height: CGFloat.infinity)).width + 2 <= span else { continue }
            context.draw(label, at: CGPoint(x: rect.midX, y: rect.midY))
            break
        }
    }

    private func drawWeeks(_ context: GraphicsContext, from anchor: Date, top: CGFloat) {
        let weekWidth = (width - inset - x(anchor)) / CGFloat(schedule.weekCount)
        // Very distant expirations can span more weeks than there are screen pixels.
        let step = max(1, Int(ceil(1 / weekWidth)))
        let labelStride = max(1, Int(ceil(72 / weekWidth)))
        for index in stride(from: 0, to: schedule.weekCount, by: step) {
            let left = x(anchor) + CGFloat(index) * weekWidth
            let span = CGFloat(min(step, schedule.weekCount - index)) * weekWidth
            let rect = CGRect(x: left, y: top, width: span, height: bandHeight)
            let tint = step == 1 && index.isMultiple(of: 2) ? 0.19 : 0.30
            context.fill(Path(rect), with: .color(PaceColors.usage.opacity(tint)))
        }
        for index in stride(from: 0, to: schedule.weekCount, by: labelStride) {
            let date = anchor.addingTimeInterval(Double(index) * UpcomingDateSchedule.week)
            let stop = date.addingTimeInterval(UpcomingDateSchedule.week)
            let label = labelStride == 1 ? UpcomingDateSchedule.weekLabel(from: date, to: stop)
                : date.formatted(.dateTime.month(.abbreviated).day())
            let text = context.resolve(Text(label).font(.system(size: 10, weight: .medium)))
            let span = CGFloat(min(labelStride, schedule.weekCount - index)) * weekWidth
            guard text.measure(in: CGSize(width: CGFloat.infinity, height: CGFloat.infinity)).width + 2 <= span else { continue }
            let left = x(date)
            context.draw(text, at: CGPoint(x: labelStride == 1 ? left + span / 2 : left + 1, y: top + bandHeight / 2),
                         anchor: labelStride == 1 ? .center : .leading)
        }
    }

    private func labelCenter(_ marker: Marker, top: CGFloat, band: CGFloat) -> CGFloat {
        let above = marker.lane.isMultiple(of: 2)
        return (above ? top : top + band) + (above ? -1 : 1) * (17 + CGFloat(marker.lane / 2) * laneHeight)
    }

    private func drawMarker(_ marker: Marker, in context: GraphicsContext, leaders: GraphicsContext,
                            top: CGFloat, band: CGFloat) {
        let above = marker.lane.isMultiple(of: 2)
        let edge = above ? top : top + band
        let center = labelCenter(marker, top: top, band: band)
        var leader = Path()
        leader.move(to: CGPoint(x: marker.x, y: edge))
        leader.addLine(to: CGPoint(x: marker.x, y: center + (above ? 12 : -12)))
        leaders.stroke(leader, with: .color(.secondary.opacity(0.5)), lineWidth: 1)
        let rect = CGRect(x: marker.x - 2.5, y: edge - 2.5, width: 5, height: 5)
        switch marker.event.kind {
        case .now:
            let tick = CGRect(x: marker.x - 0.5, y: above ? edge : edge - 4, width: 1, height: 4)
            context.fill(Path(tick), with: .color(.primary.opacity(0.7)))
            context.fill(Path(ellipseIn: rect), with: .color(.primary))
        case .reset, .estimate:
            let diamond = Path { path in
                path.move(to: CGPoint(x: rect.midX, y: rect.minY - 1))
                path.addLine(to: CGPoint(x: rect.maxX + 1, y: rect.midY))
                path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY + 1))
                path.addLine(to: CGPoint(x: rect.minX - 1, y: rect.midY))
                path.closeSubpath()
            }
            context.fill(diamond, with: .color(PaceColors.time))
        case .apiCredits: context.fill(Path(ellipseIn: rect), with: .color(.teal))
        case .banked: context.fill(Path(ellipseIn: rect), with: .color(PaceColors.usage))
        case .credits: context.fill(Path(rect), with: .color(PaceColors.warning))
        }
        context.draw(Text(marker.event.label).font(.system(size: 10, weight: .semibold)),
                     at: CGPoint(x: marker.labelX, y: center - 6))
        context.draw(Text(marker.event.timestamp).font(.system(size: 10)).foregroundColor(.secondary),
                     at: CGPoint(x: marker.labelX, y: center + 6))
    }
}
