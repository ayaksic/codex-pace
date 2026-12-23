import AppKit
import CodexPaceCore
import Foundation
import SwiftUI
import Testing
@testable import CodexPaceUI

private let alertFixtureDate = Date(timeIntervalSince1970: 2_000_000_000)

private func creditReading(
    balance: String? = "100",
    allowed: Bool? = false,
    used: Double = 100,
    account: String? = "fixture-account",
    offset: TimeInterval = 0,
    resetOffset: TimeInterval = 3_600
) -> PaceSnapshot {
    PaceSnapshot(
        weeklyWindow: UsageWindow(usedPercent: used, durationMinutes: 10_080,
                                  resetsAt: alertFixtureDate.addingTimeInterval(resetOffset)),
        fetchedAt: alertFixtureDate.addingTimeInterval(offset),
        creditBalance: balance,
        ordinaryUsageAllowed: allowed,
        accountID: account
    )
}

@MainActor
@Test func alertsOncePerExhaustionUntilRelaunchOrExplicitRecovery() {
    let suiteName = "UsageCreditAlertTests.\(UUID())"
    let defaults = UserDefaults(suiteName: suiteName)!
    defer { defaults.removePersistentDomain(forName: suiteName) }
    var alerts = 0
    let model = PaceViewModel(snapshot: creditReading(), pollingEnabled: false,
                              defaults: defaults, creditConsumptionAlert: { alerts += 1 })
    model.applyFreshSnapshot(creditReading(balance: "99.999", offset: 15))
    #expect(alerts == 1)
    model.applyFreshSnapshot(creditReading(balance: "99.998", offset: 30))
    #expect(alerts == 1)

    // Versions through 2.2.0 saved this marker even when no snooze was requested.
    defaults.set(creditReading().weeklyWindow.resetsAt,
                 forKey: "lastCreditConsumptionAlert.fixture-account")
    let relaunched = PaceViewModel(snapshot: creditReading(balance: "99.998", offset: 30),
                                   pollingEnabled: false, defaults: defaults,
                                   creditConsumptionAlert: { alerts += 1 }, usageResetAlert: {})
    relaunched.applyFreshSnapshot(creditReading(balance: "99.997", offset: 45))
    #expect(alerts == 2)
    // Rounded percentages and missing permission must not infer recovery.
    relaunched.applyFreshSnapshot(creditReading(balance: "99.997", allowed: nil, used: 99, offset: 60))
    relaunched.applyFreshSnapshot(creditReading(balance: "99.996", offset: 75))
    #expect(alerts == 2)
    relaunched.applyFreshSnapshot(creditReading(balance: "99.996", allowed: true, used: 0, offset: 90))
    relaunched.applyFreshSnapshot(creditReading(balance: "99.995", offset: 105))
    #expect(alerts == 3)

    // A genuinely new weekly window permits a new warning.
    relaunched.applyFreshSnapshot(creditReading(balance: "99.995", offset: 120, resetOffset: 7 * 86_400))
    relaunched.applyFreshSnapshot(creditReading(balance: "99.994", offset: 135, resetOffset: 7 * 86_400))
    #expect(alerts == 4)
}

