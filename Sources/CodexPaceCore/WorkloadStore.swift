import CryptoKit
import Darwin
import Foundation
import SQLite3

private enum StoreError: Error { case database, missingOwner }

private func digest(_ value: String) -> String {
    Data(SHA256.hash(data: Data(value.utf8))).base64EncodedString()
}

// Confined to WorkloadStore. Statements never escape the actor.
private final class Database {
    let handle: OpaquePointer
    private var statements = [String: OpaquePointer]()

    init(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var db: OpaquePointer?
        guard sqlite3_open(url.path, &db) == SQLITE_OK, let db else {
            sqlite3_close(db)
            throw StoreError.database
        }
        handle = db
        sqlite3_busy_timeout(db, 3000)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        try run("CREATE TABLE IF NOT EXISTS cursors(file TEXT PRIMARY KEY, state BLOB NOT NULL)")
        try run("""
            CREATE TABLE IF NOT EXISTS usage(
              owner TEXT, session TEXT, counter TEXT, stamp REAL, model TEXT,
              fresh INTEGER, cached INTEGER, output INTEGER, reasoning INTEGER, exhausted INTEGER,
              PRIMARY KEY(owner,session,counter)) WITHOUT ROWID
            """)
        try run("CREATE INDEX IF NOT EXISTS byTime ON usage(owner,stamp)")
        try run("""
            CREATE TABLE IF NOT EXISTS readings(
              owner TEXT, stamp REAL, source TEXT, used REAL, reset REAL, credits TEXT,
              PRIMARY KEY(owner,stamp,source)) WITHOUT ROWID
            """)
    }

    deinit {
        for statement in statements.values { sqlite3_finalize(statement) }
        sqlite3_close(handle)
    }

    func run(_ sql: String, _ values: [Any?] = [], row: (OpaquePointer) throws -> Void = { _ in }) throws {
        if statements[sql] == nil {
            var result: OpaquePointer?
            guard sqlite3_prepare_v2(handle, sql, -1, &result, nil) == SQLITE_OK else { throw StoreError.database }
            statements[sql] = result
        }
        guard let statement = statements[sql] else { throw StoreError.database }
        defer { sqlite3_reset(statement); sqlite3_clear_bindings(statement) }
        for (index, value) in values.enumerated() {
            let i = Int32(index + 1)
            let rc: Int32
            switch value {
            case nil: rc = sqlite3_bind_null(statement, i)
            case let n as Int: rc = sqlite3_bind_int64(statement, i, Int64(n))
            case let n as Double: rc = sqlite3_bind_double(statement, i, n)
            case let s as String:
                rc = sqlite3_bind_text(statement, i, s, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            default: throw StoreError.database
            }
            guard rc == SQLITE_OK else { throw StoreError.database }
        }
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: try row(statement)
            case SQLITE_DONE: return
            default: throw StoreError.database
            }
        }
    }

    // A rolled-back file may leave an extra dirty hour. Re-reading that hour
    // from SQLite is safe. Never consume these marks until a whole load succeeds.
    var changedHours = Set<Int>()

    func insert(_ sql: String, _ values: [Any?], stamp: Double) throws {
        try run(sql, values)
        if sqlite3_changes(handle) > 0 { changedHours.insert(Int(stamp) / 3600 * 3600) }
    }

    func transaction(_ body: () throws -> Void) throws {
        try run("BEGIN IMMEDIATE")
        do { try body(); try run("COMMIT") }
        catch { try? run("ROLLBACK"); throw error }
    }
}

public struct WorkloadHour: Sendable {
    public let date: Date
    public let updates, fresh, cached, output, reasoning, exhausted: Int
    public var tokens: Int { fresh + cached + output }
    public init(date: Date, updates: Int, fresh: Int, cached: Int, output: Int, reasoning: Int, exhausted: Int) {
        self.date = date
        self.updates = updates
        self.fresh = fresh
        self.cached = cached
        self.output = output
        self.reasoning = reasoning
        self.exhausted = exhausted
    }
}

public struct WorkloadHistory: Sendable {
    package var packet: HistoryPacket?
    package var encodedPacket: Data?
    public let hours: [WorkloadHour]
    public let partial: Bool
    public let skipped: Int
    public let asOf: Date
    public let creditChange: Double?
    public init(hours: [WorkloadHour], partial: Bool = false, skipped: Int = 0, asOf: Date, creditChange: Double? = nil) {
        self.hours = hours
        self.partial = partial
        self.skipped = skipped
        self.asOf = asOf
        self.creditChange = creditChange
    }
}

