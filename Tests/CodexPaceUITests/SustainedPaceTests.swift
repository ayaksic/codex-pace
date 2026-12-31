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
    let sample = snapshot(used: 88)
    let amber = try #require(pace(11, blue(sample), sample: sample))
    #expect(amber.balance == 0)
    let track = HistoryProjection(kind: .sustained(amber), date: amber.date)
    let rate = HourlyRateLabel.sustained(amber, fontSize: size)
    let hover = track.hoverText(at: noon, scale: scale)
    let title = "Tapering from 5.5%"
    let plain = Text(verbatim: title + " · Runout " + amber.date.paceTimestamp)
    #expect(track.description(at: noon) == title + " per hour · Runout " + amber.date.paceTimestamp)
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

private func blue(_ sample: PaceSnapshot, hours: Double = 6, baseline: Double? = 1,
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
    // At exactly five points of steady-pace separation the trigger still fires,
    // even though the tapered endpoint is less than five points below blue.
    let expectedUse = 2 * 2.0 + (4.5 - 2) / log(2.0)
    #expect(abs(exact.balance - (60 - expectedUse)) < 1e-9)
    #expect(56 - exact.balance < 5)
    #expect(exact.date == noon.addingTimeInterval(7200))
    #expect(pace(8.99, blue(sample)) == nil)
    #expect(pace(9, blue(sample, hours: 2, baseline: 2.01)) == nil)
    #expect(pace(12, blue(sample, hours: 2, baseline: 7)) == nil)
    #expect(pace(12, blue(sample, fresh: false)) == nil)
    #expect(pace(12, blue(sample, adaptive: false)) == nil)
}

@Test func sustainedPaceHalvesExcessEveryTwoActiveHoursWithoutBlendingInRecent() throws {
    let sample = snapshot()
    let first = try #require(pace(12, blue(sample, hours: 2, baseline: 1)))
    let second = try #require(pace(12, blue(sample, hours: 4, baseline: 1)))
    let third = try #require(pace(12, blue(sample, hours: 6, baseline: 1, recent: 7)))
    let excess = 60 - first.balance - 2
    #expect(abs(excess - 5 / log(2.0)) < 1e-9)
    #expect(abs(first.balance - second.balance - 2 - excess / 2) < 1e-9)
    #expect(abs(second.balance - third.balance - 2 - excess / 4) < 1e-9)
    #expect(third == pace(12, blue(sample, hours: 6, baseline: 1, recent: 0)))
}

@Test func sustainedPaceComparesAtRunoutEvenWhenBothEndEmptyAndPausesThroughQuietHours() throws {
    let beforeBreak = noon.addingTimeInterval(13.5 * 3600)
    let sample = snapshot(at: beforeBreak, used: 88)
    let forecast = blue(sample, hours: 12, baseline: 2)
    #expect(forecast.projectedBalance == 0)
    let amber = try #require(pace(12, forecast, sample: sample))
    #expect(amber.balance == 0)
    // The steady comparison reaches zero at 7 AM. Solve 2h + 8(1 − 2^(-h/2))/ln(2) = 12
    // for active hours, then add the 3–6:30 AM break.
    let active = forecast.hours.seconds(from: beforeBreak, to: amber.date) / 3600
    #expect(abs(2 * active + 8 * (1 - exp2(-active / 2)) / log(2.0) - 12) < 0.00001)
    #expect(amber.date > beforeBreak.addingTimeInterval(5.5 * 3600))
    #expect(amber.waypoints.allSatisfy { $0.balance > 0 && $0.date < amber.date })
    #expect(amber.date < (try #require(forecast.runout)))
    #expect(pace(12, blue(sample, hours: 12, baseline: 4), sample: sample) == nil)
    let inBreak = snapshot(at: noon.addingTimeInterval(16 * 3600), used: 88)
    let late = try #require(pace(12, blue(inBreak, hours: 12), sample: inBreak))
    let opening = snapshot(at: noon.addingTimeInterval(18.5 * 3600), used: 88)
    let afterBreak = try #require(pace(12, blue(opening, hours: 12), sample: opening))
    #expect(late.date == afterBreak.date)
    #expect(late.waypoints.first == .init(date: opening.fetchedAt, balance: 12))
}

@Test func sustainedPaceStopsAtTheFirstZeroEvenOnASampleOrQuietBoundary() throws {
    // At a starting rate of 9 and a normal rate of 1, this balance lasts
    // exactly 45 active minutes. The second case reaches zero just as quiet hours begin.
    let remaining = 0.75 + 16 * (1 - exp2(-0.75 / 2)) / log(2.0)
    for minute in [10, 15] {
        let start = noon.addingTimeInterval(14 * 3600 + Double(minute * 60))
        let sample = snapshot(at: start, used: 100 - remaining)
        let amber = try #require(pace(18, blue(sample, hours: 8), sample: sample))
        #expect(amber.balance == 0)
        #expect(abs(amber.date.timeIntervalSince(start) - 2700) <= 0.001)
        #expect(amber.waypoints.map(\.date) == [start.addingTimeInterval(900), start.addingTimeInterval(1800)])
    }
}

