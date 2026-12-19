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
    #expect(model.historyMode == .adaptive)
    #expect(defaults.string(forKey: "historyPaceMode") == "adaptive")
    model.historyMode = model.historyMode.next
    #expect(model.historyMode == .all)
    #expect(PaceViewModel(now: noon, pollingEnabled: false, defaults: defaults).historyMode == .all)
    let original = model.timeRemainingPercentageText
    model.historyMode = model.historyMode.next
    #expect(model.historyMode == .adaptive)
    let chart = WeeklyHistoryChart(history: history(), snapshot: snapshot, model: model, scale: 1)
    #expect(chart.forecast?.hours.adaptive != nil)
    #expect(chart.forecast?.nextHourBudget != nil)
    let hours = try #require(chart.forecast?.hours)
    let missing = try #require(WorkloadOutlook(snapshot: snapshot, deadline: hours.deadline,
                                              hours: hours, rate: nil, forecast: chart.forecast))
    #expect(chart.forecastHelp(missing).contains("unavailable"))
    let plan = try #require(WorkloadOutlook(snapshot: snapshot, deadline: hours.deadline,
                                           hours: hours, rate: 1))
    #expect(chart.forecastHelp(plan).contains("next 6 hours"))
    #expect(chart.forecastHelp(plan).contains("Expected balance"))
    #expect(chart.forecastHelp(plan).contains(hours.quiet.label))
    #expect(model.timeRemainingPercentageText == original)
    #expect(PaceViewModel(now: noon, pollingEnabled: false, defaults: defaults).historyMode == .adaptive)
    model.historyMode = model.historyMode.next
    #expect(model.historyMode == .all)
    #expect(model.historyForecast(using: chart.comparison) == nil)
}

@Test func adaptiveForecastLetsRecentActivityExpireAfterOneHour() throws {
    let end = noon.addingTimeInterval(48 * 3600)
    let snapshot = PaceSnapshot(weeklyWindow: UsageWindow(usedPercent: 28, durationMinutes: 10080,
                                                          resetsAt: end), fetchedAt: noon)
    let hours = ActiveHours(start: noon, deadline: end, profile: profile(0))
    func forecast(_ recent: Double, _ historical: Double?, fresh: Bool = true) -> ActiveForecast {
        ActiveForecast(hours: hours, snapshot: snapshot, now: noon, fresh: fresh, recent: recent,
                       allowsStop: true, basis: .adaptive(historical))
    }
    let idle = forecast(0, 2)
    let busy = forecast(4, 2)
    #expect(idle.rates?.recentPerHour == 0)
    #expect(idle.nextHourBudget == busy.nextHourBudget)
    #expect(idle.projectedUse(units: 3600) == 0.5)
    #expect(busy.projectedUse(units: 3600) == 3.5)
    #expect(busy.projectedUse(units: 21600) == 13.5)
    let plan = try #require(WorkloadOutlook(snapshot: snapshot, deadline: end, hours: hours, rate: 0, forecast: idle))
    #expect(plan.projected == 10.5)
    let runout = try #require(idle.runout)
    #expect(idle.projectedUse(units: hours.units(from: noon, to: runout)) == 72)
    #expect(idle.projectedBalance == 0)
    #expect(forecast(0, 1).projectedBalance == 31.75)
    #expect(forecast(0, nil).projectedBalance == nil)
    #expect(forecast(0, nil).rates?.recentPerHour == 0)
    #expect(forecast(0, 2, fresh: false).projectedBalance == nil)
    let overnight = noon.addingTimeInterval(15 * 3600)
    #expect(idle.projectedUse(units: hours.units(from: noon, to: overnight)) ==
            idle.projectedUse(units: hours.units(from: noon, to: overnight.addingTimeInterval(12600))))
}