/// Rebuild whole UTC buckets so a late import can replace an existing total.
/// The oldest sync bucket is clipped to the moving cutoff. The newest range
/// starts at the previous partial bucket, including any intervening hours.
private struct AggregationPlan {
    let previousEnd: Double?
    let end: Double
    let changedHours: Set<Int>

    func update<Row>(_ previous: [Row], since start: Double = -.greatestFiniteMagnitude,
                     bucket: Int = 3600, stamp: (Row) -> Int,
                     read: (Double, Double) throws -> [Row]) rethrows -> [Row] {
        guard let previousEnd, previousEnd >= HistoryWindow.duration + 3600, previousEnd < end,
              end - previousEnd < HistoryWindow.duration else {
            return try read(start, end)
        }
        let tail = Int(previousEnd) / bucket * bucket
        guard start < Double(tail) else { return try read(start, end) }
        var changed = Set(changedHours.map { $0 / bucket * bucket })
        let lower = start > 0 ? Int(start) / bucket * bucket : Int.min
        if start > 0 { changed.insert(lower) }
        // Large backfills are cheaper as one indexed range query.
        if changed.count > 64 { return try read(start, end) }
        var result = [Row]()
        result.reserveCapacity(previous.count)
        var index = previous.startIndex
        func reuse(before limit: Int) {
            while index < previous.endIndex {
                let row = previous[index]
                let time = stamp(row)
                guard time < limit else { break }
                if time >= lower && !changed.contains(time / bucket * bucket) { result.append(row) }
                index += 1
            }
        }
        for time in changed.sorted() where time >= lower && time < tail {
            reuse(before: time)
            result += try read(max(start, Double(time)), Double(time + bucket).nextDown)
        }
        reuse(before: tail)
        result += try read(Double(tail), end)
        return result
    }
}

