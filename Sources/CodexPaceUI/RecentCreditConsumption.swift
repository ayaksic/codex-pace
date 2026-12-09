import CodexPaceCore
import Foundation

struct CreditGaugeReading: Codable {
    let rate: Double
    let minute: Decimal
}

struct CreditConsumptionSlots {
    static let period: TimeInterval = 15
    static let count = 40
    var amounts = [Decimal?](repeating: nil, count: count)

    var latest: Decimal? { amounts[Self.count - 1] }
    var previous: Decimal? { amounts[Self.count - 2] }
    var peak: Decimal? { amounts.compactMap { $0 }.max() }

    var summary: String {
        let readings = amounts.compactMap { $0 }
        guard !readings.isEmpty else { return "No recent 15-second measurements." }
        return "\(readings.reduce(0, +).formatted()) credits across \(readings.count) of \(Self.count) 15-second periods."
    }

    static func creditsPerMinute(_ amount: Decimal) -> Double {
        NSDecimalNumber(decimal: amount).doubleValue * (60 / period)
    }
}

/// Comparable Codex balances, using the same evidence for the alert and the estimate.
struct CreditBalanceInterval {
    struct Reading: Codable {
        let date: Date
        let balance: Decimal
        var gauges: CreditGaugeReading?

        init?(_ snapshot: PaceSnapshot) {
            guard let raw = snapshot.creditBalance, UsageCreditBalance.formatted(raw) != nil,
                  let value = Decimal(string: raw, locale: Locale(identifier: "en_US_POSIX")),
                  !value.isNaN else { return nil }
            date = snapshot.fetchedAt
            balance = value
        }
    }

    let start: Reading
    let end: Reading

    init?(previous: PaceSnapshot?, current: PaceSnapshot) {
        guard current.ordinaryUsageAllowed == false,
              current.weeklyWindow.usageRemainingPercent == 0,
              current.weeklyWindow.resetsAt > current.fetchedAt,
              let account = current.accountID, !account.isEmpty,
              let previous, previous.accountID == account,
              previous.weeklyWindow.resetsAt == current.weeklyWindow.resetsAt,
              previous.fetchedAt < current.fetchedAt,
              let start = Reading(previous), let end = Reading(current) else { return nil }
        self.start = start
        self.end = end
    }
}

struct RecentCreditConsumption: Codable {
    static let lookback: TimeInterval = 10 * 60
    private var accountID: String?
    private var resetsAt: Date?
    private var readings: [CreditBalanceInterval.Reading] = []

    var hasReadings: Bool { !readings.isEmpty }

    mutating func record(_ current: PaceSnapshot, interval: CreditBalanceInterval? = nil) {
        guard let account = current.accountID, !account.isEmpty,
              current.ordinaryUsageAllowed != true,
              current.weeklyWindow.usageRemainingPercent == 0,
              current.weeklyWindow.resetsAt > current.fetchedAt else {
            self = Self()
            return
        }
        // Codex can round the same weekly reset to adjacent seconds.
        if accountID != account || abs((resetsAt ?? .distantPast).timeIntervalSince(current.weeklyWindow.resetsAt)) > 1 {
            readings.removeAll()
        }
        accountID = account
        resetsAt = current.weeklyWindow.resetsAt
        let cutoff = current.fetchedAt.addingTimeInterval(-Self.lookback)
        if let last = readings.last, last.date < cutoff || last.date > current.fetchedAt {
            readings.removeAll()
        }

        // A missing reading contributes neither a zero balance nor a new timestamp.
        guard current.ordinaryUsageAllowed == false, let reading = CreditBalanceInterval.Reading(current) else { return }
        if readings.isEmpty, let interval, interval.start.date >= cutoff {
            readings.append(interval.start)
        }
        if let last = readings.last, reading.balance > last.balance {
            readings.removeAll() // The added credits start a new basis.
        }
        if readings.last?.date == reading.date { readings.removeLast() }
        // Only the flat time confirmed before this drop counts toward the idle threshold.
        if let last = readings.last, reading.balance < last.balance,
           readings.first?.balance == last.balance, measuredSpan >= Self.lookback {
            readings = [last]
        }
        readings.append(reading)
        // Keep the one interval that straddles the moving left edge.
        if let index = readings.lastIndex(where: { $0.date <= cutoff }) {
            readings.removeFirst(index)
        }
        if let rate = creditsPerSecond {
            let gauges = CreditGaugeReading(rate: rate * 60, minute: creditsRecordedLastMinute)
            readings[readings.count - 1].gauges = gauges
        }
    }

