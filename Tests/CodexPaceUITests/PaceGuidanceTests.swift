import CodexPaceCore
@testable import CodexPaceUI
import Foundation
import Testing

@Test func guidanceHonorsBothThresholdsAndSlowdownPriority() {
    for position in [-3.0, 0, 3] {
        #expect(PaceGuidance(position: position, rateRatio: 1.0001) == .slowDown)
    }
    #expect(PaceGuidance(position: -3, rateRatio: 1) == .catchingUp)
    #expect(PaceGuidance(position: -2.999, rateRatio: 0) == .onPace)
    #expect(PaceGuidance(position: 2.999, rateRatio: 0) == .onPace)
    #expect(PaceGuidance(position: 3, rateRatio: 0.9) == .speedUp)
    #expect(PaceGuidance(position: 3, rateRatio: 0.9001) == .onPace)
    #expect(PaceGuidance(position: 3, rateRatio: 1) == .onPace)
}

@Test @MainActor func showsWeeklyPositionFromResetUntilTheFirstMeasuredRate() throws {
    let suite = "PaceGuidanceTests.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let start = Date(timeIntervalSince1970: 2_000_000_000)
    let model = PaceViewModel(now: start, pollingEnabled: false, defaults: defaults)
    func update(minute: Int, used: Double) {
        let date = start.addingTimeInterval(Double(minute) * 60)
        let window = UsageWindow(usedPercent: used, durationMinutes: 10_080,
                                 resetsAt: start.addingTimeInterval(7 * 86_400))
        model.applyFreshSnapshot(PaceSnapshot(weeklyWindow: window, fetchedAt: date), now: date)
    }
    update(minute: 0, used: 0)
    #expect(model.paceText == "Even pace (0 pt)")
    update(minute: 14, used: 1)
    #expect(model.paceText == "Below pace (0.9 pt)")
    #expect(model.paceBadgeHelp.contains("percentage points"))
    #expect(model.projectedRunoutAt == nil)
    update(minute: 15, used: 1)
    #expect(model.paceMetricLabel == "Slow down")
    #expect(model.projectedRunoutAt != nil)
}

@Test @MainActor func screenshotShowsCatchingUpAtZeroOrSustainableRecentUsage() throws {
    let suite = "PaceGuidanceTests.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let now = Date(timeIntervalSince1970: 2_000_000_000)
    let reset = now.addingTimeInterval(6 * 86_400 + 13 * 3_600 + 2 * 60 + 37)
    for rate in [0.0, 0.4] {
        func reading(_ used: Double, at date: Date) -> PaceSnapshot {
            PaceSnapshot(weeklyWindow: UsageWindow(usedPercent: used, durationMinutes: 10_080, resetsAt: reset), fetchedAt: date)
        }
        let model = PaceViewModel(snapshot: reading(26 - rate, at: now.addingTimeInterval(-3_600)),
                                  now: now, pollingEnabled: false, defaults: defaults)
        model.applyFreshSnapshot(reading(26, at: now), now: now)
        #expect(model.menuBarText == "74% / 93.5%")
        #expect(model.hourlyRates?.recentPercent == (rate == 0 ? "0%" : "0.4%"))
        #expect(model.hourlyRates?.remainingPercent == "0.471%")
        #expect(model.paceMetricLabel == "Catching up")
        #expect(model.paceMetricValue == "19.5 pt")
        #expect(model.projectedRunoutAt == nil)
        #expect(model.visiblePaceTimeLabel == nil)
    }
}

@Test @MainActor func rateChangeRequiresTenMinutesOfReadingsAcrossRelaunch() throws {
    let suite = "PaceGuidanceTests.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let start = Date(timeIntervalSince1970: 2_000_000_000)
    let reset = start.addingTimeInterval(84 * 3_600)
    func reading(_ minute: Int, used: Double) -> PaceSnapshot {
        PaceSnapshot(weeklyWindow: UsageWindow(usedPercent: used, durationMinutes: 10_080, resetsAt: reset),
                     fetchedAt: start.addingTimeInterval(Double(minute) * 60), accountID: "fixture")
    }
    var model = PaceViewModel(now: start, pollingEnabled: false, defaults: defaults)
    func update(_ minute: Int, used: Double) {
        let sample = reading(minute, used: used)
        model.applyFreshSnapshot(sample, now: sample.fetchedAt)
    }
    update(-15, used: 10)
    update(0, used: 10)
    #expect(model.paceMetricLabel == "Speed up")
    for minute in 1...10 {
        update(minute, used: 15)
        if minute == 5 {
            let sample = reading(minute, used: 15)
            model = PaceViewModel(snapshot: sample, now: sample.fetchedAt, pollingEnabled: false, defaults: defaults)
        }
        #expect(model.paceMetricLabel == "Speed up")
        #expect(model.paceBadgeHelp.contains("Confirming a rate change"))
    }
    update(11, used: 15)
    #expect(model.paceMetricLabel == "Slow down")
    #expect(!model.paceBadgeHelp.contains("Confirming a rate change"))
}

@Test func transientRatesAndMissingReadingsRestartConfirmation() {
    let start = Date(timeIntervalSince1970: 2_000_000_000)
    let deadline = start.addingTimeInterval(86_400)
    var history = PaceGuidanceHistory(position: 4, rateRatio: 1.1, deadline: deadline, at: start)
    func record(_ minute: Int, _ ratio: Double, position: Double = 4) {
        history.record(position: position, rateRatio: ratio, deadline: deadline,
                       at: start.addingTimeInterval(Double(minute) * 60), maximumReadingGap: 120)
    }
    for minute in 1...8 { record(minute, 0.8) }
    record(9, 1.1)
    #expect(!history.isConfirmingChange)
    record(10, 0.8)
    for minute in 25...34 { record(minute, 0.8) }
    #expect(history.state == .slowDown)
    record(35, 0.8)
    #expect(history.state == .speedUp)
    record(36, 0.8, position: 2.99)
    #expect(history.state == .onPace)
}
