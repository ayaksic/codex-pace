import Foundation
import CodexPaceCore

/// Half-hour slots in Eastern wall time. A zero count means no recurring break.
struct QuietHours: Sendable, Equatable {
    let start: Int
    let count: Int
    let learned: Bool
    static let fixed = QuietHours(start: 6, count: 7, learned: false)

    private static let eastern = UsagePatterns.eastern

    static func index(_ date: Date) -> Int {
        let parts = eastern.dateComponents([.hour, .minute], from: date)
        return parts.hour! * 2 + parts.minute! / 30
    }

    static func learn(_ votes: [[Date: Bool]]) -> Self {
        let known = votes.map { $0.count >= 5 }
        let quiet = votes.indices.map { i in
            known[i] && votes[i].values.filter { $0 }.count * 5 >= votes[i].count * 4
        }
        // Require evidence of activity elsewhere. A flat allowance alone tells us little.
        guard known.indices.contains(where: { known[$0] && !quiet[$0] }) else { return .fixed }
        var best = 0
        var length = 0
        for i in quiet.indices where quiet[i] && !quiet[(i + 47) % 48] {
            var n = 1
            while n < 48 && quiet[(i + n) % 48] { n += 1 }
            if n > length { best = i; length = n }
        }
        if length < 4 {
            return known.allSatisfy { $0 } ? Self(start: 0, count: 0, learned: true) : .fixed
        }
        // For unusually long stretches use the middle ten hours.
        return Self(start: (best + max(0, length - 20) / 2) % 48, count: min(length, 20), learned: true)
    }

    func contains(_ slot: Int) -> Bool { (slot - start + 48) % 48 < count }
    func includesActiveTime(_ hour: Int) -> Bool { !contains(hour * 2) || !contains(hour * 2 + 1) }

    var label: String {
        guard count > 0 else { return "No recurring quiet hours" }
        func time(_ slot: Int) -> String {
            let h = slot % 48 / 2
            return "\(h % 12 == 0 ? 12 : h % 12)\(slot % 2 == 0 ? "" : ":30") \(h < 12 ? "AM" : "PM")"
        }
        return "\(time(start))–\(time(start + count)) Eastern"
    }

    func intervals(from start: Date, to deadline: Date) -> [DateInterval] {
        var result = [DateInterval]()
        var cursor = start
        // Step in real time so spring gaps and both repeated fall hours are handled.
        while cursor < deadline && count > 0 {
            let boundary = (floor(cursor.timeIntervalSince1970 / 1800) + 1) * 1800
            let end = min(deadline, Date(timeIntervalSince1970: boundary))
            if contains(Self.index(cursor)) {
                if result.last?.end == cursor {
                    result[result.count - 1].end = end
                } else {
                    result.append(DateInterval(start: cursor, end: end))
                }
            }
            cursor = end
        }
        return result
    }
}

struct ActiveHours {
    let start: Date
    let deadline: Date
    let quiet: QuietHours
    let breaks: [DateInterval]
    let adaptive: AdaptivePace?

    init(start: Date, deadline: Date, profile: HourlyUsage? = nil) {
        self.start = start
        self.deadline = deadline
        quiet = profile?.quiet ?? .fixed
        let intervals = quiet.intervals(from: start, to: deadline)
        breaks = intervals
        adaptive = profile.map { AdaptivePace(profile: $0, start: start, deadline: deadline, breaks: intervals) }
    }

    func seconds(from date: Date, to end: Date) -> TimeInterval {
        let elapsed = end.timeIntervalSince(date)
        return max(0, elapsed - breaks.reduce(0) {
            $0 + max(0, min(end, $1.end).timeIntervalSince(max(date, $1.start)))
        })
    }

    // The middle gauge measures available clock time against a full seven-day week.
    func activeWeekPercent(at date: Date) -> Double {
        let week: TimeInterval = 168 * 3600
        return min(100, 100 * seconds(from: max(start, date), to: deadline) / week)
    }

    // Clock time stays literal for countdowns. Only the spending calculations use weights.
    func units(from date: Date, to end: Date) -> Double {
        guard let adaptive else { return seconds(from: date, to: end) }
        return max(0, adaptive.offset(at: end) - adaptive.offset(at: date))
    }

    var duration: TimeInterval { units(from: start, to: deadline) }

    func percent(at date: Date) -> Double {
        guard duration > 0 else { return 0 }
        return min(100, 100 * units(from: date, to: deadline) / duration)
    }

    func advancing(_ date: Date, by seconds: TimeInterval) -> Date {
        if let adaptive { return adaptive.advancing(date, by: seconds) }
        var result = date.addingTimeInterval(seconds)
        for pause in breaks where pause.end > date && pause.start < result {
            result.addTimeInterval(pause.end.timeIntervalSince(max(date, pause.start)))
        }
        return result
    }

