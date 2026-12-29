import CodexPaceCore
import Foundation

/// Amber uses the steady two-hour rate to qualify, then tapers toward
/// the usual rate for each upcoming active hour.
struct SustainedPace: Equatable {
    struct Point: Equatable {
        let date: Date
        let balance: Double
    }

    // Allow for subtraction of fractional balances on a 0–100 scale.
    private static let roundoff = 2 * (100.0).ulp
    private static let decay = log(2.0) / 2 // per active hour
    let perHour: Double
    let isTapered: Bool
    let waypoints: [Point]
    let date: Date
    let balance: Double

    var explanation: String {
        isTapered
            ? "Amber starts at your two-hour average. That rate’s influence halves every two active hours as your usual hourly pattern takes over."
            : "With limited history, amber holds your two-hour average through active hours."
    }

    /// Keep the original endpoint for the five-point test, even when
    /// tapering would yield a smaller gap or avoid running out entirely.
    fileprivate static func steadyOutcome(usedInTwoHours used: Double, reading: WeeklyUsageReading,
                                         forecast: ActiveForecast) -> Point? {
        guard used + roundoff >= 9, reading.remainingPercent > 0, forecast.hours.adaptive != nil else { return nil }
        let hours = forecast.hours
        let rate = used / 2
        let untilEmpty = reading.remainingPercent * 3600 / rate
        let available = hours.seconds(from: reading.date, to: hours.deadline)
        let end = untilEmpty <= available
            ? hours.advancingActiveTime(reading.date, by: untilEmpty) : hours.deadline
        let left = untilEmpty <= available ? 0 : reading.remainingPercent - rate * available / 3600
        // Compare at the earlier endpoint. Both scenarios might reach zero before reset.
        guard let blueUse = forecast.projectedUse(units: hours.units(from: reading.date, to: end)),
              reading.remainingPercent - blueUse - left + roundoff >= 5 else { return nil }
        return Point(date: end, balance: left)
    }

    init?(usedInTwoHours used: Double, reading: WeeklyUsageReading, forecast: ActiveForecast) {
        guard let steady = Self.steadyOutcome(usedInTwoHours: used, reading: reading, forecast: forecast) else { return nil }
        let rate = used / 2
        perHour = rate
        guard let baseline = forecast.basis.historicalRate, let adaptive = forecast.hours.adaptive else {
            // Limited history: there is no learned baseline to taper toward.
            isTapered = false
            date = steady.date
            balance = steady.balance
            waypoints = forecast.hours.breaks.flatMap { [$0.start, $0.end] }
                .filter { reading.date < $0 && $0 < steady.date }
                .map { time in
                    let spent = rate * forecast.hours.seconds(from: reading.date, to: time) / 3600
                    return Point(date: time, balance: reading.remainingPercent - spent)
                }
            return
        }

        isTapered = true
        var points = [Point]()
        var active = 0.0
        var left = reading.remainingPercent
        var end = forecast.hours.deadline
        for segment in adaptive.segments where segment.end > reading.date {
            let start = max(reading.date, segment.start)
            if segment.weight > 0 {
                let duration = segment.end.timeIntervalSince(start) / 3600
                let normal = baseline * segment.weight
                let excess = (rate - normal) * exp(-Self.decay * active)
                // Integrate the changing rate within this clock hour. Only the
                // historical rate uses the hour weight. Quiet time freezes both clocks.
                func spent(_ hours: Double) -> Double {
                    normal * hours - excess * expm1(-Self.decay * hours) / Self.decay
                }
                var span = duration
                let total = spent(duration)
                let empty = total + Self.roundoff >= left
                if empty {
                    // The integral is monotone. Find the first zero independently
                    // of the samples used for drawing, to within a millisecond.
                    var low = 0.0
                    while (span - low) * 3600 > 0.001 {
                        let mid = (low + span) / 2
                        if spent(mid) >= left { span = mid } else { low = mid }
                    }
                    end = start.addingTimeInterval(span * 3600)
                }
                for offset in stride(from: 0.25, to: span, by: 0.25) {
                    let remaining = left - spent(offset)
                    // The runout bound can be a fraction of a millisecond past an exact sample.
                    guard remaining > Self.roundoff else { break }
                    points.append(Point(date: start.addingTimeInterval(offset * 3600), balance: remaining))
                }
                if empty {
                    left = 0
                    break
                }
                left -= total
                active += duration
            }
            if segment.end < end { points.append(Point(date: segment.end, balance: left)) }
        }
        date = end
        balance = left
        waypoints = points
    }
}

