import Foundation
import Testing
import CodexPaceCore
@testable import CodexPaceUI

@MainActor private final class IdleHarness {
    let now = Date(timeIntervalSince1970: 2_000_000_000)
    let suite = "PlannedIdleTests.\(UUID())"
    let defaults: UserDefaults
    init() { defaults = UserDefaults(suiteName: suite)! }
    func cleanUp() { defaults.removePersistentDomain(forName: suite) }
    func snapshot(used: Double = 91, account: String? = "a", resetHours: Double = 19,
                  fetchedSeconds: Double = 0, bankedHours: Double? = nil) -> PaceSnapshot {
        PaceSnapshot(weeklyWindow: UsageWindow(usedPercent: used, durationMinutes: 10_080,
            resetsAt: now.addingTimeInterval(resetHours * 3_600)),
            fetchedAt: now.addingTimeInterval(fetchedSeconds),
            rateLimitResetCredits: bankedHours.map { hours in
                RateLimitResetCredits(availableCount: 1, credits: [
                    RateLimitResetCredit(id: "b", resetType: "codexRateLimits", status: "available",
                        grantedAt: now, expiresAt: now.addingTimeInterval(hours * 3_600))
                ])
            }, accountID: account)
    }
    func model(_ reading: PaceSnapshot? = nil) -> PaceViewModel {
        PaceViewModel(snapshot: reading ?? snapshot(), now: now, pollingEnabled: false,
            defaults: defaults, creditConsumptionAlert: {}, usageResetAlert: {},
            bankedResetWarning: { _, _ in })
    }
}

@Test @MainActor func ordinaryRefreshMetadataChangesDoNotEraseIdleHours() {
    let h = IdleHarness(); defer { h.cleanUp() }
    let model = h.model()
    model.setPlannedIdleHours(8)
    model.applyFreshSnapshot(h.snapshot(used: 92, resetHours: 19 + 1.0 / 3_600,
        fetchedSeconds: 60), now: h.now.addingTimeInterval(60))
    #expect(model.plannedIdleSeconds == 8 * 3_600)
    model.applyFreshSnapshot(h.snapshot(used: 92, account: nil, fetchedSeconds: 120),
        now: h.now.addingTimeInterval(120))
    #expect(model.plannedIdleSeconds == 8 * 3_600)
    model.applyFreshSnapshot(h.snapshot(used: 93, fetchedSeconds: 180, bankedHours: 12),
        now: h.now.addingTimeInterval(180))
    #expect(model.plannedIdleSeconds == 8 * 3_600)
    #expect(h.model(h.snapshot(used: 93, fetchedSeconds: 180, bankedHours: 12)).plannedIdleSeconds == 8 * 3_600)
    #expect(model.usageResetCount == 0)
    model.applyFreshSnapshot(h.snapshot(used: 0, fetchedSeconds: 240), now: h.now)
    #expect(model.plannedIdleSeconds == 0)
    #expect(h.model().plannedIdleSeconds == 0)
}

@Test @MainActor func oldSavedIdlePlanSurvivesCorrectedDeadlineAfterRelaunch() throws {
    let h = IdleHarness(); defer { h.cleanUp() }
    let reset = h.snapshot().weeklyWindow.resetsAt.timeIntervalSinceReferenceDate
    // Version 2.1.0 persisted targetAt as well as resetAt.
    let oldPlan: [String: Any] = ["seconds": 28_800, "resetAt": reset,
        "targetAt": reset, "accountID": "a", "usedPercent": 91]
    h.defaults.set(try JSONSerialization.data(withJSONObject: oldPlan), forKey: "plannedIdleTime")
    let model = h.model(h.snapshot(resetHours: 19 + 1.0 / 3_600))
    #expect(model.plannedIdleSeconds == 28_800)
    // A temporary zero-length target caps the displayed deduction, not the saved estimate.
    model.applyFreshSnapshot(h.snapshot(resetHours: 0, fetchedSeconds: 60), now: h.now)
    #expect(model.plannedIdleSeconds == 0)
    model.applyFreshSnapshot(h.snapshot(fetchedSeconds: 120), now: h.now)
    #expect(model.plannedIdleSeconds == 28_800)
}

