import CodexPaceCore
import Foundation
import Testing
@testable import CodexPaceUI

@Suite @MainActor struct APICreditTests {
    @Test func manualAmountsAreExact() {
        for input in ["1234.50", " $1,234.50 ", "1234.5"] {
            #expect(APICreditRecord.parseBalance(input) == Decimal(string: "1234.50"))
        }
        #expect(APICreditRecord.parseBalance("$0.00") == 0)
        for invalid in ["", "-1", "0.001", "$", "1,23.45", "0oops", "NaN", "1e2"] {
            #expect(APICreditRecord.parseBalance(invalid) == nil)
        }
    }

    @Test func finalWeekBoundariesAndDailyReceipt() throws {
        let expiration = try #require(CreditExpirationNote("2027-01-18"))
        let end = expiration.midnight()
        let day: TimeInterval = 86_400
        let record = APICreditRecord(balance: 12, expirationDay: expiration.isoDate, checkedAt: end - 10 * day)
        #expect(!record.reminderDue(at: end - 7 * day - 1))
        #expect(record.reminderDue(at: end - 7 * day))
        #expect(record.reminderDue(at: end - 1))
        #expect(!record.reminderDue(at: end))
        #expect(!record.reminderDue(at: end + day))
    }

    @Test func confirmDateOnlyEditsRestartAndTimeline() throws {
        let suite = "APICreditTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let expiry = try #require(CreditExpirationNote("2027-01-18"))
        let firstCheck = expiry.midnight() - 6 * 86_400
        let tomorrow = firstCheck + 86_400
        var reminders = 0
        func load(_ date: Date) -> PaceViewModel {
            PaceViewModel(now: date, pollingEnabled: false, defaults: defaults, apiCreditReminder: { _ in reminders += 1 })
        }
        let initial = load(firstCheck)
        #expect(initial.apiCredit == nil)
        initial.saveAPICredit(balance: 12.34, expiration: nil, confirmBalance: true)
        let dated = load(tomorrow)
        dated.saveAPICredit(balance: 12.34, expiration: expiry, confirmBalance: false)
        #expect(dated.apiCredit?.checkedAt == firstCheck)
        #expect(dated.creditExpirationAt == nil)
        #expect(UpcomingDateSchedule(model: dated).events.map(\.kind) == [.apiCredits])
        #expect(dated.visibleExpirationRows.first == .apiCredits(expiry.midnight()))
        dated.checkAPICreditReminder(at: tomorrow - 1)
        #expect(reminders == 0)
        dated.checkAPICreditReminder(at: tomorrow)
        #expect(reminders == 1)
        let later = load(tomorrow + 3_600)
        later.checkAPICreditReminder(at: tomorrow + 86_399)
        #expect(reminders == 1)
        later.checkAPICreditReminder(at: tomorrow + 86_400)
        #expect(reminders == 2)
        let rechecked = load(tomorrow + 90_000)
        rechecked.saveAPICredit(balance: 12.34, expiration: expiry, confirmBalance: true)
        #expect(rechecked.apiCredit?.checkedAt == rechecked.now)
        rechecked.checkAPICreditReminder(at: rechecked.now + 86_399)
        #expect(reminders == 2)
        rechecked.checkAPICreditReminder(at: rechecked.now + 86_400)
        #expect(reminders == 3)
        rechecked.saveAPICredit(balance: 0, expiration: expiry, confirmBalance: true)
        rechecked.checkAPICreditReminder(at: rechecked.now + 2 * 86_400)
        #expect(reminders == 3)
        rechecked.saveAPICredit(balance: 10, expiration: nil, confirmBalance: true)
        #expect(UpcomingDateSchedule(model: rechecked).events.isEmpty)
        rechecked.checkAPICreditReminder(at: rechecked.now + 3 * 86_400)
        #expect(reminders == 3)
    }
}
