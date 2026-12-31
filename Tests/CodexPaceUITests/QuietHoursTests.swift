import Foundation
import Testing
import CodexPaceCore
@testable import CodexPaceUI

private func instant(_ timestamp: String) -> Date {
    ISO8601DateFormatter().date(from: timestamp)!
}

private let midnight = instant("2026-12-12T00:00:00-05:00")

private func routine(_ days: Int, quiet: (Int, Int) -> Bool) -> WorkloadHistory {
    var hours = [WorkloadHour]()
    for age in (1...days).reversed() {
        for hour in 0..<24 where !quiet(age, hour) {
            let date = midnight.addingTimeInterval(Double(hour - age * 24) * 3600)
            hours.append(WorkloadHour(date: date, updates: 1, fresh: 1, cached: 0,
                                      output: 0, reasoning: 0, exhausted: 1))
        }
    }
    return WorkloadHistory(hours: hours, asOf: midnight)
}

@Test func tokenActivityDrivesHistoryEvenWithNoAllowanceLeft() {
    let workload = routine(14) { age, hour in (3..<6).contains(hour) && age > 5 || hour == 6 && age > 7 }
    let window = UsageWindow(usedPercent: 100, durationMinutes: 10080, resetsAt: midnight)
    let history = WeeklyUsageHistory(readings: [.init(date: midnight, remainingPercent: 0, resetsAt: midnight)])
    let comparison = HistoryComparison(history: history, window: window, asOf: midnight, workload: workload)
    #expect(comparison.profile.quiet.label == "3 AM–6 AM Eastern")
    #expect(comparison.profile.quiet.learned)
    #expect(comparison.historicalRate == nil)
    #expect(HistoryComparison(history: history, window: window, asOf: midnight).profile.quiet == .fixed)
    let partial = WorkloadHistory(hours: workload.hours, partial: true, asOf: midnight)
    #expect(QuietHours.learn(partial, asOf: midnight) == .fixed)
}

@Test func halfHourScheduleAndFixedModeStayIndependent() {
    let profile = HourlyUsage(readings: [], asOf: midnight, quiet: QuietHours(start: 11, count: 6, learned: true))
    #expect(profile.quiet.label == "5:30 AM–8:30 AM Eastern")
    let start = instant("2026-12-12T04:00:00-05:00")
    let end = start.addingTimeInterval(4 * 3600)
    let hours = ActiveHours(start: start, deadline: end, profile: profile)
    #expect(hours.duration > 0)
    #expect(hours.seconds(from: start, to: end) == 5400)
    #expect(hours.units(from: start.addingTimeInterval(5400), to: end) == 0)
    #expect(ActiveHours(start: start, deadline: end).duration == 5400)
    #expect(ActiveHours(start: start, deadline: end).breaks.first?.start == start)
    #expect(hours.breaks.first?.start == start.addingTimeInterval(5400))
}

@Test func routineAgesOutAndCanCrossMidnight() {
    let workload = routine(28) { age, hour in
        age > 14 ? (3..<7).contains(hour) : hour >= 22 || hour < 5
    }
    let learned = QuietHours.learn(workload, asOf: midnight)
    #expect(learned.label == "10 PM–5 AM Eastern")
    let profile = HourlyUsage(readings: [], asOf: midnight, quiet: QuietHours(start: 45, count: 13, learned: true))
    #expect(profile.quiet.label == "10:30 PM–5 AM Eastern")
    let spring = profile.quiet.intervals(from: instant("2026-03-07T21:00:00-05:00"),
                                         to: instant("2026-03-08T07:00:00-04:00"))
    let fall = profile.quiet.intervals(from: instant("2026-10-31T21:00:00-04:00"),
                                       to: instant("2026-11-01T07:00:00-05:00"))
    #expect(spring.map(\.duration) == [5.5 * 3600])
    #expect(fall.map(\.duration) == [7.5 * 3600])
}

@Test func gapsAndFlatBalancesDoNotTeachQuietHours() {
    #expect(QuietHours.learn(routine(4) { _, hour in hour < 5 }, asOf: midnight) == .fixed)
    #expect(QuietHours.learn(routine(7) { _, _ in true }, asOf: midnight) == .fixed)
    #expect(QuietHours.learn(routine(7) { _, _ in false }, asOf: midnight).count == 0)
    #expect(QuietHours.learn(routine(7) { _, hour in hour < 13 }, asOf: midnight).count == 20)
    let now = instant("2026-12-12T00:00:00-05:00")
    let readings = (1...7).reversed().flatMap { age in
        [0, 900, 1800, 14400].map { offset in
            WeeklyUsageReading(date: now.addingTimeInterval(Double(offset - age * 86400)),
                               remainingPercent: offset == 0 ? 90 : 89, resetsAt: now)
        }
    }
    #expect(HourlyUsage(readings: readings, asOf: now).quiet == .fixed)
}

@Test func repeatedActivityAndMissingDatesCannotCreateExtraVotes() {
    let workload = routine(5) { age, hour in (1..<4).contains(hour) && age > 2 }
    let duplicate = workload.hours.filter { UsagePatterns.eastern.component(.hour, from: $0.date) == 2 }
    let repeated = WorkloadHistory(hours: workload.hours + duplicate + duplicate, asOf: midnight)
    #expect(QuietHours.learn(repeated, asOf: midnight).label == "1 AM–4 AM Eastern")
    let short = routine(4) { _, hour in (1..<4).contains(hour) }
    let sparse = WorkloadHistory(hours: short.hours + short.hours, asOf: midnight)
    #expect(QuietHours.learn(sparse, asOf: midnight) == .fixed)
    let notYetComplete = midnight.addingTimeInterval(-1)
    let lastHour = routine(5) { _, hour in hour >= 22 }
    #expect(QuietHours.learn(lastHour, asOf: notYetComplete) == .fixed)
    #expect(QuietHours.learn(lastHour, asOf: midnight).label == "10 PM–12 AM Eastern")
}

