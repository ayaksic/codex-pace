import Foundation
import Testing
import CodexPaceCore
@testable import CodexPaceUI

private let cleanBuildInfo = AppBuildInfo(
    version: "1.0.0",
    build: "28",
    sourceRevision: "1111111111111111111111111111111111111111",
    sourceState: "clean"
)

@Test func mapsWeeklyUsageAndElapsedTimeOntoTimeline() {
    let reset = Date(timeIntervalSince1970: 2_000_000_000)
    let window = UsageWindow(
        usedPercent: 35,
        durationMinutes: 7 * 24 * 60,
        resetsAt: reset
    )
    let twoDaysAfterStart = reset.addingTimeInterval(-5 * 24 * 3_600)

    let progress = WeeklyTimelineProgress(window: window, at: twoDaysAfterStart)

    #expect(abs(progress.usageUsedFraction - 0.35) < 0.000_001)
    #expect(abs(progress.elapsedFraction - 2.0 / 7.0) < 0.000_001)
    #expect(progress.accessibilityValue == "35% usage consumed, 29% of the window elapsed")
}

@Test func clampsWeeklyTimelineProgressAtWindowBoundaries() {
    let reset = Date(timeIntervalSince1970: 2_000_000_000)
    let window = UsageWindow(
        usedPercent: 120,
        durationMinutes: 7 * 24 * 60,
        resetsAt: reset
    )

    let beforeWindow = WeeklyTimelineProgress(
        window: window,
        at: reset.addingTimeInterval(-8 * 24 * 3_600)
    )
    let afterWindow = WeeklyTimelineProgress(
        window: window,
        at: reset.addingTimeInterval(60)
    )

    #expect(beforeWindow.usageUsedFraction == 1)
    #expect(beforeWindow.elapsedFraction == 0)
    #expect(afterWindow.elapsedFraction == 1)
}

@Test func durationDisplayOmitsZeroUnitsWithoutLargerUnitsToTheirLeft() {
    let days = DurationDisplay(
        fields: DurationFields(days: 6, hours: 0, minutes: 47, seconds: 18)
    )
    #expect(days.days == "6d")
    #expect(days.hours == "0h")
    #expect(days.minutes == "47m")
    #expect(days.seconds == "18s")
    #expect(days.accessibilityLabel == "6 days, 0 hours, 47 minutes, 18 seconds")

    let hours = DurationDisplay(
        fields: DurationFields(hours: 13, minutes: 0, seconds: 54)
    )
    #expect(hours.days == nil)
    #expect(hours.hours == "13h")
    #expect(hours.minutes == "0m")
    #expect(hours.seconds == "54s")
    #expect(hours.accessibilityLabel == "13 hours, 0 minutes, 54 seconds")

    let minutes = DurationDisplay(
        fields: DurationFields(hours: 0, minutes: 47, seconds: 18)
    )
    #expect(minutes.days == nil)
    #expect(minutes.hours == nil)
    #expect(minutes.minutes == "47m")
    #expect(minutes.seconds == "18s")
    #expect(minutes.accessibilityLabel == "47 minutes, 18 seconds")

    let seconds = DurationDisplay(
        fields: DurationFields(hours: 0, minutes: 0, seconds: 39)
    )
    #expect(seconds.days == nil)
    #expect(seconds.hours == nil)
    #expect(seconds.minutes == nil)
    #expect(seconds.seconds == "39s")
    #expect(seconds.accessibilityLabel == "39 seconds")

    let zero = DurationDisplay(
        fields: DurationFields(hours: 0, minutes: 0, seconds: 0)
    )
    #expect(zero.days == nil)
    #expect(zero.hours == nil)
    #expect(zero.minutes == nil)
    #expect(zero.seconds == "0s")
    #expect(zero.accessibilityLabel == "0 seconds")
}

@MainActor
@Test func identifiesWhetherInstalledBuildIsLatest() async {
    let latestModel = PaceViewModel(
        pollingEnabled: false,
        appBuildInfo: cleanBuildInfo,
        latestRevisionProvider: { cleanBuildInfo.sourceRevision }
    )
    await latestModel.checkForUpdates()
    #expect(latestModel.appUpdateStatus == .latest)
    #expect(latestModel.appUpdateStatusText == "Latest")

    let newerRevision = "2222222222222222222222222222222222222222"
    let olderModel = PaceViewModel(
        pollingEnabled: false,
        appBuildInfo: cleanBuildInfo,
        latestRevisionProvider: { newerRevision }
    )
    await olderModel.checkForUpdates()
    #expect(olderModel.appUpdateStatus == .notLatest(latestRevision: newerRevision))
    #expect(olderModel.appUpdateStatusText == "Not latest")
}

