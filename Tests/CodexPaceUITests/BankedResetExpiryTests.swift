import AppKit
import CodexPaceCore
import Foundation
import SwiftUI
import Testing
@testable import CodexPaceUI

private let expiryFixtureNow = Date(timeIntervalSince1970: 2_000_000_000)

private func credit(_ id: String = "reset-a", expires: Date?, status: String = "available",
                    type: String = "codexRateLimits") -> RateLimitResetCredit {
    RateLimitResetCredit(id: id, resetType: type, status: status,
                        grantedAt: expiryFixtureNow.addingTimeInterval(-86_400), expiresAt: expires)
}

private func reading(at now: Date, credits: [RateLimitResetCredit], used: Double = 0,
                     account: String? = "fixture-account") -> PaceSnapshot {
    PaceSnapshot(weeklyWindow: UsageWindow(usedPercent: used, durationMinutes: 10_080,
                                          resetsAt: expiryFixtureNow.addingTimeInterval(7 * 86_400)),
                 fetchedAt: now, rateLimitResetCredits: RateLimitResetCredits(
                    availableCount: credits.filter { $0.status == "available" }.count, credits: credits),
                 accountID: account)
}

@MainActor
private final class ExpiryHarness {
    let suite = "BankedResetExpiryTests.\(UUID())"
    let defaults: UserDefaults
    var alerts: [[BankedResetExpiryWarning]] = []
    var visibleWarnings: [BankedResetExpiryWarning] = []

    init() { defaults = UserDefaults(suiteName: suite)! }
    func cleanUp() { defaults.removePersistentDomain(forName: suite) }

    func model(snapshot: PaceSnapshot? = nil, now: Date = expiryFixtureNow) -> PaceViewModel {
        PaceViewModel(snapshot: snapshot, now: now, pollingEnabled: false, defaults: defaults,
                      creditConsumptionAlert: {}, usageResetAlert: {}, bankedResetWarning: { warnings, present in
            self.visibleWarnings = warnings
            if present { self.alerts.append(warnings) }
        })
    }
}

@MainActor @Test
func bankedDeadlineDrivesPercentPaceTimingAndBothBarInputsTogether() throws {
    let h = ExpiryHarness()
    defer { h.cleanUp() }
    let expiry = expiryFixtureNow.addingTimeInterval(6 * 86_400 + 4_600)
    let model = h.model(snapshot: reading(at: expiryFixtureNow, credits: [credit(expires: expiry)]))
    let window = try #require(model.effectiveWeeklyWindow)
    #expect(model.resetCountdownTarget == ResetCountdownTarget(date: expiry, kind: .bankedResetExpiry))
    #expect(window.resetsAt == expiry)
    #expect(window.durationMinutes == 10_080)
    let expectedTime = (6 * 86_400.0 + 4_600) / (7 * 86_400) * 100
    #expect(abs(window.timeRemainingPercent(at: model.now) - expectedTime) < 0.0001)
    #expect(model.menuBarText == "100% / 86.5%")
    #expect(model.timeRemainingLabel == "To expiration")
    #expect(model.timelineLabel == "Expiry")
    #expect(model.timelineDescription.contains("banked reset expiration"))
    #expect(abs(try #require(model.currentPaceDelta) - (100 - expectedTime)) < 0.0001)
    #expect(model.paceText == "Speed up (+13.5%)")
    #expect(model.paceTimeFields == DurationFields(hours: 22, minutes: 43, seconds: 20))
    let timeline = WeeklyTimelineProgress(window: window, at: model.now)
    #expect(abs(timeline.elapsedFraction - (1 - expectedTime / 100)) < 0.0001)
    #expect(timeline.usageUsedFraction == 0)

    let earlierEstimate = expiryFixtureNow.addingTimeInterval(3_600)
    model.setManualResetAt(earlierEstimate)
    #expect(model.effectiveWeeklyWindow?.resetsAt == earlierEstimate)
    #expect(model.timeRemainingLabel == "Early reset")
    model.setManualResetAt(expiry.addingTimeInterval(3_600))
    #expect(model.effectiveWeeklyWindow?.resetsAt == expiry)
    #expect(model.timeRemainingLabel == "To expiration")
    model.clearManualReset()
    model.applyFreshSnapshot(reading(at: expiryFixtureNow, credits: [credit(expires: expiry, status: "consumed")]),
                             now: expiryFixtureNow)
    #expect(model.effectiveWeeklyWindow?.resetsAt == model.snapshot?.weeklyWindow.resetsAt)
    #expect(model.timeRemainingLabel == "Week left")
    #expect(model.menuBarText == "100% / 100.0%")
}