    func boundaries(from date: Date, to end: Date) -> [Date] {
        if let adaptive { return adaptive.segments.map(\.end).filter { date < $0 && $0 < end } }
        return breaks.flatMap { [$0.start, $0.end] }.filter { date < $0 && $0 < end }
    }
}

struct ActiveForecast {
    let hours: ActiveHours
    let remaining: TimeInterval
    let position: Double?
    let rates: PaceHourlyRates?
    let runout: Date?
    let stop: Date?
    let projectedRate: Double?
    enum Basis {
        case recent
        case adaptive(Double?)
    }

    let basis: Basis
    private let firstHourUnits: Double
    let nextHourBudget: Double?
    let projectedBalance: Double?

    init(hours: ActiveHours, snapshot: PaceSnapshot, now: Date, fresh: Bool,
         recent: Double?, allowsStop: Bool, recentStart: Date? = nil, basis: Basis = .recent) {
        self.basis = basis
        self.hours = hours
        remaining = hours.seconds(from: now, to: hours.deadline)
        let balance = snapshot.weeklyWindow.usageRemainingPercent
        let gap = hours.percent(at: now) - balance
        position = fresh && remaining > 0 && balance > 0 ? (-gap * 10).rounded() / 10 : nil
        let reading = snapshot.fetchedAt
        let available = hours.units(from: reading, to: hours.deadline)
        firstHourUnits = hours.units(from: reading, to: min(reading.addingTimeInterval(3600), hours.deadline))
        nextHourBudget = hours.adaptive != nil && available > 0 && fresh && remaining > 0
            ? balance * firstHourUnits / available : nil
        guard position != nil, let recent, available > 0 else {
            rates = nil
            projectedRate = nil
            projectedBalance = nil
            runout = nil
            stop = nil
            return
        }
        // Remove the historical multiplier already represented in Recent. Treat actual
        // use during quiet hours as neutral evidence so a short overlap cannot amplify it.
        var factor = 1.0
        if hours.adaptive != nil, let recentStart, recentStart < reading {
            let span = reading.timeIntervalSince(recentStart)
            let quiet = span - hours.seconds(from: recentStart, to: reading)
            factor = (hours.units(from: recentStart, to: reading) + quiet) / span
        }
        let rate = recent / factor
        let budget = balance * 3600 / available
        rates = PaceHourlyRates(recentPerHour: recent, remainingPerHour: budget * factor)
        if case .adaptive(nil) = basis, rate == 0 {
            projectedRate = nil
            projectedBalance = nil
            runout = nil
            stop = nil
            return
        }
        let initial: Double
        let later: Double
        if case .adaptive(let baseline?) = basis {
            initial = 0.75 * rate + 0.25 * baseline
            later = baseline
        } else {
            initial = rate
            later = rate
        }
        projectedRate = initial
        let first = initial * firstHourUnits / 3600
        let total = first + later * (available - firstHourUnits) / 3600
        projectedBalance = max(0, balance - total)
        if total > balance {
            let units = first >= balance ? balance * 3600 / initial
                : firstHourUnits + (balance - first) * 3600 / later
            runout = hours.advancing(reading, by: units)
        } else {
            runout = nil
        }
        stop = allowsStop && total > balance && gap > 0
            ? hours.advancing(now, by: hours.units(from: now, to: hours.deadline) - hours.duration * balance / 100) : nil
    }

    func projectedUse(units: Double) -> Double? {
        guard let projectedRate else { return nil }
        if case .adaptive(let baseline?) = basis {
            return (projectedRate * min(firstHourUnits, units) + baseline * max(0, units - firstHourUnits)) / 3600
        }
        return projectedRate * units / 3600
    }

    var forecastExplanation: String {
        switch basis {
        case .recent: return ""
        case .adaptive(nil): return "Limited history. Only the recent rate is available."
        case .adaptive(.some): return "First hour uses 75% recent pace and 25% history. Later hours use history."
        }
    }

    var help: String {
        guard let rates else { return remaining == 0 ? "No active time left" : "Recent rate unavailable" }
        let reduction = rates.recentPerHour > rates.remainingPerHour
            ? "Slow down (\(Int(ceil(100 * (1 - rates.remainingPerHour / rates.recentPerHour))))%)\n" : ""
        if let nextHourBudget {
            return reduction + "Recent usage: \(rates.recentPercent)/hour\nNext hour budget: \(nextHourBudget.formatted(.number.precision(.fractionLength(0...3))))%"
        }
        return reduction + rates.summary
    }
}
