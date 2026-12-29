import SwiftUI

struct HistoryProjection: Equatable {
    enum Kind: Equatable { case runout, stop, balance(Double), sustained(balance: Double, perHour: Double) }
    let kind: Kind
    let date: Date

    private func sustainedOutcome(_ balance: Double) -> String {
        let result = balance == 0 ? "Runout" : "≈\(balance.formatted(.number.precision(.fractionLength(1))))% left"
        return "\(result) \(date.paceTimestamp)"
    }

    @MainActor func hoverText(at now: Date, scale: CGFloat) -> Text {
        guard case .sustained(let balance, let rate) = kind else { return Text(verbatim: description(at: now)) }
        let label = HourlyRateLabel.sustained(rate, fontSize: PaceMenuLayout.historyLabelSize * scale)
        return Text("\(label.text) · \(sustainedOutcome(balance))")
    }

    @MainActor func description(at now: Date) -> String {
        let title: String
        switch kind {
        case .runout: title = "Runout"
        case .stop: title = "Stop until"
        case .balance(let amount): title = "Projected \(amount.formatted(.number.precision(.fractionLength(1))))% left"
        case .sustained(let balance, let rate):
            let label = HourlyRateLabel.sustained(rate, fontSize: PaceMenuLayout.historyLabelSize)
            return "\(label.spokenText) · \(sustainedOutcome(balance))"
        }
        let stamp = date.paceTimestamp
        let remaining = Duration.seconds(max(0, floor(date.timeIntervalSince(now))))
        let countdown = remaining.formatted(.units(allowed: [.days, .hours, .minutes, .seconds], width: .narrow))
        return "\(title)  \(stamp)  (\(countdown))"
    }
}

struct HistoryProjectionTrack {
    let projection: HistoryProjection
    let origin: CGPoint
    let endpoint: CGPoint

    var waypoints: [CGPoint] = []
    var pathPoints: [CGPoint] { [origin] + waypoints + [bend, endpoint] }

    // On a shortened pacing window the seven-day Stop until date can fall
    // off the horizontal intersection. Mark its actual time on the pink line.
    var bend: CGPoint {
        projection.kind == .stop ? CGPoint(x: endpoint.x, y: origin.y) : endpoint
    }

    static func hovered(at point: CGPoint, tracks: [Self], scale: CGFloat) -> [HistoryProjection] {
        guard let origin = tracks.first?.origin else { return [] }
        if hypot(point.x - origin.x, point.y - origin.y) <= 4 * scale {
            return tracks.map(\.projection)
        }
        let nearest = tracks.map { track in
            let points = track.pathPoints
            let closest = zip(points, points.dropFirst()).map { distance(from: point, to: $0, $1) }.min()
            return (projection: track.projection, distance: closest ?? CGFloat.infinity)
        }.min { $0.distance < $1.distance }
        guard let nearest, nearest.distance <= 5 * scale else { return [] }
        return [nearest.projection]
    }

    private static func distance(from point: CGPoint, to start: CGPoint, _ end: CGPoint) -> CGFloat {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let squaredLength = dx * dx + dy * dy
        guard squaredLength > 0 else { return hypot(point.x - start.x, point.y - start.y) }
        let fraction = ((point.x - start.x) * dx + (point.y - start.y) * dy) / squaredLength
        let t = min(1, max(0, fraction))
        return hypot(point.x - start.x - t * dx, point.y - start.y - t * dy)
    }
}

struct HistoryQuietBand {
    let interval: DateInterval
    let rect: CGRect

    init(_ interval: DateInterval, chart: CGRect, start: Date, duration: TimeInterval) {
        self.interval = interval
        func x(_ date: Date) -> CGFloat {
            chart.minX + date.timeIntervalSince(start) / duration * chart.width
        }
        rect = CGRect(x: x(interval.start), y: chart.minY,
                      width: x(interval.end) - x(interval.start), height: chart.height)
    }

    var label: String {
        let calendar = UsagePatterns.eastern
        func time(_ date: Date) -> String {
            let hour = calendar.component(.hour, from: date)
            let minute = calendar.component(.minute, from: date)
            let minutes = minute == 0 ? "" : String(format: ":%02d", minute)
            return "\((hour + 11) % 12 + 1)\(minutes)\(hour < 12 ? "A" : "P")"
        }
        return "\(time(interval.start))-\(time(interval.end))"
    }
}

/// Keep pointer movement independent of the potentially large history canvas.
struct HistoryHoverLayer: View {
    let draw: (GraphicsContext, CGSize, CGPoint) -> Void
    @State private var location: CGPoint?

    var body: some View {
        Canvas { context, size in
            if let location { draw(context, size, location) }
        }
        .contentShape(Rectangle())
        .onContinuousHover { phase in
            switch phase {
            case .active(let point): location = point
            case .ended: location = nil
            }
        }
    }
}
