import CodexPaceCore
import Foundation
import OSLog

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
        var startsNewBasis: Bool?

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

    fileprivate init(start: Reading, end: Reading) {
        self.start = start
        self.end = end
    }

    init?(previous: PaceSnapshot?, current: PaceSnapshot) {
        guard current.ordinaryUsageAllowed == false,
              current.weeklyWindow.usageRemainingPercent == 0,
              current.weeklyWindow.resetsAt > current.fetchedAt,
              let account = current.accountID, !account.isEmpty,
              let previous, previous.accountID == account,
              previous.weeklyWindow.resetsAt == current.weeklyWindow.resetsAt,
              previous.fetchedAt < current.fetchedAt,
              let start = Reading(previous), let end = Reading(current) else { return nil }
        self.init(start: start, end: end)
    }
}

struct RecentCreditConsumption: Codable {
    static let lookback: TimeInterval = 10 * 60
    private static let logger = Logger(subsystem: "com.andrew.codex-pace", category: "credit-history")

    private struct ContextCandidate: Codable {
        let accountID: String
        let resetsAt: Date
        let reading: CreditBalanceInterval.Reading
    }

    private var accountID: String?
    private var resetsAt: Date?
    private var readings: [CreditBalanceInterval.Reading] = []
    private var pendingContext: ContextCandidate?
    private var pendingIncrease: CreditBalanceInterval.Reading?

    var hasReadings: Bool { !readings.isEmpty }

    mutating func record(_ current: PaceSnapshot, interval: CreditBalanceInterval? = nil) {
        if let last = readings.last, current.fetchedAt <= last.date { return }
        guard let account = current.accountID, !account.isEmpty,
              current.ordinaryUsageAllowed == false,
              current.weeklyWindow.usageRemainingPercent == 0,
              current.weeklyWindow.resetsAt > current.fetchedAt,
              var reading = CreditBalanceInterval.Reading(current) else {
            if let last = readings.last, current.fetchedAt.timeIntervalSince(last.date) < 2 * CreditConsumptionSlots.period {
                let reason = current.accountID?.isEmpty != false ? "missing account" : "unusable credit reading"
                Self.logger.notice("Kept the credit history after a poll reported \(reason, privacy: .public).")
            }
            pendingContext = nil
            pendingIncrease = nil
            return
        }

        let cutoff = reading.date.addingTimeInterval(-Self.lookback)
        if hasReadings, !matchesContext(current) {
            let change = accountID == account ? "weekly reset" : "account"
            guard let candidate = pendingContext, candidate.accountID == account,
                  Self.sameReset(candidate.resetsAt, current.weeklyWindow.resetsAt),
                  candidate.reading.date >= cutoff, candidate.reading.date < reading.date else {
                pendingContext = ContextCandidate(accountID: account, resetsAt: current.weeklyWindow.resetsAt,
                                                  reading: reading)
                pendingIncrease = nil
                Self.logger.notice("Held a credit reading with a different \(change, privacy: .public).")
                return
            }
            Self.logger.notice("Confirmed a different credit \(change, privacy: .public).")
            readings.removeAll()
            if candidate.reading.balance >= reading.balance { readings.append(candidate.reading) }
        }
        pendingContext = nil
        accountID = account
        resetsAt = current.weeklyWindow.resetsAt
        if let last = readings.last, last.date < cutoff {
            readings.removeAll()
            pendingIncrease = nil
        }

        if readings.isEmpty, let interval, interval.start.date >= cutoff,
           interval.start.balance >= reading.balance {
            readings.append(interval.start)
        }
        if let last = readings.last, last.startsNewBasis != true, reading.balance > last.balance,
           let beforeDip = readings.dropLast().last, beforeDip.date >= cutoff,
           reading.balance <= beforeDip.balance {
            // A return to the prior downward trend invalidates the isolated low reading.
            readings.removeLast()
            Self.logger.notice("Discarded an isolated low credit balance after it rebounded.")
        }
        if let last = readings.last, reading.balance > last.balance {
            guard var candidate = pendingIncrease, candidate.date >= cutoff,
                  candidate.date > last.date, candidate.date < reading.date else {
                pendingIncrease = reading
                Self.logger.notice("Held an increase in the reported credit balance.")
                return
            }
            Self.logger.notice("Confirmed an increase in the reported credit balance.")
            // Keep earlier chart measurements and exclude the increase from the new pace.
            if candidate.balance >= reading.balance {
                candidate.startsNewBasis = true
                readings.append(candidate)
            } else {
                reading.startsNewBasis = true
            }
        }
        pendingIncrease = nil
        // Only the flat time confirmed before this drop counts toward the idle threshold.
        if let last = readings.last, reading.balance < last.balance,
           basisReadings.first?.balance == last.balance, measuredSpan >= Self.lookback {
            readings[readings.count - 1].startsNewBasis = true
        }
        readings.append(reading)
        prune(before: cutoff)
        if let rate = creditsPerSecond {
            let gauges = CreditGaugeReading(rate: rate * 60, minute: creditsRecordedLastMinute)
            readings[readings.count - 1].gauges = gauges
        }
    }