@MainActor
@Test func doesNotMistakeRoundedZeroMissingDataOrAccountChangesForCreditConsumption() {
    let suiteName = "UsageCreditAlertTests.\(UUID())"
    let defaults = UserDefaults(suiteName: suiteName)!
    defer { defaults.removePersistentDomain(forName: suiteName) }
    let candidates = [
        creditReading(balance: "99", allowed: nil, offset: 15),
        creditReading(balance: "99", allowed: true, offset: 15),
        creditReading(balance: "99", used: 99.6, offset: 15),
        creditReading(balance: "100", offset: 15),
        creditReading(balance: "101", offset: 15),
        creditReading(balance: nil, offset: 15),
        creditReading(balance: "garbage", offset: 15),
        creditReading(balance: "NaN", offset: 15),
        creditReading(balance: "99", account: nil, offset: 15),
        creditReading(balance: "99", account: "different-account", offset: 15),
        creditReading(balance: "99", offset: 0),
        creditReading(balance: "99", offset: -15),
        creditReading(balance: "99", offset: 15, resetOffset: 7 * 86_400),
        creditReading(balance: "99", offset: 3_601),
    ]
    for candidate in candidates {
        var alerts = 0
        let model = PaceViewModel(snapshot: creditReading(), pollingEnabled: false,
                                  defaults: defaults, creditConsumptionAlert: { alerts += 1 })
        model.applyFreshSnapshot(candidate)
        #expect(alerts == 0)
    }
    for priorBalance in [nil, "invalid"] as [String?] {
        var alerts = 0
        let model = PaceViewModel(snapshot: creditReading(balance: priorBalance), pollingEnabled: false,
                                  defaults: defaults, creditConsumptionAlert: { alerts += 1 })
        model.applyFreshSnapshot(creditReading(balance: "99", offset: 15))
        #expect(alerts == 0)
    }
    // Preserve valid signed balances rather than declaring a reported debt invalid.
    var signedBalanceAlerts = 0
    let signedModel = PaceViewModel(snapshot: creditReading(balance: "0"), pollingEnabled: false,
                                    defaults: defaults, creditConsumptionAlert: { signedBalanceAlerts += 1 })
    signedModel.applyFreshSnapshot(creditReading(balance: "-0.001", offset: 15))
    #expect(signedBalanceAlerts == 1)
}

@MainActor
@Test func creditAlertHistorySurvivesSwitchingBetweenAccounts() {
    let suiteName = "UsageCreditAlertTests.\(UUID())"
    let defaults = UserDefaults(suiteName: suiteName)!
    defer { defaults.removePersistentDomain(forName: suiteName) }
    var alerts = 0
    let model = PaceViewModel(pollingEnabled: false, defaults: defaults,
                              creditConsumptionAlert: { alerts += 1 })
    for (index, account) in ["fixture-a", "fixture-b", "fixture-a", "fixture-b"].enumerated() {
        let offset = Double(index) * 30
        model.applyFreshSnapshot(creditReading(account: account, offset: offset))
        model.applyFreshSnapshot(creditReading(balance: "99", account: account, offset: offset + 15))
    }
    #expect(alerts == 2)
}

@MainActor
@Test(arguments: [1800.0, 21600.0]) func creditAlertSnoozeSurvivesRelaunchAndRearmsOnConfirmedConsumption(duration: TimeInterval) {
    let suiteName = "UsageCreditAlertTests.\(UUID())"
    let defaults = UserDefaults(suiteName: suiteName)!
    defer { defaults.removePersistentDomain(forName: suiteName) }
    var alerts = 0
    let model = PaceViewModel(snapshot: creditReading(resetOffset: 30_000), pollingEnabled: false,
                              defaults: defaults, creditConsumptionAlert: { alerts += 1 })
    model.applyFreshSnapshot(creditReading(balance: "99", offset: 15, resetOffset: 30_000))
    #expect(alerts == 1)
    model.snoozeCreditConsumptionAlert(for: "fixture-account", duration: duration, at: alertFixtureDate.addingTimeInterval(20))

    let relaunched = PaceViewModel(snapshot: creditReading(balance: "99", offset: 15, resetOffset: 30_000),
                                   pollingEnabled: false, defaults: defaults,
                                   creditConsumptionAlert: { alerts += 1 })
    // A corrected reset time must not bypass the snooze.
    relaunched.applyFreshSnapshot(creditReading(balance: "98", offset: 30, resetOffset: 30_001),
                                  now: alertFixtureDate.addingTimeInterval(30))
    relaunched.applyFreshSnapshot(creditReading(balance: "97", offset: 45, resetOffset: 30_001),
                                  now: alertFixtureDate.addingTimeInterval(45))
    relaunched.applyFreshSnapshot(creditReading(balance: "97", offset: duration, resetOffset: 30_000),
                                  now: alertFixtureDate.addingTimeInterval(duration))
    relaunched.applyFreshSnapshot(creditReading(balance: "96", offset: duration + 19, resetOffset: 30_000),
                                  now: alertFixtureDate.addingTimeInterval(duration + 19))
    #expect(alerts == 1)

    // An unchanged balance at expiry leaves the alert armed for a later decrease.
    relaunched.applyFreshSnapshot(creditReading(balance: "96", offset: duration + 20, resetOffset: 30_000),
                                  now: alertFixtureDate.addingTimeInterval(duration + 20))
    #expect(alerts == 1)
    relaunched.applyFreshSnapshot(creditReading(balance: "95", offset: duration + 35, resetOffset: 30_000),
                                  now: alertFixtureDate.addingTimeInterval(duration + 35))
    #expect(alerts == 2)
    relaunched.applyFreshSnapshot(creditReading(balance: "94", offset: duration + 50, resetOffset: 30_000),
                                  now: alertFixtureDate.addingTimeInterval(duration + 50))
    #expect(alerts == 2)
}

