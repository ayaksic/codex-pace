import CodexPaceCore
import Foundation

/// A manually checked USD balance, independent of Codex's account rate limits.
struct APICreditRecord: Codable, Equatable {
    let balance: Decimal
    let expirationDay: String?
    let checkedAt: Date
    var lastReminderAt: Date?

    var withoutReminder: Self {
        var value = self
        value.lastReminderAt = nil
        return value
    }

    var expiration: CreditExpirationNote? { expirationDay.flatMap(CreditExpirationNote.init) }
    var balanceText: String { balance.formatted(.currency(code: "USD").locale(Locale(identifier: "en_US"))) }

    static func parseBalance(_ input: String) -> Decimal? {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.range(of: #"^\$?(?:[0-9]+|[0-9]{1,3}(?:,[0-9]{3})+)(?:\.[0-9]{1,2})?\z"#,
                          options: .regularExpression) != nil else { return nil }
        let digits = value.filter { $0 != "$" && $0 != "," }
        guard digits.count <= 38 else { return nil }
        return Decimal(string: digits, locale: Locale(identifier: "en_US_POSIX"))
    }

    func needsCheck(at date: Date) -> Bool {
        guard balance > 0, date.timeIntervalSince(checkedAt) >= 86_400, let expiration, expiration.midnight() > date,
              expiration.daysRemaining(at: date) <= 7 else { return false }
        return true
    }

    func reminderDue(at date: Date) -> Bool {
        (lastReminderAt.map { date.timeIntervalSince($0) >= 86_400 } ?? true) && needsCheck(at: date)
    }
}