@Test @MainActor func plannedSleepChangesPaceWithoutChangingAllowanceOrReset() throws {
    let h = IdleHarness(); defer { h.cleanUp() }
    let model = h.model()
    #expect(model.currentPaceState == .behind)
    model.setPlannedIdleHours(8)
    #expect(model.currentPaceState == .ahead)
    #expect(model.activeTimeRemainingSeconds == 11 * 3_600)
    #expect(model.timeRemainingPercentageText == "6.5%")
    #expect(model.timeRemainingLabel == "Active time left")
    let row = AllowanceGaugeRow(snapshot: try #require(model.snapshot), model: model, scale: 1)
    #expect(row.summary.contains("6.5476% Active time left"))
    #expect(row.rollingTimeWindow?.resetsAt == h.now.addingTimeInterval(11 * 3_600))
    #expect(model.snapshot?.weeklyWindow.usageRemainingPercent == 9)
    #expect(model.displayedResetAt == h.snapshot().weeklyWindow.resetsAt)
    #expect(model.stoppageEndsAt == nil)
    #expect(model.menuBarText == "9% / 6.5%")
    let timeline = WeeklyTimelineProgress(window: try #require(model.effectiveWeeklyWindow), at: h.now)
    #expect(abs(timeline.elapsedFraction - (1 - 11.0 / 168)) < 0.000001)
    model.clearPlannedIdleTime()
    #expect(model.currentPaceState == .behind)
    #expect(model.timeRemainingLabel == "Week left")
}

@Test @MainActor func finalIdleLeavesEarlyRunoutInPlaceAndReducesExtraPause() throws {
    let h = IdleHarness(); defer { h.cleanUp() }
    let model = h.model(h.snapshot(used: 81, fetchedSeconds: -3_600))
    model.applyFreshSnapshot(h.snapshot(), now: h.now)
    let originalRunout = try #require(model.projectedRunoutAt)
    let originalStoppage = try #require(model.stoppageEndsAt)
    #expect(model.paceMetricValue == "96%")
    model.setPlannedIdleHours(2.5)
    #expect(model.paceMetricValue == "95%")
    #expect(model.paceMetricHelp == "Recent usage rate: 10% per hour\nRemaining rate: 0.545% per hour")
    #expect(model.projectedRunoutAt == originalRunout)
    #expect(model.stoppageEndsAt == originalStoppage.addingTimeInterval(-2.5 * 3_600))
    model.setPlannedIdleHours(8)
    #expect(model.paceTimeLabel == "Time ahead")
    #expect(model.paceMetricLabel == "Slow down")
    #expect(model.visiblePaceTimeLabel == nil)
}

@Test @MainActor func historyAndCountdownUseTheSameRunoutBeforeTheFinalIdlePeriod() throws {
    let h = IdleHarness(); defer { h.cleanUp() }
    let model = h.model(h.snapshot(used: 12, resetHours: 164, fetchedSeconds: -3_600))
    let latest = h.snapshot(used: 16, resetHours: 164)
    model.applyFreshSnapshot(latest, now: h.now)
    model.setPlannedIdleHours(24)

    func historyChart() -> WeeklyHistoryChart {
        WeeklyHistoryChart(history: nil, snapshot: latest, model: model, scale: 1)
    }
    let expected = h.now.addingTimeInterval(21 * 3_600) // 84% at four points per hour.
    let reset = latest.weeklyWindow.resetsAt
    let chart = historyChart()
    #expect(chart.idlePeriod == DateInterval(start: reset.addingTimeInterval(-86_400), end: reset))
    #expect(chart.reset.date == reset)
    #expect(chart.runoutAt == expected)
    #expect(model.projectedRunoutCountdownFields == model.remainingTimeFields(until: expected))

    // Exactly enough active time, then less active time: neither forecast runs out early.
    for activeHours in [21, 20, 0] {
        model.setPlannedIdleHours(Double(164 - activeHours))
        #expect(model.projectedRunoutAt == nil)
        #expect(model.projectedRunoutCountdownFields == nil)
        #expect(historyChart().runoutAt == nil)
    }
    model.clearPlannedIdleTime()
    #expect(historyChart().idlePeriod == nil)
    #expect(historyChart().runoutAt == expected)
}

@Test @MainActor func idlePersistsButClearsForNewWindowAccountOrReset() {
    let h = IdleHarness(); defer { h.cleanUp() }
    let model = h.model()
    model.setPlannedIdleHours(8)
    #expect(h.model().plannedIdleSeconds == 8 * 3_600)
    model.applyFreshSnapshot(h.snapshot(used: 92, fetchedSeconds: 60), now: h.now.addingTimeInterval(60))
    #expect(model.plannedIdleSeconds == 8 * 3_600)
    model.applyFreshSnapshot(h.snapshot(used: 0, fetchedSeconds: 120), now: h.now.addingTimeInterval(120))
    #expect(model.plannedIdleSeconds == 0)
    #expect(model.usageResetCount == 1)
    #expect(h.model().plannedIdleSeconds == 0)
    model.setPlannedIdleHours(8)
    model.applyFreshSnapshot(h.snapshot(account: "b", fetchedSeconds: 180), now: h.now)
    #expect(model.plannedIdleSeconds == 0)
    model.setPlannedIdleHours(8)
    model.applyFreshSnapshot(h.snapshot(used: 10, account: "b", resetHours: 187,
        fetchedSeconds: 19 * 3_600), now: h.now.addingTimeInterval(19 * 3_600))
    #expect(model.plannedIdleSeconds == 0)
    #expect(h.model(h.snapshot(account: "b")).plannedIdleSeconds == 0)
}

@Test @MainActor func resetNotifiesOpenIdleEditorEvenWithoutASavedEstimate() {
    let h = IdleHarness(); defer { h.cleanUp() }
    let model = h.model()
    model.applyFreshSnapshot(h.snapshot(used: 0, fetchedSeconds: 60), now: h.now)
    #expect(model.usageResetCount == 1)
    model.applyFreshSnapshot(h.snapshot(used: 0, fetchedSeconds: 120), now: h.now)
    #expect(model.usageResetCount == 1)
}

@Test @MainActor func resetDetectedAfterRelaunchRemovesPersistedIdleEstimate() {
    let h = IdleHarness(); defer { h.cleanUp() }
    let model = h.model()
    model.setPlannedIdleHours(8)
    model.applyFreshSnapshot(h.snapshot(fetchedSeconds: 60), now: h.now)
    let relaunched = PaceViewModel(now: h.now, pollingEnabled: false, defaults: h.defaults,
        creditConsumptionAlert: {}, usageResetAlert: {}, bankedResetWarning: { _, _ in })
    relaunched.applyFreshSnapshot(h.snapshot(used: 0, fetchedSeconds: 120), now: h.now)
    #expect(relaunched.usageResetCount == 1)
    #expect(relaunched.plannedIdleSeconds == 0)
    #expect(h.model().plannedIdleSeconds == 0)
}

@Test @MainActor func idleValidatesInputAndClampsAsDeadlineApproaches() {
    let h = IdleHarness(); defer { h.cleanUp() }
    let model = h.model()
    for invalid in [-1, Double.nan, Double.infinity, 20] {
        model.setPlannedIdleHours(invalid)
        #expect(model.plannedIdleSeconds == 0)
    }
    model.setPlannedIdleHours(19)
    #expect(model.activeTimeRemainingSeconds == 0)
    #expect(model.paceMetricLabel == "No active time")
    #expect(model.paceMetricValue == nil)
    #expect(model.paceTimeLabel == nil)
    model.applyFreshSnapshot(h.snapshot(fetchedSeconds: 60), now: h.now.addingTimeInterval(18 * 3_600))
    #expect(model.plannedIdleSeconds == 3_600)
    #expect(model.activeTimeRemainingSeconds == 0)
    model.applyFreshSnapshot(h.snapshot(fetchedSeconds: 120), now: h.now.addingTimeInterval(19 * 3_600))
    #expect(model.plannedIdleSeconds == 0)
}

@Test @MainActor func idleUsesEarlierTargetsWithoutClearingWhenTheyChange() {
    let h = IdleHarness(); defer { h.cleanUp() }
    let model = h.model()
    model.setManualResetAt(h.now.addingTimeInterval(12 * 3_600))
    model.setPlannedIdleHours(8)
    #expect(model.activeTimeRemainingSeconds == 4 * 3_600)
    model.clearManualReset()
    #expect(model.plannedIdleSeconds == 8 * 3_600)
    model.applyFreshSnapshot(h.snapshot(bankedHours: 10), now: h.now)
    model.setPlannedIdleHours(8)
    #expect(model.activeTimeRemainingSeconds == 2 * 3_600)
    #expect(model.resetCountdownTarget?.kind == .bankedResetExpiry)
    let chart = WeeklyHistoryChart(history: nil, snapshot: h.snapshot(bankedHours: 10), model: model, scale: 1)
    #expect(chart.idlePeriod == DateInterval(start: h.now.addingTimeInterval(2 * 3_600),
                                            end: h.now.addingTimeInterval(10 * 3_600)))
    #expect(chart.reset.date == h.snapshot().weeklyWindow.resetsAt)
    #expect(chart.axisTitle("Banked expiry", at: chart.pacingTarget.date) == "Banked expiry")
    #expect(chart.axisTitle("Reset", at: chart.reset.date).hasPrefix("Reset · "))
    #expect(chart.accessibilitySummary.contains("Banked expiry: "))
    model.applyFreshSnapshot(h.snapshot(fetchedSeconds: 60), now: h.now)
    #expect(model.plannedIdleSeconds == 8 * 3_600)
}

