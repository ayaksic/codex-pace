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

@Test func sustainedPaceRestoresOnlyEarlierLocalPollsForThisAccount() async throws {
    let fixture = try Fixture()
    defer { try? FileManager.default.removeItem(at: fixture.root) }
    let store = fixture.store
    try Data((fixture.header("fixture-owner") + fixture.event(3)).utf8).write(to: fixture.log)
    let other = PaceSnapshot(weeklyWindow: fixture.snapshot(4).weeklyWindow,
                             fetchedAt: fixture.start.addingTimeInterval(4), accountID: "another")
    for sample in [fixture.snapshot(1), fixture.snapshot(2), other, fixture.snapshot(5.5)] {
        _ = try await store.refresh(sample)
    }
    let reopened = fixture.store
    let current = fixture.snapshot(10)
    _ = try await reopened.refresh(current)
    let polls = try await reopened.allowancePolls(before: current, since: fixture.snapshot(2).fetchedAt)
    #expect(polls.map(\.date) == [fixture.snapshot(2).fetchedAt, fixture.snapshot(5.5).fetchedAt])
    #expect(polls.allSatisfy { $0.remainingPercent == 0 && $0.matches(window: current.weeklyWindow) })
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

private func expectSameHistory(_ value: WorkloadHistory, _ rebuilt: WorkloadHistory) throws {
    func totals(_ history: WorkloadHistory) -> [[Int]] {
        history.hours.map { hour in
            [Int(hour.date.timeIntervalSince1970), hour.updates, hour.fresh, hour.cached,
             hour.output, hour.reasoning, hour.exhausted]
        }
    }
    #expect(totals(value) == totals(rebuilt))
    #expect(value.creditChange == rebuilt.creditChange)
    #expect(value.partial == rebuilt.partial)
    #expect(value.skipped == rebuilt.skipped)
    let a = try #require(value.packet)
    let b = try #require(rebuilt.packet)
    #expect(a.owner == b.owner && a.stamp == b.stamp)
    #expect(a.activity == b.activity)
    #expect(a.allowance == b.allowance)
    #expect(a.credits == b.credits)
    #expect(a.polls == b.polls)
    let encoded = try #require(value.encodedPacket)
    #expect(encoded == rebuilt.encodedPacket)
    #expect(HistoryPacket.decode(encoded, now: value.asOf)?.activity == a.activity)
}

@Test func incrementalHistoryMatchesRebuildAcrossLateImportsAndRollingCutoffs() async throws {
    let f = try Fixture()
    defer { try? FileManager.default.removeItem(at: f.root) }
    let store = f.store
    let span = Int(HistoryWindow.duration)
    func event(_ seconds: Int) -> String {
        f.event(seconds).replacingOccurrences(of: "1800400000", with: String(1_800_000_000 + seconds / 3600 * 3600 + 4000))
            .replacingOccurrences(of: "\"balance\":\"\(100 - seconds)\"", with: "\"balance\":\"100\"")
    }
    let offsets = [1, 2, 3, 61, 62, 120, 3599, 3600, 3650, 7200, 86405, 172800, span, span + 70, span + 7201]
    let input = f.header("fixture-owner") + offsets.map(event).joined()
    try Data(input.utf8).write(to: f.log)
    for offset in [0.5, 60.5, 120.5, 3600, 7300, 86401, 300] {
        if offset == 60.5 {
            // Resume an older session, including a duplicate and a previously empty hour.
            let late = f.header("fixture-owner") + [7200, 7201, 10801, 172799].map(event).joined()
            try Data(late.utf8).write(to: f.archive.appendingPathComponent("late.jsonl"))
        }
        let snapshot = f.snapshot(Double(span) + offset)
        let updated = try await store.refresh(snapshot)
        let rebuilt = try await f.store.load(accountID: "fixture-owner", asOf: snapshot.fetchedAt)
        try expectSameHistory(updated, rebuilt)
        if offset == 60.5 {
            #expect(updated.hours.first?.updates == 7)
            #expect(updated.packet?.activity.first?[2] == 4)
            #expect(updated.hours.contains { $0.date == f.start.addingTimeInterval(10800) })
        }
    }
}

@Test func incrementalHistoryRebuildsAfterAnotherConnectionImportsOlderEvents() async throws {
    let f = try Fixture()
    defer { try? FileManager.default.removeItem(at: f.root) }
    let store = f.store
    try Data((f.header("fixture-owner") + f.event(1)).utf8).write(to: f.log)
    _ = try await store.refresh(f.snapshot(200000))
    let late = f.header("fixture-owner") + f.event(2)
    try Data(late.utf8).write(to: f.archive.appendingPathComponent("late.jsonl"))
    _ = try await f.store.refresh(f.snapshot(200010))
    let updated = try await store.refresh(f.snapshot(200070))
    #expect(updated.hours.first?.updates == 2)
    try expectSameHistory(updated, try await f.store.load(accountID: "fixture-owner", asOf: updated.asOf))
}

@Test func reviewedRecoveryReplaysOnlyMatchedSessionsOnce() async throws {
    let f = try Fixture()
    defer { try? FileManager.default.removeItem(at: f.root) }
    let store = f.store
    let header = #"{"type":"session_meta","payload":{"id":"legacy"}}"# + "\n"
    let drift = f.event(2).replacingOccurrences(of: "1800400000", with: "1800400060")
    let missing = f.event(3).replacingOccurrences(of: "1800400000", with: "null")
    let input = header + f.event(1) + drift + missing
    try Data((f.header("another") + f.event(4) + input).utf8).write(to: f.log)
    try compressedLog(input).write(to: f.archive.appendingPathComponent("legacy.jsonl.zst"))
    let end = f.snapshot(20).fetchedAt
    let before = try await store.refresh(f.snapshot(20))
    #expect(before.hours.isEmpty && before.skipped == 2)
    let preview = try await store.recover(accountID: "fixture-owner", asOf: end)
    #expect(preview.files == 2 && preview.sessions == 1 && preview.updates == 3 && preview.inserted == 0)
    await #expect(throws: WorkloadStore.RecoveryError.changedBatch) {
        _ = try await store.recover(accountID: "fixture-owner", asOf: end, approval: "wrong")
    }
    let applied = try await store.recover(accountID: "fixture-owner", asOf: end, approval: preview.fingerprint)
    #expect(applied.inserted == 3)
    let history = try await store.load(accountID: "fixture-owner", asOf: end)
    #expect(history.hours.first?.updates == 3 && history.hours.first?.tokens == 36)
    #expect(history.packet?.activity.first?[2] == 3 && history.packet?.allowance.isEmpty == true)
    #expect(history.creditChange == before.creditChange)
    #expect(history.skipped == 0)
    try Data((input + f.event(5)).utf8).write(to: f.log)
    let changed = try await store.refresh(f.snapshot(100))
    #expect(changed.skipped == 1 && changed.hours.first?.updates == 3)
    let again = try await f.store.recover(accountID: "fixture-owner", asOf: end)
    #expect(again.updates == 0)
}

