import CodexPaceCore
import Foundation

struct RecentUsage: Codable {
    private static let lookback: TimeInterval = 60 * 60
    private static let minimumSpan: TimeInterval = 15 * 60

    private struct Reading: Codable {
        let date: Date
        let usedPercent: Double
    }

    var guidance: PaceGuidanceHistory?

    private let accountID: String?
    private var resetsAt: Date
    private var readings: [Reading]

    init(_ snapshot: PaceSnapshot) {
        accountID = snapshot.accountID
        resetsAt = snapshot.weeklyWindow.resetsAt
        readings = [Reading(date: snapshot.fetchedAt, usedPercent: snapshot.weeklyWindow.usedPercent)]
    }

    mutating func record(_ snapshot: PaceSnapshot) {
        let window = snapshot.weeklyWindow
        guard let latest = readings.last,
              accountID == snapshot.accountID,
              abs(resetsAt.timeIntervalSince(window.resetsAt)) <= 1,
              latest.usedPercent <= window.usedPercent,
              latest.date >= window.startedAt,
              latest.date <= snapshot.fetchedAt else {
            self = RecentUsage(snapshot)
            return
        }

        let cutoff = snapshot.fetchedAt.addingTimeInterval(-Self.lookback)
        readings.removeAll { $0.date < cutoff || $0.date < window.startedAt || $0.date == snapshot.fetchedAt }
        readings.append(Reading(date: snapshot.fetchedAt, usedPercent: window.usedPercent))
        resetsAt = window.resetsAt
    }

    var weeklyReadings: [WeeklyUsageReading] {
        readings.map {
            WeeklyUsageReading(date: $0.date, remainingPercent: 100 - $0.usedPercent, resetsAt: resetsAt)
        }
    }

    var observationStart: Date? { readings.first?.date }

    var percentUsedPerSecond: Double? {
        guard let first = readings.first, let latest = readings.last,
              (0...100).contains(first.usedPercent), (0...100).contains(latest.usedPercent) else { return nil }
        let span = latest.date.timeIntervalSince(first.date)
        guard (Self.minimumSpan...Self.lookback).contains(span) else { return nil }
        return (latest.usedPercent - first.usedPercent) / span
    }

    func including(_ peers: [WeeklyUsageReading], through snapshot: PaceSnapshot) -> Self {
        guard accountID == snapshot.accountID, let start = observationStart else { return self }
        let candidates = peers.filter {
            $0.date < start && $0.date >= snapshot.fetchedAt.addingTimeInterval(-Self.lookback) &&
            $0.date >= snapshot.weeklyWindow.startedAt && $0.matches(window: snapshot.weeklyWindow)
        }
        var result = self
        for point in candidates.reversed() {
            guard let first = result.readings.first, 100 - point.remainingPercent <= first.usedPercent else { break }
            result.readings.insert(Reading(date: point.date, usedPercent: 100 - point.remainingPercent), at: 0)
        }
        return result
    }
}
