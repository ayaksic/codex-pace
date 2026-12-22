import Foundation
import CodexPaceCore

/// Eastern wall-clock slots. Token history is hourly, the fixed break ends on a half hour.
struct QuietWindow: Equatable, Sendable {
    let start: Int
    let count: Int
    func contains(_ slot: Int) -> Bool { (slot - start + 48) % 48 < count }

    static func longest(_ quiet: [Bool]) -> Self? {
        guard quiet.contains(false) else { return nil }
        var best = 0
        var length = 0
        for i in quiet.indices where quiet[i] && !quiet[(i + 23) % 24] {
            var n = 1
            while n < 24 && quiet[(i + n) % 24] { n += 1 }
            if n > length { best = i; length = n }
        }
        guard length >= 2 else { return Self(start: 0, count: 0) }
        let first = (best + max(0, length - 10) / 2) % 24
        return Self(start: first * 2, count: min(length, 10) * 2)
    }

    var compactLabel: String {
        guard count > 0 else { return "None" }
        func time(_ slot: Int) -> String {
            let hour = slot % 48 / 2
            return "\(hour)\(slot % 2 == 0 ? "" : ":30")"
        }
        if start > 0 && start + count < 24 { return "\(time(start))–\(time(start + count)) AM" }
        return "\(time(start))–\(time(start + count))"
    }

    var label: String { count == 0 ? "No recurring quiet hours" : scheduleTime + " Eastern" }

    var scheduleTime: String {
        guard count > 0 else { return "None" }
        func time(_ slot: Int) -> String {
            let h = slot % 48 / 2
            return "\(h % 12 == 0 ? 12 : h % 12)\(slot % 2 == 0 ? "" : ":30") \(h < 12 ? "AM" : "PM")"
        }
        return "\(time(start))–\(time(start + count))"
    }
}

struct QuietHours: Sendable, Equatable {
    struct Day: Sendable, Equatable {
        let window: QuietWindow
        let dates: Int
        let specific: Bool
    }

    private static let eastern = UsagePatterns.eastern
    static let names = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
    static let fixed = QuietHours(start: 6, count: 7, learned: false)
    let overall: QuietWindow
    let learned: Bool
    private(set) var weekdays: [Day] = []

    init(start: Int, count: Int, learned: Bool) {
        overall = QuietWindow(start: start, count: count)
        self.learned = learned
    }

    func window(at date: Date) -> QuietWindow {
        weekdays.isEmpty ? overall : weekdays[Self.eastern.component(.weekday, from: date) - 1].window
    }

    var count: Int { overall.count }
    var hasBreak: Bool { weekdays.isEmpty ? overall.count > 0 : weekdays.contains { $0.window.count > 0 } }
    var label: String {
        guard !weekdays.isEmpty else { return overall.label }
        return [1,2,3,4,5,6,0].map { index in
            let day = weekdays[index]
            let source = day.specific ? "\(day.dates) dates" : learned ? "overall" : "default"
            return "\(Self.names[index])  \(day.window.label) (\(source))"
        }.joined(separator: "\n")
    }

    func includesActiveTime(_ hour: Int) -> Bool {
        func active(_ window: QuietWindow) -> Bool {
            !window.contains(hour * 2) || !window.contains(hour * 2 + 1)
        }
        return weekdays.isEmpty ? active(overall) : weekdays.contains { active($0.window) }
    }

    private struct Evidence {
        var dates = 0
        var observed = Array(repeating: 0, count: 24)
        var total = Array(repeating: 0.0, count: 24)
        var active = Array(repeating: 0.0, count: 24)

        mutating func add(hours: Set<Int>, available: Set<Int>, weight: Double) {
            dates += 1
            for h in available {
                observed[h] += 1
                total[h] += weight
                if hours.contains(h) { active[h] += weight }
            }
        }

        func estimate(pooled: Evidence? = nil) -> QuietWindow? {
            guard dates >= 5 else { return nil }
            let quiet = observed.indices.map { h in
                guard observed[h] >= 5 else { return false }
                // Two pooled votes temper sparse weekdays without counting them
                // toward the minimum number of distinct dates.
                if let pooled, pooled.observed[h] >= 5 {
                    let rate = pooled.active[h] / pooled.total[h]
                    return active[h] + 2 * rate < (total[h] + 2) / 2
                }
                return active[h] < total[h] / 2
            }
            guard let window = QuietWindow.longest(quiet),
                  window.count > 0 || observed.allSatisfy({ $0 >= 5 }) else { return nil }
            return window
        }
    }