@Test func weekdayWindowsDriveTheClockAndUseTheOverallScheduleForSparseDays() {
    // The fixture ends Saturday at midnight. Five Mondays, only four Tuesdays.
    let workload = routine(35) { age, hour in
        if age == 32 { return true }
        return age % 7 == 5 ? (1..<8).contains(hour) : (3..<6).contains(hour)
    }
    let quiet = QuietHours.learn(workload, asOf: midnight)
    #expect(quiet.weekdays.count == 7)
    let monday = instant("2026-12-14T00:00:00-05:00")
    let tuesday = monday.addingTimeInterval(86400)
    #expect(quiet.window(at: monday).label == "1 AM–8 AM Eastern")
    #expect(quiet.window(at: tuesday).label == "3 AM–6 AM Eastern")
    #expect(quiet.label.contains("Tue  3 AM–6 AM Eastern (overall)"))
    let hours = ActiveHours(start: monday, deadline: tuesday.addingTimeInterval(86400),
                            profile: HourlyUsage(readings: [], asOf: midnight, quiet: quiet))
    #expect(hours.breaks.map(\.duration) == [25200, 10800])
    #expect(hours.duration == 38 * 3600)
    #expect(hours.units(from: monday, to: monday.addingTimeInterval(7200)) == 3600)
    #expect(hours.units(from: tuesday, to: tuesday.addingTimeInterval(7200)) == 7200)
    #expect(hours.advancing(monday, by: 7200) == monday.addingTimeInterval(9 * 3600))
}

@Test func weekdayVotesHalveEveryWeek() {
    // The pooled votes split evenly. The newest Monday outweighs the four
    // older Mondays combined (1 versus 0.5 + 0.25 + 0.125 + 0.0625).
    let workload = routine(35) { age, hour in
        age <= 7 && (3..<7).contains(hour)
    }
    let quiet = QuietHours.learn(workload, asOf: midnight)
    let monday = instant("2026-12-14T00:00:00-05:00")
    #expect(quiet.window(at: monday).label == "3 AM–7 AM Eastern")
}

@Test func recentWeekdaysOutweighOlderWeeksAndIgnoreExpiredHistory() {
    let workload = routine(98) { age, hour in
        age <= 28 ? (4..<7).contains(hour) : (10..<14).contains(hour)
    }
    let quiet = QuietHours.learn(workload, asOf: midnight)
    #expect(quiet.weekdays.count == 7)
    #expect(quiet.weekdays.allSatisfy { $0.dates == 13 && $0.specific && $0.window.label == "4 AM–7 AM Eastern" })
}

@Test func noWeekdayEvidenceKeepsTheFixedScheduleWhenWorkloadIsPartial() {
    let workload = routine(70) { _, hour in hour < 5 }
    let partial = WorkloadHistory(hours: workload.hours, partial: true, asOf: midnight)
    #expect(QuietHours.learn(partial, asOf: midnight) == .fixed)
}

@Test func lightBackgroundWorkDoesNotEraseQuietHours() {
    let hours = routine(14) { _, _ in false }.hours.map { hour in
        let h = UsagePatterns.eastern.component(.hour, from: hour.date)
        let volume = (2..<5).contains(h) ? 24 : h == 5 ? 25 : 100
        return WorkloadHour(date: hour.date, updates: 1, fresh: volume - 10, cached: 5000,
                            output: 10, reasoning: 5, exhausted: 0)
    }
    let workload = WorkloadHistory(hours: hours, asOf: midnight)
    #expect(QuietHours.learn(workload, asOf: midnight).label == "2 AM–5 AM Eastern")
}

@Test func sustainedUseEndsOnlyTheObservedQuietPeriod() {
    let start = midnight.addingTimeInterval(6 * 3600)
    let now = start.addingTimeInterval(1800)
    let deadline = start.addingTimeInterval(30 * 3600)
    let schedule = QuietHours(start: 12, count: 10, learned: true)
    func plan(_ balances: [Double], quiet: QuietHours = schedule) -> ActiveHours {
        let readings = balances.enumerated().map { index, balance in
            WeeklyUsageReading(date: start.addingTimeInterval(Double(index) * 300),
                               remainingPercent: balance, resetsAt: deadline)
        }
        let profile = HourlyUsage(readings: readings, asOf: now, quiet: quiet)
        return ActiveHours(start: start, deadline: deadline, profile: profile)
    }

    let active = plan([50, 49, 49, 48, 48, 48, 48])
    #expect(active.breaks.map(\.duration) == [900, 18000])
    #expect(active.seconds(from: now, to: now + 3600) == 3600)
    #expect(active.units(from: now, to: now + 3600) > 0)
    #expect(plan([50, 42, 42, 42]).breaks.first?.duration == 18000)
    #expect(plan([50, 49, 48, 48]).breaks.first?.duration == 18000)
    #expect(plan([50, 49, 49, 48], quiet: .fixed).breaks.first?.duration == 1800)
}