public actor WorkloadStore {
    public static let local: WorkloadStore = {
        let env = ProcessInfo.processInfo.environment["CODEX_HOME"] ?? ""
        let home = env.isEmpty ? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex")
                               : URL(fileURLWithPath: env)
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return WorkloadStore(home: home, file: root.appendingPathComponent("Codex Pace/workload.sqlite"))
    }()

    private let home, file: URL
    private var connection: Database?
    private var cached: WorkloadHistory?
    private var lastOwner: String?
    private var dataVersion: Int64?
    private var firstCredits = [[Int]]()
    private var lastCredits = [[Int]]()
    private var partial = false
    private var skipped = 0

    public init(home: URL, file: URL) {
        self.home = home
        self.file = file
    }

    public func refresh(_ snapshot: PaceSnapshot) throws -> WorkloadHistory {
        guard let id = snapshot.accountID, !id.isEmpty else { throw StoreError.missingOwner }
        let owner = digest(id)
        if connection == nil { connection = try Database(file) }
        guard let db = connection else { throw StoreError.database }
        let window = snapshot.weeklyWindow
        let stamp = snapshot.fetchedAt.timeIntervalSince1970
        try db.insert("INSERT OR IGNORE INTO readings VALUES(?,?,?,?,?,?)",
                   [owner, stamp, "poll", window.usedPercent,
                    window.resetsAt.timeIntervalSince1970, snapshot.creditBalance], stamp: stamp)
        return try load(accountID: id, asOf: snapshot.fetchedAt)
    }

    // Restore local account checks after launch without extending the shared history packet.
    package func allowancePolls(before snapshot: PaceSnapshot, since start: Date) throws -> [WeeklyUsageReading] {
        guard let id = snapshot.accountID, !id.isEmpty else { throw StoreError.missingOwner }
        guard let db = connection else { throw StoreError.database }
        var polls: [WeeklyUsageReading] = []
        try db.run("""
            SELECT stamp,used,reset FROM readings
            WHERE owner=? AND stamp>=? AND stamp<? AND source='poll'
              AND used BETWEEN 0 AND 100 AND reset BETWEEN stamp AND stamp+604801
            ORDER BY stamp
            """, [digest(id), start.timeIntervalSince1970, snapshot.fetchedAt.timeIntervalSince1970]) { row in
                polls.append(WeeklyUsageReading(date: Date(timeIntervalSince1970: sqlite3_column_double(row, 0)),
                    remainingPercent: 100 - sqlite3_column_double(row, 1),
                    resetsAt: Date(timeIntervalSince1970: sqlite3_column_double(row, 2))))
            }
        return polls
    }

    func load(accountID: String, asOf now: Date) throws -> WorkloadHistory {
        guard !accountID.isEmpty else { throw StoreError.missingOwner }
        let owner = digest(accountID)
        if connection == nil { connection = try Database(file) }
        guard let db = connection else { throw StoreError.database }
        // Poll balances can arrive every few seconds. Only aggregate history once a minute.
        if lastOwner == owner, let cached, (0..<60).contains(now.timeIntervalSince(cached.asOf)) {
            return cached
        }
        try scan(db, owner: owner, asOf: now.timeIntervalSince1970)
        // Changes from a different SQLite connection bypass our insert tracking.
        // Read the version before the queries so a racing writer forces a rebuild.
        var version: Int64 = 0
        try db.run("PRAGMA data_version") { version = sqlite3_column_int64($0, 0) }
        let previous = owner == lastOwner && version == dataVersion ? cached : nil
        let plan = AggregationPlan(previousEnd: previous?.asOf.timeIntervalSince1970,
                                   end: now.timeIntervalSince1970, changedHours: db.changedHours)
        var value = try history(db, owner: owner, now: now, plan: plan)
        let local = try packet(db, owner: owner, account: accountID, now: now, plan: plan)
        value.packet = local
        value.encodedPacket = local.encoded()
        dataVersion = version
        db.changedHours.removeAll(keepingCapacity: true)
        lastOwner = owner
        cached = value
        return value
    }

    private struct Cursor: Codable {
        var offset: Int64 = 0
        var modified = 0.0
        var size: Int64 = 0
        var owner: String?
        var session: String?
        var model: String?
        var incomplete = false
        var recoveredBatch: String?
        // nil marks a legacy checkpoint. Zero means scanned with no unidentified activity.
        var lastUnidentifiedUpdate: Double? = 0
    }

    private func scan(_ db: Database, owner: String, asOf end: Double) throws {
        let window = (end - HistoryWindow.duration)...end
        partial = false
        skipped = 0
        for folder in ["sessions", "archived_sessions"] {
            let root = home.appendingPathComponent(folder)
            // A receiving Mac may never have opened a local session.
            var directory = stat()
            if stat(root.path, &directory) != 0 {
                if errno != ENOENT { partial = true }
                continue
            }
            var failed = false
            guard let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil,
                    options: [.skipsHiddenFiles], errorHandler: { _,_ in failed = true; return true })
            else { partial = true; continue }
            for case let url as URL in files where SessionLog.accepts(url) {
                try Task.checkCancellation()
                do {
                    let cursor = try importFile(url, db: db, owner: owner, since: window.lowerBound)
                    if cursor.recoveredBatch == nil, let last = cursor.lastUnidentifiedUpdate,
                       last > 0, window.contains(last) { skipped += 1 }
                    if cursor.incomplete { partial = true }
                } catch is CancellationError { throw CancellationError() }
                catch is StoreError { throw StoreError.database }
                catch { partial = true }
            }
            if failed { partial = true }
        }
    }

    private func importFile(_ url: URL, db: Database, owner: String, since cutoff: Double) throws -> Cursor {
        var info = stat()
        guard lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { throw CocoaError(.fileReadUnknown) }
        let key = Self.cursorKey(info, owner: owner)
        var state = Cursor()
        try db.run("SELECT state FROM cursors WHERE file=?", [key]) { row in
            let text = String(cString: sqlite3_column_text(row, 0))
            state = try JSONDecoder().decode(Cursor.self, from: Data(text.utf8))
        }
        let modified = Double(info.st_mtimespec.tv_sec) + Double(info.st_mtimespec.tv_nsec) / 1e9
        // Recheck recent legacy logs once. Compression or copying can make old activity
        // look recent, so modification time alone must never produce a warning.
        let needsDates = state.lastUnidentifiedUpdate == nil && state.owner == nil
            && state.recoveredBatch == nil && modified >= cutoff
        if state.modified == modified && state.size == info.st_size && !needsDates { return state }
        if needsDates { state = Cursor() }
        state.recoveredBatch = nil
        if info.st_size <= state.size || url.pathExtension == "zst" { state = Cursor() }
        try db.transaction {
            let offset = try SessionLog.read(url, offset: state.offset, size: info.st_size) { line in
                // Rollout headers precede potentially very large tool outputs.
                let head = line.prefix(256)
                guard Self.markers.contains(where: { head.range(of: $0) != nil }) else { return }
                do { try Self.read(line, state: &state, db: db, owner: owner) }
                catch is StoreError { throw StoreError.database }
                catch { state.incomplete = true }
            }
            state.offset = offset
            state.size = info.st_size
            state.modified = modified
            let value = String(decoding: try JSONEncoder().encode(state), as: UTF8.self)
            try db.run("INSERT OR REPLACE INTO cursors VALUES(?,?)", [key, value])
        }
        return state
    }

    private static let markers = ["session_meta","turn_context","token_count"].map { Data("\"\($0)\"".utf8) }

    private static func cursorKey(_ info: stat, owner: String) -> String {
        digest("\(owner)/\(info.st_dev)/\(info.st_ino)/\(info.st_birthtimespec.tv_sec)/\(info.st_birthtimespec.tv_nsec)")
    }

    private struct Update: Encodable {
        let session, counter: String
        let time: Double
        let model: String?
        let fresh, cached, output, reasoning: Int
        let exhausted: Int?
        let reset: Double?

        func insert(into db: Database, owner: String) throws {
            try db.insert("INSERT OR IGNORE INTO usage VALUES(?,?,?,?,?,?,?,?,?,?)",
                [owner, session, counter, time, model, fresh, cached, output, reasoning, exhausted], stamp: time)
        }
    }

    private static func read(_ line: Data, state: inout Cursor, db: Database, owner: String,
                             candidate: ((Update) -> Void)? = nil) throws {
        typealias Object = [String: Any]
        guard let event = try JSONSerialization.jsonObject(with: line) as? Object,
              let payload = event["payload"] as? Object else { return }
        let relevant = candidate == nil ? state.owner == owner : state.owner == nil
        switch event["type"] as? String {
        case "session_meta":
            state.owner = (payload["creator_account_id"] as? String).map(digest)
            state.session = (payload["id"] as? String).map(digest)
            state.model = nil
        case "turn_context":
            state.model = relevant ? payload["model"] as? String : nil
        case "event_msg":
            guard payload["type"] as? String == "token_count", relevant || state.owner == nil else { return }
            let unidentified = state.owner == nil && candidate == nil
            guard unidentified || state.session != nil else { state.incomplete = true; return }
            guard let stamp = event["timestamp"] as? String,
                  let date = (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(stamp))
                      ?? (try? Date.ISO8601FormatStyle().parse(stamp)) else { state.incomplete = true; return }
            let time = date.timeIntervalSince1970
            var used, reset: Double?
            if let limits = payload["rate_limits"] as? Object, (limits["limit_id"] as? String ?? "codex") == "codex" {
                let window = ["primary","secondary"].compactMap { limits[$0] as? Object }
                    .first { $0["window_minutes"] as? Int == 10080 }
                used = window?["used_percent"] as? Double
                reset = window?["resets_at"] as? Double
                if candidate == nil, let session = state.session, !unidentified {
                    let credits = (limits["credits"] as? Object)?["balance"]
                    let balance = credits as? String ?? (credits as? NSNumber)?.stringValue
                    try db.insert("INSERT OR IGNORE INTO readings VALUES(?,?,?,?,?,?)",
                               [owner, time, session, used, reset, balance], stamp: time)
                }
            }
            guard let info = payload["info"] as? Object,
                  let total = info["total_token_usage"] as? Object,
                  let last = info["last_token_usage"] as? Object,
                  let input = last["input_tokens"] as? Int, let output = last["output_tokens"] as? Int,
                  let count = total["total_tokens"] as? Int, count > 0 else { return }
            let cached = last["cached_input_tokens"] as? Int ?? 0
            let reasoning = last["reasoning_output_tokens"] as? Int ?? 0
            // Repeated status reports can carry a prior total with empty component counts.
            guard input != 0 || output != 0 else { return }
            guard cached >= 0, input >= cached, output >= 0, reasoning >= 0 else { state.incomplete = true; return }
            if unidentified {
                state.lastUnidentifiedUpdate = max(state.lastUnidentifiedUpdate ?? 0, time)
                return
            }
            guard let session = state.session else { state.incomplete = true; return }
            let fields = ["input_tokens","cached_input_tokens","output_tokens","reasoning_output_tokens","total_tokens"]
            let counter = fields.map { String(total[$0] as? Int ?? 0) }.joined(separator: "/")
            let update = Update(session: session, counter: counter, time: time, model: state.model,
                fresh: input - cached, cached: cached, output: output, reasoning: reasoning,
                exhausted: used.map { $0 == 100 ? 1 : 0 }, reset: reset)
            if let candidate { candidate(update) }
            else { try update.insert(into: db, owner: owner) }
        default: break
        }
    }


    // Read only account-scoped rows. Polling while idle must never count as
    // work or supply activity coverage for the allowance heatmap.
    private func packet(_ db: Database, owner: String, account: String, now: Date,
                        plan: AggregationPlan) throws -> HistoryPacket {
        var packet = HistoryPacket(account: account, now: now)
        let end = now.timeIntervalSince1970
        let start = end - HistoryWindow.duration
        packet.activity = try plan.update(cached?.packet?.activity ?? [], since: start, stamp: { $0[0] }) { low, high in
            var rows = [[Int]]()
            try db.run("""
                SELECT CAST(stamp/3600 AS INTEGER)*3600,session,count(*),sum(fresh),sum(cached),
                       sum(output),sum(reasoning),sum(exhausted)
                FROM usage WHERE owner=? AND stamp BETWEEN ? AND ? GROUP BY 1,2 ORDER BY 1,2
                """, [owner, low, high]) { row in
                    let session = String(cString: sqlite3_column_text(row,1))
                    guard let id = Data(base64Encoded: session), id.count >= 8 else { return }
                    let tag = id.withUnsafeBytes { Int($0.loadUnaligned(as: Int64.self).littleEndian) }
                    var values = [Int(sqlite3_column_int64(row,0)),tag]
                    for column: Int32 in 2...7 { values.append(Int(sqlite3_column_int64(row,column))) }
                    rows.append(values)
                }
            return rows
        }
        // Preserve the start and end of observed stretches, including sparse
        // hours. Account polls must not turn idle hours into activity.
        packet.allowance = try plan.update(cached?.packet?.allowance ?? [], since: start - 3600,
                                           stamp: { $0[0] }) { low, high in
            // The packet collapses equal readings only within ten-minute slots.
            // No slot straddles an hourly query boundary.
            var segment = HistoryPacket(account: account, now: now)
            try db.run("""
                SELECT stamp,used,reset FROM readings
                WHERE owner=? AND stamp BETWEEN ? AND ? AND source != 'poll'
                  AND used BETWEEN 0 AND 100 AND reset BETWEEN stamp AND stamp+604801
                ORDER BY stamp,source
                """, [owner, low, high]) { row in
                    let point = [Int(sqlite3_column_double(row,0)), Int((sqlite3_column_double(row,1)*1000).rounded()),
                                 Int(sqlite3_column_double(row,2))]
                    segment.observe(point)
                }
            return segment.allowance
        }
        try db.run("""
            SELECT max(stamp),used,reset FROM readings
            WHERE owner=? AND stamp BETWEEN ? AND ? AND source = 'poll'
              AND used BETWEEN 0 AND 100 AND reset BETWEEN stamp AND stamp+604801
            GROUP BY CAST(stamp/60 AS INTEGER) ORDER BY 1
            """, [owner,end-3600,end]) { row in
                packet.polls.append([Int(sqlite3_column_double(row,0)), Int((sqlite3_column_double(row,1)*1000).rounded()),
                                     Int(sqlite3_column_double(row,2))])
            }
        func credits(_ endpoint: String, previous: [[Int]]) throws -> [[Int]] {
            try plan.update(previous, since: start, bucket: 86400, stamp: { $0[0] }) { low, high in
                var rows = [[Int]]()
                try db.run("""
                    SELECT \(endpoint)(stamp),credits FROM readings
                    WHERE owner=? AND stamp BETWEEN ? AND ? AND credits IS NOT NULL
                    GROUP BY CAST(stamp/86400 AS INTEGER) ORDER BY 1
                    """, [owner, low, high]) { row in
                        guard let amount = Double(String(cString: sqlite3_column_text(row,1))),
                              (0...1_000_000_000).contains(amount) else { return }
                        rows.append([Int(sqlite3_column_double(row,0)), Int((amount * 1e6).rounded())])
                    }
                return rows
            }
        }
        let first = try credits("min", previous: firstCredits)
        let last = try credits("max", previous: lastCredits)
        packet.credits = first + last
        firstCredits = first
        lastCredits = last
        return packet
    }

    private func history(_ db: Database, owner: String, now: Date,
                         plan: AggregationPlan) throws -> WorkloadHistory {
        let end = now.timeIntervalSince1970
        let hours = try plan.update(cached?.hours ?? [], stamp: { Int($0.date.timeIntervalSince1970) }) { low, high in
            var rows = [WorkloadHour]()
            try db.run("""
                SELECT CAST(stamp/3600 AS INTEGER)*3600, count(*), sum(fresh), sum(cached),
                       sum(output), sum(reasoning), sum(exhausted)
                FROM usage WHERE owner=? AND stamp BETWEEN ? AND ? GROUP BY 1 ORDER BY 1
                """, [owner, low, high]) { row in
                func value(_ i: Int32) -> Int { Int(sqlite3_column_int64(row,i)) }
                rows.append(WorkloadHour(date: Date(timeIntervalSince1970: sqlite3_column_double(row,0)),
                    updates: value(1), fresh: value(2), cached: value(3), output: value(4),
                    reasoning: value(5), exhausted: value(6)))
            }
            return rows
        }
        var balances = [(Double, Double)]()
        for order in ["ASC","DESC"] {
            try db.run("""
                SELECT credits,stamp FROM readings WHERE owner=? AND stamp BETWEEN ? AND ?
                AND credits IS NOT NULL ORDER BY stamp \(order) LIMIT 1
                """, [owner, end - HistoryWindow.duration, end]) { row in
                if let value = Double(String(cString: sqlite3_column_text(row,0))), value.isFinite {
                    balances.append((value,sqlite3_column_double(row,1)))
                }
            }
        }
        return WorkloadHistory(hours: hours, partial: partial, skipped: skipped, asOf: now,
            creditChange: balances.count == 2 && balances[0].1 < balances[1].1 ? balances[1].0 - balances[0].0 : nil)
    }
}

