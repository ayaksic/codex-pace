import Foundation
import Testing
import CodexPaceCore
@testable import CodexPaceUI

@Test func workloadCountsRepeatedEasternHourOnceAndKeepsOlderDays() throws {
    let end = try Date.ISO8601FormatStyle().parse("2026-11-02T12:00:00Z")
    let hours = try ["2026-07-01T05:00:00Z","2026-09-01T05:00:00Z","2026-11-01T05:00:00Z","2026-11-01T06:00:00Z"].map {
        WorkloadHour(date: try Date.ISO8601FormatStyle().parse($0), updates: 3, fresh: 10,
                     cached: 5, output: 7, reasoning: 2, exhausted: 2)
    }
    let summary = WorkloadSummary(WorkloadHistory(hours: hours, asOf: end))
    #expect(summary.days.count == 3)
    #expect(summary.recent.count == 3)
    #expect(summary.counts[1] == 2 && summary.counts[2] == 0)
    #expect(summary.days.first?.exhausted == 4 && summary.days.first?.tokens == 44)
}