    func includes(_ snapshot: PaceSnapshot) -> Bool {
        snapshot.ordinaryUsageAllowed == false && snapshot.accountID == accountID
            && readings.last?.date == snapshot.fetchedAt && CreditBalanceInterval.Reading(snapshot) != nil
    }

    var currentGauges: CreditGaugeReading? { readings.last?.gauges }

    var previousGauges: CreditGaugeReading? {
        readings.dropLast().last { $0.gauges != nil }?.gauges
    }

    var consumptionSlots: CreditConsumptionSlots {
        var slots = CreditConsumptionSlots()
        guard let latest = readings.last?.date else { return slots }
        let period = CreditConsumptionSlots.period
        for (previous, current) in zip(readings, readings.dropFirst()) {
            // Allow ordinary polling jitter, but leave gaps when a balance
            // change spans too long to assign to an individual period.
            guard current.date.timeIntervalSince(previous.date) < period * 1.5 else { continue }
            let periodsAgo = Int((latest.timeIntervalSince(current.date) / period).rounded())
            let index = CreditConsumptionSlots.count - 1 - periodsAgo
            guard slots.amounts.indices.contains(index) else { continue }
            slots.amounts[index] = (slots.amounts[index] ?? 0) + max(0, previous.balance - current.balance)
        }
        return slots
    }

    var gaugeHistory: [CreditGaugeReading] {
        guard let latest = readings.last?.date else { return [] }
        let cutoff = latest.addingTimeInterval(-Self.lookback)
        return readings.compactMap { $0.date >= cutoff ? $0.gauges : nil }
    }

    var measuredSpan: TimeInterval {
        guard let first = readings.first, let last = readings.last else { return 0 }
        return min(Self.lookback, last.date.timeIntervalSince(first.date))
    }

    var readingCount: Int { readings.count }

    var observedDropCount: Int {
        zip(readings, readings.dropFirst()).count { $0.0.balance > $0.1.balance }
    }

    /// Attribute each observed balance drop to the timestamp when it was recorded.
    var creditsRecordedLastMinute: Decimal {
        guard let last = readings.last else { return 0 }
        let cutoff = last.date.addingTimeInterval(-60)
        return zip(readings, readings.dropFirst()).reduce(Decimal.zero) { total, pair in
            let (previous, current) = pair
            return current.date > cutoff ? total + max(0, previous.balance - current.balance) : total
        }
    }

    var creditsPerSecond: Double? {
        guard readings.count >= 2, let first = readings.first, let last = readings.last,
              last.balance < first.balance, measuredSpan > 0 else { return nil }
        let second = readings[1]
        let cutoff = last.date.addingTimeInterval(-measuredSpan)
        // Weight only the observed fraction of the oldest interval. Subtract
        // balances as Decimals before converting the small differences to Double.
        let fraction = second.date.timeIntervalSince(cutoff) / second.date.timeIntervalSince(first.date)
        let oldestDrop = NSDecimalNumber(decimal: first.balance - second.balance).doubleValue
        let subsequentDrop = NSDecimalNumber(decimal: second.balance - last.balance).doubleValue
        let rate = (oldestDrop * fraction + subsequentDrop) / measuredSpan
        return rate.isFinite && rate > 0 ? rate : nil
    }

    /// Project from the full-precision balance at its observation time.
    func remainingSeconds(rate: Double, at now: Date) -> Int? {
        guard let last = readings.last else { return nil }
        let seconds = NSDecimalNumber(decimal: last.balance).doubleValue / rate
            - now.timeIntervalSince(last.date)
        return Int(exactly: max(0, seconds.rounded(.down)))
    }
}
