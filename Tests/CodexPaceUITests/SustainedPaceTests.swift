import CodexPaceCore
import Foundation
import SwiftUI
import Testing
@testable import CodexPaceUI

private let noon = ISO8601DateFormatter().date(from: "2026-12-28T12:00:00-05:00")!
private let reset = noon.addingTimeInterval(3 * 86400)

@Test(arguments: [CGFloat(1), CGFloat(2)]) @MainActor
func sustainedPaceDrawsTheHourlyMarkInOnePercentSignWidth(scale: CGFloat) throws {
    let size = PaceMenuLayout.historyLabelSize * scale
    let track = HistoryProjection(kind: .sustained(balance: 0, perHour: 5.5), date: reset)
    let rate = HourlyRateLabel.sustained(5.5, fontSize: size)
    let hover = track.hoverText(at: noon, scale: scale)
    let title = "Sustained pace · 5.5%"
    let plain = Text(verbatim: title + " · Runout " + reset.paceTimestamp)
    func render(_ text: Text) throws -> CGImage {
        let view = text.font(.system(size: size)).fixedSize().environment(\.displayScale, 2)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        return try #require(renderer.cgImage)
    }
    // A literal slash and h widen the label. A plain percent sign fits but
    // has different ink from the mark with a lowercase h in the lower ring.
    for (custom, reference) in [(rate.text, Text(verbatim: title)), (hover, plain)] {
        let mark = try render(custom)
        let percent = try render(reference)
        #expect(abs(mark.width - percent.width) <= 2)
        let markPixels = try #require(mark.dataProvider?.data)
        let percentPixels = try #require(percent.dataProvider?.data)
        #expect(!CFEqual(markPixels, percentPixels))
    }
}

private func snapshot(at date: Date = noon, used: Double = 40,
                      owner: String = "test", until end: Date = reset) -> PaceSnapshot {
    PaceSnapshot(weeklyWindow: UsageWindow(usedPercent: used, durationMinutes: 10080, resetsAt: end),
                 fetchedAt: date, accountID: owner)
}

private func blue(_ sample: PaceSnapshot, hours: Double = 6, baseline: Double = 1,
                  recent: Double? = nil, fresh: Bool = true, adaptive: Bool = true) -> ActiveForecast {
    let now = sample.fetchedAt
    let profile = HourlyUsage(readings: [], asOf: now)
    let clock = ActiveHours(start: sample.weeklyWindow.startedAt, deadline: now.addingTimeInterval(hours * 3600),
                            profile: adaptive ? profile : nil)
    return ActiveForecast(hours: clock, snapshot: sample, now: now, fresh: fresh, recent: recent,
                          allowsStop: true, recentStart: now.addingTimeInterval(-3600), basis: .adaptive(baseline))
}

private func pace(_ used: Double, _ forecast: ActiveForecast, sample: PaceSnapshot = snapshot()) -> SustainedPace? {
    let reading = WeeklyUsageReading(date: sample.fetchedAt, remainingPercent: sample.weeklyWindow.usageRemainingPercent,
                                     resetsAt: sample.weeklyWindow.resetsAt)
    return SustainedPace(usedInTwoHours: used, reading: reading, forecast: forecast)
}

@Test func sustainedPaceRequiresBothInclusiveThresholdsAndALiveAdaptiveForecast() throws {
    let sample = snapshot()
    let exact = try #require(pace(9, blue(sample, hours: 2, baseline: 2)))
    #expect(exact.perHour == 4.5)
    #expect(exact.balance == 51)
    #expect(exact.date == noon.addingTimeInterval(7200))
    #expect(pace(8.99, blue(sample)) == nil)
    #expect(pace(9, blue(sample, hours: 2, baseline: 2.01)) == nil)
    #expect(pace(12, blue(sample, hours: 2, baseline: 7)) == nil)
    #expect(pace(12, blue(sample, fresh: false)) == nil)
    #expect(pace(12, blue(sample, adaptive: false)) == nil)
}

@Test func sustainedPaceComparesAtRunoutEvenWhenBothEndEmptyAndPausesThroughQuietHours() throws {
    let beforeBreak = noon.addingTimeInterval(13.5 * 3600)
    let sample = snapshot(at: beforeBreak, used: 88)
    let forecast = blue(sample, hours: 12, baseline: 2)
    #expect(forecast.projectedBalance == 0)
    let amber = try #require(pace(12, forecast, sample: sample))
    #expect(amber.balance == 0)
    // 1:30–3 AM and 6:30–7 AM are exactly two active hours.
    #expect(amber.date == beforeBreak.addingTimeInterval(5.5 * 3600))
    #expect(amber.date < (try #require(forecast.runout)))
    #expect(pace(12, blue(sample, hours: 12, baseline: 4), sample: sample) == nil)
    let inBreak = snapshot(at: noon.addingTimeInterval(16 * 3600), used: 88)
    let late = try #require(pace(12, blue(inBreak, hours: 12), sample: inBreak))
    #expect(late.date == inBreak.fetchedAt.addingTimeInterval(4.5 * 3600))
}

