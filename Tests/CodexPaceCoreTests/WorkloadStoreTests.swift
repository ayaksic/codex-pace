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