@Test func adaptiveBaselineCountsIdleTimeAndIgnoresFutureAndExhaustedHours() throws {
    let end = noon.addingTimeInterval(86400)
    let points = (0...48).map { index in
        WeeklyUsageReading(date: noon.addingTimeInterval(Double(index - 48) * 3600),
                           remainingPercent: Double(48 - index), resetsAt: end)
    }
    let uniform = profile(0)
    let rate = try #require(uniform.historicalRate(readings: points, asOf: noon))
    #expect(rate == 1)
    let after = WeeklyUsageReading(date: end, remainingPercent: 0, resetsAt: end)
    #expect(uniform.historicalRate(readings: points + [after], asOf: noon) == rate)
    #expect(uniform.historicalRate(readings: points + [after], asOf: end) == rate)
    #expect(uniform.historicalRate(readings: Array(points.prefix(12)), asOf: noon) == nil)
    let idle = points.map { WeeklyUsageReading(date: $0.date, remainingPercent: max(12, $0.remainingPercent), resetsAt: end) }
    #expect(try #require(uniform.historicalRate(readings: idle, asOf: noon)) < rate)
}

@Test @MainActor func dashboardOpensAdaptiveAndRemembersLaterChoices() throws {
    let suite = "DashboardLaunch.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    func launch() -> PaceViewModel {
        PaceViewModel(now: noon, pollingEnabled: false, opensAdaptiveHistory: true, defaults: defaults)
    }
    for prior in [nil, "all", "active", "adaptive"] as [String?] {
        defaults.removePersistentDomain(forName: suite)
        defaults.set(prior, forKey: "historyPaceMode")
        let model = launch()
        #expect(model.launchComparison() == .history)
        #expect(model.historyMode == (prior == "all" ? .all : .adaptive))
        #expect(defaults.string(forKey: "historyPaceMode") == model.historyMode.rawValue)
        #expect(launch().historyMode == model.historyMode)
        model.historyMode = .all
        #expect(launch().historyMode == .all)
    }
}

@Test @MainActor func pacingTargetUsesWeightedTimeAndPausesOvernight() {
    let end = noon.addingTimeInterval(86400)
    let hours = ActiveHours(start: noon, deadline: end, profile: profile())
    func units(_ offset: Double) -> Double {
        hours.percent(at: noon.addingTimeInterval(offset * 3600)) * 10_000
    }
    #expect(units(0) == 1_000_000)
    #expect(units(24) == 0)
    #expect(units(15) == units(18.5))
    #expect(units(18.51) < units(18.5))
    #expect(abs((units(3) - units(4)) - 2 * (units(0) - units(1))) < 0.000001)
    #expect(units(1.00001) < units(1))
}

@Test @MainActor func activeGaugeUsesClockHoursWhilePositionTracksPace() throws {
    let suite = "ActiveGauge.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let reset = noon.addingTimeInterval(7 * 86400)
    let window = UsageWindow(usedPercent: 0, durationMinutes: 10080, resetsAt: reset)
    let snapshot = PaceSnapshot(weeklyWindow: window, fetchedAt: noon)
    let model = PaceViewModel(snapshot: snapshot, now: noon, pollingEnabled: false, defaults: defaults)
    #expect(AllowanceGaugeRow(snapshot: snapshot, model: model, scale: 1).summary.contains("100.0000% Week left"))
    model.historyMode = .adaptive
    for hasHistory in [false, true] {
        let chart = WeeklyHistoryChart(history: hasHistory ? history() : nil, snapshot: snapshot, model: model, scale: 1)
        let forecast = try #require(chart.forecast)
        #expect((forecast.hours.adaptive != nil) == hasHistory)
        #expect(forecast.hours.quiet == .fixed)
        let gauges = AllowanceGaugeRow(snapshot: snapshot, model: model, scale: 1, forecast: forecast)
        #expect(gauges.summary.contains("85.4167% Active time left"))
        #expect(forecast.position == 0)
        #expect(chart.evenPacePercent(at: noon) == 100)
        let reel = RollingWeekPercentage(value: "", window: nil, fontSize: 13, activeHours: forecast.hours)
        func units(_ hour: Double) -> Double { reel.units(at: noon.addingTimeInterval(hour * 3600)) }
        #expect(abs(units(0) - 143.5 / 168 * 1_000_000) < 0.000001)
        #expect(abs((units(3) - units(4)) - (units(0) - units(1))) < 0.000001)
        #expect(units(15) == units(18.5))
        #expect(units(18.51) < units(18.5))
        #expect(units(168) == 0)
        for hour in 0...168 {
            let date = noon.addingTimeInterval(Double(hour) * 3600)
            #expect(forecast.hours.activeWeekPercent(at: date) <= window.timeRemainingPercent(at: date) + 1e-10)
        }
    }
    // A 5 AM stop cuts through the last quiet period. Only time after 6:30 AM is lost.
    let early = ActiveHours(start: noon, deadline: reset.addingTimeInterval(-7 * 3600))
    #expect(abs(early.activeWeekPercent(at: noon) - 138.0 / 168 * 100) < 1e-10)
}