@MainActor
@Test func creditAlertCreatesAnIndependentWindowWithEqualPeerSpacing() throws {
    _ = NSApplication.shared
    let panel = UsageCreditAlertPresenter().makePanel()
    defer { panel.close() }
    #expect(panel.title == "Codex Pace")
    #expect(panel.level == .floating)
    #expect(panel.styleMask.contains(.closable))
    #expect(panel.contentView?.frame.width == 420)
    #expect((panel.contentView?.frame.height ?? 0) > 100)
    panel.makeKeyAndOrderFront(nil)
    #expect(panel.isVisible)
    #expect(NSApplication.shared.modalWindow == nil)
    let renderer = ImageRenderer(content: UsageCreditConsumptionAlertView(dismiss: {}, snooze: { _ in }))
    let image = try #require(renderer.nsImage)
    #expect(image.size.width == 420)
    #expect(image.size.height == panel.contentView?.frame.height)
    // Adjacent title, message and actions use one parent-controlled stack gap.
    let sourceURL = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Sources/CodexPaceUI/UsageCreditAlertPresenter.swift")
    let source = try String(contentsOf: sourceURL, encoding: .utf8)
    #expect(source.contains("VStack(alignment: .leading, spacing: 16)"))
    #expect(!source.contains(".padding(.top"))
    #expect(!source.contains(".padding(.bottom"))
}

@MainActor
@Test func creditEstimateUsesElapsedTimeFullPrecisionAndOnlyRecentSpending() throws {
    let suite = "CreditEstimateTests.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let model = PaceViewModel(snapshot: creditReading(balance: "100.125"), now: alertFixtureDate,
                              pollingEnabled: false, defaults: defaults,
                              creditConsumptionAlert: { Issue.record("Snoozed alert fired") })
    model.snoozeCreditConsumptionAlert(for: "fixture-account", at: alertFixtureDate)

    func record(_ balance: String?, after offset: TimeInterval, age: TimeInterval = 0) {
        let reading = creditReading(balance: balance, offset: offset)
        model.applyFreshSnapshot(reading, now: reading.fetchedAt.addingTimeInterval(age))
    }
    #expect(model.creditsPerSecond == nil)
    record("100.110", after: 15)
    #expect(model.creditsPerSecond == 0.001)
    #expect(model.creditRunwayFields == DurationFields(days: 1, hours: 3, minutes: 48, seconds: 30))
    record("100.065", after: 30, age: 2)
    #expect(model.creditsPerSecond == 0.002)
    #expect(model.creditRunwayFields == DurationFields(hours: 13, minutes: 53, seconds: 50))
    record("100.065", after: 60)
    #expect(model.creditsPerSecond == 0.001)
    record("100.065", after: 330)
    #expect(model.creditsPerSecond == 0.060 / 330)

    record("110", after: 345)
    #expect(model.creditRunwayFields == nil)
    record("109", after: 360)
    #expect(model.creditsPerSecond == 1.0 / 15)
    record("0", after: 375)
    #expect(model.creditRunwayFields == DurationFields(hours: 0, minutes: 0, seconds: 0))
    record("-1", after: 390)
    #expect(model.creditRunwayFields == DurationFields(hours: 0, minutes: 0, seconds: 0))
    record(nil, after: 405)
    #expect(model.creditsPerSecond == nil)
    record("99", after: 420)
    #expect(model.creditsPerSecond == nil)
    record("98", after: 435, age: 31)
    #expect(model.creditsPerSecond == nil)
    record("97", after: 1_050)
    #expect(model.creditsPerSecond == nil)
}

