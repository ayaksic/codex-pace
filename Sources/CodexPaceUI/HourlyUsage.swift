import Foundation
import CodexPaceCore

struct HourlyUsage: Sendable {
    struct Hour: Sendable {
        let hour: Int
        let rate: Double?
        let days: Int
        let shortened: Bool
        var preliminary: Bool { days > 0 && (days < 3 || shortened) }
    }

    private struct Observation {
        var seconds = 0.0
        var cost = 0.0
        var excluded = false
    }

    let hours: [Hour]
    let quiet: QuietHours

    init(readings: [WeeklyUsageReading], asOf now: Date) {
        let calendar = UsagePatterns.eastern
        let end = calendar.dateInterval(of: .hour, for: now)!.start
        let cutoff = calendar.date(byAdding: .day, value: -HistoryWindow.days, to: end)!
        let recent = calendar.date(byAdding: .day, value: -14, to: end)!
        var halves = [Date: Observation]()
        var samples = [Date: Observation]()
        var previous: WeeklyUsageReading?
        var low = 0.0
        for point in readings where point.date >= cutoff.addingTimeInterval(-1200) && point.date <= now {
            defer { previous = point }
            let hour = Date(timeIntervalSince1970: floor(point.date.timeIntervalSince1970 / 3600) * 3600)
            guard point.remainingPercent > 0, point.date <= point.resetsAt else {
                samples[hour, default: Observation()].excluded = true
                low = 0
                continue
            }
            guard let prior = previous else { low = point.remainingPercent; continue }
            let span = point.date.timeIntervalSince(prior.date)
            if abs(point.resetsAt.timeIntervalSince(prior.resetsAt)) > 1 || point.remainingPercent > low + 1 {
                if prior.date >= hour { samples[hour, default: Observation()].excluded = true }
                low = point.remainingPercent
                continue
            }
            guard span <= 1200, low > 0 else { low = point.remainingPercent; continue }
            // A one-point wobble and return must never charge the same point twice.
            let change = max(0, low - point.remainingPercent)
            low = min(low, point.remainingPercent)
            guard span > 0 else { continue }
            func add(_ key: Date, seconds: Double) {
                guard seconds > 0, key >= cutoff, key < end else { return }
                if key >= recent {
                    let split = key.addingTimeInterval(1800)
                    let first = max(0, min(point.date, split).timeIntervalSince(max(prior.date, key)))
                    for (slot, duration) in [(key, first), (split, seconds - first)] where duration > 0 {
                        halves[slot, default: Observation()].seconds += duration
                        halves[slot, default: Observation()].cost += change * duration / span
                    }
                }
                samples[key, default: Observation()].seconds += seconds
                samples[key, default: Observation()].cost += change * seconds / span
            }
            let inside = min(span, point.date.timeIntervalSince(hour))
            add(hour, seconds: inside)
            add(hour.addingTimeInterval(-3600), seconds: span - inside)
        }
        var votes = Array(repeating: [Date: Bool](), count: 48)
        for (slot, sample) in halves where sample.seconds >= 1500 {
            let hour = calendar.dateInterval(of: .hour, for: slot)!.start
            guard samples[hour]?.excluded == false else { continue }
            let index = QuietHours.index(slot)
            let day = calendar.startOfDay(for: slot)
            votes[index][day] = (votes[index][day] ?? true) && sample.cost == 0
        }
        quiet = QuietHours.learn(votes)
        // One vote per local day, including the repeated fall-back hour.
        var bins = Array(repeating: [Date: Observation](), count: 24)
        for (date, sample) in samples where !sample.excluded && sample.seconds >= 900 {
            let index = calendar.component(.hour, from: date)
            let day = calendar.startOfDay(for: date)
            var combined = bins[index][day] ?? Observation()
            combined.cost += sample.cost
            combined.seconds += sample.seconds
            bins[index][day] = combined
        }
        hours = bins.enumerated().map { index, days in
            let full = days.filter { $0.value.seconds >= 2700 }
            let selected = full.count >= 3 ? full : days
            let rates: [Double] = selected.flatMap { day, sample in
                Array(repeating: min(100, sample.cost * 3600 / sample.seconds),
                      count: HistoryWindow.weight(age: now.timeIntervalSince(day)))
            }.sorted()
            let n = selected.count
            let m = rates.count
            let rate = m == 0 ? nil : (rates[m / 2] + rates[(m - 1) / 2]) / 2
            return Hour(hour: index, rate: rate, days: n, shortened: selected.count > full.count)
        }
    }

    /// Integrate only complete coverage. Never substitute zero for missing hours.
    func estimate(from start: Date, to end: Date) -> (cost: Double, days: Int, preliminary: Bool)? {
        let calendar = UsagePatterns.eastern
        var cursor = start
        var cost = 0.0
        var days = Int.max
        var preliminary = false
        while cursor < end {
            let hour = hours[calendar.component(.hour, from: cursor)]
            guard let rate = hour.rate, let boundary = calendar.dateInterval(of: .hour, for: cursor)?.end,
                  boundary > cursor else { return nil }
            let next = min(end, boundary)
            cost += rate * next.timeIntervalSince(cursor) / 3600
            days = min(days, hour.days)
            preliminary = preliminary || hour.preliminary
            cursor = next
        }
        return (cost, days, preliminary)
    }
}

extension HourlyUsage {
    /// Allowance spent per weighted hour. Equal balances spanning a break
    /// count as idle time. Never bridge resets, refills or gaps over 12 hours.
    func historicalRate(readings: [WeeklyUsageReading], asOf now: Date) -> Double? {
        let cutoff = now.addingTimeInterval(-HistoryWindow.duration)
        let weights = AdaptivePace.weights(self)
        let calendar = UsagePatterns.eastern
        var cost = 0.0
        var exposure = 0.0
        var coverage = 0.0
        var low = 0.0
        var previous: WeeklyUsageReading?
        for point in readings where point.date >= cutoff && point.date <= now {
            defer { previous = point }
            guard let prior = previous, prior.remainingPercent > 0, prior.date < prior.resetsAt,
                  point.date <= point.resetsAt, abs(point.resetsAt.timeIntervalSince(prior.resetsAt)) <= 1,
                  point.date.timeIntervalSince(prior.date) <= 43200, point.remainingPercent <= low + 1 else {
                low = point.remainingPercent
                continue
            }
            defer { low = min(low, point.remainingPercent) }
            var cursor = prior.date
            let span = point.date.timeIntervalSince(cursor)
            while cursor < point.date {
                let hour = calendar.component(.hour, from: cursor)
                let start = floor(cursor.timeIntervalSince1970 / 3600) * 3600
                let half = cursor.timeIntervalSince1970 - start >= 1800 ? 1 : 0
                let end = min(point.date, Date(timeIntervalSince1970: start + Double(half + 1) * 1800))
                let active = end.timeIntervalSince(cursor)
                if !quiet.contains(hour * 2 + half) {
                    let recency = Double(HistoryWindow.weight(age: now.timeIntervalSince(cursor)))
                    coverage += active * weights[hour]
                    exposure += active * weights[hour] * recency
                    cost += max(0, low - point.remainingPercent) * active / span * recency
                }
                cursor = end
            }
        }
        guard coverage >= 24 * 3600, cost > 0 else { return nil }
        return 3600 * cost / exposure
    }
}
