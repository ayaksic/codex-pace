import CodexPaceCore
import Foundation

private extension Array where Element == WeeklyUsageReading {
    func firstIndex(onOrAfter date: Date, from lower: Int = 0, through limit: Int? = nil) -> Int {
        var lo = lower, hi = limit ?? count
        while lo < hi {
            let mid = (lo + hi) / 2
            if self[mid].date < date { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }
}

private extension WeeklyUsageHistory {
    /// Both local logs and merged packets arrive in time order. A resumed session
    /// may repeat an old balance. Reject it without manufacturing gap coverage.
    var acceptedReadings: [WeeklyUsageReading] {
        var reset = Date.distantPast
        var low = 100.0
        return readings.filter { point in
            guard (0...100).contains(point.remainingPercent), point.date <= point.resetsAt else { return false }
            // Session timestamps for the same weekly reset can drift by several seconds.
            let shift = point.resetsAt.timeIntervalSince(reset)
            guard shift >= -5 else { return false }
            if shift > 5 {
                reset = point.resetsAt
                low = 100
            }
            guard point.remainingPercent <= low else { return false }
            low = point.remainingPercent
            return true
        }
    }
}

/// Precompute once per log refresh, never on the dashboard's one-second clock.
struct HistoryComparison: Sendable {
    let reset: Date
    let points: [WeeklyUsageReading]
    let previousReset: Date?
    let profile: HourlyUsage
    let historicalRate: Double?
    private let ghostCount: Int
    private let currentSince: Date?
    private let currentPercent: Int

    func currentDuration(window: UsageWindow, now: Date) -> String? {
        guard let currentSince, now >= currentSince, now < reset, reset == window.resetsAt,
              currentPercent == Int(window.usageRemainingPercent.rounded()) else { return nil }
        let minutes = Int(now.timeIntervalSince(currentSince) / 60)
        if minutes < 60 { return "\(minutes)m" }
        return "\(minutes / 60)h" + (minutes % 60 == 0 ? "" : " \(minutes % 60)m")
    }

    init(history: WeeklyUsageHistory, window: UsageWindow, asOf: Date? = nil, workload: WorkloadHistory? = nil) {
        let cutoff = asOf ?? history.readings.last?.date ?? window.startedAt
        let readings = history.acceptedReadings
        profile = HourlyUsage(readings: readings, asOf: cutoff, quiet: .learn(workload, asOf: cutoff))
        historicalRate = history.isPartial ? nil : profile.historicalRate(
            readings: readings, asOf: cutoff)
        reset = window.resetsAt
        // Until usage starts, each poll can advertise a fresh full week.
        // Measure age against that poll's own deadline, since the deadline
        // can keep moving for much longer than the first couple of minutes.
        let duration = window.resetsAt.timeIntervalSince(window.startedAt)
        let previous = readings.last { reading in
            let remaining = reading.resetsAt.timeIntervalSince(reading.date)
            guard reading.date < window.startedAt, reading.resetsAt < window.resetsAt - 2 * 60,
                  remaining > 0, remaining <= duration + 1 else { return false }
            return reading.resetsAt <= window.startedAt || reading.remainingPercent < 100
                || duration - remaining >= 2 * 60
        }?.resetsAt
        previousReset = previous
        let alignedReadings: [WeeklyUsageReading] = readings.compactMap { reading in
            if reading.matches(window: window) {
                return reading.date >= window.startedAt ? reading : nil
            }
            guard let previous, reading.date < window.startedAt,
                  abs(previous.timeIntervalSince(reading.resetsAt)) <= 1 else { return nil }
            let aligned = reading.date.addingTimeInterval(window.resetsAt.timeIntervalSince(previous))
            guard aligned >= window.startedAt, aligned <= window.resetsAt else { return nil }
            return WeeklyUsageReading(date: aligned, remainingPercent: reading.remainingPercent, resetsAt: previous)
        }
        // Accepted balances only decrease within a reset. The first matching
        // displayed value starts the timer even if subsequent polls repeat it.
        let percent = Int(window.usageRemainingPercent.rounded())
        currentPercent = percent
        currentSince = readings.first {
            $0.matches(window: window) && $0.date >= window.startedAt && $0.date <= cutoff
                && Int($0.remainingPercent.rounded()) == percent
        }?.date
        points = alignedReadings
        ghostCount = alignedReadings.prefix { $0.resetsAt == previous }.count
    }

    /// The two aligned series are individually sorted. Use the nearest actual
    /// observation inside a drawn segment, never a projected balance.
    func recorded(at date: Date, ghost: Bool) -> Double? {
        let range = ghost ? 0..<ghostCount : ghostCount..<points.count
        let i = points.firstIndex(onOrAfter: date, from: range.lowerBound, through: range.upperBound)
        if i < range.upperBound, points[i].date == date { return points[i].remainingPercent }
        guard i > range.lowerBound, i < range.upperBound else { return nil }
        let left = points[i - 1], right = points[i]
        guard right.date.timeIntervalSince(left.date) <= Self.segmentLimit else { return nil }
        return date.timeIntervalSince(left.date) <= right.date.timeIntervalSince(date)
            ? left.remainingPercent : right.remainingPercent
    }

    static let segmentLimit: TimeInterval = 20 * 60

    /// Never interpolate through a gap. Equal bracketing observations allow an approximate match.
    func ghost(at date: Date) -> Double? {
        let i = points.firstIndex(onOrAfter: date, through: ghostCount)
        guard i < ghostCount else { return nil }
        let point = points[i]
        if point.date == date { return point.remainingPercent }
        guard i > 0, point.date.timeIntervalSince(points[i - 1].date) <= 6 * 3600,
              points[i - 1].remainingPercent == point.remainingPercent else { return nil }
        return point.remainingPercent
    }
}

struct UsagePatterns {
    struct Block {
        let start: Date
        let samples: Int
        let sameWeekday: Bool
        let typical: Double?
        let budget: Double
        let estimate: Double?
        let preliminary: Bool
        let hourly: Bool
        var difference: Double? { estimate.map { $0 - budget } }
    }

    static var eastern: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        return calendar
    }

    let profile: HourlyUsage
    let blocks: [Block]
    let recent: Double?
    let recentTypical: Double?
    let partial: Bool

    init(history: WeeklyUsageHistory, snapshot: PaceSnapshot, deadline: Date, hours: ActiveHours?, cached: HourlyUsage? = nil) {
        let now = snapshot.fetchedAt
        let calendar = Self.eastern
        let readings = history.acceptedReadings
        let hourly = cached ?? HourlyUsage(readings: readings, asOf: now)
        profile = hourly
        partial = history.isPartial
        func available(_ from: Date, _ to: Date) -> Double {
            hours?.units(from: from, to: to) ?? max(0, to.timeIntervalSince(from))
        }
        let remaining = available(now, deadline)
        let balance = snapshot.weeklyWindow.usageRemainingPercent
        func block(_ start: Date, _ end: Date) -> Block {
            var all: [(Double, Int)] = []
            var weekday: [(Double, Int)] = []
            for days in 1...HistoryWindow.days {
                guard let a = calendar.date(byAdding: .day, value: -days, to: start),
                      let b = calendar.date(byAdding: .day, value: -days, to: end),
                      b <= now, b.timeIntervalSince(a) == end.timeIntervalSince(start),
                      let used = Self.consumption(readings, from: a, to: b) else { continue }
                let sample = (used, HistoryWindow.weight(age: start.timeIntervalSince(a)))
                all.append(sample)
                if days.isMultiple(of: 7) { weekday.append(sample) }
            }
            let matched = weekday.count >= 3
            let samples = matched ? weekday : all
            let values = samples.flatMap { Array(repeating: $0.0, count: $0.1) }.sorted()
            let n = samples.count
            let m = values.count
            let limited = m > 0 ? (values[m / 2] + values[(m - 1) / 2]) / 2 : nil
            let median = n >= 3 ? limited : nil
            let budget = remaining > 0 ? balance * available(start, end) / remaining : 0
            let fallback = median == nil ? hourly.estimate(from: start, to: end) : nil
            let estimate = median ?? fallback?.cost ?? limited
            return Block(start: start, samples: fallback?.days ?? n, sameWeekday: matched,
                         typical: median, budget: budget, estimate: estimate,
                         preliminary: fallback?.preliminary ?? (n > 0 && n < 3), hourly: fallback != nil)
        }
        let earlier = now.addingTimeInterval(-10800)
        recent = earlier >= snapshot.weeklyWindow.startedAt
            ? Self.consumption(readings, from: earlier, to: now, window: snapshot.weeklyWindow) : nil
        recentTypical = block(earlier, now).typical
        blocks = (0..<8).compactMap { index in
            let start = now.addingTimeInterval(Double(index) * 10800)
            let end = start.addingTimeInterval(10800)
            guard balance > 0, remaining > 0, end <= deadline else { return nil }
            return block(start, end)
        }
    }

    /// Use actual balance changes, one sample per day regardless of polling frequency.
    static func consumption(_ readings: [WeeklyUsageReading], from start: Date, to end: Date,
                            window: UsageWindow? = nil) -> Double? {
        let lo = readings.firstIndex(onOrAfter: start)
        guard lo < readings.count else { return nil }
        let first = readings[lo]
        guard first.date.timeIntervalSince(start) <= 900, first.remainingPercent > 0,
              window.map({ first.matches(window: $0) }) ?? true else { return nil }
        var last = first
        var low = first.remainingPercent
        for point in readings.dropFirst(lo + 1) {
            if point.date > end { break }
            guard abs(point.resetsAt.timeIntervalSince(first.resetsAt)) <= 1,
                  point.date.timeIntervalSince(last.date) <= 2700,
                  point.remainingPercent <= low + 1,
                  point.remainingPercent > 0 else { return nil }
            low = min(low, point.remainingPercent)
            last = point
        }
        guard end.timeIntervalSince(last.date) <= 900, last.date <= first.resetsAt, last.remainingPercent <= first.remainingPercent else { return nil }
        return first.remainingPercent - last.remainingPercent
    }
}

/// Use the same full three-hour blocks as the Patterns table.
struct WorkloadOutlook {
    let next: Double
    let span: Int
    let budget: Double
    let projected: Double?

    init?(snapshot: PaceSnapshot, deadline: Date, hours: ActiveHours?, rate: Double?, forecast: ActiveForecast? = nil) {
        let start = snapshot.fetchedAt
        let balance = snapshot.weeklyWindow.usageRemainingPercent
        func units(_ end: Date) -> Double {
            hours?.units(from: start, to: end) ?? end.timeIntervalSince(start)
        }
        let remaining = units(deadline)
        guard balance > 0, remaining > 0 else { return nil }
        next = balance * units(min(deadline, start.addingTimeInterval(3600))) / remaining
        span = min(2, Int(deadline.timeIntervalSince(start) / 10800)) * 3
        let amount = units(start.addingTimeInterval(Double(span) * 3600))
        budget = balance * amount / remaining
        if let forecast {
            projected = forecast.projectedUse(units: amount).map { min(balance, $0) }
        } else {
            projected = rate.map { min(balance, $0 * amount / 3600) }
        }
    }
}
