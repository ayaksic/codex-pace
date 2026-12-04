import CodexPaceCore
import Foundation
import SwiftUI
import AppKit
import Testing
@testable import CodexPaceUI

// Each replica sees only its own cache until a test explicitly delivers a peer's keys.
@MainActor private final class Replica: PaceCloudStore {
    var values: [String: Any] = [:]
    var identity: NSString? = "fixture-account"
    var writes = 0
    func account() -> (any NSCoding & NSObjectProtocol)? { identity }
    func read() -> [String: Any] { values }
    func put(_ data: Data, key: String) { writes += 1; values[key] = data }
    func refresh() -> Bool { true }
}

@MainActor private final class Mac {
    let suite = "SettingsSyncTests.\(UUID())"
    let defaults: UserDefaults
    let cloud = Replica()
    let now = CreditExpirationNote("2031-05-01")!.midnight()
    var model: PaceViewModel
    init() {
        defaults = UserDefaults(suiteName: suite)!
        let snapshot = PaceSnapshot(weeklyWindow: UsageWindow(usedPercent: 15, durationMinutes: 10080,
            resetsAt: now + 6 * 86_400), fetchedAt: now, accountID: "fixture")
        model = PaceViewModel(snapshot: snapshot, now: now, pollingEnabled: false, defaults: defaults,
                              usageResetAlert: {}, apiCreditReminder: { _ in })
    }
    func connect() { model.attachSettingsSync(cloud) }
    func receive(_ other: Mac) {
        let key = PaceSettingsSync.prefix + other.model.settingsSync!.writer
        if let data = other.cloud.values[key] { cloud.values[key] = data }
        model.settingsSync?.reconcile()
    }
    func cleanup() { defaults.removePersistentDomain(forName: suite) }
    func relaunch(at date: Date) {
        model = PaceViewModel(snapshot: model.snapshot, now: date, pollingEnabled: false, defaults: defaults,
                              usageResetAlert: {}, apiCreditReminder: { _ in })
        connect()
    }
}

@Suite @MainActor struct SettingsSyncTests {
    @Test func emptyMacAdoptsAllSettingsAndOfflineEditsMerge() throws {
        let a = Mac(), b = Mac()
        defer { a.cleanup(); b.cleanup() }
        let expiry = try #require(CreditExpirationNote("2031-05-07"))
        a.model.setCreditExpirationNote(expiry)
        a.model.setManualResetAt(a.now + 30 * 3600)
        a.model.setPlannedIdleHours(3)
        a.model.saveAPICredit(balance: 28.75, expiration: expiry, confirmBalance: true)
        a.connect(); b.connect()
        b.receive(a)
        #expect(b.model.creditExpirationNote == expiry)
        #expect(b.model.apiCredit == a.model.apiCredit)
        #expect(b.model.manualResetAt == a.model.manualResetAt)
        #expect(b.model.plannedIdleSeconds == 3 * 3600)
        #expect(b.model.syncConflicts.isEmpty)
        #expect(b.cloud.writes == 0)
        a.model.saveAPICredit(balance: 22, expiration: expiry, confirmBalance: true)
        b.model.setPlannedIdleHours(5)
        b.model.clearManualReset()
        a.receive(b); b.receive(a)
        #expect(a.model.manualResetAt == nil && b.model.manualResetAt == nil)
        #expect(a.model.plannedIdleSeconds == 5 * 3600 && b.model.plannedIdleSeconds == 5 * 3600)
        #expect(a.model.apiCredit?.balance == 22 && a.model.apiCredit == b.model.apiCredit)
        b.model.removeCreditExpirationNote()
        b.model.clearPlannedIdleTime()
        a.relaunch(at: a.now + 100)
        a.receive(b)
        #expect(a.model.creditExpirationNote == nil && a.model.plannedIdleSeconds == 0)
        let writes = a.cloud.writes
        a.model.settingsSync?.reconcile()
        #expect(a.cloud.writes == writes)
    }