@MainActor @Test
func expiryPacingHidesStoppageUntilANaturalOrManualResetBecomesTheTarget() {
    let h = ExpiryHarness()
    defer { h.cleanUp() }
    let first = expiryFixtureNow.addingTimeInterval(86_400)
    let second = expiryFixtureNow.addingTimeInterval(2 * 86_400)
    let credits = [credit("first", expires: first), credit("second", expires: second)]
    let model = h.model(snapshot: reading(at: expiryFixtureNow, credits: credits, used: 90))
    #expect(model.paceMetricLabel == "Slow down")
    #expect(model.paceTimeLabel == nil)
    #expect(model.stoppageEndsAt == nil)
    #expect(model.paceTimeFields == nil)
    model.setManualResetAt(expiryFixtureNow.addingTimeInterval(80_000))
    #expect(model.resetCountdownTarget?.kind == .manualEstimate)
    #expect(model.paceTimeLabel == "Stoppage time")
    #expect(model.stoppageEndsAt != nil)
    #expect(model.paceTimeFields != nil)
    model.clearManualReset()
    #expect(model.paceTimeLabel == nil)
    model.applyFreshSnapshot(reading(at: first, credits: credits, used: 90), now: first)
    #expect(model.effectiveWeeklyWindow?.resetsAt == second)
    #expect(model.paceTimeLabel == nil)
    #expect(model.stoppageEndsAt == nil)
    #expect(model.paceTimeFields == nil)
    model.applyFreshSnapshot(reading(at: second, credits: credits, used: 90), now: second)
    #expect(model.effectiveWeeklyWindow?.resetsAt == model.snapshot?.weeklyWindow.resetsAt)
    #expect(model.paceTimeLabel == "Stoppage time")
    #expect(model.stoppageEndsAt != nil)
    #expect(model.paceTimeFields != nil)
}

@MainActor @Test
func exhaustedUsageOmitsStoppageWhenCountingDownToABankedExpiry() {
    let h = ExpiryHarness()
    defer { h.cleanUp() }
    let expiry = expiryFixtureNow.addingTimeInterval(5 * 86_400)
    let model = h.model(snapshot: reading(at: expiryFixtureNow,
                                        credits: [credit(expires: expiry)], used: 100))
    #expect(model.paceMetricLabel == "Stopped")
    #expect(model.resetCountdownTarget?.kind == .bankedResetExpiry)
    #expect(model.paceTimeLabel == nil)
    #expect(model.paceTimeFields == nil)
    #expect(model.stoppageEndsAt == nil)
    #expect(model.displayedResetAt == expiry)
}

@MainActor @Test
func hourlyWarningsCoverAllTwelveBoundariesWithoutRefreshOrRelaunchDuplicates() {
    let h = ExpiryHarness()
    defer { h.cleanUp() }
    let expires = expiryFixtureNow.addingTimeInterval(12 * 3_600)
    let credits = [credit(expires: expires)]
    var model = h.model()
    model.applyFreshSnapshot(reading(at: expiryFixtureNow.addingTimeInterval(-1), credits: credits),
                             now: expiryFixtureNow.addingTimeInterval(-1))
    #expect(h.alerts.isEmpty)
    for hour in stride(from: 12, through: 1, by: -1) {
        let now = expires.addingTimeInterval(-Double(hour) * 3_600)
        let snapshot = reading(at: now, credits: credits)
        model.applyFreshSnapshot(snapshot, now: now)
        model.checkBankedResetReminders()
        model = h.model(snapshot: snapshot, now: now)
        model.checkBankedResetReminders()
        #expect(h.alerts.count == 13 - hour)
        #expect(h.alerts.last?.first?.hoursRemaining == hour)
    }
    model.applyFreshSnapshot(reading(at: expires, credits: credits), now: expires)
    #expect(h.alerts.count == 12)
    #expect(h.visibleWarnings.isEmpty)
}