@Test func adaptiveForecastStartsWithHistoryAndRampsOnlyTheNextHour() throws {
    let end = noon + 604800
    let hours = ActiveHours(start: noon, deadline: end, profile: profile(0))
    func forecast(_ minutes: Double, recent: Double?, baseline: Double? = 2, fresh: Bool = true) -> ActiveForecast {
        let now = noon + minutes * 60
        let snapshot = PaceSnapshot(weeklyWindow: UsageWindow(usedPercent: 0, durationMinutes: 10080,
                                                              resetsAt: end), fetchedAt: now)
        return ActiveForecast(hours: hours, snapshot: snapshot, now: now, fresh: fresh,
                              recent: recent, allowsStop: true, recentStart: noon, basis: .adaptive(baseline))
    }
    let first = forecast(0, recent: nil)
    #expect(first.rates == nil)
    #expect(first.projectedUse(units: 21600) == 12)
    #expect(first.forecastExplanation.contains("history alone"))
    let runout = try #require(first.runout)
    #expect(first.projectedUse(units: hours.units(from: noon, to: runout)) == 100)
    #expect(forecast(14, recent: nil).projectedRate == 2)
    #expect(forecast(0, recent: nil, baseline: nil).projectedRate == nil)
    #expect(forecast(0, recent: nil, fresh: false).projectedRate == nil)
    #expect(forecast(15, recent: 0).projectedRate == 1.5)
    #expect(forecast(15, recent: 4, baseline: nil).projectedRate == 4)
    for (minute, rate) in [(15.0, 2.5), (22.5, 2.75), (30, 3), (45, 3.5), (60, 3.5)] {
        let result = forecast(minute, recent: 4)
        #expect(result.projectedRate == rate)
        #expect(result.projectedUse(units: 21600) == rate + 10)
        #expect(result.rates?.recentPerHour == 4)
    }
    #expect(forecast(30, recent: 4).forecastExplanation.contains("50% recent pace and 50% history"))
}

@Test @MainActor func resetChartUsesHistoryUntilMeasuredZeroIsAvailable() throws {
    let suite = "AdaptiveTests.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let prior = (0...48).map { i in
        WeeklyUsageReading(date: noon - Double(49 - i) * 3600, remainingPercent: Double(100 - i), resetsAt: noon)
    }
    let window = UsageWindow(usedPercent: 0, durationMinutes: 10080, resetsAt: noon + 604800)
    let model = PaceViewModel(snapshot: PaceSnapshot(weeklyWindow: window, fetchedAt: noon), now: noon,
                              pollingEnabled: false, opensAdaptiveHistory: true, defaults: defaults)
    for offset in [899.0, 900, 1800, 2700, 3600] {
        let snapshot = PaceSnapshot(weeklyWindow: window, fetchedAt: noon + offset)
        model.applyFreshSnapshot(snapshot, now: snapshot.fetchedAt)
        let chart = WeeklyHistoryChart(history: WeeklyUsageHistory(readings: prior), snapshot: snapshot, model: model, scale: 1)
        let forecast = try #require(chart.forecast)
        let baseline = try #require(chart.comparison?.historicalRate)
        let plan = try #require(WorkloadOutlook(snapshot: snapshot, deadline: window.resetsAt,
                                               hours: forecast.hours, rate: nil, forecast: forecast))
        #expect(plan.projected != nil)
        #expect(!chart.accessibilitySummary.contains("Forecast unavailable"))
        if offset < 900 {
            #expect(chart.hourlyRates == nil)
            #expect(chart.forecastHelp(plan).contains("history alone"))
            #expect(forecast.projectedRate == baseline)
        } else {
            #expect(chart.hourlyRates?.recentPerHour == 0)
            let rate = try #require(forecast.projectedRate)
            #expect(abs(rate - baseline * (1 - min(0.75, offset / 3600))) < 1e-9)
        }
    }
}
