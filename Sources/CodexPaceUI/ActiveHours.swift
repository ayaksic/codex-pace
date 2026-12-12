import Foundation
import CodexPaceCore

/// A fixed Eastern schedule. The deadline already excludes the final manual idle block.
struct ActiveHours {
    let start: Date
    let deadline: Date
    let breaks: [DateInterval]

    init(start: Date, deadline: Date) {
        self.start = start
        self.deadline = deadline
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        var day = calendar.startOfDay(for: start)
        var intervals: [DateInterval] = []
        while day < deadline {
            guard let morning = calendar.date(bySettingHour: 3, minute: 0, second: 0, of: day),
                  let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            let lower = max(start, morning)
            let upper = min(deadline, morning.addingTimeInterval(3.5 * 3600))
            if lower < upper { intervals.append(DateInterval(start: lower, end: upper)) }
            day = next
        }
        breaks = intervals
    }

    func seconds(from date: Date, to end: Date) -> TimeInterval {
        let elapsed = end.timeIntervalSince(date)
        return max(0, elapsed - breaks.reduce(0) {
            $0 + max(0, min(end, $1.end).timeIntervalSince(max(date, $1.start)))
        })
    }

    var duration: TimeInterval { seconds(from: start, to: deadline) }

    func percent(at date: Date) -> Double {
        guard duration > 0 else { return 0 }
        return min(100, 100 * seconds(from: date, to: deadline) / duration)
    }

    func advancing(_ date: Date, by seconds: TimeInterval) -> Date {
        var result = date.addingTimeInterval(seconds)
        for pause in breaks where pause.end > date && pause.start < result {
            result.addTimeInterval(pause.end.timeIntervalSince(max(date, pause.start)))
        }
        return result
    }

    func boundaries(from date: Date, to end: Date) -> [Date] {
        breaks.flatMap { [$0.start, $0.end] }.filter { date < $0 && $0 < end }
    }
}

struct ActiveForecast {
    let hours: ActiveHours
    let remaining: TimeInterval
    let position: Double?
    let rates: PaceHourlyRates?
    let runout: Date?
    let stop: Date?

    init(hours: ActiveHours, snapshot: PaceSnapshot, now: Date, fresh: Bool,
         recent: Double?, allowsStop: Bool) {
        self.hours = hours
        remaining = hours.seconds(from: now, to: hours.deadline)
        let balance = snapshot.weeklyWindow.usageRemainingPercent
        let gap = hours.percent(at: now) - balance
        position = fresh && remaining > 0 && balance > 0 ? (-gap * 10).rounded() / 10 : nil
        let available = hours.seconds(from: snapshot.fetchedAt, to: hours.deadline)
        guard position != nil, let recent, available > 0 else {
            rates = nil
            runout = nil
            stop = nil
            return
        }
        let budget = balance * 3600 / available
        rates = PaceHourlyRates(recentPerHour: recent, remainingPerHour: budget)
        runout = recent > budget ? hours.advancing(snapshot.fetchedAt, by: balance * 3600 / recent) : nil
        stop = allowsStop && recent > budget && gap > 0
            ? hours.advancing(now, by: remaining - hours.duration * balance / 100) : nil
    }

    var help: String {
        guard let rates else { return remaining == 0 ? "No active time left" : "Recent rate unavailable" }
        let reduction = rates.recentPerHour > rates.remainingPerHour
            ? "Slow down (\(Int(ceil(100 * (1 - rates.remainingPerHour / rates.recentPerHour))))%)\n" : ""
        return reduction + rates.summary
    }
}