@MainActor @Test
func warningsGroupCreditsAndMarkStaleAvailabilityAfterSleepWithoutReplayingMissedHours() {
    let h = ExpiryHarness()
    defer { h.cleanUp() }
    let expires = expiryFixtureNow.addingTimeInterval(12 * 3_600)
    let credits = [credit("a", expires: expires), credit("b", expires: expires)]
    let initial = reading(at: expiryFixtureNow, credits: credits)
    let model = h.model(snapshot: initial, now: expiryFixtureNow.addingTimeInterval(8 * 3_600))
    model.checkBankedResetReminders()
    #expect(h.alerts.count == 1)
    #expect(h.alerts[0].allSatisfy { $0.availabilityIsLastKnown })
    let wake = expiryFixtureNow.addingTimeInterval(8 * 3_600)
    model.applyFreshSnapshot(reading(at: wake, credits: credits), now: wake)
    #expect(h.alerts.count == 1)
    #expect(h.alerts[0].map(\.creditID) == ["a", "b"])
    #expect(h.alerts[0].allSatisfy { $0.hoursRemaining == 4 })
    #expect(h.visibleWarnings.allSatisfy { !$0.availabilityIsLastKnown })
    model.applyFreshSnapshot(reading(at: wake, credits: [credit("b", expires: expires)]), now: wake)
    #expect(h.alerts.count == 1)
    #expect(h.visibleWarnings.map(\.creditID) == ["b"])
    model.applyFreshSnapshot(reading(at: wake, credits: []), now: wake)
    #expect(h.visibleWarnings.isEmpty)
    model.applyFreshSnapshot(initial, now: wake)
    #expect(h.visibleWarnings.isEmpty) // An older reading cannot resurrect a used credit.
}

@MainActor @Test
func warningsExcludeUnknownExpiredConsumedAndOtherCreditTypesAndIsolateAccounts() {
    let h = ExpiryHarness()
    defer { h.cleanUp() }
    let expires = expiryFixtureNow.addingTimeInterval(3_600)
    let invalid = [credit("unknown", expires: nil), credit("expired", expires: expiryFixtureNow),
                   credit("used", expires: expires, status: "consumed"),
                   credit("other", expires: expires, type: "other"),
                   credit("later", expires: expiryFixtureNow.addingTimeInterval(12 * 3_600 + 1))]
    let model = h.model()
    model.applyFreshSnapshot(reading(at: expiryFixtureNow, credits: invalid), now: expiryFixtureNow)
    #expect(h.alerts.isEmpty)
    for account in ["a", "b", "a", "b"] {
        model.applyFreshSnapshot(reading(at: expiryFixtureNow, credits: [credit(expires: expires)], account: account),
                                 now: expiryFixtureNow)
    }
    #expect(h.alerts.count == 2)
    // A reissued credit with a new expiration has its own warning history.
    model.applyFreshSnapshot(reading(at: expiryFixtureNow, credits: [credit(expires: expires.addingTimeInterval(60))],
                                     account: "b"), now: expiryFixtureNow)
    #expect(h.alerts.count == 3)
}

@MainActor @Test
func expiryWarningWindowIsPersistentNonblockingAndUsesEqualPeerGaps() throws {
    _ = NSApplication.shared
    let presenter = BankedResetExpiryAlertPresenter()
    let panel = presenter.makePanel()
    defer { panel.close() }
    #expect(panel.level == .floating)
    #expect(!panel.hidesOnDeactivate)
    #expect(panel.collectionBehavior.contains(.canJoinAllSpaces))
    #expect(panel.collectionBehavior.contains(.fullScreenAuxiliary))
    #expect(panel.styleMask.contains(.closable))
    panel.makeKeyAndOrderFront(nil)
    #expect(panel.isVisible)
    #expect(NSApplication.shared.modalWindow == nil)
    let warnings = [BankedResetExpiryWarning(creditID: "a", expiresAt: expiryFixtureNow, hoursRemaining: 1)]
    let image = try #require(ImageRenderer(content: BankedResetExpiryAlertView(warnings: warnings, dismiss: {})).nsImage)
    #expect(image.size.width == 440)
    let sourceURL = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Sources/CodexPaceUI/BankedResetExpiryAlertPresenter.swift")
    let source = try String(contentsOf: sourceURL, encoding: .utf8)
    #expect(source.contains("VStack(alignment: .leading, spacing: 16)"))
    #expect(!source.contains(".padding(.top"))
    #expect(!source.contains(".padding(.bottom"))
}

