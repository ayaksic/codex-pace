import CodexPaceCore
import Foundation
import Testing
@testable import CodexPaceUI

private let instant = Date(timeIntervalSince1970: 1_800_000_000)
private let second = Int(instant.timeIntervalSince1970)
private func sample(_ account: String = "fixture", now: Date = instant, session: Int = 1) -> HistoryPacket {
    var packet = HistoryPacket(account: account, now: now)
    packet.activity = [[second - 3600, session, 5, 20, 100, 40, 15, 2]]
    packet.allowance = [[second - 3600, 14000, second+1000], [second - 600, 18000, second+1000]]
    packet.polls = [[second - 3600, 14000, second+1000]]
    packet.credits = [[second - 3600, 100_000_000], [second - 600, 90_000_000]]
    return packet
}

@Test func sharedHistoryConvergesAcrossTwoWritersAndReplayedSessions() throws {
    let a = sample()
    var b = sample(session: 2)
    b.activity.append(a.activity[0])
    b.allowance.append([second - 570, 19000, second+1000])
    b.credits.append([second - 300, 85_000_000])
    let local = WorkloadHistory(hours: [], asOf: instant)
    for packets in [[a,b,a,sample("other",session: 3)],[b,a]] {
        let result = CombinedHistory(local: local, packets: packets)
        let hour = try #require(result.workload.hours.first)
        #expect(result.workload.hours.count == 1 && hour.updates == 10 && hour.tokens == 320)
        #expect(hour.exhausted == 4 && result.workload.creditChange == -15)
        #expect(result.weekly.readings.map(\.remainingPercent) == [86,82,81])
        let snapshot = PaceSnapshot(weeklyWindow: UsageWindow(usedPercent: 20, durationMinutes: 10080,
            resetsAt: instant+1000), fetchedAt: instant, accountID: "fixture")
        let recent = RecentUsage(snapshot).including(result.polls, through: snapshot)
        #expect(recent.percentUsedPerSecond == 6.0 / 3600)
        let comparison = HistoryComparison(history: result.weekly, window: snapshot.weeklyWindow, asOf: instant)
        #expect(comparison.points.count == 3)
    }
}

@Test func sharedHistoryRejectsCorruptAndOutOfRangeData() throws {
    var packet = sample()
    #expect(HistoryPacket.decode(Data([1,2]), now: instant) == nil)
    packet.activity[0][3] = -5
    #expect(packet.encoded() == nil)
    let future = try #require(sample(now: instant + 3600).encoded())
    #expect(HistoryPacket.decode(future, now: instant) == nil)
    let expired = CombinedHistory(local: WorkloadHistory(hours: [], asOf: instant+92*86400), packets: [sample()])
    #expect(expired.workload.hours.isEmpty && expired.weekly.readings.isEmpty)
}

@Test func sharedHistoryDenseThirteenWeeksFitTwoWriters() throws {
    var packet = HistoryPacket(account: "fixture", now: instant)
    for i in 1...2184 {
        let hour = second - 3600*i
        let n = i * 12347
        packet.activity.append([hour, i &* 123456789123, 300, n, 5*n, n/3, 17, 2])
        for j in 0..<6 {
            packet.allowance.append([hour+j*600, n % 100_000, hour+86400])
            packet.allowance.append([hour+j*600+599, n % 100_000, hour+86400])
        }
    }
    let data = try #require(packet.encoded())
    #expect(data.count * 2 < 800_000)
    let decoded = try #require(HistoryPacket.decode(data, now: instant))
    #expect(decoded.activity == packet.activity && decoded.allowance == packet.allowance)
    #expect(decoded.owner != "fixture")
}

@Test func sharedHistoryWeightsRecentDaysWithoutInflatingCount() {
    let start = instant - 3600
    var rows: [WeeklyUsageReading] = []
    for index in [98,84,77,14,7] {
        let date = UsagePatterns.eastern.date(byAdding: .day, value: -index, to: start)!
        for i in 0...3 {
            rows.append(WeeklyUsageReading(date: date+Double(i)*900,
                remainingPercent: 100 - Double(i)*(index > 35 ? 3 : 1), resetsAt: date+86400))
        }
    }
    let profile = HourlyUsage(readings: rows, asOf: instant)
    let sample = profile.hours[UsagePatterns.eastern.component(.hour, from: start)]
    #expect(sample.days == 4 && sample.rate == 4)
}

@MainActor private final class HistoryCloud: PaceCloudStore {
    var identity: NSString? = "first"
    var values = [String: Any]()
    var puts = 0
    func account() -> (any NSCoding & NSObjectProtocol)? { identity }
    func read() -> [String: Any] { values }
    func put(_ data: Data, key: String) { values[key] = data; puts += 1 }
    func refresh() -> Bool { true }
}

