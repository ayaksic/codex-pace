import CodexPaceCore
@testable import CodexPaceUI
import Foundation
import Testing

private let anchor = ISO8601DateFormatter().date(from: "2026-12-12T23:21:21Z")!
private let window = UsageWindow(usedPercent: 24, durationMinutes: 10080, resetsAt: anchor.addingTimeInterval(539068))

@Test func ghostFollowsNearestReadingOnlyOnContinuousSegments() {
    let prior = anchor - 604800
    let rows = [(0, 61), (8, 60), (1208, 59), (2409, 58)].map { offset, percent in
        WeeklyUsageReading(date: prior + Double(offset), remainingPercent: Double(percent),
                           resetsAt: window.startedAt)
    }
    let comparison = HistoryComparison(history: WeeklyUsageHistory(readings: rows), window: window)
    #expect(comparison.ghost(at: anchor - 1) == nil)
    #expect(comparison.ghost(at: anchor + 3) == 61)
    #expect(comparison.ghost(at: anchor + 4) == 61)
    #expect(comparison.ghost(at: anchor + 5) == 60)
    #expect(comparison.ghost(at: anchor + 1207) == 59)
    #expect(comparison.ghost(at: anchor + 1209) == nil)
    #expect(comparison.ghost(at: anchor + 2409) == 58)
    #expect(comparison.ghost(at: anchor + 2410) == nil)
}

@Test func ghostUsesOnlyPreviousObservedResetEvenAfterEarlyRollover() throws {
    let previous = window.startedAt.addingTimeInterval(48120)
    let priorTime = anchor.addingTimeInterval(previous.timeIntervalSince(window.resetsAt))
    let points = [
        WeeklyUsageReading(date: priorTime.addingTimeInterval(-604800), remainingPercent: 90, resetsAt: previous.addingTimeInterval(-604800)),
        WeeklyUsageReading(date: priorTime.addingTimeInterval(-7200), remainingPercent: 64, resetsAt: previous.addingTimeInterval(1)),
        WeeklyUsageReading(date: priorTime.addingTimeInterval(7200), remainingPercent: 64, resetsAt: previous),
        WeeklyUsageReading(date: priorTime.addingTimeInterval(10800), remainingPercent: 40, resetsAt: previous),
        WeeklyUsageReading(date: anchor, remainingPercent: 76, resetsAt: window.resetsAt)
    ]
    let comparison = HistoryComparison(history: WeeklyUsageHistory(readings: points), window: window)
    #expect(comparison.points.count == 4)
    #expect(comparison.previousReset == previous)
    // Equal balances four hours apart still leave a break in the drawn line.
    #expect(comparison.ghost(at: anchor - 7200) == 64)
    #expect(comparison.ghost(at: anchor) == nil)
    #expect(comparison.ghost(at: anchor + 7200) == 64)
    #expect(comparison.ghost(at: anchor.addingTimeInterval(9000)) == nil)
    #expect(comparison.ghost(at: anchor.addingTimeInterval(10800)) == 40)
    #expect(comparison.ghost(at: anchor.addingTimeInterval(12000)) == nil)
    #expect(comparison.points.last == points.last)
    #expect(comparison.points.first?.date == anchor.addingTimeInterval(-7200))
    let onlyCurrent = HistoryComparison(history: WeeklyUsageHistory(readings: [points.last!]), window: window)
    #expect(onlyCurrent.ghost(at: anchor) == nil)
}

private func samples(_ days: [Int], cost: (Int) -> Double) -> [WeeklyUsageReading] {
    days.sorted(by: >).flatMap { day -> [WeeklyUsageReading] in
        let start = anchor.addingTimeInterval(-Double(day) * 86400)
        return (0...12).map { i in
            WeeklyUsageReading(date: start.addingTimeInterval(Double(i) * 900),
                               remainingPercent: 80 - cost(day) * Double(i) / 12,
                               resetsAt: start.addingTimeInterval(86400))
        }
    }
}

@Test func workloadRejectsGapsExhaustionRefillsAndResetCrossings() {
    func usage(_ values: [WeeklyUsageReading]) -> Double? {
        UsagePatterns.consumption(values, from: anchor, to: anchor.addingTimeInterval(10800))
    }
    let base = samples([0]) { _ in 12 }
    #expect(usage(base) == 12)
    #expect(usage(samples([0]) { _ in 0 }) == 0)
    #expect(usage(samples([0]) { _ in 80 }) == nil)
    #expect(usage(samples([0]) { _ in -1 }) == nil)
    #expect(usage(Array(base.dropFirst(2))) == nil)
    #expect(usage(Array(base.dropLast(2))) == nil)
    #expect(usage(Array(base.prefix(3) + base.suffix(3))) == nil)
    var changed = base
    changed[5] = WeeklyUsageReading(date: base[5].date, remainingPercent: 75,
                                    resetsAt: base[5].resetsAt.addingTimeInterval(7200))
    #expect(usage(changed) == nil)
}