@MainActor @Test
func allowancePlanSpansOneRefreshAndRecalculatesAfterRollover() throws {
    let h = ExpiryHarness()
    defer { h.cleanUp() }
    let reset = expiryFixtureNow.addingTimeInterval(7 * 86_400)
    let now = reset.addingTimeInterval(-(3 * 86_400 + 17 * 3_600 + 47 * 60))
    let expiry = reset.addingTimeInterval(12 * 3_600 + 38 * 60)
    let credits = [credit(expires: expiry)]
    let model = h.model(snapshot: reading(at: now, credits: credits, used: 52), now: now)
    let plan = try #require(model.allowancePlan)
    #expect(plan.deadline == expiry)
    #expect(model.menuBarText == "74.0% / 56.7%")
    #expect(plan.total == 148)
    #expect(plan.budgetRemainingPercent == 74)
    #expect(plan.availableNow == 48)
    let resetWindowText = Duration.seconds(12 * 3_600 + 38 * 60)
        .formatted(.units(allowed: [.days, .hours, .minutes], width: .abbreviated))
    #expect(plan.timeToUseNextAllowance(after: reset) == resetWindowText)
    let target = plan.timeRemainingPercent(at: now, activeSeconds: model.activeTimeRemainingSeconds)
    let resetPosition = plan.resetMarkerFraction(reset: reset, now: now, timeLeftPercent: target)
    #expect(abs(resetPosition - reset.timeIntervalSince(plan.startsAt) / expiry.timeIntervalSince(plan.startsAt)) < 0.000001)
    #expect(abs(target - 56.7) < 0.05)
    let timeline = WeeklyTimelineProgress(budgetLeft: plan.budgetRemainingPercent, timeLeft: target)
    #expect(abs(timeline.usageUsedFraction - 0.26) < 0.0001)
    #expect(abs(timeline.elapsedFraction - 0.433) < 0.001)
    #expect(PaceViewModel.displayedPaceState(delta: plan.budgetRemainingPercent - target) == .ahead)
    #expect(abs(try #require(plan.hourlyRate(activeSeconds: model.activeTimeRemainingSeconds)) - 1.445) < 0.001)
    model.setPlannedIdleHours(8)
    #expect(model.menuBarText == "74.0% / 54.7%")
    #expect(model.activeTimeRemainingSeconds == expiry.timeIntervalSince(now) - 8 * 3_600)
    model.setManualResetAt(now.addingTimeInterval(3_600))
    #expect(model.allowancePlan == nil)
    model.clearManualReset()
    let fresh = PaceSnapshot(weeklyWindow: UsageWindow(usedPercent: 0, durationMinutes: 10_080,
                            resetsAt: reset.addingTimeInterval(7 * 86_400)), fetchedAt: reset,
                            rateLimitResetCredits: RateLimitResetCredits(availableCount: 1, credits: credits))
    model.applyFreshSnapshot(fresh, now: reset)
    #expect(model.allowancePlan == nil)
    #expect(model.effectiveWeeklyWindow?.usageRemainingPercent == 100)
    #expect(model.displayedResetAt == expiry)
    model.applyFreshSnapshot(fresh, now: expiry)
    #expect(model.allowancePlan == nil)
}


@Test @MainActor func combinedAllowancePaceUsesBothAllowancesAndActiveTime() {
    let start = expiryFixtureNow
    let expiry = start.addingTimeInterval(200 * 3_600)
    let now = start.addingTimeInterval(50 * 3_600)
    for (available, expected) in [(40.0, PaceState.behind), (50.0, .onPace), (60.0, .ahead)] {
        let plan = AllowancePlan(startsAt: start, deadline: expiry, availableNow: available)
        let target = plan.timeRemainingPercent(at: now, activeSeconds: 150 * 3_600)
        #expect(target == 75)
        #expect(PaceViewModel.displayedPaceState(delta: plan.budgetRemainingPercent - target) == expected)
        #expect(plan.timeRemainingPercent(at: now, activeSeconds: 100 * 3_600) < target)
    }
}

@MainActor @Test
func redemptionForecastUsesCurrentWeeklyUsageAndReadingTime() throws {
    let h = ExpiryHarness()
    defer { h.cleanUp() }
    let day = 86_400.0
    let observed = expiryFixtureNow.addingTimeInterval(3.5 * day)
    let reset = expiryFixtureNow.addingTimeInterval(7 * day)
    let credits = [credit(expires: reset.addingTimeInterval(12 * 3600))]
    let model = h.model(snapshot: reading(at: observed, credits: credits, used: 70),
                        now: observed.addingTimeInterval(60))
    let zero = try #require(model.projectedWeeklyZero)
    #expect(zero == expiryFixtureNow.addingTimeInterval(5 * day))
    #expect(reset.timeIntervalSince(zero) == 2 * day)
    model.setPlannedIdleHours(4)
    #expect(model.projectedWeeklyZero == zero.addingTimeInterval(4 * 3600))
    model.clearPlannedIdleTime()
    for used in [50.0, 25, 0, 100] {
        model.applyFreshSnapshot(reading(at: observed, credits: credits, used: used), now: observed)
        if used == 50 { #expect(model.projectedWeeklyZero == reset) }
        else if used == 25 { #expect(try #require(model.projectedWeeklyZero) > reset) }
        else { #expect(model.projectedWeeklyZero == nil) }
    }
}
