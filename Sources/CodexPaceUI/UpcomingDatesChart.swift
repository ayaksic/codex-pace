import CodexPaceCore
import SwiftUI

struct UpcomingDateSchedule {
    static let week: TimeInterval = 7 * 86_400

    struct Event {
        enum Kind { case reset, estimate, banked, credits }
        let date: Date
        let kind: Kind
        let label: String

        var timestamp: String { date.formatted(.dateTime.month(.abbreviated).day().hour().minute()) }
    }

    let anchor: Date?
    let events: [Event]
    let start: Date
    let end: Date
    let weekCount: Int

    @MainActor init(model: PaceViewModel) {
        let reset = model.weeklyResetTarget
        let futureReset = reset.flatMap { $0.date > model.now ? $0 : nil }
        anchor = futureReset?.date
        var dated: [Event] = []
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
            dated.append(Event(date: expiration, kind: .credits, label: "Credits expire"))
        }
        events = dated.sorted { $0.date < $1.date }
        start = events.first?.date ?? model.now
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

    func summary(projected: Bool) -> String {
        guard !events.isEmpty else { return "No upcoming dates available." }
        return events.map { event in
            var value = "\(event.label), \(event.timestamp)"
            if projected, let anchor, event.date >= anchor {
                let week = Int(event.date.timeIntervalSince(anchor) / Self.week) + 1
                value += ", projected week \(week)"
            }
            return value
        }.joined(separator: ". ")
    }
}

struct UpcomingDatesChart: View {
    let schedule: UpcomingDateSchedule
    let projected: Bool
    let scale: CGFloat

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
            return Marker(event: event, x: markerX, labelX: left + labelWidth / 2, lane: lane)
        }
    }

    var body: some View {
        if schedule.events.isEmpty {
            Text("No upcoming dates available.").foregroundStyle(.secondary)
                .font(.system(size: 11 * scale)).padding(.vertical, 8 * scale)
        } else {
            let markers = placeMarkers()
            let lanes = (markers.map(\.lane).max() ?? 0) + 1
            let top = CGFloat((lanes + 1) / 2) * laneHeight + 4
            let band = projected && schedule.anchor != nil ? bandHeight : 0
            Canvas { context, _ in
                context.scaleBy(x: scale, y: scale)
                var rail = Path()
                rail.move(to: CGPoint(x: inset, y: top + band / 2))
                let railEnd = band > 0 ? schedule.anchor.map(x) ?? width - inset : width - inset
                rail.addLine(to: CGPoint(x: railEnd, y: top + band / 2))
                context.stroke(rail, with: .color(.secondary), lineWidth: 1)
                if band > 0, let anchor = schedule.anchor {
                    drawWeeks(context, from: anchor, top: top)
                }
                for marker in markers {
                    drawMarker(marker, in: context, top: top, band: band)
                }
            }
            .frame(width: width * scale, height: (CGFloat(lanes) * laneHeight + band + 8) * scale)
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
            let startLabel = date.formatted(.dateTime.month(.abbreviated).day())
            let endLabel = Calendar.current.isDate(date, equalTo: stop, toGranularity: .month)
                ? stop.formatted(.dateTime.day()) : stop.formatted(.dateTime.month(.abbreviated).day())
            let label = labelStride == 1 ? "\(startLabel)–\(endLabel)" : startLabel
            let text = context.resolve(Text(label).font(.system(size: 10, weight: .medium)))
            let span = CGFloat(min(labelStride, schedule.weekCount - index)) * weekWidth
            guard text.measure(in: CGSize(width: CGFloat.infinity, height: CGFloat.infinity)).width + 2 <= span else { continue }
            let left = x(date)
            context.draw(text, at: CGPoint(x: labelStride == 1 ? left + span / 2 : left + 1, y: top + bandHeight / 2),
                         anchor: labelStride == 1 ? .center : .leading)
        }
    }

    private func drawMarker(_ marker: Marker, in context: GraphicsContext, top: CGFloat, band: CGFloat) {
        let above = marker.lane.isMultiple(of: 2)
        let edge = above ? top : top + band
        let center = edge + (above ? -1 : 1) * (17 + CGFloat(marker.lane / 2) * laneHeight)
        var leader = Path()
        leader.move(to: CGPoint(x: marker.x, y: edge))
        leader.addLine(to: CGPoint(x: marker.x, y: center + (above ? 12 : -12)))
        context.stroke(leader, with: .color(.secondary.opacity(0.5)), lineWidth: 1)
        let rect = CGRect(x: marker.x - 2.5, y: edge - 2.5, width: 5, height: 5)
        switch marker.event.kind {
        case .reset, .estimate:
            let diamond = Path { path in
                path.move(to: CGPoint(x: rect.midX, y: rect.minY - 1))
                path.addLine(to: CGPoint(x: rect.maxX + 1, y: rect.midY))
                path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY + 1))
                path.addLine(to: CGPoint(x: rect.minX - 1, y: rect.midY))
                path.closeSubpath()
            }
            context.fill(diamond, with: .color(PaceColors.time))
        case .banked: context.fill(Path(ellipseIn: rect), with: .color(PaceColors.usage))
        case .credits: context.fill(Path(rect), with: .color(PaceColors.warning))
        }
        context.draw(Text(marker.event.label).font(.system(size: 10, weight: .semibold)),
                     at: CGPoint(x: marker.labelX, y: center - 6))
        context.draw(Text(marker.event.timestamp).font(.system(size: 10)).foregroundColor(.secondary),
                     at: CGPoint(x: marker.labelX, y: center + 6))
    }
}