@Test func typicalCostUsesDistinctDaysAndIndependentActiveBudget() throws {
    let snapshot = PaceSnapshot(weeklyWindow: window, fetchedAt: anchor)
    func report(_ days: [Int], active: Bool = false) -> UsagePatterns {
        let readings = samples(days) { $0.isMultiple(of: 7) ? 3 : 9 }
        return UsagePatterns(history: WeeklyUsageHistory(readings: readings), snapshot: snapshot,
            deadline: window.resetsAt, hours: active ? ActiveHours(start: window.startedAt, deadline: window.resetsAt) : nil)
    }
    #expect(report([1, 2]).blocks[0].typical == nil)
    let mixed = report([1, 2, 7, 14])
    #expect(mixed.blocks[0].typical == 6)
    #expect(!mixed.blocks[0].sameWeekday)
    let days = [1, 2, 7, 14, 21, 22, 23, 24]
    let matched = report(days)
    #expect(matched.blocks[0].typical == 3)
    #expect(matched.blocks[0].samples == 3)
    #expect(matched.blocks[0].sameWeekday)
    #expect(matched.blocks[1].typical == nil)
    let active = report(days, active: true)
    #expect(active.blocks[0].typical == matched.blocks[0].typical)
    #expect(active.blocks[0].budget > matched.blocks[0].budget)
    #expect(active.blocks[3].budget < 0.01)
    #expect(UsagePatterns(history: WeeklyUsageHistory(readings: []), snapshot: snapshot,
                          deadline: anchor.addingTimeInterval(10799), hours: nil).blocks.isEmpty)
}

private let evening = ISO8601DateFormatter().date(from: "2026-12-11T23:00:00Z")!

private func observedHour(_ values: [Double], start: Date = evening, span: Double = 900) -> [WeeklyUsageReading] {
    values.enumerated().map { i, value in
        WeeklyUsageReading(date: start.addingTimeInterval(Double(i) * span), remainingPercent: value,
                           resetsAt: evening.addingTimeInterval(86400))
    }
}

@Test func partialHoursSeparateUnknownFromZeroAndCountOneDayOnce() {
    let now = evening.addingTimeInterval(86400)
    func profile(_ values: [WeeklyUsageReading]) -> HourlyUsage.Hour {
        HourlyUsage(readings: values, asOf: now).hours[18]
    }
    let zero = profile(observedHour([64, 64]))
    #expect(zero.rate == 0 && zero.days == 1 && zero.preliminary && zero.shortened)
    #expect(profile(observedHour([64, 63], span: 899)).rate == nil)
    #expect(profile(observedHour([64, 63], span: 1800)).rate == nil)
    #expect(profile(observedHour([64, 63, 0])).rate == nil)
    #expect(profile(observedHour([64, 63, 70, 69])).rate == nil)
    let half = profile(observedHour([64, 63, 62]))
    #expect(half.rate == 4 && half.days == 1 && half.shortened)
    var changed = observedHour([64, 63, 62])
    changed[2] = WeeklyUsageReading(date: changed[2].date, remainingPercent: 62,
                                    resetsAt: changed[2].resetsAt.addingTimeInterval(60))
    #expect(profile(changed).rate == nil)
    #expect(HourlyUsage(readings: changed, asOf: evening.addingTimeInterval(1800)).hours[18].rate == nil)
}

@Test func wobbleDoesNotCountTheSamePointTwice() {
    let data = observedHour([64, 63, 64, 63, 62])
    let hour = HourlyUsage(readings: data, asOf: evening.addingTimeInterval(86400)).hours[18]
    #expect(hour.rate == 2 && hour.preliminary && !hour.shortened)
    #expect(UsagePatterns.consumption(data, from: evening, to: evening.addingTimeInterval(3600)) == 2)
}

