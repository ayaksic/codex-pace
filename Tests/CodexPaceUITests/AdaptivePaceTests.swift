import Foundation
import Testing
import CodexPaceCore
@testable import CodexPaceUI

private let noon = ISO8601DateFormatter().date(from: "2026-12-12T12:00:00-05:00")!

private func history(days: Int = 3) -> WeeklyUsageHistory {
    var points = [WeeklyUsageReading]()
    for day in (0..<days).reversed() {
        let start = noon.addingTimeInterval(-Double(day + 1) * 86400)
        var remaining = 100.0
        for i in 0...16 {
            points.append(WeeklyUsageReading(date: start.addingTimeInterval(Double(i) * 900),
                                             remainingPercent: remaining, resetsAt: noon))
            remaining -= [0.5, 1, 1, 2, 0][i / 4]
        }
    }
    return WeeklyUsageHistory(readings: points)
}

private func profile(_ days: Int = 3) -> HourlyUsage {
    HourlyUsage(readings: history(days: days).readings, asOf: noon)
}

@Test func weightsGainInfluenceWithoutInventingUnknownHours() {
    let weights = AdaptivePace.weights(profile())
    #expect(weights[12] == 0.75)
    #expect(weights[13] == 1)
    #expect(weights[15] == 1.5)
    #expect(weights[16] == 1)
    #expect(AdaptivePace.weights(profile(1))[15] < weights[15])
    #expect(AdaptivePace.weights(profile(10))[15] > weights[15])
    #expect(AdaptivePace.weights(profile(0)).allSatisfy { $0 == 1 })
}

@Test func weightedClockPreservesBudgetAndExclusions() {
    let end = noon.addingTimeInterval(86400 * 2 - 7 * 3600)
    let hours = ActiveHours(start: noon, deadline: end, profile: profile())
    #expect(hours.percent(at: noon) == 100)
    #expect(hours.percent(at: end) == 0)
    let quiet = noon.addingTimeInterval(15 * 3600)
    #expect(hours.percent(at: quiet) == hours.percent(at: quiet.addingTimeInterval(12600)))
    #expect(hours.advancing(quiet, by: 60) == quiet.addingTimeInterval(12660))
    #expect(hours.units(from: end.addingTimeInterval(-7200), to: end) == 0)
    let turns = [noon] + hours.boundaries(from: noon, to: end) + [end]
    let total = zip(turns, turns.dropFirst()).reduce(0.0) { $0 + 76 * hours.units(from: $1.0, to: $1.1) / hours.duration }
    #expect(abs(total - 76) < 1e-8)
    for turn in turns {
        let units = hours.units(from: noon, to: turn)
        #expect(abs(hours.units(from: noon, to: hours.advancing(noon, by: units)) - units) < 1e-6)
    }
}

@Test func adaptivePaceCalibratesRecentIntervalAndMatchesPanel() throws {
    let now = noon.addingTimeInterval(3.5 * 3600)
    let end = noon.addingTimeInterval(86400)
    let snapshot = PaceSnapshot(weeklyWindow: UsageWindow(usedPercent: 60, durationMinutes: 10080,
                                                          resetsAt: end), fetchedAt: now)
    let hours = ActiveHours(start: noon, deadline: end, profile: profile())
    func forecast(_ recent: Double) -> ActiveForecast {
        ActiveForecast(hours: hours, snapshot: snapshot, now: now, fresh: true,
                       recent: recent, allowsStop: true, recentStart: now.addingTimeInterval(-3600))
    }
    let fast = forecast(5)
    #expect(fast.projectedRate == 4)
    #expect(fast.rates?.recentPerHour == 5)
    let runout = try #require(fast.runout)
    #expect(abs(hours.units(from: now, to: runout) - 36000) < 1e-6)
    let stop = try #require(fast.stop)
    #expect(abs(hours.percent(at: stop) - 40) < 0.0001)
    let block = try #require(UsagePatterns(history: history(), snapshot: snapshot, deadline: end, hours: hours).blocks.first)
    let next = try #require(fast.nextHourBudget)
    #expect(abs(block.budget - next * 3.25 / 1.25) < 1e-6)
    #expect(forecast(1).runout == nil)
    #expect(forecast(0).projectedBalance == 40)
    let none = ActiveHours(start: noon, deadline: end, profile: profile(0))
    #expect(none.units(from: now, to: end) == none.seconds(from: now, to: end))
}

@Test @MainActor func adaptiveSelectionMigratesAndStaysInHistory() throws {
    let suite = "AdaptiveTests.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set(true, forKey: "historyActiveHours")
    let snapshot = PaceSnapshot(weeklyWindow: UsageWindow(usedPercent: 24, durationMinutes: 10080,
        resetsAt: noon.addingTimeInterval(86400)), fetchedAt: noon)
    let model = PaceViewModel(snapshot: snapshot, now: noon, pollingEnabled: false, defaults: defaults)
    #expect(model.historyMode == .active)
    let original = model.timeRemainingPercentageText
    model.historyMode = model.historyMode.next
    #expect(model.historyMode == .adaptive)
    let chart = WeeklyHistoryChart(history: history(), snapshot: snapshot, model: model, scale: 1)
    #expect(chart.forecast?.hours.adaptive != nil)
    #expect(chart.forecast?.nextHourBudget != nil)
    #expect(model.timeRemainingPercentageText == original)
    #expect(PaceViewModel(now: noon, pollingEnabled: false, defaults: defaults).historyMode == .adaptive)
    model.historyMode = model.historyMode.next
    #expect(model.historyMode == .all)
    #expect(model.historyForecast(using: chart.comparison) == nil)
}