    @Test func conflictingFirstUseWaitsForChoiceAndAStaleChoiceCannotWin() throws {
        let a = Mac(), b = Mac()
        defer { a.cleanup(); b.cleanup() }
        a.model.setPlannedIdleHours(3)
        b.model.setPlannedIdleHours(5)
        a.connect(); b.connect()
        b.receive(a); a.receive(b)
        #expect(a.model.plannedIdleSeconds == 3 * 3600 && b.model.plannedIdleSeconds == 5 * 3600)
        b.relaunch(at: b.now + 1)
        let conflict = try #require(b.model.syncConflicts.first)
        let local = try #require(conflict.choices.first { $0.id == b.model.settingsSync?.writer })
        #expect(conflict.choices.count == 2)
        b.model.settingsSync?.resolve(conflict, choice: local)
        a.receive(b)
        #expect(a.model.plannedIdleSeconds == 5 * 3600 && a.model.syncConflicts.isEmpty)
        a.model.setPlannedIdleHours(2)
        b.receive(a)
        b.model.settingsSync?.resolve(conflict, choice: local)
        #expect(b.model.plannedIdleSeconds == 2 * 3600)
    }

    @Test func reminderCannotRollbackNewBalanceAndConfirmationsTravel() throws {
        let a = Mac(), b = Mac()
        defer { a.cleanup(); b.cleanup() }
        let expiry = try #require(CreditExpirationNote("2031-05-07"))
        a.model.saveAPICredit(balance: 25, expiration: expiry, confirmBalance: true)
        a.connect(); b.connect(); b.receive(a)
        let check = a.now + 86_405
        a.relaunch(at: check)
        a.model.saveAPICredit(balance: 20, expiration: expiry, confirmBalance: true)
        b.model.checkAPICreditReminder(at: check - 1)
        a.receive(b); b.receive(a)
        #expect(b.model.apiCredit?.balance == 20)
        #expect(a.model.apiCredit?.lastReminderAt == check - 1)
        #expect(b.model.apiCredit?.checkedAt == check)
        let writes = a.cloud.writes
        a.model.checkAPICreditReminder(at: check + 300)
        #expect(a.cloud.writes == writes)
        b.relaunch(at: check + 300)
        b.model.saveAPICredit(balance: 20, expiration: expiry, confirmBalance: true)
        a.receive(b)
        #expect(a.model.apiCredit?.checkedAt == check + 300)
    }

    @Test func switchedICloudAccountReceivesNoSettings() {
        let a = Mac(); defer { a.cleanup() }
        a.connect()
        a.model.setPlannedIdleHours(3)
        let writes = a.cloud.writes
        a.cloud.identity = "different-fixture-account"
        a.cloud.values = [:]
        a.model.settingsSync?.refresh()
        a.model.setPlannedIdleHours(5)
        #expect(a.cloud.writes == writes && a.cloud.values.isEmpty)
        #expect(a.model.syncStatus.contains("account changed"))
        #expect(a.model.plannedIdleSeconds == 5 * 3600)
        a.cloud.identity = "fixture-account"
        a.relaunch(at: a.now + 1)
        #expect(a.model.canResumeOriginalAccount && a.cloud.writes == writes)
        #expect(a.model.plannedIdleSeconds == 5 * 3600)
        a.model.settingsSync?.resumeOriginalAccount()
        #expect(!a.model.canResumeOriginalAccount && a.cloud.writes > writes)
    }