@Test func hourlyFallbackNeedsCoverageAndUsesTheSmallestSample() throws {
    let now = evening.addingTimeInterval(86400)
    let snapshot = PaceSnapshot(weeklyWindow: window, fetchedAt: now)
    func report(_ count: Int) -> UsagePatterns {
        var readings: [WeeklyUsageReading] = []
        for day in 0..<3 {
            for hour in 0..<count where hour != 1 || day < 2 {
                let start = evening.addingTimeInterval(Double(hour * 3600 - day * 86400))
                // Keep the same weekly reset and spend 12 points per observed day.
                let level = Double(56 + day * 12 - hour * 4)
                readings += observedHour([level, level - 1, level - 2, level - 3], start: start)
            }
        }
        readings.sort { $0.date < $1.date }
        return UsagePatterns(history: WeeklyUsageHistory(readings: readings), snapshot: snapshot,
                             deadline: window.resetsAt, hours: nil)
    }
    let forecast = report(3)
    #expect(forecast.profile.hours.count == 24)
    #expect(!forecast.profile.hours[18].preliminary)
    #expect(forecast.profile.hours[19].preliminary)
    let block = try #require(forecast.blocks.first)
    #expect(block.hourly && block.preliminary && block.samples == 2)
    #expect(block.estimate == 12)
    #expect(report(2).blocks.first?.estimate == nil)
}

@Test func dashboardBudgetMatchesPatternsAcrossQuietHours() throws {
    let now = try #require(ISO8601DateFormatter().date(from: "2026-12-13T07:30:00Z"))
    let snapshot = PaceSnapshot(weeklyWindow: window, fetchedAt: now)
    let hours = ActiveHours(start: window.startedAt, deadline: window.resetsAt)
    let history = WeeklyUsageHistory(readings: [])
    let blocks = UsagePatterns(history: history, snapshot: snapshot, deadline: window.resetsAt, hours: hours).blocks
    let plan = try #require(WorkloadOutlook(snapshot: snapshot, deadline: window.resetsAt, hours: hours, rate: 2))
    #expect(plan.span == 6)
    #expect(plan.projected == 5)
    #expect(abs(plan.budget - blocks.prefix(2).reduce(0) { $0 + $1.budget }) < 0.000001)
    #expect(abs(plan.next * 5 - plan.budget) < 0.000001)
    let short = try #require(WorkloadOutlook(snapshot: snapshot, deadline: now.addingTimeInterval(14000), hours: nil, rate: nil))
    #expect(short.span == 3)
    #expect(short.projected == nil)
    #expect(WorkloadOutlook(snapshot: snapshot, deadline: now, hours: nil, rate: nil) == nil)
}

@Test func historyRejectsResumedBalancesAcrossBothTracesAndKeepsRealResets() {
    let previous = window.startedAt
    var rows = [WeeklyUsageReading]()
    for reset in [previous, window.resetsAt] {
        let start = reset - 604800
        for (index, value) in [99, 58, 63, 58, 48, 54, 48, 100, 47].enumerated() {
            rows.append(.init(date: start + Double(index * 60), remainingPercent: Double(value),
                              resetsAt: index == 2 ? reset + 1 : reset))
        }
    }
    let raw = WeeklyUsageHistory(readings: rows)
    let comparison = HistoryComparison(history: raw, window: window)
    let accepted: [Double] = [99, 58, 58, 48, 48, 47]
    #expect(comparison.points.map(\.remainingPercent) == accepted + accepted)
    #expect(comparison.ghost(at: window.startedAt + 300) == 48)
    #expect(raw.readings == rows)
    let rollover = WeeklyUsageReading(date: window.resetsAt, remainingPercent: 100,
                                      resetsAt: window.resetsAt + 604800)
    let next = UsageWindow(usedPercent: 0, durationMinutes: 10080, resetsAt: rollover.resetsAt)
    let after = HistoryComparison(history: WeeklyUsageHistory(readings: rows + [rollover]), window: next)
    #expect(after.points.last == rollover)
}

@Test func staleReadingsDoNotChangeHourlyThreeHourOrAdaptiveConsumption() throws {
    let points = (0...192).map { i in
        WeeklyUsageReading(date: anchor - Double(192-i) * 900, remainingPercent: 96 - Double(i) / 4,
                           resetsAt: anchor + 86400)
    }
    var noisy = points
    for i in [189, 151] {
        noisy.insert(.init(date: points[i].date + 5, remainingPercent: points[i].remainingPercent + 6,
                           resetsAt: points[i].resetsAt), at: i + 1)
    }
    let w = UsageWindow(usedPercent: 52, durationMinutes: 10080, resetsAt: anchor + 86400)
    let clean = HistoryComparison(history: WeeklyUsageHistory(readings: points), window: w)
    let history = WeeklyUsageHistory(readings: noisy)
    let filtered = HistoryComparison(history: history, window: w)
    #expect(filtered.points == points)
    #expect(filtered.profile.hours.map(\.rate) == clean.profile.hours.map(\.rate))
    let rate = try #require(clean.historicalRate)
    #expect(filtered.historicalRate == rate)
    let report = UsagePatterns(history: history, snapshot: PaceSnapshot(weeklyWindow: w, fetchedAt: anchor),
                               deadline: w.resetsAt, hours: nil)
    #expect(report.recent == 3)
}