private actor IdleSnapshotGate {
    private var reading: PaceSnapshot?
    private var continuation: CheckedContinuation<PaceSnapshot, Never>?

    func fetch() async -> PaceSnapshot {
        if let reading { return reading }
        return await withCheckedContinuation { continuation = $0 }
    }

    func release(_ snapshot: PaceSnapshot) {
        reading = snapshot
        continuation?.resume(returning: snapshot)
        continuation = nil
    }
}

@Test @MainActor func idleSurvivesTimerTicksWhileRelaunchWaitsForFirstReading() async throws {
    let h = IdleHarness(); defer { h.cleanUp() }
    h.model().setPlannedIdleHours(8)
    let reading = h.snapshot()
    let gate = IdleSnapshotGate()
    let model = PaceViewModel(now: h.now, defaults: h.defaults, snapshotProvider: {
        await gate.fetch()
    }, latestRevisionProvider: { "fixture" }, creditConsumptionAlert: {},
       usageResetAlert: {}, bankedResetWarning: { _, _ in })
    for _ in 0..<100 where model.now == h.now {
        try await Task.sleep(nanoseconds: 20_000_000)
    }
    #expect(model.now != h.now)
    #expect(model.snapshot == nil)
    await gate.release(reading)
    for _ in 0..<100 where model.snapshot == nil {
        try await Task.sleep(nanoseconds: 20_000_000)
    }
    #expect(model.snapshot != nil)
    #expect(model.plannedIdleSeconds == 8 * 3_600)
}