@MainActor
@Test func detectedCreditSpendingOpensCreditChartOncePerEpisode() throws {
    _ = NSApplication.shared
    let suite = "CreditChartTests.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let model = PaceViewModel(snapshot: creditReading(), now: alertFixtureDate, pollingEnabled: false,
                              opensAdaptiveHistory: true, defaults: defaults, creditConsumptionAlert: {}, usageResetAlert: {})
    func content(_ mode: PaceComparisonMode) -> some View {
        PaceMenuView(model: model, initialComparison: mode,
                     fixedHistory: WeeklyUsageHistory(readings: [])).id(mode)
    }
    let host = NSHostingView(rootView: content(.history))
    let panel = NSPanel(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                        styleMask: [.borderless], backing: .buffered, defer: false)
    panel.isReleasedWhenClosed = false
    defer { panel.close() }
    panel.contentView = host
    panel.orderFront(nil)
    func settle() {
        RunLoop.main.run(until: Date().addingTimeInterval(0.25))
        panel.setContentSize(host.fittingSize)
        host.layoutSubtreeIfNeeded()
    }
    func record(_ balance: String, _ offset: Double) {
        let reading = creditReading(balance: balance, offset: offset)
        model.applyFreshSnapshot(reading, now: reading.fetchedAt)
        settle()
    }
    func referenceHeight(_ mode: PaceComparisonMode? = nil) -> CGFloat {
        let reference = NSHostingView(rootView: PaceMenuView(model: model, initialComparison: mode,
                                                             fixedHistory: WeeklyUsageHistory(readings: [])))
        // Attach to the same window so both native layouts round at the same backing scale.
        host.addSubview(reference)
        defer { reference.removeFromSuperview() }
        reference.layoutSubtreeIfNeeded()
        return reference.fittingSize.height
    }
    settle()
    #expect(host.fittingSize.height == referenceHeight(.history))
    record("99", 15)
    let creditChartHeight = referenceHeight(.creditConsumption)
    let creditBarsHeight = referenceHeight(.bars)
    #expect(creditChartHeight != creditBarsHeight)
    #expect(referenceHeight() == creditChartHeight)
    #expect(host.fittingSize.height == creditChartHeight)

    func click(atDepth depth: CGFloat) throws {
        let point = NSPoint(x: host.bounds.midX, y: host.bounds.height - depth)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try #require(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
            panel.sendEvent(event)
        }
        settle()
    }

    let historyHeight = referenceHeight(.history)
    #expect(historyHeight != creditChartHeight)
    #expect(historyHeight != creditBarsHeight)
    try click(atDepth: 135) // Credit chart
    #expect(host.fittingSize.height == creditChartHeight)

    // Start each explicit selection in the same panel to test subsequent spending updates.
    host.rootView = content(.bars)
    settle()
    host.rootView = content(.history)
    settle()
    #expect(host.fittingSize.height == historyHeight)
    record("98", 30)
    #expect(host.fittingSize.height == historyHeight)

    try click(atDepth: 70) // History gauge panel
    #expect(host.fittingSize.height == historyHeight)
    host.rootView = content(.bars)
    settle()
    try click(atDepth: 135) // Two bars
    #expect(host.fittingSize.height == creditBarsHeight)
    record("97", 45)
    #expect(host.fittingSize.height == creditBarsHeight)
    record("110", 60)
    record("109", 75)
    #expect(host.fittingSize.height == creditBarsHeight)
    host.rootView = content(.creditConsumption)
    settle()
    record("120", 90)
    #expect(model.creditsPerSecond == nil)
    #expect(host.fittingSize.height == referenceHeight(.creditConsumption))
    record("109", 1000)
    record("109", 1015)
    #expect(model.creditsPerSecond == nil)
    #expect(model.currentCreditGauges?.rate == 0)
    #expect(host.fittingSize.height == creditChartHeight)
    let reopened = PaceViewModel(snapshot: model.snapshot, now: model.now, pollingEnabled: false,
                                 opensAdaptiveHistory: true, defaults: defaults)
    #expect(reopened.launchComparison() == .creditConsumption)
    let reset = creditReading(allowed: true, used: 0, offset: 1030, resetOffset: 605830)
    model.applyFreshSnapshot(reset, now: reset.fetchedAt)
    settle()
    #expect(!model.showsCreditTimeline)
    #expect(!PaceViewModel(snapshot: reset, now: reset.fetchedAt, pollingEnabled: false,
                           defaults: defaults).showsCreditTimeline)
    #expect(host.fittingSize.height == referenceHeight(.history))
    #expect(referenceHeight(.creditConsumption) == referenceHeight(.history))
}

