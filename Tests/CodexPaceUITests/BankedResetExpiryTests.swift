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
    var redemptionCount = 0
    var visibleWarnings: [BankedResetExpiryWarning] = []

    init() { defaults = UserDefaults(suiteName: suite)! }
    func cleanUp() { defaults.removePersistentDomain(forName: suite) }

    func model(snapshot: PaceSnapshot? = nil, now: Date = expiryFixtureNow) -> PaceViewModel {
        PaceViewModel(snapshot: snapshot, now: now, pollingEnabled: false, defaults: defaults,
                      creditConsumptionAlert: {}, usageResetAlert: {}, redemptionAlert: { if $0 { self.redemptionCount += 1 } }, bankedResetWarning: { warnings, present in
            self.visibleWarnings = warnings
            if present { self.alerts.append(warnings) }
        })
    }
}

@MainActor @Test
func bankedExpiryLeavesTheWeeklyPaceTimelineAndStoppageUnchanged() throws {
    let h = ExpiryHarness()
    defer { h.cleanUp() }
    let now = expiryFixtureNow.addingTimeInterval(3.5 * 86_400)
    let expiry = now.addingTimeInterval(86_400)
    let baseline = h.model(snapshot: reading(at: now, credits: [], used: 70), now: now)
    let model = h.model(snapshot: reading(at: now, credits: [credit(expires: expiry)], used: 70), now: now)
    let window = try #require(model.effectiveWeeklyWindow)
    #expect(window == baseline.effectiveWeeklyWindow)
    #expect(model.resetCountdownTarget == baseline.resetCountdownTarget)
    #expect(model.menuBarText == "30% / 50.0%")
    #expect(model.timeRemainingLabel == "Week left")
    #expect(model.timelineLabel == "Week")
    #expect(model.timelineDescription == "Seven-day usage timeline")
    #expect(model.currentPaceDelta == baseline.currentPaceDelta)
    #expect(model.paceTimeFields == baseline.paceTimeFields)
    #expect(model.stoppageEndsAt == baseline.stoppageEndsAt)
    #expect(WeeklyTimelineProgress(window: window, at: now) == WeeklyTimelineProgress(budgetLeft: 30, timeLeft: 50))

    let estimate = expiry.addingTimeInterval(3_600)
    model.setManualResetAt(estimate)
    #expect(model.effectiveWeeklyWindow?.resetsAt == estimate)
    #expect(model.timeRemainingLabel == "Early reset")
    model.clearManualReset()
    model.applyFreshSnapshot(reading(at: expiry, credits: [credit(expires: expiry)], used: 70), now: expiry)
    #expect(model.effectiveWeeklyWindow == baseline.effectiveWeeklyWindow)
    #expect(model.bankedResetForecastText == nil)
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

private let decemberDates = (
    reading: Date(timeIntervalSince1970: 1_795_806_517),  // Nov 27, 2:08:37 PM EST
    refresh: Date(timeIntervalSince1970: 1_796_119_200),  // Dec 1, 5:00 AM EST
    expiry: Date(timeIntervalSince1970: 1_796_164_680)     // Dec 1, 5:38 PM EST
)

private func decemberReading(at date: Date = decemberDates.reading, used: Double = 77,
                             reset: Date = decemberDates.refresh, expiry: Date? = decemberDates.expiry) -> PaceSnapshot {
    let credits = expiry.map {
        [RateLimitResetCredit(id: "december-reset", resetType: "codexRateLimits",
            status: "available", grantedAt: decemberDates.reading, expiresAt: $0)]
    } ?? []
    return PaceSnapshot(weeklyWindow: UsageWindow(usedPercent: used, durationMinutes: 10_080, resetsAt: reset),
                        fetchedAt: date, rateLimitResetCredits: RateLimitResetCredits(
                            availableCount: credits.count, credits: credits), accountID: "december")
}

@MainActor @Test
func decemberForecastSeparatesUsingThisWeekFirstFromExpiration() throws {
    let h = ExpiryHarness()
    defer { h.cleanUp() }
    let snapshot = decemberReading()
    let model = h.model(snapshot: snapshot, now: snapshot.fetchedAt)
    let zero = try #require(model.projectedWeeklyZero)
    let forecast = try #require(model.bankedResetForecastText)
    let expectedZero = try #require(ISO8601DateFormatter().date(from: "2026-11-28T14:23:00-05:00"))
    #expect(abs(zero.timeIntervalSince(expectedZero)) < 60)
    #expect(zero < decemberDates.refresh && zero < decemberDates.expiry)
    #expect(forecast.contains(zero.formatted(.dateTime.month(.abbreviated).day().hour().minute())))
    #expect(forecast.contains("Before both"))
    #expect(forecast.contains("Can use this week first"))
    #expect(model.displayedResetAt == decemberDates.refresh)
    #expect(model.visibleExpirationRows.first?.expiresAt == decemberDates.expiry)
}

@MainActor @Test
func forecastIdentifiesTheFirstDeadlineWhenZeroDoesNotComeFirst() throws {
    let h = ExpiryHarness()
    defer { h.cleanUp() }
    let expiry = decemberDates.reading.addingTimeInterval(18 * 3_600)
    let model = h.model(snapshot: decemberReading(expiry: expiry), now: decemberDates.reading)
    let zero = try #require(model.projectedWeeklyZero)
    #expect(expiry < zero && zero < decemberDates.refresh)
    #expect(model.bankedResetForecastText?.contains("Expiry first") == true)
    #expect(model.bankedResetForecastText?.contains("No time to redeem at 0%") == true)
    #expect(model.displayedResetAt == decemberDates.refresh)

    model.applyFreshSnapshot(decemberReading(expiry: zero.addingTimeInterval(3_600)), now: decemberDates.reading)
    #expect(model.bankedResetForecastText?.contains("Before both · Can use this week first") == true)

    model.applyFreshSnapshot(decemberReading(used: 25), now: decemberDates.reading)
    #expect(try #require(model.projectedWeeklyZero) > decemberDates.refresh)
    #expect(model.bankedResetForecastText?.contains("Refresh first") == true)
    #expect(model.bankedResetForecastText?.contains("Reset stays available") == true)

    model.applyFreshSnapshot(decemberReading(used: 25, expiry: decemberDates.refresh), now: decemberDates.reading)
    #expect(model.bankedResetForecastText?.contains("Expires at refresh") == true)
}

@MainActor @Test
func forecastIsAbsentWithoutAnApplicableAvailableReset() {
    let h = ExpiryHarness()
    defer { h.cleanUp() }
    let now = decemberDates.reading
    for expiry in [nil, now, decemberDates.refresh.addingTimeInterval(8 * 86_400)] {
        let snapshot = decemberReading(expiry: expiry)
        let model = h.model(snapshot: snapshot, now: now)
        #expect(model.bankedResetForecastText == nil)
        #expect(model.displayedResetAt == decemberDates.refresh)
        #expect(model.menuBarText == "23% / 51.7%")
    }
}

@MainActor @Test(arguments: [0.0, 2.0])
func redemptionFollowsTheNewReportedWindowAndClearsTheOldForecast(newUsage: Double) throws {
    let h = ExpiryHarness()
    defer { h.cleanUp() }
    let model = h.model(snapshot: decemberReading(), now: decemberDates.reading)
    let zero = try #require(model.projectedWeeklyZero)
    model.setManualResetAt(decemberDates.refresh.addingTimeInterval(-3_600))
    model.setPlannedIdleHours(1)

    let redemption = zero.addingTimeInterval(60)
    model.applyFreshSnapshot(decemberReading(at: zero, used: 100), now: zero)
    model.applyFreshSnapshot(decemberReading(at: zero.addingTimeInterval(1), used: 100), now: zero.addingTimeInterval(1))
    #expect(h.redemptionCount == 1)
    #expect(model.bankedResetForecastText?.contains("fresh seven-day window") == true)

    let newEnd = redemption.addingTimeInterval(7 * 86_400)
    let postRedemption = decemberReading(at: redemption, used: newUsage, reset: newEnd, expiry: nil)
    model.applyFreshSnapshot(postRedemption, now: redemption)
    #expect(model.displayedResetAt == newEnd)
    #expect(model.availableBankedResetCount == 0)
    #expect(model.bankedResetForecastText == nil)
    #expect(model.plannedIdleSeconds == 0)
    #expect(model.manualResetAt == nil)
    #expect(model.menuBarText == "\(Int(100 - newUsage))% / 100.0%")
    #expect(h.redemptionCount == 1)
}

@MainActor @Test
func redemptionForecastUsesReadingTimeAndIncludesPlannedIdle() throws {
    let h = ExpiryHarness()
    defer { h.cleanUp() }
    let day = 86_400.0
    let observed = expiryFixtureNow.addingTimeInterval(3.5 * day)
    let reset = expiryFixtureNow.addingTimeInterval(7 * day)
    let credits = [credit(expires: reset.addingTimeInterval(12 * 3_600))]
    let model = h.model(snapshot: reading(at: observed, credits: credits, used: 70),
                        now: observed.addingTimeInterval(60))
    let zero = try #require(model.projectedWeeklyZero)
    #expect(zero == expiryFixtureNow.addingTimeInterval(5 * day))
    model.setPlannedIdleHours(4)
    #expect(model.projectedWeeklyZero == zero.addingTimeInterval(4 * 3_600))
    model.clearPlannedIdleTime()
    model.applyFreshSnapshot(reading(at: observed, credits: credits, used: 50), now: observed)
    #expect(model.projectedWeeklyZero == reset)
    #expect(model.bankedResetForecastText?.contains("Refresh first") == true)
    model.applyFreshSnapshot(reading(at: observed, credits: credits), now: observed)
    #expect(model.projectedWeeklyZero == nil)
    #expect(model.bankedResetForecastText?.contains("0% forecast pending") == true)
}

@MainActor @Test
func redeemNowAlertsOncePerConfirmedExhaustionAcrossRefreshesAndRelaunches() {
    let h = ExpiryHarness()
    defer { h.cleanUp() }
    let now = expiryFixtureNow
    let available = credit(expires: now.addingTimeInterval(3 * 86_400))
    var model = h.model()
    func read(_ used: Double, _ credits: [RateLimitResetCredit], _ offset: TimeInterval, account: String = "a") {
        let time = now.addingTimeInterval(offset)
        model.applyFreshSnapshot(reading(at: time, credits: credits, used: used, account: account), now: time)
    }
    read(99.9, [available], 0)
    read(100, [], 1)
    read(100, [credit(expires: now)], 2)
    read(100, [credit(expires: nil, type: "other")], 3)
    #expect(h.redemptionCount == 0)
    read(100, [available], 4)
    read(100, [available], 5)
    model = h.model()
    read(20, [available], 2) // Out-of-order recovery after relaunch must not rearm.
    read(100, [available], 6)
    #expect(h.redemptionCount == 1)
    read(100, [available], 7, account: "b")
    read(100, [available], 8)
    #expect(h.redemptionCount == 2)
    read(10, [available], 9)
    read(100, [available], 10)
    #expect(h.redemptionCount == 3)
}

@MainActor @Test
func redeemNowAcceptsCountOnlyOnFirstReadingAndRearmsAfterWeeklyRollover() {
    let h = ExpiryHarness()
    defer { h.cleanUp() }
    let model = h.model()
    for week in [0, 0, 1] {
        let now = expiryFixtureNow.addingTimeInterval(Double(week) * 7 * 86_400)
        let window = UsageWindow(usedPercent: 100, durationMinutes: 10_080,
                                 resetsAt: now.addingTimeInterval(7 * 86_400))
        let fresh = PaceSnapshot(weeklyWindow: window, fetchedAt: now,
                                 rateLimitResetCredits: RateLimitResetCredits(availableCount: 1, credits: nil),
                                 accountID: "count-only")
        model.applyFreshSnapshot(fresh, now: now)
    }
    #expect(h.redemptionCount == 2)
}

@MainActor @Test
func missedRefillRearmsRedemptionAlertOnlyForTheNewWindow() {
    let h = ExpiryHarness()
    defer { h.cleanUp() }
    let now = expiryFixtureNow
    let oldEnd = now.addingTimeInterval(3 * 86_400)
    let newEnd = now.addingTimeInterval(7 * 86_400 + 60)
    func relaunch(at offset: TimeInterval, end: Date, count: Int) {
        let time = now.addingTimeInterval(offset)
        let fresh = PaceSnapshot(weeklyWindow: UsageWindow(usedPercent: 100, durationMinutes: 10_080, resetsAt: end),
                                 fetchedAt: time, rateLimitResetCredits: RateLimitResetCredits(availableCount: count, credits: nil),
                                 accountID: "same-account")
        h.model().applyFreshSnapshot(fresh, now: time)
    }
    relaunch(at: 0, end: oldEnd, count: 2)
    relaunch(at: 10, end: oldEnd.addingTimeInterval(2), count: 2)
    #expect(h.redemptionCount == 1)
    relaunch(at: 90, end: newEnd, count: 1)
    #expect(h.redemptionCount == 2)
    relaunch(at: 120, end: newEnd, count: 1)
    #expect(h.redemptionCount == 2)
}