    static func learn(_ workload: WorkloadHistory?, asOf now: Date) -> Self {
        guard let workload, !workload.partial else { return .fixed }
        let end = eastern.dateInterval(of: .hour, for: min(now, workload.asOf))!.start
        let start = eastern.date(byAdding: .day, value: -HistoryWindow.days, to: end)!
        let recent = eastern.date(byAdding: .day, value: -14, to: end)!
        // Cached context can dwarf the actual work of a short background turn.
        // Use a quarter of the typical nonempty hour, excluding incomplete hours.
        let volumes = workload.hours.compactMap { row -> Int? in
            guard row.date >= recent, row.date < end, row.fresh + row.output > 0 else { return nil }
            return row.fresh + row.output
        }.sorted()
        let threshold: Double
        if volumes.isEmpty {
            threshold = 1
        } else {
            let lower = volumes[(volumes.count - 1) / 2]
            let upper = volumes[volumes.count / 2]
            threshold = (Double(lower) + Double(upper)) / 8
        }
        var active = [Date: Set<Int>]()
        for row in workload.hours where row.date >= start && row.date < end
            && Double(row.fresh + row.output) >= threshold {
            active[eastern.startOfDay(for: row.date), default: []].insert(eastern.component(.hour, from: row.date))
        }
        var pooled = Evidence()
        var byDay = Array(repeating: Evidence(), count: 7)
        for date in active.keys.sorted() {
            let worked = active[date]!
            let next = eastern.date(byAdding: .day, value: 1, to: date)!
            var available = Set<Int>()
            var recentHours = Set<Int>()
            // Only completed hours. The repeated fall hour gets one vote and
            // the missing spring hour gets none.
            for t in stride(from: max(start, date), to: min(next, end), by: 3600) {
                let hour = eastern.component(.hour, from: t)
                available.insert(hour)
                if t >= recent { recentHours.insert(hour) }
            }
            if !worked.isDisjoint(with: recentHours) {
                pooled.add(hours: worked, available: recentHours, weight: 1)
            }
            let age = eastern.dateComponents([.day], from: date, to: eastern.startOfDay(for: end)).day!
            let index = eastern.component(.weekday, from: date) - 1
            byDay[index].add(hours: worked, available: available, weight: pow(0.5, Double(age / 7)))
        }
        let base = pooled.estimate()
        let overall = base ?? Self.fixed.overall
        let days = byDay.map { evidence in
            let window = evidence.estimate(pooled: pooled)
            return Day(window: window ?? overall, dates: evidence.dates, specific: window != nil)
        }
        var result = Self(start: overall.start, count: overall.count, learned: base != nil)
        if days.contains(where: { $0.specific }) { result.weekdays = days }
        return result
    }

    func intervals(from start: Date, to deadline: Date) -> [DateInterval] {
        var result = [DateInterval]()
        var cursor = start
        guard hasBreak else { return [] }
        while cursor < deadline {
            let boundary = (floor(cursor.timeIntervalSince1970 / 1800) + 1) * 1800
            let end = min(deadline, Date(timeIntervalSince1970: boundary))
            let parts = Self.eastern.dateComponents([.hour, .minute], from: cursor)
            if window(at: cursor).contains(parts.hour! * 2 + parts.minute! / 30) {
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
    private let recentWeight: Double
    enum Basis {
        case recent
        case adaptive(Double?)

        var historicalRate: Double? {
            if case .adaptive(let rate) = self { return rate }
            return nil
        }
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
        // Use the actual observation span so a late first poll or a gap
        // cannot give a short sample the weight of a full hour.
        let start = snapshot.weeklyWindow.startedAt
        let span = reading.timeIntervalSince(max(recentStart ?? start, start))
        recentWeight = recent == nil ? 0 : min(0.75, max(0, span) / 3600)
        guard position != nil, available > 0 else {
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
        let budget = balance * 3600 / available
        rates = recent.map { PaceHourlyRates(recentPerHour: $0, remainingPerHour: budget * factor) }
        let normalized = recent.map { $0 / factor }
        let limitedAndIdle = if case .adaptive(nil) = basis { recent == 0 } else { false }
        guard let later = basis.historicalRate ?? normalized, !limitedAndIdle else {
            projectedRate = nil
            projectedBalance = nil
            runout = nil
            stop = nil
            return
        }
        let initial = later + recentWeight * ((normalized ?? later) - later)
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
        guard projectedRate != nil else { return "" }
        switch basis {
        case .recent: return ""
        case .adaptive(nil): return "Limited history. Only the recent rate is available."
        case .adaptive(.some):
            guard rates != nil else { return "Forecast uses history alone until 15 minutes of recent readings are available." }
            let share = Int((100 * recentWeight).rounded())
            return "First hour uses \(share)% recent pace and \(100 - share)% history. Later hours use history."
        }
    }

    var help: String {
        guard let rates else { return remaining == 0 ? "No active time left" : "Recent rate unavailable" }
        let reduction = rates.recentPerHour > rates.remainingPerHour
            ? "Slow down (\(Int(ceil(100 * (1 - rates.remainingPerHour / rates.recentPerHour))))%)\n" : ""
        if let nextHourBudget {
            return reduction + "Recent usage: \(rates.recentPercent)/hour\n1h budget: \(nextHourBudget.formatted(.number.precision(.fractionLength(0...3))))%"
        }
        return reduction + rates.summary
    }
}