@Test func creditTimelineWaitsForResetEvidenceAndANewDrop() {
    var history = RecentCreditConsumption()
    history.record(creditReading())
    history.record(creditReading(balance: "90", offset: 15))
    let missing = creditReading(balance: nil, offset: 30)
    history.record(missing)
    #expect(history.showsCredits(for: missing))
    #expect(!history.showsCredits(for: creditReading(account: "other")))
    let reset = creditReading(allowed: true, used: 0, offset: 45)
    history.record(reset)
    let flat = creditReading(balance: "90", offset: 60)
    history.record(flat)
    #expect(!history.showsCredits(for: flat))
    let drop = creditReading(balance: "89", offset: 75)
    history.record(drop)
    #expect(history.showsCredits(for: drop))
    let rollover = creditReading(allowed: true, used: 2, offset: 3700, resetOffset: 608400)
    history.record(rollover)
    #expect(!history.showsCredits(for: rollover))
}

@Test func creditComparisonUsesTheDisplayedPrecision() {
    #expect(CreditGaugeChange.rate(20.003, from: 20.001) == nil)
    #expect(CreditGaugeChange.rate(20.016, from: 20.004) == nil)
    #expect(CreditGaugeChange.rate(0.216, from: 0.196)?.difference == Decimal(string: "0.02"))
    for (value, expected) in [(2.0, "2"), (2.5, "2.5"), (0.01234, "0.0123"), (20.016, "20")] {
        let style = CreditGaugeChange.rateStyle(value).locale(Locale(identifier: "en_US"))
        #expect(value.formatted(style) == expected)
    }
    #expect(CreditGaugeChange.rate(12.341, from: 12.251) == nil)
    #expect(CreditGaugeChange.rate(12.31, from: 12.42)?.difference == Decimal(string: "-0.1"))
    #expect(CreditGaugeChange.rate(0.00012, from: 0.00011)?.difference == Decimal(string: "0.00001"))
    #expect(CreditGaugeChange.rate(12.31, from: nil) == nil)
}

@Test func creditChartShowsCombinedDropOverMissedPollsAndSkipsBalanceIncreases() {
    var consumption = RecentCreditConsumption()
    for (offset, balance) in [(0.0, "100"), (15.0, "98"), (30.0, "98"), (75.0, "95"), (90.0, "94")] {
        consumption.record(creditReading(balance: balance, offset: offset))
    }
    let history = consumption.consumptionHistory()
    #expect(history.latestCollection == 1)
    #expect(history.previousCollection == nil)
    #expect(history.peakCollection == 2)
    #expect(history.measurements.map(\.amount) == [2, 0, 3, 1])
    #expect(history.measurements.map(\.duration) == [15, 15, 45, 15])
    #expect(history.measurements.map(\.spansGap) == [false, false, true, false])
    #expect(history.summary == "6 credits across the displayed measurements.")
    #expect(consumption.previousGauges?.minute == 3)
    #expect(consumption.currentGauges?.minute == 4)

    consumption.record(creditReading(balance: "110", offset: 105))
    #expect(consumption.consumptionHistory().measurements.map(\.amount) == [2, 0, 3, 1])
    consumption.record(creditReading(balance: "109", offset: 120))
    #expect(consumption.previousGauges == nil)
    #expect(consumption.creditsPerSecond == 1.0 / 15)
    let afterIncrease = consumption.consumptionHistory()
    #expect(afterIncrease.measurements.map(\.amount) == [2, 0, 3, 1, 1])
    #expect(afterIncrease.previousCollection == nil)
}