    @Test func concurrentChangesConvergeEvenWithDelayedOlderDelivery() throws {
        let a = Mac(), b = Mac()
        defer { a.cleanup(); b.cleanup() }
        a.connect(); b.connect()
        a.model.setPlannedIdleHours(1)
        b.receive(a)
        let key = PaceSettingsSync.prefix + (try #require(a.model.settingsSync?.writer))
        let old = try #require(a.cloud.values[key])
        a.model.setPlannedIdleHours(2)
        b.model.setPlannedIdleHours(4)
        b.receive(a); a.receive(b)
        #expect(a.model.plannedIdleSeconds == b.model.plannedIdleSeconds)
        #expect(a.model.syncConflicts.isEmpty && b.model.syncConflicts.isEmpty)
        a.model.clearPlannedIdleTime()
        b.receive(a)
        b.cloud.values[key] = old
        b.relaunch(at: b.now + 1)
        #expect(b.model.plannedIdleSeconds == 0)
    }

    @Test func expiredResetAndDifferentCodexAccountCannotReinstateOrDeletePeerPlan() {
        let a = Mac(), b = Mac()
        defer { a.cleanup(); b.cleanup() }
        a.model.setManualResetAt(a.now + 300)
        a.model.setPlannedIdleHours(0.05)
        a.connect()
        let fresh = PaceSnapshot(weeklyWindow: UsageWindow(usedPercent: 30, durationMinutes: 10080,
            resetsAt: b.now + 6 * 86_400), fetchedAt: b.now + 500, accountID: "other")
        b.model.applyFreshSnapshot(fresh, now: b.now + 500)
        b.connect(); b.receive(a)
        #expect(b.model.manualResetAt == nil && b.model.plannedIdleSeconds == 0)
        b.model.applyFreshSnapshot(fresh, now: b.now + 501)
        a.receive(b)
        #expect(a.model.plannedIdleSeconds > 0)
    }

    @Test func wakingMacKeepsSettingsEnteredAfterResetOnPeer() {
        let awake = Mac(), sleeping = Mac()
        defer { awake.cleanup(); sleeping.cleanup() }
        awake.connect(); sleeping.connect()
        sleeping.model.setManualResetAt(sleeping.now + 3600)
        awake.receive(sleeping)
        let reset = PaceSnapshot(weeklyWindow: UsageWindow(usedPercent: 0, durationMinutes: 10080,
            resetsAt: awake.now + 7 * 86_400 + 50), fetchedAt: awake.now + 100, accountID: "fixture")
        awake.model.applyFreshSnapshot(reset, now: awake.now + 101)
        awake.model.setManualResetAt(awake.now + 36_000)
        awake.model.setPlannedIdleHours(2)
        sleeping.receive(awake)
        let afterWake = PaceSnapshot(weeklyWindow: reset.weeklyWindow, fetchedAt: awake.now + 160, accountID: "fixture")
        sleeping.model.applyFreshSnapshot(afterWake, now: awake.now + 160)
        #expect(sleeping.model.manualResetAt == awake.now + 36_000)
        #expect(sleeping.model.plannedIdleSeconds == 7200)
        awake.receive(sleeping)
        #expect(awake.model.manualResetAt == sleeping.model.manualResetAt)
        #expect(awake.model.plannedIdleSeconds == 7200)
    }

    @Test func conflictSheetFitsBothBalanceChoices() throws {
        let a = Mac(), b = Mac()
        defer { a.cleanup(); b.cleanup() }
        let day = try #require(CreditExpirationNote("2031-05-07"))
        a.model.saveAPICredit(balance: 22.50, expiration: day, confirmBalance: true)
        b.model.saveAPICredit(balance: 29, expiration: day, confirmBalance: true)
        a.connect(); b.connect(); b.receive(a)
        let host = NSHostingView(rootView: SettingsConflictView(model: b.model)
            .background(Color(nsColor: .windowBackgroundColor)))
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                            styleMask: [.titled], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.contentView = host
        defer { panel.close() }
        panel.appearance = NSAppearance(named: .aqua)
        panel.orderBack(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        panel.setContentSize(host.fittingSize)
        host.layoutSubtreeIfNeeded()
        #expect(host.bounds.width == 360 && host.bounds.height > 145)
        let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        if let path = ProcessInfo.processInfo.environment["PACE_CONFLICT_PREVIEW"] {
            try bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        }
    }
}
