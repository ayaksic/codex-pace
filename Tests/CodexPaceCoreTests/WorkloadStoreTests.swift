import Foundation
import Testing
@testable import CodexPaceCore

private struct Fixture {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    var live: URL { root.appendingPathComponent("sessions") }
    var archive: URL { root.appendingPathComponent("archived_sessions") }
    var log: URL { live.appendingPathComponent("example.jsonl") }
    var file: URL { root.appendingPathComponent("store/test.sqlite") }
    var store: WorkloadStore { WorkloadStore(home: root, file: file) }
    let start = Date(timeIntervalSince1970: 1_800_000_000)

    init() throws {
        for folder in [live, archive] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
    }
    func header(_ owner: String) -> String {
        """
        {"type":"session_meta","payload":{"creator_account_id":"\(owner)","id":"test-session"}}
        {"type":"turn_context","payload":{"model":"test-model"}}
        {"type":"event_msg","payload":{"type":"user_message","message":"private fixture body"}}

        """
    }
    func event(_ index: Int) -> String {
        let time = start.addingTimeInterval(Double(index)).ISO8601Format()
        return """
        {"type":"event_msg","timestamp":"\(time)","payload":{"type":"token_count","info":{"total_token_usage":{"total_tokens":\(index * 12)},"last_token_usage":{"input_tokens":10,"cached_input_tokens":7,"output_tokens":2,"reasoning_output_tokens":1}},"rate_limits":{"secondary":{"window_minutes":10080,"used_percent":100,"resets_at":1800400000},"credits":{"balance":"\(100 - index)"}}}}

        """
    }

    func snapshot(_ seconds: Double) -> PaceSnapshot {
        PaceSnapshot(weeklyWindow: UsageWindow(usedPercent: 100, durationMinutes: 10080,
            resetsAt: start.addingTimeInterval(400000)), fetchedAt: start.addingTimeInterval(seconds),
            creditBalance: "90", accountID: "fixture-owner")
    }
}

@Test func workloadRetainsExhaustedActivityAcrossRestartAndRemoval() async throws {
    let f = try Fixture()
    defer { try? FileManager.default.removeItem(at: f.root) }
    let input = f.header("fixture-owner") + f.event(1) + f.event(1)
    try Data(input.utf8).write(to: f.log)
    let first = try await f.store.refresh(f.snapshot(20))
    #expect(!first.partial)
    #expect(first.creditChange == -9)
    let hour = try #require(first.hours.first)
    #expect(hour.updates == 1 && hour.exhausted == 1)
    #expect(hour.fresh == 3 && hour.cached == 7 && hour.output == 2 && hour.reasoning == 1)
    #expect(hour.tokens == 12)
    let copy = f.archive.appendingPathComponent("copy.jsonl")
    try FileManager.default.copyItem(at: f.log, to: copy)
    let again = try await f.store.refresh(f.snapshot(110))
    #expect(again.hours.first?.updates == 1)
    try FileManager.default.removeItem(at: f.log)
    try FileManager.default.removeItem(at: copy)
    let saved = try await f.store.refresh(f.snapshot(200))
    #expect(saved.hours.first?.tokens == 12)
    let data = try Data(contentsOf: f.file)
    for text in ["private fixture body","fixture-owner","test-session"] {
        #expect(data.range(of: Data(text.utf8)) == nil)
    }
}

@Test func workloadImportsOnlyFinishedLinesAndSeparatesOwners() async throws {
    let f = try Fixture()
    defer { try? FileManager.default.removeItem(at: f.root) }
    let store = f.store
    let input = f.header("fixture-owner") + f.event(1) + f.event(2).dropLast()
    try Data(input.utf8).write(to: f.log)
    try Data((f.header("another") + f.event(3)).utf8).write(to: f.archive.appendingPathComponent("other.jsonl"))
    try Data(f.event(1).utf8).write(to: f.archive.appendingPathComponent("unverified.jsonl"))
    let first = try await store.refresh(f.snapshot(20))
    #expect(first.skipped == 1 && first.hours.first?.updates == 1)
    let handle = try FileHandle(forWritingTo: f.log)
    try handle.seekToEnd()
    try handle.write(contentsOf: Data("\n".utf8))
    try handle.close()
    let second = try await store.refresh(f.snapshot(81))
    #expect(second.hours.first?.updates == 2)
    let separate = try await store.load(accountID: "another", asOf: f.start.addingTimeInterval(100))
    #expect(separate.hours.first?.updates == 1)
    #expect(separate.creditChange == nil)
    let early = try await store.load(accountID: "fixture-owner", asOf: f.start)
    #expect(early.hours.isEmpty)
}

