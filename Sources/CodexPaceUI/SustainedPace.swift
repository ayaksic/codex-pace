import CodexPaceCore
import Foundation

/// A separate what-if projection. Only the comparison uses Adaptive's hour weights.
struct SustainedPace: Equatable {
    // Allow for subtraction of fractional balances on a 0–100 scale.
    private static let roundoff = 2 * (100.0).ulp
    let perHour: Double
    let date: Date
    let balance: Double

    init?(usedInTwoHours used: Double, reading: WeeklyUsageReading, forecast: ActiveForecast) {
        guard used + Self.roundoff >= 9, reading.remainingPercent > 0, forecast.hours.adaptive != nil else { return nil }
        let hours = forecast.hours
        let rate = used / 2
        let untilEmpty = reading.remainingPercent * 3600 / rate
        let available = hours.seconds(from: reading.date, to: hours.deadline)
        let end = untilEmpty <= available
            ? hours.advancingActiveTime(reading.date, by: untilEmpty) : hours.deadline
        let left = untilEmpty <= available ? 0 : reading.remainingPercent - rate * available / 3600
        // Compare at the earlier endpoint. Both scenarios might reach zero before reset.
        guard let blueUse = forecast.projectedUse(units: hours.units(from: reading.date, to: end)),
              reading.remainingPercent - blueUse - left + Self.roundoff >= 5 else { return nil }
        perHour = rate
        date = end
        balance = left
    }
}

/// Local account polls only. Keep enough evidence to check the whole confirmation
/// period even if History wasn't open, independently of the one-hour Recent rate.
struct SustainedUsage {
    private static let window: TimeInterval = 2 * 3600
    private static let confirmation: TimeInterval = 10 * 60
    private static let freshness: TimeInterval = 2 * 60
    static let lookback = window + confirmation + 2 * freshness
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
        if let last = polls.last, abs(last.resetsAt.timeIntervalSince(poll.resetsAt)) > 1
            || poll.remainingPercent > last.remainingPercent || poll.date.timeIntervalSince(last.date) > 5 * 60 {
            polls.removeAll()
        }
        let cutoff = poll.date.addingTimeInterval(-Self.lookback)
        if let first = polls.first, first.date < cutoff { polls.removeAll { $0.date < cutoff } }
        polls.append(poll)
    }

    private func boundary(at date: Date, before index: Int) -> Int? {
        guard let i = polls[..<index].lastIndex(where: { $0.date <= date }),
              date.timeIntervalSince(polls[i].date) <= Self.freshness else { return nil }
        return i
    }

    func projection(through snapshot: PaceSnapshot, forecast: ActiveForecast) -> SustainedPace? {
        guard accountID == snapshot.accountID, let last = polls.last, last.date == snapshot.fetchedAt,
              last.matches(window: snapshot.weeklyWindow), forecast.projectedRate != nil else { return nil }
        let since = last.date.addingTimeInterval(-Self.confirmation)
        var latest: SustainedPace?
        var next = last.date
        // Recheck each poll against the same schedule and historical profile as the
        // displayed line. Reuse the exact live forecast for the current comparison.
        for index in polls.indices.reversed() {
            let poll = polls[index]
            let hour = poll.date.addingTimeInterval(-3600)
            guard next.timeIntervalSince(poll.date) <= Self.freshness,
                  let middle = boundary(at: hour, before: index),
                  let start = boundary(at: poll.date.addingTimeInterval(-Self.window), before: middle),
                  polls[start].matches(window: snapshot.weeklyWindow) else { return nil }
            let used = polls[start].remainingPercent - poll.remainingPercent
            let blue: ActiveForecast
            if poll.date == last.date {
                blue = forecast
            } else {
                // Coverage needs a check at or before the boundary. Recent uses
                // the first check inside the hour, just as it does in the live UI.
                let recent = polls[polls[middle].date == hour ? middle : middle + 1]
                let rate = (recent.remainingPercent - poll.remainingPercent) * 3600 / poll.date.timeIntervalSince(recent.date)
                let window = UsageWindow(usedPercent: 100 - poll.remainingPercent,
                                         durationMinutes: snapshot.weeklyWindow.durationMinutes, resetsAt: poll.resetsAt)
                blue = ActiveForecast(hours: forecast.hours, snapshot: PaceSnapshot(weeklyWindow: window, fetchedAt: poll.date),
                                      now: poll.date, fresh: true, recent: rate, allowsStop: false,
                                      recentStart: recent.date, basis: forecast.basis)
            }
            guard let pace = SustainedPace(usedInTwoHours: used, reading: poll, forecast: blue) else { return nil }
            if latest == nil { latest = pace }
            if poll.date <= since { return latest }
            next = poll.date
        }
        return nil
    }
}
