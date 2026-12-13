import CryptoKit
import Foundation
import Compression

package enum HistoryWindow {
    package static let days = 13 * 7
    package static let duration = Double(days * 86400)
    package static let recent = 35 * 86400.0
    package static func weight(age: TimeInterval) -> Int { age <= recent ? 2 : 1 }
}

// One replacement per writer. Integer columns compress well without serializing
// local records, file paths, model names or message bodies.
package struct HistoryPacket: Codable, Sendable {
    package let owner: String
    package let stamp: Int
    // hour, pseudonymous session, updates, fresh, cached, output, reasoning, exhausted
    package var activity: [[Int]] = []
    // second, used (thousandths of a point), weekly reset
    package var allowance: [[Int]] = []
    package var polls: [[Int]] = []
    // second, account balance (millionths)
    package var credits: [[Int]] = []

    package init(account: String, now: Date) {
        owner = Self.identity(account)
        stamp = Int(now.timeIntervalSince1970)
    }

    package static func identity(_ account: String) -> String {
        Data(SHA256.hash(data: Data(("pace.history.v1/" + account).utf8))).base64EncodedString()
    }

    mutating func observe(_ point: [Int]) {
        func sameLevel(_ a: [Int], _ b: [Int]) -> Bool {
            a[0] / 600 == b[0] / 600 && a[1] == b[1] && abs(a[2] - b[2]) <= 1
        }
        let n = allowance.count
        if n >= 2, sameLevel(allowance[n-2], point), sameLevel(allowance[n-1], point) {
            allowance[n-1] = point
        } else {
            allowance.append(point)
        }
    }

    package static let limit = 390_000
    private static let expandedLimit = 3_000_000
    package func encoded() -> Data? {
        guard valid(at: stamp) else { return nil }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        guard let raw = try? encoder.encode(self), raw.count <= Self.expandedLimit else { return nil }
        return Self.transform(raw, size: Self.limit, encode: true)
    }

    private static func transform(_ input: Data, size: Int, encode: Bool) -> Data? {
        guard !input.isEmpty else { return nil }
        var buffer = Data(count: size)
        let count = buffer.withUnsafeMutableBytes { dst in
            input.withUnsafeBytes { src in
                let operation = encode ? compression_encode_buffer : compression_decode_buffer
                return operation(dst.bindMemory(to: UInt8.self).baseAddress!, size,
                                 src.bindMemory(to: UInt8.self).baseAddress!, input.count, nil, COMPRESSION_LZFSE)
            }
        }
        guard count > 0 && count < size else { return nil }
        return buffer.prefix(count)
    }

    package static func decode(_ data: Data, now: Date) -> Self? {
        guard data.count <= limit,
              let raw = transform(data, size: expandedLimit + 1, encode: false),
              let packet = try? JSONDecoder().decode(Self.self, from: raw),
              packet.valid(at: Int(now.timeIntervalSince1970)) else { return nil }
        return packet
    }

    private func valid(at now: Int) -> Bool {
        let packet = self
        guard packet.stamp > 0, packet.stamp <= now + 300, packet.owner.count == 44 else { return false }
        let range = (packet.stamp - Int(HistoryWindow.duration) - 86400)...packet.stamp
        guard packet.activity.count <= 50_000, packet.allowance.count <= 48_000,
              packet.polls.count <= 128, packet.credits.count <= 200,
              packet.activity.allSatisfy({ row in
                  row.count == 8 && range.contains(row[0]) && row[0] % 3600 == 0 &&
                  (1...10_000_000).contains(row[2]) && row[7] <= row[2] &&
                  row.dropFirst(3).allSatisfy { (0...1_000_000_000_000).contains($0) }
              }),
              (packet.allowance + packet.polls).allSatisfy({ row in
                  row.count == 3 && range.contains(row[0]) && (0...100_000).contains(row[1]) &&
                  (row[0]...row[0]+604801).contains(row[2])
              }),
              packet.credits.allSatisfy({ $0.count == 2 && range.contains($0[0]) &&
                  (0...1_000_000_000_000_000).contains($0[1]) }) else { return false }
        return true
    }
}

package struct CombinedHistory: Sendable {
    package let workload: WorkloadHistory
    package let weekly: WeeklyUsageHistory
    package let polls: [WeeklyUsageReading]

    package init(local: WorkloadHistory, packets: [HistoryPacket]) {
        let end = Int(local.asOf.timeIntervalSince1970)
        let start = end - Int(HistoryWindow.duration)
        var sessions = [Int: [Int: [Int]]]()
        var levels = [Int: [Int]]()
        var recent = [Int: [Int]]()
        var credits = [Int: Int]()
        // A later sample supersedes an earlier sample within the same slot.
        // Tie-breaking is independent of which Mac opens the view.
        func observe(_ row: [Int], in map: inout [Int: [Int]], interval: Int) {
            guard row[0] >= start - 3600, row[0] <= end else { return }
            let key = row[0] / interval
            if let old = map[key], !old.lexicographicallyPrecedes(row) { return }
            map[key] = row
        }
        for packet in packets where packet.owner == packets.first?.owner && packet.stamp >= start {
            for row in packet.activity where row[0] >= start && row[0] <= end {
                // A resumed or copied session is represented once by its fullest observation.
                if let old = sessions[row[0]]?[row[1]], !old.lexicographicallyPrecedes(row) { continue }
                sessions[row[0], default: [:]][row[1]] = row
            }
            for row in packet.allowance { observe(row, in: &levels, interval: 1) }
            for row in packet.polls where row[0] >= end - 3600 { observe(row, in: &recent, interval: 60) }
            for row in packet.credits where row[0] >= start && row[0] <= end {
                credits[row[0]] = min(credits[row[0]] ?? row[1], row[1])
            }
        }
        func readings(_ rows: [Int: [Int]]) -> [WeeklyUsageReading] {
            rows.keys.sorted().compactMap { key in
                guard let row = rows[key] else { return nil }
                return WeeklyUsageReading(date: Date(timeIntervalSince1970: Double(row[0])),
                    remainingPercent: 100 - Double(row[1]) / 1000, resetsAt: Date(timeIntervalSince1970: Double(row[2])))
            }
        }
        weekly = WeeklyUsageHistory(readings: readings(levels), isPartial: local.partial)
        polls = readings(recent)
        let hours = sessions.keys.sorted().map { hour in
            let values = sessions[hour]!.values
            func sum(_ index: Int) -> Int { values.reduce(0) { $0 + $1[index] } }
            return WorkloadHour(date: Date(timeIntervalSince1970: Double(hour)), updates: sum(2),
                fresh: sum(3), cached: sum(4), output: sum(5), reasoning: sum(6), exhausted: sum(7))
        }
        var change: Double?
        if let a = credits.keys.min(), let b = credits.keys.max(), a != b {
            change = Double(credits[b]! - credits[a]!) / 1_000_000
        }
        workload = WorkloadHistory(hours: hours, partial: local.partial, skipped: local.skipped,
                                   asOf: local.asOf, creditChange: change)
    }
}
