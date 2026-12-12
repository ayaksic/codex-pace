import Foundation
import Testing
@testable import CodexPaceCore

@Test func weeklyHistoryIndexesCompleteObservationsAcrossResumedAndGrowingFiles() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let resumed = root.appendingPathComponent("sessions/2024/01/01")
    try FileManager.default.createDirectory(at: resumed, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let url = resumed.appendingPathComponent("rollout.jsonl")
    let now = Date()
    let reset = Int(now.addingTimeInterval(86_400).timeIntervalSince1970)
    func line(_ used: Int, age: Double, id: String = "codex", slot: String = "primary",
              minutes: Int = 10_080, shift: Int = 0) throws -> Data {
        let timestamp = now.addingTimeInterval(-age).ISO8601Format(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
        let window: [String: Any] = ["window_minutes": minutes, "used_percent": used, "resets_at": reset + shift]
        let limits: [String: Any] = ["limit_id": id, slot: window]
        let payload: [String: Any] = ["type": "token_count", "rate_limits": limits]
        return try JSONSerialization.data(withJSONObject: ["type": "event_msg", "timestamp": timestamp, "payload": payload])
    }
    let first = try line(12, age: 300)
    let another = try line(30, age: 100, slot: "secondary", shift: 1)
    var data = Data()
    for item in [first, first, try line(52, age: 50, id: "other"),
                 try line(88, age: 10, minutes: 300), try line(99, age: 8 * 86_400),
                 try line(1, age: -60), try line(101, age: 10), Data("malformed".utf8)] {
        data.append(item)
        data.append(10)
    }
    data.append(another.prefix(12))
    try data.write(to: url)
    let reader = SessionHistoryReader(codexHome: root)
    let initial = try await reader.load(asOf: now)
    #expect(initial.readings.map(\.remainingPercent) == [88])
    #expect(!initial.isPartial)
    let longer = SessionHistoryReader(codexHome: root, lookbackDays: 36)
    #expect(try await longer.load(asOf: now).readings.map(\.remainingPercent) == [1, 88])
    let handle = try FileHandle(forWritingTo: url)
    try handle.seekToEnd()
    try handle.write(contentsOf: another.dropFirst(12) + Data([10]))
    try handle.close()
    let updated = try await reader.load(asOf: now)
    #expect(updated.readings.map(\.remainingPercent) == [88, 70])
    let target = UsageWindow(usedPercent: 30, durationMinutes: 10_080, resetsAt: Date(timeIntervalSince1970: Double(reset)))
    #expect(updated.readings.allSatisfy { $0.matches(window: target) })
    #expect(try await reader.load(asOf: now).readings == updated.readings)

    try (line(75, age: 40, shift: -86_400) + Data([10])).write(to: url, options: .atomic)
    let replaced = try await reader.load(asOf: now)
    #expect(replaced.readings.map(\.remainingPercent) == [25])
    #expect(replaced.readings.first?.matches(window: target) == false)
    let archive = root.appendingPathComponent("archived_sessions")
    try FileManager.default.createDirectory(at: archive, withIntermediateDirectories: true)
    let archived = archive.appendingPathComponent(url.lastPathComponent)
    try FileManager.default.moveItem(at: url, to: archived)
    #expect(try await reader.load(asOf: now).readings == replaced.readings)
    try FileManager.default.removeItem(at: archived)
    #expect(try await reader.load(asOf: now).readings.isEmpty)
}