@MainActor
@Test func labelsModifiedBuildWithoutClaimingItIsLatest() async {
    let model = PaceViewModel(
        pollingEnabled: false,
        appBuildInfo: AppBuildInfo(
            version: "1.0.0",
            build: "28",
            sourceRevision: cleanBuildInfo.sourceRevision,
            sourceState: "modified"
        ),
        latestRevisionProvider: { cleanBuildInfo.sourceRevision }
    )

    await model.checkForUpdates()

    #expect(model.appUpdateStatus == .developmentBuild)
    #expect(model.appUpdateStatusText == "Development build")
}

@MainActor
@Test func formatsUsageAndWeekRemainingForMenuBar() {
    let now = Date(timeIntervalSince1970: 2_000_000_000)
    let snapshot = PaceSnapshot(
        weeklyWindow: UsageWindow(
            usedPercent: 24,
            durationMinutes: 100,
            resetsAt: now.addingTimeInterval(80.1 * 60)
        ),
        fetchedAt: now
    )

    let model = PaceViewModel(snapshot: snapshot, now: now, pollingEnabled: false)

    #expect(model.menuBarText == "76% / 80.1%")
}

@MainActor
@Test func manualResetRecalculatesWeekRemainingAndPaceTiming() {
    let now = Date(timeIntervalSince1970: 2_000_000_000)
    let naturalResetAt = now.addingTimeInterval(80 * 60)
    let manualResetAt = now.addingTimeInterval(40 * 60)
    let suiteName = "PaceViewModelTests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defer { defaults.removePersistentDomain(forName: suiteName) }
    let snapshot = PaceSnapshot(
        weeklyWindow: UsageWindow(
            usedPercent: 50,
            durationMinutes: 100,
            resetsAt: naturalResetAt
        ),
        fetchedAt: now,
        accountID: "manual-reset-fixture"
    )
    let model = PaceViewModel(
        snapshot: PaceSnapshot(weeklyWindow: UsageWindow(usedPercent: 25, durationMinutes: 100,
                                                          resetsAt: naturalResetAt),
                               fetchedAt: now.addingTimeInterval(-20 * 60), accountID: snapshot.accountID),
        now: now,
        pollingEnabled: false,
        defaults: defaults
    )
    model.applyFreshSnapshot(snapshot, now: now)

    #expect(model.menuBarText == "50% / 80.0%")
    #expect(model.paceText == "Slow down (50%)")
    #expect(model.paceMetricLabel == "Slow down")
    #expect(model.paceMetricValue == "50%")
    #expect(model.paceTimeLabel == "Stoppage time")
    #expect(model.paceTimeFields == DurationFields(hours: 0, minutes: 30, seconds: 0))
    #expect(model.stoppageEndsAt == now.addingTimeInterval(30 * 60))
    #expect(model.projectedRunoutAt == now.addingTimeInterval(40 * 60))
    #expect(
        model.projectedRunoutCountdownFields
            == DurationFields(hours: 0, minutes: 40, seconds: 0)
    )

    let oneMinuteLater = PaceViewModel(
        now: now.addingTimeInterval(60),
        pollingEnabled: false,
        defaults: defaults
    )
    oneMinuteLater.applyFreshSnapshot(snapshot, now: now.addingTimeInterval(60))
    #expect(oneMinuteLater.paceMetricHelp == model.paceMetricHelp)
    #expect(model.paceMetricHelp == "Recent usage rate: 75% per hour\nRemaining rate: 37.5% per hour")
    #expect(oneMinuteLater.projectedRunoutAt == now.addingTimeInterval(40 * 60))
    #expect(
        oneMinuteLater.projectedRunoutCountdownFields
            == DurationFields(hours: 0, minutes: 39, seconds: 0)
    )

    model.setManualResetAt(manualResetAt)

    #expect(model.effectiveWeeklyWindow?.resetsAt == manualResetAt)
    #expect(model.menuBarText == "50% / 40.0%")
    #expect(model.paceText == "Catching up (-16.7%)")
    #expect(model.paceMetricLabel == "Catching up")
    #expect(model.paceMetricValue == "-16.7%")
    #expect(model.paceTimeLabel == "Time ahead")
    #expect(model.paceTimeFields == DurationFields(hours: 0, minutes: 10, seconds: 0))
    #expect(model.stoppageEndsAt == nil)
    #expect(model.projectedRunoutAt == nil)
    #expect(model.projectedRunoutCountdownFields == nil)

    model.clearManualReset()

    #expect(model.effectiveWeeklyWindow?.resetsAt == naturalResetAt)
    #expect(model.menuBarText == "50% / 80.0%")
    #expect(model.paceTimeLabel == "Stoppage time")
    #expect(model.projectedRunoutAt == now.addingTimeInterval(40 * 60))
    #expect(
        model.projectedRunoutCountdownFields
            == DurationFields(hours: 0, minutes: 40, seconds: 0)
    )
}