@Test func sustainedPaceUsesTheLearnedQuietScheduleAndAnUnweightedTwoHourRate() throws {
    let now = noon.addingTimeInterval(9 * 3600 + 10 * 60)
    let deadline = noon.addingTimeInterval(31 * 3600)
    let sample = snapshot(at: now, used: 17)
    let quiet = QuietHours(start: 2, count: 6, learned: true) // 1–4 AM Eastern
    let readings = (0...96).map { i in
        let date = noon.addingTimeInterval(Double(i - 60) * 900)
        let spent = Double(min(i, 48)) / 8 + Double(max(0, i - 48)) / 2
        return WeeklyUsageReading(date: date, remainingPercent: 100 - spent, resetsAt: reset)
    }
    let profile = HourlyUsage(readings: readings, asOf: now, quiet: quiet)
    let hours = ActiveHours(start: sample.weeklyWindow.startedAt, deadline: deadline, profile: profile)
    let forecast = ActiveForecast(hours: hours, snapshot: sample, now: now, fresh: true, recent: 7,
                                  allowsStop: true, recentStart: now.addingTimeInterval(-3600), basis: .adaptive(2))
    let amber = try #require(pace(11, forecast, sample: sample))
    #expect(amber.perHour == 5.5)
    #expect(hours.units(from: now, to: amber.date) != hours.seconds(from: now, to: amber.date))
    let expected = ISO8601DateFormatter().date(from: "2026-12-29T15:15:27-05:00")!
    #expect(abs(amber.date.timeIntervalSince(expected)) < 1)
}

private func polls(skipping: Set<Int> = [], used: (Int) -> Double = { 40 + Double($0) / 10 }) -> SustainedUsage {
    var usage = SustainedUsage()
    for minute in -130...0 where !skipping.contains(minute) {
        usage.record(snapshot(at: noon.addingTimeInterval(Double(minute) * 60), used: used(minute)))
    }
    return usage
}

@Test func sustainedPaceRequiresTenElapsedMinutesAndClearsOnEitherLapse() throws {
    var usage = polls(skipping: [0])
    let early = snapshot(at: noon.addingTimeInterval(-1), used: 40)
    usage.record(early)
    #expect(usage.projection(through: early, forecast: blue(early)) == nil)
    let current = snapshot()
    usage.record(current)
    #expect(usage.projection(through: current, forecast: blue(current))?.perHour == 6)
    #expect(usage.projection(through: current, forecast: blue(current, hours: 0.5)) == nil)
    // Exactly nine points for the entire confirmation period.
    let threshold = polls { 31 + floor(Double($0 + 130) * 9 / 120) }
    #expect(threshold.projection(through: current, forecast: blue(current))?.perHour == 4.5)
    // Subtracting the displayed balances 99.96 and 90.96 can round just below nine.
    let decimal = polls { $0 < -80 ? 0.04 : 9.04 }
    let fractional = snapshot(used: 9.04)
    #expect(decimal.projection(through: fractional, forecast: blue(fractional)) != nil)
    // A dip to eight at minute -5 interrupts an otherwise qualifying stretch.
    let dip = polls { $0 < -125 ? 30 : $0 < -60 ? 31 : $0 < -4 ? 39 : 40 }
    #expect(dip.projection(through: current, forecast: blue(current)) == nil)
    // The two-hour use stays at ten, but the earlier one-hour burst put blue too close.
    let burst = polls { $0 < -65 ? 30 : 40 }
    let close = blue(current, hours: 2, recent: 0)
    #expect(pace(10, close) != nil)
    #expect(burst.projection(through: current, forecast: close) == nil)
}

@Test func sustainedPaceDoesNotBridgeMissingDataRefillsAccountsOrWindowChanges() {
    let current = snapshot()
    for missing in [[-130], [-120, -121, -122], [-81, -80, -79, -78, -77], [-70, -71, -72], [-7, -6]] {
        #expect(polls(skipping: Set(missing)).projection(through: current, forecast: blue(current)) == nil)
    }
    for changed in [snapshot(used: 20), snapshot(owner: "another"), snapshot(until: reset.addingTimeInterval(60))] {
        var usage = polls()
        usage.record(changed)
        #expect(usage.projection(through: changed, forecast: blue(changed)) == nil)
    }
}