@Test @MainActor func historyHoverAndLegendDistinguishRecordedValuesFromGaps() throws {
    let suite = "HistoryHover.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let snapshot = PaceSnapshot(weeklyWindow: window, fetchedAt: anchor)
    let model = PaceViewModel(snapshot: snapshot, now: anchor, pollingEnabled: false, defaults: defaults)
    func chart(_ matched: Bool) -> WeeklyHistoryChart {
        var rows = [WeeklyUsageReading(date: anchor - 604800 - 3600, remainingPercent: 60, resetsAt: window.startedAt)]
        if matched { rows.append(.init(date: anchor - 604800, remainingPercent: 58, resetsAt: window.startedAt)) }
        rows.append(.init(date: anchor - 3600, remainingPercent: 82, resetsAt: window.resetsAt))
        return WeeklyHistoryChart(history: WeeklyUsageHistory(readings: rows), snapshot: snapshot, model: model, scale: 1)
    }
    let gap = chart(false)
    #expect(gap.ghostLabel == nil)
    #expect(!gap.accessibilitySummary.contains("Ghost"))
    #expect(gap.hoverValues(at: anchor - 3600).contains("Current 82%   Ghost 60%   Target 89.73%"))
    #expect(gap.hoverValues(at: anchor - 1800).contains("Current —   Ghost —"))
    #expect(gap.hoverValues(at: anchor + 600).contains("Current —"))
    let matched = chart(true)
    #expect(matched.ghostLabel == "Ghost 58%")
    #expect(matched.hoverValues(at: anchor).contains("Current 76%   Ghost 58%"))
}

@Test func ghostSkipsProvisionalResetsDuringEarlyRollover() {
    let start = window.startedAt
    let previous = start + 176410
    let priorStart = previous - 604800
    let prior = [
        WeeklyUsageReading(date: priorStart + 40, remainingPercent: 100, resetsAt: previous),
        WeeklyUsageReading(date: priorStart + 120, remainingPercent: 100, resetsAt: previous),
        WeeklyUsageReading(date: start - 26, remainingPercent: 1, resetsAt: previous)
    ]
    // Session readings straddling the Dec 19 reset, relative to the settled start.
    let rollover = [
        WeeklyUsageReading(date: start - 6, remainingPercent: 100, resetsAt: window.resetsAt - 9),
        WeeklyUsageReading(date: start - 5, remainingPercent: 1, resetsAt: previous),
        WeeklyUsageReading(date: start, remainingPercent: 100, resetsAt: window.resetsAt - 5),
        WeeklyUsageReading(date: start + 117, remainingPercent: 100, resetsAt: window.resetsAt)
    ]
    let chart = HistoryComparison(history: WeeklyUsageHistory(readings: prior + rollover), window: window)
    #expect(chart.previousReset == previous)
    #expect(chart.ghost(at: start + 49) == 100)
    #expect(chart.points.count == 4)
    #expect(chart.points.last == rollover.last)
    let firstWeek = HistoryComparison(history: WeeklyUsageHistory(readings: rollover), window: window)
    #expect(firstWeek.previousReset == nil)
}

@Test func ghostIgnoresMovingFullBalanceDeadlinesUntilResetSettles() {
    let start = window.startedAt
    let previous = window.resetsAt - 92884
    let elapsed: TimeInterval = 16812
    let priorTime = previous - 604800 + elapsed
    let prior = [
        WeeklyUsageReading(date: priorTime - 5, remainingPercent: 93, resetsAt: previous),
        WeeklyUsageReading(date: priorTime + 55, remainingPercent: 93, resetsAt: previous)
    ]
    let drift: [TimeInterval] = [544, 467, 344, 67, 17]
    let rollover = drift.map { offset in
        WeeklyUsageReading(date: start - offset + 3, remainingPercent: 100, resetsAt: window.resetsAt - offset)
    } + [WeeklyUsageReading(date: start + elapsed, remainingPercent: 84, resetsAt: window.resetsAt)]
    let chart = HistoryComparison(history: WeeklyUsageHistory(readings: prior + rollover), window: window)
    #expect(chart.previousReset == previous)
    #expect(chart.ghost(at: start + elapsed) == 93)
    #expect(chart.points.count == 3)
    #expect(HistoryComparison(history: WeeklyUsageHistory(readings: rollover), window: window).previousReset == nil)

    // A short period with actual consumption still supersedes the older one.
    let short = WeeklyUsageReading(date: start - 500, remainingPercent: 98, resetsAt: window.resetsAt - 544)
    let rows = prior + [rollover[0], short] + rollover.dropFirst()
    let brief = HistoryComparison(history: WeeklyUsageHistory(readings: rows), window: window)
    #expect(brief.previousReset == short.resetsAt)
    #expect(brief.ghost(at: start + elapsed) == nil)
}

