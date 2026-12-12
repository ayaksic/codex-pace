import CodexPaceCore
@testable import CodexPaceUI
import Foundation
import Testing

private let anchor = ISO8601DateFormatter().date(from: "2026-12-12T23:21:21Z")!
private let window = UsageWindow(usedPercent: 24, durationMinutes: 10080, resetsAt: anchor.addingTimeInterval(539068))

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
    #expect(comparison.ghost(at: anchor) == 64)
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