@MainActor
@Test(arguments: [59, 60])
func recommendsSlowingDownEvenWithAllowanceAboveTheChartLine(sampleMinutes: Int) throws {
    let now = Date(timeIntervalSince1970: 2_000_000_000)
    let suite = "RecentUsageTests.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    // A reported window that began about 10 hours ago, with an estimated reset in 8h 38m.
    let reportedReset = now.addingTimeInterval(158 * 3_600 - 3 * 60)
    func reading(_ used: Double, _ date: Date) -> PaceSnapshot {
        PaceSnapshot(weeklyWindow: UsageWindow(usedPercent: used, durationMinutes: 10_080,
                                               resetsAt: reportedReset), fetchedAt: date)
    }
    let span = Double(sampleMinutes) * 60
    let usedAtStart = 44 - 9 * span / 3_600
    let model = PaceViewModel(snapshot: reading(usedAtStart, now.addingTimeInterval(-span)),
                              now: now, pollingEnabled: false, defaults: defaults)
    let latest = reading(44, now)
    model.applyFreshSnapshot(latest, now: now)
    model.setManualResetAt(now.addingTimeInterval(8 * 3_600 + 38 * 60))

    let chart = WeeklyHistoryChart(history: nil, snapshot: latest,
                                  model: model, scale: 1)
    #expect(chart.accessibilitySummary.contains(model.paceMetricHelp))
    #expect(chart.accessibilitySummary.contains("Even pace: 46.2%."))
    #expect(model.timeRemainingPercentageText == "5.1%")
    #expect(model.currentPaceState == .ahead)
    #expect(model.paceText == "Slow down (28%)")
    #expect(model.paceMetricHelp == """
        Recent usage rate: 9% per hour
        Remaining rate: 6.49% per hour
        """)
    #expect(model.paceMetricState == .behind)
    #expect(model.projectedRunoutAt == now.addingTimeInterval(6 * 3_600 + 13 * 60 + 20))
}

@MainActor
@Test func recentPaceRequiresFreshReadingsAndStartsOverForAResetOrAccountChange() throws {
    let now = Date(timeIntervalSince1970: 2_000_000_000)
    let suite = "RecentUsageTests.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let reset = now.addingTimeInterval(3_600)
    func reading(_ used: Double, minute: Double, account: String = "a",
                 resetAt: Date? = nil) -> PaceSnapshot {
        PaceSnapshot(weeklyWindow: UsageWindow(usedPercent: used, durationMinutes: 10_080,
                                               resetsAt: resetAt ?? reset),
                     fetchedAt: now.addingTimeInterval(minute * 60), accountID: account)
    }

    let model = PaceViewModel(now: now, pollingEnabled: false, defaults: defaults, usageResetAlert: {})
    func update(_ snapshot: PaceSnapshot) {
        model.applyFreshSnapshot(snapshot, now: snapshot.fetchedAt)
    }

    #expect(model.paceMetricLabel == "Unavailable")
    update(reading(40, minute: -60))
    update(reading(49, minute: -46))
    #expect(model.paceText == "Above pace (+49.9%)")
    #expect(model.hourlyRates == nil)
    update(reading(50, minute: -45, resetAt: reset.addingTimeInterval(1)))
    #expect(model.paceMetricLabel == "Slow down")

    let steady = reading(50, minute: 1)
    update(steady)
    // The unobserved interval cannot confirm the change in rate.
    #expect(model.paceMetricLabel == "Slow down")
    #expect(model.paceBadgeHelp.contains("Confirming a rate change"))
    #expect(model.projectedRunoutAt == nil)
    let stale = PaceViewModel(snapshot: steady, now: now.addingTimeInterval(4 * 60),
                              pollingEnabled: false, defaults: defaults)
    #expect(model.paceMetricHelp == "Recent usage rate: 1.28% per hour\nRemaining rate: 50.8% per hour")
    #expect(stale.paceMetricLabel == "Unavailable")
    #expect(stale.hourlyRates == nil)
    #expect(stale.paceMetricHelp == "Rate unavailable")
    #expect(stale.paceMetricValue == nil)

    update(reading(65, minute: 2, account: "b"))
    #expect(model.paceMetricLabel == "Above pace")
    update(reading(77, minute: 30, account: "b"))
    #expect(model.paceMetricLabel == "Speed up")
    update(reading(80, minute: 31, account: "b", resetAt: reset.addingTimeInterval(86_400)))
    #expect(model.paceMetricLabel == "Above pace")
    update(reading(100, minute: 32, account: "b", resetAt: reset.addingTimeInterval(86_400)))
    #expect(model.paceMetricLabel == "Stopped")
    #expect(model.paceMetricValue == nil)
}

@MainActor
@Test func keepsExactSevenDayTimingDetailWhenRecentUsageIsOnPace() {
    let now = Date(timeIntervalSince1970: 2_000_000_000)

    func model(usedPercent: Double) -> PaceViewModel {
        let window = UsageWindow(usedPercent: usedPercent, durationMinutes: 10_080,
                                 resetsAt: now.addingTimeInterval(0.5 * 10_080 * 60))
        let model = PaceViewModel(snapshot: PaceSnapshot(weeklyWindow: window,
                                                         fetchedAt: now.addingTimeInterval(-3_600)),
                                  now: now, pollingEnabled: false)
        model.applyFreshSnapshot(PaceSnapshot(weeklyWindow: window, fetchedAt: now), now: now)
        return model
    }

    let slightlyBehind = model(usedPercent: 50.004)
    #expect(slightlyBehind.paceMetricHelp.hasPrefix("Recent usage rate: 0% per hour\n"))
    #expect(slightlyBehind.paceMetricState == .onPace)
    #expect(slightlyBehind.currentPaceState == .behind)
    #expect(slightlyBehind.paceTimeLabel == "Stoppage time")
    #expect(slightlyBehind.paceTimeFields == DurationFields(hours: 0, minutes: 0, seconds: 24))
    #expect(slightlyBehind.visiblePaceTimeLabel == nil)
    #expect(slightlyBehind.projectedRunoutAt == nil)
    #expect(slightlyBehind.projectedRunoutCountdownFields == nil)

    let slightlyAhead = model(usedPercent: 49.996)
    #expect(slightlyAhead.paceMetricState == .onPace)
    #expect(slightlyAhead.currentPaceState == .ahead)
    #expect(slightlyAhead.paceTimeLabel == "Time ahead")
    #expect(slightlyAhead.paceTimeFields == DurationFields(hours: 0, minutes: 0, seconds: 24))
    #expect(slightlyAhead.visiblePaceTimeLabel == "Time ahead")
    #expect(slightlyAhead.projectedRunoutAt == nil)
    #expect(slightlyAhead.projectedRunoutCountdownFields == nil)
}

@MainActor
@Test func formatsZeroUsageCatchUpOnlyWhileSlowingDown() {
    let now = Date(timeIntervalSince1970: 2_000_000_000)
    let durationMinutes = 10_080

    func catchUpText(usedPercent: Double, at date: Date = now) -> String? {
        let snapshot = PaceSnapshot(
            weeklyWindow: UsageWindow(
                usedPercent: usedPercent,
                durationMinutes: durationMinutes,
                resetsAt: now.addingTimeInterval(0.801 * Double(durationMinutes) * 60)
            ),
            fetchedAt: now
        )
        return PaceViewModel(snapshot: snapshot, now: date, pollingEnabled: false)
            .zeroUsageCatchUpText
    }

    #expect(catchUpText(usedPercent: 24) == "6h 53m")
    #expect(catchUpText(usedPercent: 24, at: now.addingTimeInterval(60)) == "6h 52m")
    #expect(catchUpText(usedPercent: 19.8) == nil)
    #expect(catchUpText(usedPercent: 18) == nil)
}

@MainActor
@Test func formatsTimeMarginOnEitherSideOfPace() {
    let now = Date(timeIntervalSince1970: 2_000_000_000)

    func model(usedPercent: Double) -> PaceViewModel {
        let snapshot = PaceSnapshot(
            weeklyWindow: UsageWindow(
                usedPercent: usedPercent,
                durationMinutes: 10_080,
                resetsAt: now.addingTimeInterval(0.8 * 10_080 * 60)
            ),
            fetchedAt: now
        )
        return PaceViewModel(snapshot: snapshot, now: now, pollingEnabled: false)
    }

    #expect(model(usedPercent: 24).paceTimeLabel == "Stoppage time")
    #expect(
        model(usedPercent: 24).paceTimeFields
            == DurationFields(hours: 6, minutes: 43, seconds: 12)
    )
    #expect(
        model(usedPercent: 24).stoppageEndsAt
            == now.addingTimeInterval(6 * 3_600 + 43 * 60 + 12)
    )
    #expect(model(usedPercent: 20).paceTimeLabel == nil)
    #expect(model(usedPercent: 20).paceTimeFields == nil)
    #expect(model(usedPercent: 20).stoppageEndsAt == nil)
    #expect(model(usedPercent: 16).paceTimeLabel == "Time ahead")
    #expect(
        model(usedPercent: 16).paceTimeFields
            == DurationFields(hours: 6, minutes: 43, seconds: 12)
    )
    #expect(model(usedPercent: 16).stoppageEndsAt == nil)
}

@MainActor
@Test func calculatesRemainingTimeFieldsToTheSecond() {
    let now = Date(timeIntervalSince1970: 2_000_000_000)
    let model = PaceViewModel(now: now, pollingEnabled: false)

    #expect(
        model.remainingTimeFields(until: now.addingTimeInterval(166 * 3_600))
            == DurationFields(days: 6, hours: 22, minutes: 0, seconds: 0)
    )
    #expect(
        model.remainingTimeFields(until: now.addingTimeInterval(66 * 3_600 + 39 * 60 + 14))
            == DurationFields(days: 2, hours: 18, minutes: 39, seconds: 14)
    )
    #expect(
        model.remainingTimeFields(until: now.addingTimeInterval(39 * 60 + 14))
            == DurationFields(hours: 0, minutes: 39, seconds: 14)
    )
    #expect(
        model.remainingTimeFields(until: now.addingTimeInterval(-1))
            == DurationFields(hours: 0, minutes: 0, seconds: 0)
    )
}

@MainActor
@Test func calculatesNextRefreshTimestampAndCountdown() {
    let now = Date(timeIntervalSince1970: 2_000_000_000)
    let snapshot = PaceSnapshot(
        weeklyWindow: UsageWindow(
            usedPercent: 24,
            durationMinutes: 10_080,
            resetsAt: now.addingTimeInterval(66 * 3_600)
        ),
        fetchedAt: now
    )
    let model = PaceViewModel(snapshot: snapshot, now: now, pollingEnabled: false)

    #expect(model.nextRefreshAt == now.addingTimeInterval(60))
    #expect(
        model.nextRefreshCountdownFields
            == DurationFields(hours: 0, minutes: 1, seconds: 0)
    )
}

@MainActor
@Test func persistsManualResetEstimateAndFallsBackAfterItExpires() {
    let now = Date(timeIntervalSince1970: 2_000_000_000)
    let reportedResetAt = now.addingTimeInterval(4 * 24 * 3_600)
    let estimatedResetAt = now.addingTimeInterval(2 * 3_600)
    let suiteName = "PaceViewModelTests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defer { defaults.removePersistentDomain(forName: suiteName) }
    let snapshot = PaceSnapshot(
        weeklyWindow: UsageWindow(
            usedPercent: 24,
            durationMinutes: 10_080,
            resetsAt: reportedResetAt
        ),
        fetchedAt: now
    )

    let model = PaceViewModel(
        snapshot: snapshot,
        now: now,
        pollingEnabled: false,
        defaults: defaults
    )
    #expect(model.displayedResetAt == reportedResetAt)
    #expect(!model.isManualResetActive)

    model.setManualResetAt(estimatedResetAt)
    #expect(model.displayedResetAt == estimatedResetAt)
    #expect(model.isManualResetActive)

    let restoredModel = PaceViewModel(
        snapshot: snapshot,
        now: now,
        pollingEnabled: false,
        defaults: defaults
    )
    #expect(restoredModel.displayedResetAt == estimatedResetAt)
    #expect(restoredModel.isManualResetActive)

    let expiredModel = PaceViewModel(
        snapshot: snapshot,
        now: estimatedResetAt,
        pollingEnabled: false,
        defaults: defaults
    )
    #expect(expiredModel.displayedResetAt == reportedResetAt)
    #expect(!expiredModel.isManualResetActive)
    #expect(defaults.object(forKey: "manualResetAt") == nil)
}

@MainActor
@Test func clearingManualResetRestoresReportedTimestamp() {
    let now = Date(timeIntervalSince1970: 2_000_000_000)
    let reportedResetAt = now.addingTimeInterval(4 * 24 * 3_600)
    let suiteName = "PaceViewModelTests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defer { defaults.removePersistentDomain(forName: suiteName) }
    let snapshot = PaceSnapshot(
        weeklyWindow: UsageWindow(
            usedPercent: 24,
            durationMinutes: 10_080,
            resetsAt: reportedResetAt
        ),
        fetchedAt: now
    )
    let model = PaceViewModel(
        snapshot: snapshot,
        now: now,
        pollingEnabled: false,
        defaults: defaults
    )

    model.setManualResetAt(now.addingTimeInterval(2 * 3_600))
    model.clearManualReset()

    #expect(model.displayedResetAt == reportedResetAt)
    #expect(!model.isManualResetActive)
    #expect(defaults.object(forKey: "manualResetAt") == nil)
}

@MainActor
@Test func fullUsageRefreshClearsManualResetAndUsesNewReportedTimestamp() {
    let now = Date(timeIntervalSince1970: 2_000_000_000)
    let originalResetAt = now.addingTimeInterval(4 * 24 * 3_600)
    let estimatedResetAt = now.addingTimeInterval(2 * 3_600)
    let newReportedResetAt = now.addingTimeInterval(7 * 24 * 3_600)
    let suiteName = "PaceViewModelTests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defer { defaults.removePersistentDomain(forName: suiteName) }
    let model = PaceViewModel(
        snapshot: PaceSnapshot(
            weeklyWindow: UsageWindow(
                usedPercent: 76,
                durationMinutes: 10_080,
                resetsAt: originalResetAt
            ),
            fetchedAt: now
        ),
        now: now,
        pollingEnabled: false,
        defaults: defaults,
        usageResetAlert: {}
    )
    model.setManualResetAt(estimatedResetAt)

    let refreshAt = now.addingTimeInterval(60)
    model.applyFreshSnapshot(
        PaceSnapshot(
            weeklyWindow: UsageWindow(
                usedPercent: 0,
                durationMinutes: 10_080,
                resetsAt: newReportedResetAt
            ),
            fetchedAt: refreshAt
        ),
        now: refreshAt
    )

    #expect(model.manualResetAt == nil)
    #expect(!model.isManualResetActive)
    #expect(model.displayedResetAt == newReportedResetAt)
    #expect(defaults.object(forKey: "manualResetAt") == nil)
}

@MainActor
@Test func fullUsageResetDetectionSurvivesRelaunch() {
    let now = Date(timeIntervalSince1970: 2_000_000_000)
    let estimatedResetAt = now.addingTimeInterval(2 * 3_600)
    let newReportedResetAt = now.addingTimeInterval(7 * 24 * 3_600)
    let suiteName = "PaceViewModelTests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defer { defaults.removePersistentDomain(forName: suiteName) }
    let beforeResetModel = PaceViewModel(
        snapshot: PaceSnapshot(
            weeklyWindow: UsageWindow(
                usedPercent: 76,
                durationMinutes: 10_080,
                resetsAt: now.addingTimeInterval(4 * 24 * 3_600)
            ),
            fetchedAt: now
        ),
        now: now,
        pollingEnabled: false,
        defaults: defaults
    )
    beforeResetModel.setManualResetAt(estimatedResetAt)

    let relaunchedModel = PaceViewModel(
        now: now.addingTimeInterval(60),
        pollingEnabled: false,
        defaults: defaults
    )
    relaunchedModel.applyFreshSnapshot(
        PaceSnapshot(
            weeklyWindow: UsageWindow(
                usedPercent: 0,
                durationMinutes: 10_080,
                resetsAt: newReportedResetAt
            ),
            fetchedAt: now.addingTimeInterval(60)
        ),
        now: now.addingTimeInterval(60)
    )

    #expect(relaunchedModel.manualResetAt == nil)
    #expect(relaunchedModel.displayedResetAt == newReportedResetAt)
}

@MainActor
@Test func fullUsageRefreshDoesNotClearEstimateSetAtFullUsage() {
    let now = Date(timeIntervalSince1970: 2_000_000_000)
    let estimatedResetAt = now.addingTimeInterval(2 * 3_600)
    let suiteName = "PaceViewModelTests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defer { defaults.removePersistentDomain(forName: suiteName) }
    let fullUsageSnapshot = PaceSnapshot(
        weeklyWindow: UsageWindow(
            usedPercent: 0,
            durationMinutes: 10_080,
            resetsAt: now.addingTimeInterval(7 * 24 * 3_600)
        ),
        fetchedAt: now
    )
    let model = PaceViewModel(
        snapshot: fullUsageSnapshot,
        now: now,
        pollingEnabled: false,
        defaults: defaults
    )
    model.setManualResetAt(estimatedResetAt)

    model.applyFreshSnapshot(fullUsageSnapshot, now: now.addingTimeInterval(60))

    #expect(model.manualResetAt == estimatedResetAt)
    #expect(model.displayedResetAt == estimatedResetAt)
}

@MainActor
@Test func countsDownToEarliestBankedResetExpiryBeforeNaturalReset() {
    let now = Date(timeIntervalSince1970: 2_000_000_000)
    let naturalResetAt = now.addingTimeInterval(4 * 24 * 3_600)
    let earliestExpiry = now.addingTimeInterval(18 * 3_600)
    let snapshot = PaceSnapshot(
        weeklyWindow: UsageWindow(
            usedPercent: 24,
            durationMinutes: 10_080,
            resetsAt: naturalResetAt
        ),
        fetchedAt: now,
        rateLimitResetCredits: RateLimitResetCredits(
            availableCount: 3,
            credits: [
                RateLimitResetCredit(
                    id: "later",
                    resetType: "codexRateLimits",
                    status: "available",
                    grantedAt: now.addingTimeInterval(-3_600),
                    expiresAt: now.addingTimeInterval(2 * 24 * 3_600)
                ),
                RateLimitResetCredit(
                    id: "earlier",
                    resetType: "codexRateLimits",
                    status: "available",
                    grantedAt: now.addingTimeInterval(-3_600),
                    expiresAt: earliestExpiry
                ),
            ]
        )
    )
    let defaultsSuiteName = "PaceViewModelTests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: defaultsSuiteName)!
    defer { defaults.removePersistentDomain(forName: defaultsSuiteName) }
    let model = PaceViewModel(
        snapshot: snapshot,
        now: now,
        pollingEnabled: false,
        defaults: defaults
    )

    #expect(
        model.resetCountdownTarget
            == ResetCountdownTarget(date: earliestExpiry, kind: .bankedResetExpiry)
    )
    #expect(model.availableBankedResetCount == 3)
    #expect(model.availableBankedResetCredits.map(\.id) == ["earlier", "later"])
    #expect(model.bankedResetCountWithoutDetails == 1)

    let manualEstimate = now.addingTimeInterval(6 * 3_600)
    model.setManualResetAt(manualEstimate)
    #expect(
        model.resetCountdownTarget
            == ResetCountdownTarget(date: manualEstimate, kind: .manualEstimate)
    )

    let afterExpiryModel = PaceViewModel(
        snapshot: snapshot,
        now: earliestExpiry,
        pollingEnabled: false,
        defaults: defaults
    )
    #expect(
        afterExpiryModel.resetCountdownTarget
            == ResetCountdownTarget(
                date: now.addingTimeInterval(2 * 24 * 3_600),
                kind: .bankedResetExpiry
            )
    )
}

@MainActor
@Test func ignoresBankedExpiryAfterNaturalResetAndPreservesCountOnlyUncertainty() {
    let now = Date(timeIntervalSince1970: 2_000_000_000)
    let naturalResetAt = now.addingTimeInterval(24 * 3_600)
    let snapshot = PaceSnapshot(
        weeklyWindow: UsageWindow(
            usedPercent: 24,
            durationMinutes: 10_080,
            resetsAt: naturalResetAt
        ),
        fetchedAt: now,
        rateLimitResetCredits: RateLimitResetCredits(
            availableCount: 2,
            credits: [
                RateLimitResetCredit(
                    id: "too-late",
                    resetType: "codexRateLimits",
                    status: "available",
                    grantedAt: now.addingTimeInterval(-3_600),
                    expiresAt: now.addingTimeInterval(2 * 24 * 3_600)
                ),
            ]
        )
    )
    let defaultsSuiteName = "PaceViewModelTests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: defaultsSuiteName)!
    defer { defaults.removePersistentDomain(forName: defaultsSuiteName) }
    let model = PaceViewModel(
        snapshot: snapshot,
        now: now,
        pollingEnabled: false,
        defaults: defaults
    )

    #expect(
        model.resetCountdownTarget
            == ResetCountdownTarget(date: naturalResetAt, kind: .natural)
    )
    #expect(model.availableBankedResetCount == 2)
    #expect(model.availableBankedResetCredits.count == 1)
    #expect(model.bankedResetCountWithoutDetails == 1)
}

@MainActor
@Test func preservesBankedResetCountWhenCreditDetailsAreUnavailable() {
    let now = Date(timeIntervalSince1970: 2_000_000_000)
    let snapshot = PaceSnapshot(
        weeklyWindow: UsageWindow(
            usedPercent: 24,
            durationMinutes: 10_080,
            resetsAt: now.addingTimeInterval(4 * 24 * 3_600)
        ),
        fetchedAt: now,
        rateLimitResetCredits: RateLimitResetCredits(
            availableCount: 2,
            credits: nil
        )
    )
    let defaultsSuiteName = "PaceViewModelTests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: defaultsSuiteName)!
    defer { defaults.removePersistentDomain(forName: defaultsSuiteName) }
    let model = PaceViewModel(
        snapshot: snapshot,
        now: now,
        pollingEnabled: false,
        defaults: defaults
    )

    #expect(model.availableBankedResetCount == 2)
    #expect(model.availableBankedResetCredits.isEmpty)
    #expect(model.bankedResetCountWithoutDetails == 2)
    #expect(model.resetCountdownTarget?.kind == .natural)
}

@Test @MainActor func timeRemainingPrecisionFollowsReportedAndEstimatedReset() throws {
    let now = Date(timeIntervalSince1970: 2_000_000_000)
    let suite = "TimePrecision.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    for (percent, expected) in [(0.0, "0.00%"), (0.01, "0.01%"), (0.5, "0.50%"),
                                (0.99, "0.99%"), (1.0, "1.0%"), (5.0, "5.0%")] {
        let model = PaceViewModel(snapshot: PaceSnapshot(weeklyWindow: UsageWindow(
            usedPercent: 20, durationMinutes: 100,
            resetsAt: now.addingTimeInterval(percent * 60)), fetchedAt: now),
            now: now, pollingEnabled: false, defaults: defaults)
        #expect(model.timeRemainingPercentageText == expected)
        #expect(model.menuBarText == "80% / \(expected)")
    }
    let model = PaceViewModel(snapshot: PaceSnapshot(weeklyWindow: UsageWindow(
        usedPercent: 20, durationMinutes: 100, resetsAt: now.addingTimeInterval(600)),
        fetchedAt: now), now: now, pollingEnabled: false, defaults: defaults)
    model.setManualResetAt(now.addingTimeInterval(30))
    #expect(model.timeRemainingPercentageText == "0.50%")
    #expect(model.menuBarText == "80% / 0.50%")
    let row = AllowanceGaugeRow(snapshot: try #require(model.snapshot), model: model, scale: 1)
    #expect(row.summary.contains("0.5000% Early reset"))
    #expect(row.rollingTimeWindow?.resetsAt == now.addingTimeInterval(30))
}

@MainActor
@Test func installsOnlyOnRequestAndAllowsRetryAfterFailure() async {
    let newer = String(repeating: "2", count: 40)
    var attempts = 0
    var model: PaceViewModel!
    model = PaceViewModel(pollingEnabled: false, appBuildInfo: cleanBuildInfo,
                          latestRevisionProvider: { newer }, installUpdate: { installed, target in
        attempts += 1
        #expect(installed == cleanBuildInfo.sourceRevision)
        #expect(target == newer)
        #expect(model.isInstallingUpdate)
        await model.checkForUpdates()
        await model.updateAndRelaunch()
        if attempts == 1 { throw SourceUpdateError("Fixture build failed") }
    })
    await model.updateAndRelaunch()
    await model.checkForUpdates()
    #expect(attempts == 0)
    await model.updateAndRelaunch()
    #expect(model.installError == "Fixture build failed")
    #expect(!model.isInstallingUpdate)
    await model.updateAndRelaunch()
    #expect(attempts == 2)
    #expect(model.installError == nil)
}
