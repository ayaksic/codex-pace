import CodexPaceCore
import Foundation

/// Comparable Codex balances, using the same evidence for the alert and the estimate.
struct CreditBalanceInterval {
    struct Reading {
        let date: Date
        let balance: Decimal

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

struct RecentCreditConsumption {
    static let lookback: TimeInterval = 5 * 60
    private var readings: [CreditBalanceInterval.Reading] = []

    mutating func record(_ interval: CreditBalanceInterval?) {
        guard let interval, interval.end.balance <= interval.start.balance else {
            readings.removeAll()
            return
        }
        if readings.isEmpty { readings.append(interval.start) }
        readings.append(interval.end)
        let cutoff = interval.end.date.addingTimeInterval(-Self.lookback)
        readings.removeAll { $0.date < cutoff }
    }

    var creditsPerSecond: Double? {
        guard let first = readings.first, let last = readings.last,
              last.balance < first.balance else { return nil }
        let used = NSDecimalNumber(decimal: first.balance - last.balance).doubleValue
        let rate = used / last.date.timeIntervalSince(first.date)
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