@Test func workloadKeepsReadableRowsWhenOneLineIsMalformed() async throws {
    let f = try Fixture()
    defer { try? FileManager.default.removeItem(at: f.root) }
    try Data((f.header("fixture-owner") + "{\"type\":\"token_count\"\n" + f.event(1)).utf8).write(to: f.log)
    let result = try await f.store.refresh(f.snapshot(20))
    #expect(result.partial && result.hours.first?.updates == 1)
}

private func compressedLog(_ text: String) throws -> Data {
    let process = Process()
    let input = Pipe(), output = Pipe()
    let decoder = try #require(SessionLog.decoder)
    process.executableURL = decoder
    process.arguments = ["-qc"]
    process.standardInput = input
    process.standardOutput = output
    try process.run()
    input.fileHandleForWriting.write(Data(text.utf8))
    input.fileHandleForWriting.closeFile()
    let data = output.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    try #require(process.terminationStatus == 0)
    return data
}

@Test func compressedRolloutsDeduplicateAndReplayFromStart() async throws {
    let f = try Fixture()
    defer { try? FileManager.default.removeItem(at: f.root) }
    let store = f.store
    let reader = SessionHistoryReader(codexHome: f.root)
    let path = f.archive.appendingPathComponent("archive.jsonl.zst")
    let plain = f.header("fixture-owner") + f.event(1)
    try Data(plain.utf8).write(to: f.log)
    let archive = try compressedLog(plain + f.event(2) + f.event(2))
    try archive.write(to: path)
    try compressedLog(f.header("other") + f.event(4)).write(to: f.live.appendingPathComponent("other.jsonl.zst"))
    try compressedLog(f.event(5)).write(to: f.live.appendingPathComponent("unknown.jsonl.zst"))
    let first = try await store.refresh(f.snapshot(20))
    #expect(!first.partial && first.skipped == 1)
    #expect(first.hours.first?.updates == 2 && first.hours.first?.tokens == 24)
    for file in [path, f.log, f.live.appendingPathComponent("other.jsonl.zst"), f.live.appendingPathComponent("unknown.jsonl.zst")] {
        try FileManager.default.setAttributes([.modificationDate: f.start], ofItemAtPath: file.path)
    }
    let weekly = try await reader.load(asOf: f.snapshot(20).fetchedAt)
    #expect(!weekly.isPartial && weekly.readings.count == 4)
    try (archive + compressedLog(f.header("fixture-owner") + f.event(3))).write(to: path)
    try FileManager.default.setAttributes([.modificationDate: f.start], ofItemAtPath: path.path)
    let again = try await f.store.refresh(f.snapshot(110))
    #expect(again.hours.first?.updates == 3 && again.hours.first?.tokens == 36)
    let updated = try await reader.load(asOf: f.snapshot(110).fetchedAt)
    #expect(updated.readings.count == 5)
    let own = try await reader.load(asOf: f.snapshot(110).fetchedAt, accountID: "fixture-owner")
    #expect(own.readings.count == 3)
    let other = try await reader.load(asOf: f.snapshot(110).fetchedAt, accountID: "other")
    #expect(other.readings.map(\.date) == [f.start.addingTimeInterval(4)])
    let last = try await store.refresh(f.snapshot(200))
    #expect(last.hours.first?.updates == 3)
}

@Test func brokenArchiveRollsBackAndCanBeRetried() async throws {
    let f = try Fixture()
    defer { try? FileManager.default.removeItem(at: f.root) }
    let path = f.live.appendingPathComponent("broken.jsonl.zst")
    let archive = try compressedLog(f.header("fixture-owner") + f.event(1))
    try (archive + Data([0, 1, 2])).write(to: path)
    let store = f.store
    try FileManager.default.setAttributes([.modificationDate: f.start], ofItemAtPath: path.path)
    let broken = try await store.refresh(f.snapshot(20))
    #expect(broken.partial && broken.hours.isEmpty)
    let reader = SessionHistoryReader(codexHome: f.root)
    #expect(try await reader.load(asOf: f.snapshot(20).fetchedAt).isPartial)
    try archive.write(to: path)
    let recovered = try await store.refresh(f.snapshot(110))
    #expect(!recovered.partial && recovered.hours.first?.updates == 1)
}
