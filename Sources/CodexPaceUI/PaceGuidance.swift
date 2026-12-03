import Foundation

enum PaceGuidance: String, Codable {
    case slowDown = "Slow down"
    case catchingUp = "Catching up"
    case onPace = "On pace"
    case speedUp = "Speed up"

    init(position: Double, rateRatio: Double) {
        if rateRatio > 1 { self = .slowDown }
        else if position <= -3 { self = .catchingUp }
        else if position >= 3 && rateRatio <= 0.9 { self = .speedUp }
        else { self = .onPace }
    }
}

// Stored with the recent readings, so relaunching doesn't shorten a pending change.
struct PaceGuidanceHistory: Codable {
    private(set) var state: PaceGuidance
    private(set) var position: Double
    private(set) var rateRatio: Double
    private var deadline: Date
    private var lastReading: Date
    private var pending: PaceGuidance?
    private var pendingSince: Date?

    var isConfirmingChange: Bool { pending != nil }

    init(position: Double, rateRatio: Double, deadline: Date, at date: Date) {
        state = PaceGuidance(position: position, rateRatio: rateRatio)
        self.position = position
        self.rateRatio = rateRatio
        self.deadline = deadline
        lastReading = date
    }

    mutating func record(position: Double, rateRatio: Double, deadline: Date, at date: Date,
                         maximumReadingGap: TimeInterval) {
        let next = Self(position: position, rateRatio: rateRatio, deadline: deadline, at: date)
        let continuous = (0...maximumReadingGap).contains(date.timeIntervalSince(lastReading))
        // A changed deadline or position alone can change the advice immediately.
        if abs(self.deadline.timeIntervalSince(deadline)) > 1 || next.state == state
            || PaceGuidance(position: position, rateRatio: self.rateRatio) == next.state {
            self = next
            return
        }
        lastReading = date
        if !continuous || pending != next.state {
            pending = next.state
            pendingSince = date
        }
        if let pendingSince, date.timeIntervalSince(pendingSince) >= 10 * 60 {
            self = next
        }
    }
}