@Test @MainActor func sharedHistoryIsolatedReplicasHandleDelayIdentityAndQuota() throws {
    let names = (0..<2).map { _ in UUID().uuidString }
    let defaults = names.map { UserDefaults(suiteName: $0)! }
    defer { for (d,n) in zip(defaults,names) { d.removePersistentDomain(forName: n) } }
    let models = defaults.map { PaceViewModel(pollingEnabled: false, defaults: $0) }
    let a = HistoryCloud(), b = HistoryCloud()
    let first = try #require(PaceSettingsSync(model: models[0], defaults: defaults[0], cloud: a))
    let second = try #require(PaceSettingsSync(model: models[1], defaults: defaults[1], cloud: b))
    func run(_ sync: PaceSettingsSync, _ p: HistoryPacket) -> HistoryExchange {
        sync.exchange(p, encoded: p.encoded(), partial: false, now: Date(timeIntervalSince1970: Double(p.stamp)))
    }
    let old = sample()
    #expect(run(first,old).peers.isEmpty)
    let initial = a.values
    _ = run(first,sample(now: instant+59))
    #expect(a.puts == 1)
    #expect(run(second,sample(session: 2)).peers.isEmpty)
    let newer = sample(now: instant+601)
    _ = run(first,newer)
    b.values.merge(a.values) { _, new in new }
    #expect(run(second,newer).peers.first?.stamp == newer.stamp)
    b.values.merge(initial) { _, new in new }
    #expect(run(second,newer).peers.first?.stamp == newer.stamp)
    #expect(run(second,sample("unrelated",now: instant+610)).peers.isEmpty)
    let n = b.puts
    b.identity = "changed"
    #expect(run(second,newer).peers.isEmpty && b.puts == n)
    a.values["reserved"] = Data(count: 900_000)
    #expect(run(first,sample(now: instant+1300)).status != nil && a.puts == 2)
}

@Test @MainActor func sharedHistoryAppearsOnMacWithoutLocalUsageAndClearsOnSwitch() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let suite = UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }
    let store = WorkloadStore(home: root, file: root.appendingPathComponent("synthetic.sqlite"))
    let model = PaceViewModel(workloadStore: store, now: instant, pollingEnabled: false, defaults: defaults)
    let cloud = HistoryCloud()
    model.attachSettingsSync(cloud)
    let window = UsageWindow(usedPercent: 20, durationMinutes: 10080, resetsAt: instant+1000)
    let poll = PaceSnapshot(weeklyWindow: window, fetchedAt: instant, accountID: "fixture")
    model.applyFreshSnapshot(poll, now: instant)
    for _ in 0..<200 where model.workload == nil { try await Task.sleep(for: .milliseconds(10)) }
    #expect(model.workload?.hours.isEmpty == true && model.combined == nil)
    let key = "pace.history.v1." + UUID().uuidString
    let peerData = try #require(sample().encoded())
    cloud.values[key] = peerData
    model.settingsSync?.refresh()
    for _ in 0..<200 where model.combined == nil { try await Task.sleep(for: .milliseconds(10)) }
    let imported = try #require(model.combined)
    #expect(imported.workload.hours.first?.updates == 5)
    #expect(model.workload?.hours.isEmpty == true)
    #expect(imported.weekly.readings.count == 2 && !imported.weekly.isPartial)
    #expect(model.hourlyRates?.recentPerHour == 6)
    #expect(model.historyExchange.latest == instant)
    cloud.identity = "different-apple-account"
    model.settingsSync?.refresh()
    #expect(model.combined == nil && model.hourlyRates == nil)
}

@Test func mergedHistoryRejectsStalePeerBalanceRegardlessOfWriterOrder() {
    var local = sample(), peer = sample(session: 2)
    local.allowance = [[second - 60, 52000, second + 1000], [second, 53000, second + 1000]]
    peer.allowance = [[second - 30, 46000, second + 1000]]
    let window = UsageWindow(usedPercent: 53, durationMinutes: 10080, resetsAt: instant + 1000)
    for writers in [[local, peer], [peer, local]] {
        let merged = CombinedHistory(local: WorkloadHistory(hours: [], asOf: instant), packets: writers)
        #expect(merged.weekly.readings.map(\.remainingPercent) == [48, 54, 47])
        let chart = HistoryComparison(history: merged.weekly, window: window)
        #expect(chart.points.map(\.remainingPercent) == [48, 47])
    }
}
