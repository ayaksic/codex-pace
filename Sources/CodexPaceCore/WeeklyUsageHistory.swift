import Darwin
import Foundation

public struct WeeklyUsageReading: Hashable, Sendable {
    public let date: Date
    public let remainingPercent: Double
    public let resetsAt: Date

    public init(date: Date, remainingPercent: Double, resetsAt: Date) {
        self.date = date
        self.remainingPercent = remainingPercent
        self.resetsAt = resetsAt
    }

    public func matches(window: UsageWindow) -> Bool {
        // Codex can report the same reset rounded to adjacent seconds.
        abs(resetsAt.timeIntervalSince(window.resetsAt)) <= 1
    }
}

public struct WeeklyUsageHistory: Sendable {
    public let readings: [WeeklyUsageReading]
    public let isPartial: Bool

    public init(readings: [WeeklyUsageReading], isPartial: Bool = false) {
        self.readings = readings
        self.isPartial = isPartial
    }
}

/// Indexes only weekly limit observations in memory. Older sessions can be resumed,
/// so select rollouts by modification time rather than their creation directory.
public actor SessionHistoryReader {
    public static let shared = SessionHistoryReader()
    public static let history = SessionHistoryReader(lookbackDays: HistoryWindow.days + 1)
    private let lookbackDays: Int
    private let codexHome: URL
    private struct FileIndex {
        let inode: UInt64
        let modified: Date
        let size: Int64
        var matchesAccount = false
        var offset: Int64 = 0
        var readings: [WeeklyUsageReading] = []
    }
    private var accountID: String?
    private var files: [URL: FileIndex] = [:]

    public init(codexHome: URL? = nil, lookbackDays: Int = 7) {
        self.lookbackDays = lookbackDays
        self.codexHome = codexHome ?? ProcessInfo.processInfo.environment["CODEX_HOME"].flatMap {
            $0.isEmpty ? nil : URL(fileURLWithPath: $0, isDirectory: true)
        } ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex")
    }

    public func load(asOf now: Date, accountID: String? = nil) throws -> WeeklyUsageHistory {
        if self.accountID != accountID {
            files.removeAll()
            self.accountID = accountID
        }
        let cutoff = now.addingTimeInterval(-Double(lookbackDays) * 86_400)
        let manager = FileManager.default
        var partial = false
        let keys: [URLResourceKey] = [.isRegularFileKey, .contentModificationDateKey]
        var visited = Set<URL>()
        var readings = Set<WeeklyUsageReading>()
        for folder in ["sessions", "archived_sessions"] {
            let directory = codexHome.appendingPathComponent(folder)
            // The archive directory is created only when the first session is archived.
            if folder == "archived_sessions", !manager.fileExists(atPath: directory.path) { continue }
            guard let urls = manager.enumerator(at: directory, includingPropertiesForKeys: keys,
                options: [.skipsHiddenFiles], errorHandler: { _, _ in partial = true; return true })
            else { partial = true; continue }
            for case let url as URL in urls {
                try Task.checkCancellation()
                guard SessionLog.accepts(url) else { continue }
                do {
                    let info = try url.resourceValues(forKeys: Set(keys))
                    guard info.isRegularFile == true, let modified = info.contentModificationDate,
                          modified >= cutoff else { continue }
                    visited.insert(url)
                    try updateFile(url, modified: modified, since: cutoff)
                } catch is CancellationError { throw CancellationError() }
                catch { partial = true }
                if let cached = files[url] {
                    readings.formUnion(cached.readings.filter { $0.date >= cutoff && $0.date <= now })
                }
            }
        }
        if !partial { files = files.filter { visited.contains($0.key) } }
        return WeeklyUsageHistory(readings: readings.sorted { $0.date < $1.date }, isPartial: partial)
    }

    private func updateFile(_ url: URL, modified: Date, since cutoff: Date) throws {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        guard let inode = (attributes[.systemFileNumber] as? NSNumber)?.uint64Value,
              let size = (attributes[.size] as? NSNumber)?.int64Value else { throw CocoaError(.fileReadUnknown) }
        if let cached = files[url], cached.inode == inode, cached.modified == modified, cached.size == size { return }
        var index = FileIndex(inode: inode, modified: modified, size: size)
        if url.pathExtension != "zst", let cached = files[url], cached.inode == inode, cached.size < size {
            index.matchesAccount = cached.matchesAccount
            index.offset = cached.offset
            index.readings = cached.readings.filter { $0.date >= cutoff }
        }
        try Self.read(url, through: size, since: cutoff, accountID: accountID, into: &index)
        files[url] = index
    }

    private static let sessionMeta = Data("\"session_meta\"".utf8)
    private static let tokenCount = Data("\"token_count\"".utf8)
    private static func read(_ url: URL, through end: Int64, since cutoff: Date, accountID: String?, into index: inout FileIndex) throws {
        let decoder = JSONDecoder()
        let offset = try SessionLog.read(url, offset: index.offset, size: end) { line in
            if let accountID {
                if line.prefix(256).range(of: sessionMeta) != nil,
                   let header = try? decoder.decode(Header.self, from: line), header.type == "session_meta" {
                    index.matchesAccount = !accountID.isEmpty && header.payload.creator_account_id == accountID
                    return
                }
                guard index.matchesAccount else { return }
            }
            guard line.range(of: tokenCount) != nil,
                  let event = try? decoder.decode(Event.self, from: line),
                  event.type == "event_msg", event.payload.type == "token_count",
                  let limits = event.payload.rate_limits, limits.limit_id == nil || limits.limit_id == "codex",
                  let date = parseTimestamp(event.timestamp), date >= cutoff else { return }
            for case let window? in [limits.primary, limits.secondary] where window.window_minutes == 10_080 {
                guard let used = window.used_percent, (0...100).contains(used), let reset = window.resets_at else { continue }
                index.readings.append(WeeklyUsageReading(date: date, remainingPercent: 100 - used,
                    resetsAt: Date(timeIntervalSince1970: reset)))
            }
        }
        index.offset = offset
    }

    private static func parseTimestamp(_ value: String) -> Date? {
        (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(value))
            ?? (try? Date.ISO8601FormatStyle().parse(value))
    }

    private struct Header: Decodable {
        let type: String
        let payload: Payload
        struct Payload: Decodable { let creator_account_id: String? }
    }

    private struct Event: Decodable {
        let type, timestamp: String
        let payload: Payload
        struct Payload: Decodable { let type: String; let rate_limits: Limits? }
        struct Limits: Decodable { let limit_id: String?; let primary, secondary: Window? }
        struct Window: Decodable { let window_minutes: Int?; let used_percent, resets_at: Double? }
    }
}