@Test @MainActor func sustainedPaceKeepsTheSteadyProjectionWithoutHistoricalRates() throws {
    let sample = snapshot(at: noon.addingTimeInterval(13.5 * 3600), used: 88)
    let limited = blue(sample, hours: 12, baseline: nil, recent: 2)
    let amber = try #require(pace(12, limited, sample: sample))
    #expect(!amber.isTapered)
    #expect(amber.date == sample.fetchedAt.addingTimeInterval(5.5 * 3600))
    #expect(amber.balance == 0)
    #expect(amber.waypoints.map(\.balance) == [3, 3])
    #expect(HourlyRateLabel.sustained(amber, fontSize: 11).spokenText == "Sustained pace · 6% per hour")
    #expect(pace(12, blue(sample, hours: 12, baseline: nil, recent: 0), sample: sample) == nil)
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
    #expect(amber.date == deadline)
    #expect(amber.balance > 0)
    // Independently approximate the integrated blend with one-minute midpoints.
    var expected = 83.0
    var activeMinutes = 0
    for t in stride(from: now, to: deadline, by: 60) {
        let next = t.addingTimeInterval(60)
        guard hours.seconds(from: t, to: next) > 0 else { continue }
        let normal = 2 * hours.units(from: t, to: next) / 60
        let share = exp2(-(Double(activeMinutes) + 0.5) / 120)
        expected -= (share * 5.5 + (1 - share) * normal) / 60
        activeMinutes += 1
    }
    #expect(abs(amber.balance - expected) < 0.0001)
    let pause = try #require(hours.breaks.first { $0.start > now })
    let edges = amber.waypoints.filter { pause.start <= $0.date && $0.date <= pause.end }
    #expect(edges.map(\.date) == [pause.start, pause.end])
    #expect(edges.first?.balance == edges.last?.balance)
}

private func polls(skipping: Set<Int> = [], used: (Int) -> Double = { 40 + Double($0) / 10 }) -> SustainedUsage {
    var usage = SustainedUsage()
    for minute in -130...0 where !skipping.contains(minute) {
        usage.record(snapshot(at: noon.addingTimeInterval(Double(minute) * 60), used: used(minute)))
    }
    return usage
}

@Test(arguments: [120.0, 121.0, 150.0, 150.01, 180.0])
func sustainedPaceAllowsOneDelayedRefresh(gap: TimeInterval) {
    let current = snapshot()
    var usage = polls(skipping: [-3, -2, -1, 0])
    usage.record(snapshot(at: noon.addingTimeInterval(-gap), used: 39.7))
    usage.record(current)
    let amber = usage.projection(through: current, forecast: blue(current))
    #expect((amber != nil) == (gap <= 150))
}

