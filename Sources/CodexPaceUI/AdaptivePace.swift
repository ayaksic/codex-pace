import Foundation

public enum HistoryPaceMode: String, CaseIterable, Sendable {
    case adaptive, all, active

    var title: String {
        switch self {
        case .all: "All hours"
        case .active: "Active hours"
        case .adaptive: "Adaptive"
        }
    }

    var next: Self {
        switch self {
        case .all: .active
        case .active: .adaptive
        case .adaptive: .all
        }
    }
}

/// Relative demand, independent of the current allowance and burn rate.
struct AdaptivePace {
    struct Segment {
        let start: Date
        let end: Date
        let weight: Double
        let offset: Double
        var limit: Double { offset + weight * end.timeIntervalSince(start) }
    }

    let segments: [Segment]
    let observedHours: Int

    static func weights(_ profile: HourlyUsage) -> [Double] {
        let usable = profile.hours.filter { profile.quiet.includesActiveTime($0.hour) && $0.rate != nil }
        let rates = usable.compactMap(\.rate).sorted()
        guard rates.count >= 2 else { return Array(repeating: 1, count: 24) }
        let median = (rates[rates.count / 2] + rates[(rates.count - 1) / 2]) / 2
        // A zero median is common with whole-percent readings.
        let baseline = median > 0 ? median : rates.reduce(0, +) / Double(rates.count)
        return profile.hours.map { hour in
            guard let rate = hour.rate, baseline > 0 else { return 1 }
            let days = Double(hour.days)
            let confidence = days / (days + 3) * (hour.shortened ? 0.5 : 1)
            let relative = min(2, max(0.5, rate / baseline))
            return 1 + confidence * (relative - 1)
        }
    }

    init(profile: HourlyUsage, start: Date, deadline: Date, breaks: [DateInterval]) {
        let weights = Self.weights(profile)
        observedHours = profile.hours.filter { profile.quiet.includesActiveTime($0.hour) && $0.rate != nil }.count
        let calendar = UsagePatterns.eastern
        var pieces: [Segment] = []
        var cursor = start
        while cursor < deadline {
            // Eastern hour boundaries are integral UTC hours, including both fall-back hours.
            let nextHour = Date(timeIntervalSince1970: (floor(cursor.timeIntervalSince1970 / 3600) + 1) * 3600)
            let pause = breaks.first { $0.end > cursor }
            let end: Date
            let weight: Double
            if let pause, pause.start <= cursor {
                end = pause.end
                weight = 0
            } else {
                end = min(deadline, nextHour, pause?.start ?? deadline)
                weight = weights[calendar.component(.hour, from: cursor)]
            }
            pieces.append(Segment(start: cursor, end: end, weight: weight, offset: pieces.last?.limit ?? 0))
            cursor = end
        }
        segments = pieces
    }

    func offset(at date: Date) -> Double {
        var lo = 0, hi = segments.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if segments[mid].end <= date { lo = mid + 1 } else { hi = mid }
        }
        guard lo < segments.count else { return segments.last?.limit ?? 0 }
        let piece = segments[lo]
        return piece.offset + max(0, date.timeIntervalSince(piece.start)) * piece.weight
    }

    func advancing(_ date: Date, by amount: Double) -> Date {
        guard amount > 0 else { return date }
        let target = offset(at: date) + amount
        guard let piece = segments.first(where: { $0.weight > 0 && $0.limit >= target }) else {
            return segments.last?.end ?? date
        }
        return piece.start.addingTimeInterval((target - piece.offset) / piece.weight)
    }
}