@Test func currentDurationUsesFirstMatchingDisplayedBalanceInThisWeek() {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let reset = now.addingTimeInterval(86400)
    let window = UsageWindow(usedPercent: 82, durationMinutes: 10080, resetsAt: reset)
    let history = WeeklyUsageHistory(readings: [
        .init(date: now.addingTimeInterval(-604800), remainingPercent: 18, resetsAt: reset.addingTimeInterval(-604800)),
        .init(date: now.addingTimeInterval(-1800), remainingPercent: 19, resetsAt: reset),
        .init(date: now.addingTimeInterval(-1680), remainingPercent: 18.3, resetsAt: reset),
        .init(date: now, remainingPercent: 18, resetsAt: reset)
    ])
    let chart = HistoryComparison(history: history, window: window, asOf: now)
    #expect(chart.currentDuration(window: window, now: now) == "28m")
    #expect(chart.currentDuration(window: window, now: now.addingTimeInterval(3600)) == "1h 28m")
    #expect(chart.currentDuration(window: window, now: reset) == nil)
    let next = UsageWindow(usedPercent: 83, durationMinutes: 10080, resetsAt: reset)
    #expect(chart.currentDuration(window: next, now: now) == nil)
    let early = HistoryComparison(history: history, window: window, asOf: now.addingTimeInterval(-1800))
    #expect(early.currentDuration(window: window, now: now) == nil)
}

@Test func patternDifferencesUseDisplayedPercentages() {
    #expect(PatternGap(used: 3.164, budget: 0.176).points == 2.98)
    #expect(PatternGap(used: 0.501, budget: 0.504).label == "On budget")
    #expect(PatternGap(used: 2, budget: 1).label == "1 pt over")
    #expect(PatternGap(used: 1, budget: 3).label == "2 pts under")
}

@Test @MainActor func weeklyQuietTotalCountsHalfHoursAndDaysWithoutBreaks() {
    let days = [0, 4, 2, 4, 0, 4, 5]
    let hours = (1...1680).compactMap { offset -> WorkloadHour? in
        let date = anchor.addingTimeInterval(-Double(offset) * 3600)
        let calendar = UsagePatterns.eastern
        guard calendar.component(.hour, from: date) >= days[calendar.component(.weekday, from: date) - 1] else { return nil }
        return WorkloadHour(date: date, updates: 1, fresh: 100, cached: 0, output: 0, reasoning: 0, exhausted: 0)
    }
    let quiet = QuietHours.learn(WorkloadHistory(hours: hours, asOf: anchor), asOf: anchor)
    #expect(quiet.weekdays.count == 7)
    #expect(QuietScheduleView.weeklyTotal(quiet) == Duration.seconds(19 * 3600).formatted(.units(allowed: [.hours, .minutes], width: .narrow)))
    #expect(QuietScheduleView.weeklyTotal(.fixed) == Duration.seconds(1470 * 60).formatted(.units(allowed: [.hours, .minutes], width: .narrow)))
}

@Test func resetJitterDoesNotHideTheCurrentBalanceAge() {
    let reset = anchor + 86400
    let live = UsageWindow(usedPercent: 74, durationMinutes: 10080, resetsAt: reset)
    for drift in [6.0, 60.0] {
        let rows: [WeeklyUsageReading] = [
            .init(date: anchor - 5400, remainingPercent: 42, resetsAt: reset),
            .init(date: anchor - 5100, remainingPercent: 41, resetsAt: reset + drift),
            .init(date: anchor - 400, remainingPercent: 27, resetsAt: reset + 1),
            .init(date: anchor - 157, remainingPercent: 26, resetsAt: reset),
            .init(date: anchor - 120, remainingPercent: 27, resetsAt: reset),
            .init(date: anchor - 21, remainingPercent: 26, resetsAt: reset)
        ]
        let history = WeeklyUsageHistory(readings: rows)
        let chart = HistoryComparison(history: history, window: live, asOf: anchor - 20)
        #expect(chart.points == [rows[0], rows[2], rows[3], rows[5]])
        #expect(chart.currentDuration(window: live, now: anchor) == "2m")
    }
}