@Test func creditChartKeepsSixteenSecondPollsContiguous() {
    var consumption = RecentCreditConsumption()
    for index in 0...40 {
        consumption.record(creditReading(balance: String(100 - index), offset: Double(index * 16)))
    }
    let history = consumption.consumptionHistory()
    #expect(history.measurements.count == 38)
    #expect(history.measurements.allSatisfy { $0.duration == 16 && $0.amount == 1 && !$0.spansGap })
    #expect(zip(history.measurements, history.measurements.dropFirst()).allSatisfy { $0.end == $1.start })
    #expect(history.latestCollection == 1)
    #expect(history.previousCollection == 1)
}

@MainActor
@Test(arguments: [
    creditReading(balance: "110", offset: 600),
    creditReading(balance: nil, offset: 600),
    creditReading(balance: "61", allowed: true, used: 0, offset: 600),
    creditReading(balance: "61", account: nil, offset: 600),
    creditReading(balance: "61", account: "different-account", offset: 600),
    creditReading(balance: "61", offset: 600, resetOffset: 7_200),
])
func oneBadCreditReadingPreservesHistoryAcrossRelaunch(outlier: PaceSnapshot) throws {
    let suite = "CreditOutlierTests.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    var model = PaceViewModel(snapshot: creditReading(), now: alertFixtureDate,
                              pollingEnabled: false, defaults: defaults, creditConsumptionAlert: {})
    for index in 1...39 {
        let reading = creditReading(balance: String(100 - index), offset: Double(index * 15))
        model.applyFreshSnapshot(reading, now: reading.fetchedAt)
    }
    model.applyFreshSnapshot(outlier, now: outlier.fetchedAt)
    #expect(model.creditsPerSecond == nil)
    #expect(model.creditConsumptionHistory.latest == nil)
    #expect(model.creditConsumptionHistory.peakCollection == (outlier.accountID == "fixture-account" ? 1 : nil))

    model = PaceViewModel(pollingEnabled: false, defaults: defaults, creditConsumptionAlert: {})
    let recovered = creditReading(balance: "60", offset: 615)
    model.applyFreshSnapshot(recovered, now: recovered.fetchedAt)
    #expect(model.creditsPerSecond == 39.0 / 600)
    #expect(model.creditRateBasis == "Average over 10m 0s from 40 balance readings")
    let history = model.creditConsumptionHistory
    #expect(history.measurements.map(\.amount) == Array(repeating: Decimal(1), count: 39))
    #expect(history.latest?.duration == 30)
    #expect(history.latest?.spansGap == true)
    #expect(history.latestCollection == nil)
}

@Test func creditBalanceReboundPreservesPaceBeforeAnIsolatedLowReading() {
    var consumption = RecentCreditConsumption()
    for (offset, balance) in [(0.0, "100"), (15.0, "99"), (30.0, "0"), (45.0, "98"), (60.0, "97")] {
        consumption.record(creditReading(balance: balance, offset: offset))
    }
    #expect(consumption.creditsPerSecond == 3.0 / 60)
    #expect(consumption.readingCount == 4)
    let history = consumption.consumptionHistory()
    #expect(history.measurements.map(\.amount) == [1, 1, 1])
    #expect(history.measurements.map(\.duration) == [15, 30, 15])
}

@MainActor
@Test func returningFromOneHighCreditReadingDoesNotAlertForSpending() {
    let suite = "CreditOutlierAlertTests.\(UUID())"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    var alerts = 0
    let model = PaceViewModel(snapshot: creditReading(), now: alertFixtureDate,
                              pollingEnabled: false, defaults: defaults, creditConsumptionAlert: { alerts += 1 })
    for (offset, balance) in [(15.0, "120"), (30.0, "100"), (45.0, "99")] {
        let reading = creditReading(balance: balance, offset: offset)
        model.applyFreshSnapshot(reading, now: reading.fetchedAt)
        #expect(alerts == (offset == 45 ? 1 : 0))
    }
}

