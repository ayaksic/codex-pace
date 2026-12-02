import CodexPaceCore
import Foundation

struct RecentUsage: Codable {
    private static let lookback: TimeInterval = 60 * 60
    private static let minimumSpan: TimeInterval = 15 * 60

    private struct Reading: Codable {
        let date: Date
        let usedPercent: Double
    }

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

    struct Measurement {
        let span: TimeInterval
        let percentUsedPerSecond: Double
    }

    var measurement: Measurement? {
        guard let first = readings.first, let latest = readings.last,
              (0...100).contains(first.usedPercent), (0...100).contains(latest.usedPercent) else { return nil }
        let span = latest.date.timeIntervalSince(first.date)
        guard (Self.minimumSpan...Self.lookback).contains(span) else { return nil }
        return Measurement(span: span, percentUsedPerSecond: (latest.usedPercent - first.usedPercent) / span)
    }
}