    func alertInterval(_ interval: CreditBalanceInterval?, for snapshot: PaceSnapshot) -> CreditBalanceInterval? {
        guard let interval, matchesContext(snapshot), pendingIncrease?.date == interval.start.date,
              let last = readings.last, interval.end.balance <= last.balance else { return interval }
        // Returning to the established balance must not count the rejected spike as spending.
        guard last.date >= interval.end.date.addingTimeInterval(-Self.lookback) else { return nil }
        return CreditBalanceInterval(start: last, end: interval.end)
    }

    private mutating func prune(before cutoff: Date) {
        // Keep the one interval that straddles the moving left edge.
        if let index = readings.lastIndex(where: { $0.date <= cutoff }) {
            readings.removeFirst(index)
        }
    }

    private static func sameReset(_ left: Date?, _ right: Date) -> Bool {
        // Codex can round the same weekly reset to adjacent seconds.
        left.map { abs($0.timeIntervalSince(right)) <= 1 } ?? false
    }

    func matchesContext(_ snapshot: PaceSnapshot) -> Bool {
        matchesAccount(snapshot) && Self.sameReset(resetsAt, snapshot.weeklyWindow.resetsAt)
    }

    func matchesAccount(_ snapshot: PaceSnapshot) -> Bool {
        accountID != nil && snapshot.accountID == accountID
    }

    func includes(_ snapshot: PaceSnapshot) -> Bool {
        guard snapshot.ordinaryUsageAllowed == false, snapshot.weeklyWindow.usageRemainingPercent == 0,
              matchesContext(snapshot), let last = readings.last,
              let reading = CreditBalanceInterval.Reading(snapshot) else { return false }
        return last.date == reading.date && last.balance == reading.balance
    }

    private var basisReadings: ArraySlice<CreditBalanceInterval.Reading> {
        readings.suffix(from: readings.lastIndex { $0.startsNewBasis == true } ?? readings.startIndex)
    }

    var currentGauges: CreditGaugeReading? { readings.last?.gauges }

    var previousGauges: CreditGaugeReading? {
        basisReadings.dropLast().last { $0.gauges != nil }?.gauges
    }

    func consumptionSlots(asOf observation: Date? = nil) -> CreditConsumptionSlots {
        var slots = CreditConsumptionSlots()
        guard let latest = readings.last?.date else { return slots }
        let anchor = max(latest, observation ?? latest)
        let period = CreditConsumptionSlots.period
        for (previous, current) in zip(readings, readings.dropFirst()) {
            // Allow ordinary polling jitter, but leave gaps when a balance
            // change spans too long to assign to an individual period.
            guard !(current.startsNewBasis == true && current.balance > previous.balance),
                  current.date.timeIntervalSince(previous.date) < period * 1.5 else { continue }
            let periodsAgo = Int((anchor.timeIntervalSince(current.date) / period).rounded())
            let index = CreditConsumptionSlots.count - 1 - periodsAgo
            guard slots.amounts.indices.contains(index) else { continue }
            slots.amounts[index] = (slots.amounts[index] ?? 0) + max(0, previous.balance - current.balance)
        }
        return slots
    }

    var gaugeHistory: [CreditGaugeReading] {
        guard let latest = readings.last?.date else { return [] }
        let cutoff = latest.addingTimeInterval(-Self.lookback)
        return basisReadings.compactMap { $0.date >= cutoff ? $0.gauges : nil }
    }

    var measuredSpan: TimeInterval {
        guard let first = basisReadings.first, let last = readings.last else { return 0 }
        return min(Self.lookback, last.date.timeIntervalSince(first.date))
    }

    var readingCount: Int { basisReadings.count }

    var observedDropCount: Int {
        zip(basisReadings, basisReadings.dropFirst()).count { $0.0.balance > $0.1.balance }
    }

    /// Attribute each observed balance drop to the timestamp when it was recorded.
    var creditsRecordedLastMinute: Decimal {
        guard let last = readings.last else { return 0 }
        let cutoff = last.date.addingTimeInterval(-60)
        return zip(basisReadings, basisReadings.dropFirst()).reduce(Decimal.zero) { total, pair in
            let (previous, current) = pair
            return current.date > cutoff ? total + max(0, previous.balance - current.balance) : total
        }
    }

    var creditsPerSecond: Double? {
        let basis = basisReadings
        guard basis.count >= 2, let first = basis.first, let last = basis.last,
              last.balance < first.balance, measuredSpan > 0 else { return nil }
        let second = basis[basis.startIndex + 1]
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