@MainActor
@Test func rollingCreditRateWeightsIrregularIntervalsAndSurvivesRelaunch() throws {
    let suite = "CreditBasisTests.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    var model = PaceViewModel(snapshot: creditReading(balance: "1000"), now: alertFixtureDate,
                              pollingEnabled: false, defaults: defaults, creditConsumptionAlert: {})
    func record(_ balance: String?, _ offset: Double, reset: Double = 3600, account: String = "fixture-account") {
        let snapshot = creditReading(balance: balance, account: account, offset: offset, resetOffset: reset)
        model.applyFreshSnapshot(snapshot, now: snapshot.fetchedAt)
    }

    record("970", 15)
    #expect(model.creditsPerSecond == 2)
    #expect(model.creditGaugeHistory.map(\.rate) == [120])
    #expect(model.currentCreditGauges?.rate == 120)
    #expect(model.currentCreditGauges?.minute == 30)
    #expect(model.lastMinuteCreditRunwayFields == .init(hours: 0, minutes: 32, seconds: 20))
    #expect(model.creditRunwayFields == .init(hours: 0, minutes: 8, seconds: 5))
    #expect(model.creditConsumptionHistory.latestCollection == 30)
    #expect(model.lastCollectionCreditRunwayFields(spent: 30) == .init(hours: 0, minutes: 8, seconds: 5))
    #expect(model.lastCollectionCreditRunwayFields(spent: 0) == nil)
    record("970", 90, reset: 3601)
    #expect(model.creditConsumptionHistory.latest?.amount == 0)
    #expect(model.creditConsumptionHistory.latest?.duration == 75)
    #expect(model.creditConsumptionHistory.latestCollection == nil)
    #expect(model.currentCreditGauges?.minute == 0)
    #expect(model.lastMinuteCreditRunwayFields == nil)
    #expect(model.creditRunwayFields != nil)
    record(nil, 120)
    #expect(model.creditsPerSecond == nil)
    record("970", 300)
    #expect(model.creditsPerSecond == 0.1)
    record("940", 600)
    #expect(model.creditsPerSecond == 0.1)
    #expect(model.creditRunwayFields == .init(hours: 2, minutes: 36, seconds: 40))
    model = PaceViewModel(pollingEnabled: false, defaults: defaults, creditConsumptionAlert: {})
    #expect(model.creditsPerSecond == nil) // A live reading must confirm the cached account.
    record("940", 605)
    // Five seconds of the original 30-credit, 15-second burst have left the window.
    #expect(model.currentCreditGauges?.minute == 30)
    // The 15-second sample is still inside the ten-minute window after relaunch.
    #expect(model.creditGaugeHistory.map(\.rate).max() == 120)
    #expect(model.creditGaugeHistory.map(\.minute).max() == 30)
    #expect(model.creditsPerSecond == 50.0 / 600)
    #expect(model.creditRateBasis == "Average over 10m 0s from 6 balance readings")
    record("940", 615)
    #expect(model.creditsPerSecond == 30.0 / 600)
    #expect(model.creditGaugeHistory.map(\.rate).max() == 120) // Peak exactly at the cutoff.
    record("940", 900)
    #expect(model.creditGaugeHistory.map(\.rate).max() == 6)
    record("940", 1200)
    #expect(model.creditsPerSecond == nil)
    record("900", 1215)
    #expect(model.creditsPerSecond == 40.0 / 15)
    #expect(model.creditRunwayIsEarly)
    #expect(model.creditRateBasis == "Average over 15s from 2 balance readings")
    record("800", 1230, account: "another-account")
    #expect(model.creditsPerSecond == nil)
    #expect(model.creditGaugeHistory.isEmpty)
    record("785", 1245, account: "another-account")
    #expect(model.creditsPerSecond == 1)
    record("700", 1260, reset: 7200, account: "another-account")
    #expect(model.creditsPerSecond == nil)
}