/// Local account polls only. Keep enough evidence to check the whole confirmation
/// period even if History wasn't open, independently of the one-hour Recent rate.
struct SustainedUsage {
    private static let window: TimeInterval = 2 * 3600
    private static let confirmation: TimeInterval = 10 * 60
    private static let maximumConfirmationGap: TimeInterval = 150
    // Only amber's local poll history tolerates corrections to the reported reset.
    private static func sameReset(_ a: Date, _ b: Date) -> Bool {
        abs(a.timeIntervalSince(b)) <= 60
    }

    private static let boundaryFreshness: TimeInterval = 2 * 60
    // The first confirming poll can precede the ten-minute cutoff by a full gap.
    static let lookback = window + confirmation + maximumConfirmationGap + boundaryFreshness
    private var accountID: String?
    private var polls: [WeeklyUsageReading] = []

    mutating func record(_ snapshot: PaceSnapshot) {
        if accountID != snapshot.accountID {
            polls.removeAll()
            accountID = snapshot.accountID
        }
        let window = snapshot.weeklyWindow
        guard (0...100).contains(window.usedPercent), snapshot.fetchedAt >= window.startedAt,
              snapshot.fetchedAt < window.resetsAt else {
            polls.removeAll()
            return
        }
        append(WeeklyUsageReading(date: snapshot.fetchedAt, remainingPercent: window.usageRemainingPercent,
                                  resetsAt: window.resetsAt))
    }

    mutating func restore(_ earlier: [WeeklyUsageReading], before snapshot: PaceSnapshot) {
        guard accountID == snapshot.accountID, let first = polls.first else { return }
        let live = polls
        polls = []
        for poll in earlier where poll.date < first.date && poll.date >= snapshot.weeklyWindow.startedAt {
            append(poll)
        }
        for poll in live { append(poll) }
    }

    private mutating func append(_ poll: WeeklyUsageReading) {
        if polls.last?.date == poll.date { polls.removeLast() }
        if let last = polls.last, !Self.sameReset(last.resetsAt, poll.resetsAt)
            || poll.remainingPercent > last.remainingPercent || poll.date.timeIntervalSince(last.date) > 5 * 60 {
            polls.removeAll()
        }
        let cutoff = poll.date.addingTimeInterval(-Self.lookback)
        if let first = polls.first, first.date < cutoff { polls.removeAll { $0.date < cutoff } }
        polls.append(poll)
    }

    private func boundary(at date: Date, before index: Int) -> Int? {
        guard let i = polls[..<index].lastIndex(where: { $0.date <= date }),
              date.timeIntervalSince(polls[i].date) <= Self.boundaryFreshness else { return nil }
        return i
    }

    func projection(through snapshot: PaceSnapshot, forecast: ActiveForecast) -> SustainedPace? {
        guard accountID == snapshot.accountID, let last = polls.last, last.date == snapshot.fetchedAt,
              Self.sameReset(last.resetsAt, snapshot.weeklyWindow.resetsAt), forecast.projectedRate != nil else { return nil }
        let since = last.date.addingTimeInterval(-Self.confirmation)
        var latest: SustainedPace?
        var next = last.date
        // Recheck each poll against the same schedule and historical profile as the
        // displayed line. Reuse the exact live forecast for the current comparison.
        for index in polls.indices.reversed() {
            let poll = polls[index]
            let hour = poll.date.addingTimeInterval(-3600)
            guard next.timeIntervalSince(poll.date) <= Self.maximumConfirmationGap,
                  let middle = boundary(at: hour, before: index),
                  let start = boundary(at: poll.date.addingTimeInterval(-Self.window), before: middle),
                  Self.sameReset(polls[start].resetsAt, snapshot.weeklyWindow.resetsAt) else { return nil }
            let used = polls[start].remainingPercent - poll.remainingPercent
            if poll.date == last.date {
                guard let pace = SustainedPace(usedInTwoHours: used, reading: poll, forecast: forecast) else { return nil }
                latest = pace
            } else {
                // Coverage needs a check at or before the boundary. Recent uses
                // the first check inside the hour, just as it does in the live UI.
                let recent = polls[polls[middle].date == hour ? middle : middle + 1]
                let rate = (recent.remainingPercent - poll.remainingPercent) * 3600 / poll.date.timeIntervalSince(recent.date)
                let window = UsageWindow(usedPercent: 100 - poll.remainingPercent,
                                         durationMinutes: snapshot.weeklyWindow.durationMinutes, resetsAt: poll.resetsAt)
                let blue = ActiveForecast(hours: forecast.hours, snapshot: PaceSnapshot(weeklyWindow: window, fetchedAt: poll.date),
                                          now: poll.date, fresh: true, recent: rate, allowsStop: false,
                                          recentStart: recent.date, basis: forecast.basis)
                guard SustainedPace.steadyOutcome(usedInTwoHours: used, reading: poll, forecast: blue) != nil else { return nil }
            }
            if poll.date <= since { return latest }
            next = poll.date
        }
        return nil
    }
}
