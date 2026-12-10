import AppKit
import CodexPaceCore
import SwiftUI
import Testing
@testable import CodexPaceUI

@Suite @MainActor struct APICreditTests {
    @Test(arguments: [("198.8", "5", "$198.85"), ("198.", "8", "$198.80"), ("198.85", "6", nil)])
    func returnUsesTheCurrentFieldText(prefix: String, finalDigit: String, expectedBalance: String?) throws {
        _ = NSApplication.shared
        let suite = "APICreditTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = PaceViewModel(pollingEnabled: false, defaults: defaults)
        model.saveAPICredit(balance: 200, expiration: nil, confirmBalance: true)

        let panel = NSPanel(contentRect: .zero, styleMask: [.titled, .closable],
                            backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        defer { panel.close() }
        var dismissals = 0
        let host = NSHostingView(rootView: APICreditEditor(model: model, reminder: false) { dismissals += 1 })
        panel.contentView = host
        panel.setContentSize(host.fittingSize)
        panel.makeKeyAndOrderFront(nil)
        host.layoutSubtreeIfNeeded()

        func amountField(in view: NSView) -> NSTextField? {
            if let field = view as? NSTextField, field.placeholderString == "0.00" { return field }
            return view.subviews.lazy.compactMap { amountField(in: $0) }.first
        }
        let field = try #require(amountField(in: host))
        field.selectText(nil)
        let editor = try #require(field.currentEditor() as? NSTextView)
        editor.insertText(prefix, replacementRange: editor.selectedRange())
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        editor.insertText(finalDigit, replacementRange: editor.selectedRange())
        let key = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber, context: nil,
            characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
        if !panel.performKeyEquivalent(with: key) { panel.sendEvent(key) }
        RunLoop.main.run(until: Date().addingTimeInterval(0.25))

        #expect(dismissals == (expectedBalance == nil ? 0 : 1))
        let reopened = PaceViewModel(pollingEnabled: false, defaults: defaults)
        #expect(reopened.apiCredit?.balanceText == (expectedBalance ?? "$200.00"))
    }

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
        let exhausted = load(rechecked.now)
        #expect(exhausted.apiCredit?.balance == 0)
        #expect(exhausted.apiCredit?.expiration == expiry)
        #expect(exhausted.visibleExpirationRows == [.usageCredits(nil)])
        #expect(UpcomingDateSchedule(model: exhausted).events.isEmpty)
        rechecked.checkAPICreditReminder(at: rechecked.now + 2 * 86_400)
        #expect(reminders == 3)
        rechecked.saveAPICredit(balance: 10, expiration: nil, confirmBalance: true)
        #expect(rechecked.visibleExpirationRows == [.usageCredits(nil), .apiCredits(nil)])
        #expect(UpcomingDateSchedule(model: rechecked).events.isEmpty)
        rechecked.checkAPICreditReminder(at: rechecked.now + 3 * 86_400)
        #expect(reminders == 3)
    }
}