@Test(arguments: [120.0, 121.0])
func sustainedPaceKeepsHistoricalBoundaryFreshness(age: TimeInterval) {
    var usage = SustainedUsage()
    usage.record(snapshot(at: noon.addingTimeInterval(-130 * 60 - age), used: 27))
    for minute in -129...0 {
        usage.record(snapshot(at: noon.addingTimeInterval(Double(minute) * 60), used: 40 + Double(minute) / 10))
    }
    let current = snapshot()
    let amber = usage.projection(through: current, forecast: blue(current))
    #expect((amber != nil) == (age <= 120))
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

@Test(arguments: [-61.0, -60.0, -4.0, 4.0, 60.0, 60.01])
func sustainedPaceToleratesResetJitterInLiveAndRestoredPolls(offset: TimeInterval) {
    let current = snapshot()
    let forecast = blue(current)
    let reference = polls().projection(through: current, forecast: forecast)
    #expect(reference != nil)
    let expected = abs(offset) <= 60 ? reference : nil
    var live = SustainedUsage()
    var earlier: [WeeklyUsageReading] = []
    for minute in -130 ... -1 {
        let date = noon.addingTimeInterval(Double(minute) * 60)
        let used = 40 + Double(minute) / 10
        // A single correction at the two-hour boundary exercises both retention and lookup.
        let end = minute == -120 ? reset.addingTimeInterval(offset) : reset
        live.record(snapshot(at: date, used: used, until: end))
        earlier.append(WeeklyUsageReading(date: date, remainingPercent: 100 - used, resetsAt: end))
    }
    live.record(current)
    var restored = SustainedUsage()
    restored.record(current)
    restored.restore(earlier, before: current)
    #expect(live.projection(through: current, forecast: forecast) == expected)
    #expect(restored.projection(through: current, forecast: forecast) == expected)
}

@Test func sustainedPaceDoesNotBridgeMissingDataRefillsAccountsOrWindowChanges() {
    let current = snapshot()
    for missing in [[-130], [-120, -121, -122], [-81, -80, -79, -78, -77], [-70, -71, -72], [-7, -6]] {
        #expect(polls(skipping: Set(missing)).projection(through: current, forecast: blue(current)) == nil)
    }
    for changed in [snapshot(used: 20, until: reset.addingTimeInterval(4)), snapshot(owner: "another"),
                    snapshot(until: reset.addingTimeInterval(61))] {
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
    #expect(!regular.accessibilitySummary.contains("Tapering from"))
    let amber = try #require(extended.sustained)
    #expect(amber.isTapered && amber.perHour == 5.5)
    #expect(amber.date == deadline)
    func remaining(after activeHours: Double) -> Double {
        83 - activeHours - 4.5 * 2 * (1 - exp2(-activeHours / 2)) / log(2.0)
    }
    #expect(abs(amber.balance - remaining(after: 18.5)) < 1e-9)
    #expect(extended.accessibilitySummary.contains("Tapering from 5.5% per hour · ≈51.5% left"))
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
    #expect(track.endpoint.x == 400)
    #expect(abs(track.endpoint.y - (100 - amber.balance)) < 1e-9)
    #expect(track.waypoints.count == amber.waypoints.count)
    let pause = try #require(zip(track.waypoints, track.waypoints.dropFirst()).first { $0.y == $1.y })
    #expect(abs(pause.0.y - (100 - remaining(after: 6))) < 1e-9)
    #expect(abs((pause.1.x - pause.0.x) / 400 * deadline.timeIntervalSince(start) - 3.5 * 3600) < 1e-6)
    let early = try #require(track.waypoints.first)
    #expect(abs(early.y - (100 - remaining(after: 0.25))) < 1e-9)
    #expect(HistoryProjectionTrack.hovered(at: pause.0, tracks: added, scale: 1) == [track.projection])
    #expect(HistoryProjectionTrack.hovered(at: track.endpoint, tracks: added, scale: 1) == [track.projection])
    #expect(track.projection.description(at: now) == "Tapering from 5.5% per hour · ≈51.5% left \(amber.date.paceTimestamp)")
    full.setPlannedIdleHours(6)
    let shorter = try #require(chart(full).sustained)
    #expect(shorter.date == deadline.addingTimeInterval(-6 * 3600))
    #expect(abs(shorter.balance - remaining(after: 12.5)) < 1e-9)
    full.updateClock(at: now.addingTimeInterval(121))
    #expect(chart(full).sustained == nil)
}

@Test(arguments: [false, true]) @MainActor
func historyLegendAlignsRunouts(showPause: Bool) throws {
    let suite = "Legend.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let sample = snapshot(used: 88)
    let model = PaceViewModel(snapshot: snapshot(at: noon - 3500, used: 82),
                              now: noon, pollingEnabled: false, defaults: defaults)
    model.applyFreshSnapshot(sample, now: noon)
    let chart = WeeklyHistoryChart(history: nil, snapshot: sample, model: model, scale: 1,
                                   stopUntil: showPause ? noon + 4500 : nil)
    try #require(chart.runoutAt != nil)
    let amber = try #require(pace(11, blue(sample), sample: sample))
    let view = VStack(spacing: PaceMenuLayout.pairGap) {
        chart.legend(sustained: amber)
    }
    .font(.system(size: PaceMenuLayout.historyLabelSize))
    .frame(width: 440)
    .environment(\.colorScheme, .dark)
    .background(Color(white: 0.15))
    let renderer = ImageRenderer(content: view)
    renderer.scale = 3
    let bitmap = NSBitmapImageRep(cgImage: try #require(renderer.cgImage))
    if let directory = ProcessInfo.processInfo.environment["CODEX_PACE_RESIZE_RENDER_DIRECTORY"] {
        try bitmap.representation(using: .png, properties: [:])?.write(to:
            URL(fileURLWithPath: directory).appendingPathComponent("legend-\(showPause).png"))
    }
    #expect(bitmap.pixelsHigh <= 3 * 34)
    for top in [0, bitmap.pixelsHigh / 2] {
        let right = try (0..<bitmap.pixelsWide).reversed().first { x in
            try (top..<(top + bitmap.pixelsHigh / 2)).contains { y in
                let c = try #require(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB))
                return c.redComponent - c.blueComponent > 0.5
            }
        }
        #expect(try #require(right) >= bitmap.pixelsWide - 6)
    }
}
