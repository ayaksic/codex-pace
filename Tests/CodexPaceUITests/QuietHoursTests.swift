import Foundation
import Testing
import CodexPaceCore
@testable import CodexPaceUI

private func instant(_ timestamp: String) -> Date {
    ISO8601DateFormatter().date(from: timestamp)!
}

private func routine(_ days: Int, quiet: (Int, Int) -> Bool) -> HourlyUsage {
    let now = instant("2026-12-12T00:00:00-05:00")
    var readings = [WeeklyUsageReading]()
    var balance = 100.0
    for age in (1...days).reversed() {
        let start = now.addingTimeInterval(-Double(age) * 86400)
        let daysToReset = (age - 1) % 7 + 1
        if daysToReset == 7 { balance = 100 }
        let reset = start.addingTimeInterval(Double(daysToReset) * 86400)
        for i in 0..<96 {
            readings.append(WeeklyUsageReading(date: start.addingTimeInterval(Double(i) * 900),
                remainingPercent: balance, resetsAt: reset))
            if !quiet(age, i / 2) { balance -= 0.125 }
        }
    }
    readings.append(WeeklyUsageReading(date: now, remainingPercent: balance, resetsAt: now))
    return HourlyUsage(readings: readings, asOf: now)
}

@Test func adaptiveLearnsHalfHoursAndLeavesFixedModeAlone() {
    let profile = routine(5) { age, slot in (11..<17).contains(slot) && age != 1 }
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
    let profile = routine(28) { age, slot in
        age > 14 ? (6..<15).contains(slot) : slot >= 45 || slot < 10
    }
    #expect(profile.quiet.label == "10:30 PM–5 AM Eastern")
    let spring = profile.quiet.intervals(from: instant("2026-03-07T21:00:00-05:00"),
                                         to: instant("2026-03-08T07:00:00-04:00"))
    let fall = profile.quiet.intervals(from: instant("2026-10-31T21:00:00-04:00"),
                                       to: instant("2026-11-01T07:00:00-05:00"))
    #expect(spring.map(\.duration) == [5.5 * 3600])
    #expect(fall.map(\.duration) == [7.5 * 3600])
}

@Test func gapsAndFlatBalancesDoNotTeachQuietHours() {
    #expect(routine(4) { _, slot in slot < 10 }.quiet == .fixed)
    #expect(routine(7) { _, _ in true }.quiet == .fixed)
    #expect(routine(7) { _, _ in false }.quiet.count == 0)
    #expect(routine(7) { _, slot in slot < 26 }.quiet.count == 20)
    let now = instant("2026-12-12T00:00:00-05:00")
    let readings = (1...7).reversed().flatMap { age in
        [0, 900, 1800, 14400].map { offset in
            WeeklyUsageReading(date: now.addingTimeInterval(Double(offset - age * 86400)),
                               remainingPercent: offset == 0 ? 90 : 89, resetsAt: now)
        }
    }
    #expect(HourlyUsage(readings: readings, asOf: now).quiet == .fixed)
}