extension WorkloadStore {
    package struct Recovery {
        package let files, sessions, updates, inserted: Int
        package let fingerprint: String
    }

    // Deliberately separate from refresh. Bind approval to the account, the exact
    // deduplicated rows and their evidence. Never promote inferred rows to readings.
    package func recover(accountID: String, asOf end: Date, approval: String? = nil) throws -> Recovery {
        guard !accountID.isEmpty, FileManager.default.fileExists(atPath: file.path) else {
            throw StoreError.missingOwner
        }
        let owner = digest(accountID)
        let db = try Database(file)
        let high = end.timeIntervalSince1970
        let low = high - HistoryWindow.duration
        var rows = [String: Update]()
        var files = [String: Set<String>]()
        var blocked = Set<String>()
        var checkpoints = [String: String]()
        let emptySession = digest("")
        for folder in ["sessions", "archived_sessions"] {
            let root = home.appendingPathComponent(folder)
            guard FileManager.default.fileExists(atPath: root.path) else { continue }
            var failed = false
            guard let urls = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles], errorHandler: { _, _ in failed = true; return false })
            else { throw CocoaError(.fileReadUnknown) }
            for case let url as URL in urls where SessionLog.accepts(url) {
                var info = stat()
                guard lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
                      Double(info.st_mtimespec.tv_sec + 1) >= low else { continue }
                let key = Self.cursorKey(info, owner: owner)
                var cursor: Cursor?
                try db.run("SELECT state FROM cursors WHERE file=?", [key]) {
                    let json = String(cString: sqlite3_column_text($0, 0))
                    checkpoints[key] = json
                    cursor = try JSONDecoder().decode(Cursor.self, from: Data(json.utf8))
                }
                guard let cursor, cursor.owner == nil, !cursor.incomplete,
                      cursor.size == info.st_size, cursor.modified == Double(info.st_mtimespec.tv_sec)
                        + Double(info.st_mtimespec.tv_nsec) / 1e9 else { continue }
                var state = Cursor()
                _ = try SessionLog.read(url, offset: 0, size: info.st_size) { line in
                    guard Self.markers.contains(where: { line.prefix(256).range(of: $0) != nil }) else { return }
                    try Self.read(line, state: &state, db: db, owner: owner) { row in
                        guard (low...high).contains(row.time), row.session != emptySession else { return }
                        files[row.session, default: []].insert(key)
                        let id = row.session + row.counter
                        if let old = rows[id], old.time <= row.time { return }
                        rows[id] = row
                    }
                    if let session = state.session, state.owner != nil { blocked.insert(session) }
                }
                guard !state.incomplete else { throw CocoaError(.fileReadCorruptFile) }
            }
            if failed { throw CocoaError(.fileReadUnknown) }
        }

        var result: Recovery?
        try db.transaction {
            var verified = Set<Int>(), foreign = Set<Int>()
            try db.run("""
                SELECT DISTINCT owner, CAST(reset AS INTEGER) FROM readings
                WHERE used BETWEEN 0 AND 100 AND reset BETWEEN stamp AND stamp+604801
                  AND reset BETWEEN ? AND ?
                """, [low, high + 604801]) {
                let reset = Int(sqlite3_column_int64($0, 1))
                if String(cString: sqlite3_column_text($0, 0)) == owner { verified.insert(reset) }
                else { foreign.insert(reset) }
            }
            try db.run("""
                SELECT DISTINCT session FROM usage
                UNION SELECT json_extract(state,'$.session') FROM cursors
                WHERE json_extract(state,'$.owner') IS NOT NULL AND json_extract(state,'$.session') IS NOT NULL
                """) {
                blocked.insert(String(cString: sqlite3_column_text($0, 0)))
            }
            var matched = Set<String>()
            for row in rows.values {
                guard let reset = row.reset else { continue }
                guard reset >= row.time, reset <= row.time + 604801 else {
                    blocked.insert(row.session)
                    continue
                }
                let second = Int(reset)
                let nearby = (second - 60)...(second + 60)
                if nearby.contains(where: foreign.contains) || !nearby.contains(where: verified.contains) {
                    blocked.insert(row.session)
                }
                if verified.contains(second) { matched.insert(row.session) }
            }
            matched.subtract(blocked)
            let batch = rows.keys.sorted().compactMap { rows[$0] }.filter { matched.contains($0.session) }
            let recoveredFiles = Set(matched.flatMap { files[$0] ?? [] })
            let unresolved = Set(files.keys.filter { !matched.contains($0) }.flatMap { files[$0] ?? [] })
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            var hash = SHA256()
            hash.update(data: Data(owner.utf8))
            hash.update(data: try encoder.encode(recoveredFiles.sorted()))
            hash.update(data: try encoder.encode(batch))
            let fingerprint = Data(hash.finalize()).base64EncodedString()
            var inserted = 0
            if let approval {
                guard approval == fingerprint, !batch.isEmpty else { throw RecoveryError.changedBatch }
                for row in batch {
                    try row.insert(into: db, owner: owner)
                    guard sqlite3_changes(db.handle) == 1 else { throw RecoveryError.changedBatch }
                    inserted += 1
                }
                // A receipt only affects the skipped count for this unchanged file.
                // It never supplies an owner to future events.
                for key in recoveredFiles.subtracting(unresolved) {
                    guard let original = checkpoints[key] else { throw RecoveryError.changedBatch }
                    var cursor = try JSONDecoder().decode(Cursor.self, from: Data(original.utf8))
                    cursor.recoveredBatch = fingerprint
                    let value = String(decoding: try encoder.encode(cursor), as: UTF8.self)
                    try db.run("UPDATE cursors SET state=? WHERE file=? AND state=?", [value, key, original])
                    guard sqlite3_changes(db.handle) == 1 else { throw RecoveryError.changedBatch }
                }
            }
            result = Recovery(files: recoveredFiles.count,
                sessions: matched.count, updates: batch.count, inserted: inserted, fingerprint: fingerprint)
        }
        if approval != nil { cached = nil }
        guard let result else { throw StoreError.database }
        return result
    }

    enum RecoveryError: Error { case changedBatch }
}