@MainActor
@Test func creditPaceRestartsOnlyAfterAFullObservedIdleWindow() throws {
    let suite = "IdleCreditTests.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    var model = PaceViewModel(snapshot: creditReading(), now: alertFixtureDate,
                              pollingEnabled: false, defaults: defaults, creditConsumptionAlert: {})
    func record(_ balance: String, _ offset: Double) {
        let reading = creditReading(balance: balance, offset: offset)
        model.applyFreshSnapshot(reading, now: reading.fetchedAt)
    }

    record("100", 599)
    record("80", 619)
    #expect(model.creditsPerSecond == 20.0 / 600)
    record("80", 920)
    record("80", 1220)
    model = PaceViewModel(pollingEnabled: false, defaults: defaults, creditConsumptionAlert: {})
    record("65", 1235)
    #expect(model.creditsPerSecond == 1)
    #expect(model.creditRunwayFields == .init(hours: 0, minutes: 1, seconds: 5))
    #expect(model.creditRunwayIsEarly)
    record("65", 1250)
    #expect(model.creditsPerSecond == 0.5)
    #expect(model.creditRunwayIsEarly)
    record("50", 1280)
    #expect(model.creditsPerSecond == 0.5)
    #expect(!model.creditRunwayIsEarly)
    record("35", 1900)
    #expect(model.creditsPerSecond == nil)
    record("20", 1915)
    #expect(model.creditsPerSecond == 1)
}

@Test func creditRunwayOmitsSecondsOnlyWhenHoursOrDaysAreShown() {
    for (fields, expected) in [
        (DurationFields(days: 2, hours: 0, minutes: 4, seconds: 37), "2d 0h 4m"),
        (DurationFields(hours: 1, minutes: 0, seconds: 0), "1h 0m"),
        (DurationFields(hours: 0, minutes: 59, seconds: 59), "59m 59s"),
        (DurationFields(hours: 0, minutes: 0, seconds: 14), "14s"),
        (DurationFields(hours: 0, minutes: 0, seconds: 0), "0s")
    ] {
        let display = DurationDisplay(fields: fields, omitSecondsWithHours: true)
        #expect(display.compactText == expected)
        #expect(display.accessibilityLabel.contains("seconds") == (fields.hours == 0 && fields.days == 0))
    }
}

@MainActor
@Test func menuIndicatorShowsTheCurrentCreditBalanceOnlyWhileSpending() throws {
    let suite = "CreditMenuTests.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let model = PaceViewModel(snapshot: creditReading(balance: "48090"), now: alertFixtureDate,
                              pollingEnabled: false, defaults: defaults, creditConsumptionAlert: {})
    #expect(model.menuBarText == "0% / 0.60%")
    func record(_ balance: String, _ offset: Double, allowed: Bool = false, used: Double = 100) {
        let reading = creditReading(balance: balance, allowed: allowed, used: used, offset: offset)
        model.applyFreshSnapshot(reading, now: reading.fetchedAt)
    }
    record("48087.25", 15)
    #expect(model.menuBarText == "48,087")
    #expect(model.timeRemainingLabel == "Week left")
    #expect(model.creditCardTimeRemainingPercentageText == "0.5928%")
    #expect(model.timeRemainingPercentageText == "0.59%")
    #expect(model.menuBarLabel.accessibilityLabel == "48,087 Codex credits remaining")
    record("48086.499", 30)
    #expect(model.menuBarText == "48,086")
    record("48086.499", 45)
    #expect(model.menuBarText == "48,086")
    #expect(model.creditConsumptionHistory.latestCollection == 0)
    #expect(model.creditConsumptionHistory.previousCollection == Decimal(string: "0.751"))
    #expect(model.creditConsumptionHistory.peakCollection == Decimal(string: "2.75"))
    model.setManualResetAt(alertFixtureDate.addingTimeInterval(1_800))
    #expect(model.timeRemainingLabel == "Early reset")
    #expect(model.creditCardTimeRemainingPercentageText == model.timeRemainingPercentageText)
    record("48086.499", 60, allowed: true, used: 5)
    #expect(model.menuBarText.hasPrefix("95% / "))
}