@Test func recoveryRejectsAmbiguityAndRequiresAnExactAnchor() async throws {
    let f = try Fixture()
    defer { try? FileManager.default.removeItem(at: f.root) }
    let store = f.store
    func header(_ name: String) -> String {
        "{\"type\":\"session_meta\",\"payload\":{\"id\":\"\(name)\"}}\n"
    }
    let drift = f.event(1).replacingOccurrences(of: "1800400000", with: "1800400001")
    let conflict = f.event(2).replacingOccurrences(of: "1800400000", with: "1800400061")
    let input = f.header("another") + header("test-session") + f.event(1)
        + header("near-only") + drift + header("conflict") + f.event(1) + conflict
        + header("valid") + f.event(3)
    try Data(input.utf8).write(to: f.log)
    let end = f.snapshot(20).fetchedAt
    _ = try await store.refresh(f.snapshot(20))
    let preview = try await store.recover(accountID: "fixture-owner", asOf: end)
    #expect(preview.sessions == 1 && preview.updates == 1)
    let other = PaceSnapshot(weeklyWindow: f.snapshot(20).weeklyWindow, fetchedAt: end, accountID: "another")
    _ = try await store.refresh(other)
    await #expect(throws: WorkloadStore.RecoveryError.changedBatch) {
        _ = try await store.recover(accountID: "fixture-owner", asOf: end, approval: preview.fingerprint)
    }
    let rejected = try await store.recover(accountID: "fixture-owner", asOf: end)
    #expect(rejected.updates == 0)
}

@Test func skippedLogsFollowActivityAcrossTheRollingWindow() async throws {
    let f = try Fixture()
    defer { try? FileManager.default.removeItem(at: f.root) }
    let store = f.store
    let end = f.start.addingTimeInterval(HistoryWindow.duration + 2)
    try Data(f.event(2).utf8).write(to: f.log)
    let archive = f.archive.appendingPathComponent("recently-compressed.jsonl.zst")
    try compressedLog(f.event(1)).write(to: archive)
    try FileManager.default.setAttributes([.modificationDate: end], ofItemAtPath: archive.path)
    try Data(#"{"type":"session_meta","payload":{"id":"empty"}}"#.utf8)
        .write(to: f.live.appendingPathComponent("empty.jsonl"))
    let initial = try await store.load(accountID: "fixture-owner", asOf: end)
    #expect(initial.skipped == 1 && initial.hours.isEmpty && !initial.partial)
    let later = try await store.load(accountID: "fixture-owner", asOf: end.addingTimeInterval(61))
    #expect(later.skipped == 0)
    let restarted = try await f.store.load(accountID: "fixture-owner", asOf: end)
    #expect(restarted.skipped == 1)
}