@Test func sustainedPaceRestoresPollsWithoutReplacingNewerObservations() {
    let earlier = (-130 ... -1).map { minute in
        WeeklyUsageReading(date: noon.addingTimeInterval(Double(minute) * 60),
                           remainingPercent: 60 - Double(minute) / 10, resetsAt: reset)
    }
    var usage = SustainedUsage()
    let launch = snapshot(at: noon.addingTimeInterval(-60), used: 39.9)
    let current = snapshot()
    usage.record(launch)
    usage.record(current)
    usage.restore(earlier, before: snapshot(owner: "other"))
    #expect(usage.projection(through: current, forecast: blue(current)) == nil)
    usage.restore(earlier, before: launch)
    #expect(usage.projection(through: current, forecast: blue(current)) == polls().projection(through: current, forecast: blue(current)))
}

@Test @MainActor func sustainedPaceAddsOneTrackAndPreservesTheExistingForecastAndBudgets() throws {
    let suite = "SustainedPaceTests.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let now = noon.addingTimeInterval(9 * 3600)
    let current = snapshot(at: now, used: 17)
    let start = current.weeklyWindow.startedAt
    let history = WeeklyUsageHistory(readings: (0...192).map { i in
        WeeklyUsageReading(date: start.addingTimeInterval(Double(i - 192) * 900),
                           remainingPercent: 100 - Double(i) / 4, resetsAt: start)
    })
    let comparison = HistoryComparison(history: history, window: current.weeklyWindow, asOf: now)
    #expect(comparison.historicalRate != nil)
    let deadline = now.addingTimeInterval(22 * 3600)
    func model(minutes: Int) -> PaceViewModel {
        defaults.removePersistentDomain(forName: suite)
        let model = PaceViewModel(now: now, pollingEnabled: false, defaults: defaults,
                                  usageResetAlert: {}, bankedResetWarning: { _, _ in })
        for minute in (0...minutes).reversed() {
            let age = Double(minute) / 60
            let spent = min(age, 1) * 7 + max(0, age - 1) * 4
            let date = now.addingTimeInterval(-age * 3600)
            model.applyFreshSnapshot(snapshot(at: date, used: 17 - spent), now: date)
        }
        model.setManualResetAt(deadline)
        return model
    }
    func chart(_ model: PaceViewModel) -> WeeklyHistoryChart {
        WeeklyHistoryChart(history: history, snapshot: current, model: model, scale: 1, comparison: comparison)
    }
    func tracks(_ chart: WeeklyHistoryChart) -> [HistoryProjectionTrack] {
        chart.projectionTracks(in: CGRect(x: 0, y: 0, width: 400, height: 100),
                               start: start, duration: deadline.timeIntervalSince(start))
    }
    let short = model(minutes: 60)
    let regular = chart(short)
    let full = model(minutes: 135)
    let extended = chart(full)
    #expect(regular.sustained == nil)
    #expect(!regular.accessibilitySummary.contains("Sustained pace"))
    let amber = try #require(extended.sustained)
    #expect(amber.perHour == 5.5 && amber.balance == 0)
    #expect(extended.accessibilitySummary.contains("Sustained pace · 5.5% per hour · Runout"))
    #expect(extended.outcome == regular.outcome)
    #expect(extended.runoutAt == regular.runoutAt)
    #expect(extended.stopUntil == regular.stopUntil)
    #expect(extended.forecast?.projectedBalance == regular.forecast?.projectedBalance)
    #expect(extended.forecast?.projectedRate == regular.forecast?.projectedRate)
    #expect(extended.forecast?.nextHourBudget == regular.forecast?.nextHourBudget)
    #expect(extended.outlook?.projected == regular.outlook?.projected)
    #expect(extended.hourlyRates?.recentPerHour == 7)
    #expect(full.projectedRunoutAt == short.projectedRunoutAt)
    #expect(full.stoppageEndsAt == short.stoppageEndsAt)
    let added = tracks(extended)
    let original = tracks(regular)
    #expect(added.count == 2 && original.count == 1)
    #expect(added[1].projection == original[0].projection)
    #expect(added[1].pathPoints == original[0].pathPoints)
    let track = added[0]
    #expect(track.origin == original[0].origin)
    #expect(track.endpoint.y == 100)
    #expect(track.waypoints.count == 2)
    #expect(track.waypoints[0].y == track.waypoints[1].y)
    #expect(track.waypoints[0].x < track.waypoints[1].x)
    #expect(HistoryProjectionTrack.hovered(at: track.endpoint, tracks: added, scale: 1) == [track.projection])
    #expect(track.projection.description(at: now) == "Sustained pace · 5.5% per hour · Runout \(amber.date.paceTimestamp)")
    full.setPlannedIdleHours(6)
    let shorter = try #require(chart(full).sustained)
    #expect(shorter.date == deadline.addingTimeInterval(-6 * 3600))
    #expect(shorter.balance == 83 - 5.5 * (16 - 3.5))
    full.updateClock(at: now.addingTimeInterval(121))
    #expect(chart(full).sustained == nil)
}
