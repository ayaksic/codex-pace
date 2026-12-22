import CodexPaceCore
@testable import CodexPaceUI
import Foundation
import Testing

private func instant(_ value: String) -> Date {
    ISO8601DateFormatter().date(from: value)!
}

@Test func easternHoursClipAtBothEndsAndSurviveDST() {
    for day in ["2026-03-08", "2026-11-01"] {
        let offset = day.contains("03-08") ? "-04:00" : "-05:00"
        let start = instant(day + "T03:00:00" + offset)
        let end = start.addingTimeInterval(12600)
        let hours = ActiveHours(start: start.addingTimeInterval(-3600), deadline: end.addingTimeInterval(3600))
        #expect(hours.breaks == [DateInterval(start: start, end: end)])
        #expect(hours.percent(at: start) == 50)
        #expect(hours.percent(at: end) == 50)
        #expect(hours.advancing(hours.start, by: 3600) == start)
        #expect(hours.advancing(start.addingTimeInterval(600), by: 60) == end.addingTimeInterval(60))
        #expect(ActiveHours(start: start.addingTimeInterval(1), deadline: end.addingTimeInterval(-1)).duration == 0)
    }
}

@Test @MainActor func adaptiveHistoryIsLocalAndSkipsSixNights() throws {
    let suite = "ActiveHoursTests.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let now = instant("2026-12-12T18:21:21-05:00")
    let reset = instant("2026-12-19T00:05:49-05:00")
    let model = PaceViewModel(now: now, pollingEnabled: false, defaults: defaults)
    for (date, used) in [(now.addingTimeInterval(-3600), 22.9932), (now, 24.0)] {
        let window = UsageWindow(usedPercent: used, durationMinutes: 10080, resetsAt: reset)
        model.applyFreshSnapshot(PaceSnapshot(weeklyWindow: window, fetchedAt: date), now: date)
    }
    let original = model.projectedRunoutAt
    #expect(model.historyForecast(using: nil) == nil)
    let comparison = HistoryComparison(history: adaptiveFixture(before: now, reset: reset),
                                       window: try #require(model.snapshot).weeklyWindow, asOf: now)
    let active = try #require(model.historyForecast(using: comparison))
    #expect(active.hours.breaks.count == 7)
    #expect(active.hours.duration == 143.5 * 3600)
    #expect(active.remaining == reset.timeIntervalSince(now) - 21 * 3600)
    let rates = try #require(active.rates)
    #expect(abs(rates.remainingPerHour - 0.5903) < 0.0001)
    #expect(active.help.contains("42%"))
    let runout = try #require(active.runout)
    let baseline = try #require(original)
    #expect(abs(runout.timeIntervalSince(baseline) - 14 * 3600) < 0.001)
    let stop = try #require(active.stop)
    #expect(abs(active.hours.percent(at: stop) - 76) < 0.0001)
    #expect(model.projectedRunoutAt == original)
    #expect(model.weeklyResetTarget?.date == reset)
    model.setPlannedIdleHours(19)
    let clipped = try #require(model.historyForecast(using: comparison))
    #expect(clipped.hours.deadline == reset.addingTimeInterval(-19 * 3600))
    #expect(clipped.remaining == instant("2026-12-18T03:00:00-05:00").timeIntervalSince(now) - 5 * 12600)
}

@Test func hoverFollowsFlatRunoutSegments() {
    let track = HistoryProjectionTrack(projection: .init(kind: .runout, date: .distantFuture),
        origin: .zero, endpoint: CGPoint(x: 100, y: 100),
        waypoints: [CGPoint(x: 20, y: 60), CGPoint(x: 70, y: 60)])
    #expect(HistoryProjectionTrack.hovered(at: CGPoint(x: 35, y: 60), tracks: [track], scale: 1) == [track.projection])
    #expect(HistoryProjectionTrack.hovered(at: CGPoint(x: 35, y: 35), tracks: [track], scale: 1).isEmpty)
}

func adaptiveFixture(before date: Date, reset: Date, rate: Double = 1) -> WeeklyUsageHistory {
    let start = date.addingTimeInterval(-12 * 3600)
    let readings = (0...44).map { i in
        WeeklyUsageReading(date: start.addingTimeInterval(Double(i) * 900),
                           remainingPercent: 100 - rate * Double(i) / 4, resetsAt: reset)
    }
    return WeeklyUsageHistory(readings: readings)
}
