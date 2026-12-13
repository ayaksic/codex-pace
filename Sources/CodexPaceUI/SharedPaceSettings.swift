import CodexPaceCore
import Foundation

struct IdlePlan: Codable, Equatable {
    let seconds: TimeInterval
    let resetAt: Date
    let accountID: String?
    let usedPercent: Double
    var createdAt: Date? = nil
}

enum PaceSetting: String, Codable, CaseIterable {
    case apiCredit, manualReset, idlePlan, creditExpiration, reminder

    var title: String {
        switch self {
        case .apiCredit: "API credits"
        case .manualReset: "Expected reset"
        case .idlePlan: "Planned idle time"
        case .creditExpiration: "Codex credit expiration"
        case .reminder: "Last credit reminder"
        }
    }
}

enum PaceSettingValue: Codable, Equatable {
    case credit(APICreditRecord), reset(Date), idle(IdlePlan), expiration(String), reminder(Date), cleared

    var description: String {
        switch self {
        case .credit(let r):
            return "\(r.balanceText) · expires \(r.expirationDay ?? "unspecified")\nChecked \(r.checkedAt.paceTimestamp(date: .abbreviated, time: .shortened))"
        case .reset(let date), .reminder(let date): return date.paceTimestamp(date: .abbreviated, time: .standard)
        case .idle(let plan): return "\((plan.seconds / 3600).formatted()) hours · week ending \(plan.resetAt.formatted())"
        case .expiration(let day): return day
        case .cleared: return "Cleared"
        }
    }

    func valid(for key: PaceSetting) -> Bool {
        switch (key, self) {
        case (.apiCredit, .credit(let r)):
            return r.balance >= 0 && (r.expirationDay == nil || r.expiration != nil) && r.lastReminderAt == nil
        case (.idlePlan, .idle(let p)): return p.seconds.isFinite && p.seconds > 0 && (0...100).contains(p.usedPercent)
        case (.creditExpiration, .expiration(let s)): return CreditExpirationNote(s) != nil
        case (.manualReset, .reset), (.reminder, .reminder), (.manualReset, .cleared),
             (.idlePlan, .cleared), (.creditExpiration, .cleared): return true
        default: return false
        }
    }
}

struct SettingChange: Codable, Equatable {
    let value: PaceSettingValue
    let date: Date
    let seed: Bool
    // Highest revision observed from each writer for this setting, including this edit.
    let revisions: [String: Int]
}

typealias MacSettings = [PaceSetting: SettingChange]

struct SettingChoice: Identifiable, Equatable {
    let id: String
    let change: SettingChange
}

struct SettingConflict: Identifiable, Equatable {
    let key: PaceSetting
    let choices: [SettingChoice]
    var id: String { key.rawValue }
}

/// Each Mac owns one iCloud key. Two offline writes never replace the other
/// Mac's edits in KVS, even if Apple delivers their snapshots out of order.
struct SharedPaceSettings: Codable {
    var writer: String
    private(set) var copies: [String: MacSettings] = [:]

    init(existing: [PaceSetting: PaceSettingValue], now: Date, writer: String = UUID().uuidString) {
        self.writer = writer
        for (key, value) in existing {
            write(value, for: key, now: now, seed: true)
        }
    }

    mutating func write(_ value: PaceSettingValue, for key: PaceSetting, now: Date, seed: Bool = false) {
        var revisions: [String: Int] = [:]
        let observed = seed ? [copies[writer] ?? [:]] : Array(copies.values)
        for copy in observed {
            for (id, count) in copy[key]?.revisions ?? [:] {
                revisions[id] = max(count, revisions[id] ?? 0)
            }
        }
        revisions[writer, default: 0] += 1
        copies[writer, default: [:]][key] = SettingChange(value: value, date: now, seed: seed, revisions: revisions)
    }

    mutating func receive(_ copy: MacSettings, from id: String) -> Bool {
        var changed = false
        for (key, event) in copy {
            guard event.value.valid(for: key), let seq = event.revisions[id], seq > 0,
                  seq < Int.max, event.revisions.values.allSatisfy({ $0 > 0 && $0 < Int.max }),
                  seq > (copies[id]?[key]?.revisions[id] ?? 0) else { continue }
            copies[id, default: [:]][key] = event
            changed = true
        }
        return changed
    }

    func choices(for key: PaceSetting) -> [SettingChoice] {
        let all = copies.compactMap { id, copy in copy[key].map { SettingChoice(id: id, change: $0) } }
        let heads = all.filter { candidate in
            !all.contains { other in
                other.id != candidate.id &&
                (other.change.revisions[candidate.id] ?? 0) >= (candidate.change.revisions[candidate.id] ?? 1)
            }
        }
        return heads.sorted { lhs, rhs in
            if key == .reminder, case .reminder(let a) = lhs.change.value, case .reminder(let b) = rhs.change.value,
               a != b { return a > b }
            return lhs.change.date == rhs.change.date ? lhs.id > rhs.id : lhs.change.date > rhs.change.date
        }
    }

    func conflict(for key: PaceSetting) -> SettingConflict? {
        let choices = choices(for: key)
        guard key != .reminder, choices.contains(where: { $0.change.seed }), let first = choices.first,
              choices.contains(where: { $0.change.value != first.change.value }) else { return nil }
        return SettingConflict(key: key, choices: choices)
    }
}
