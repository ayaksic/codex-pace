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
        try db.run("INSERT OR IGNORE INTO readings VALUES(?,?,?,?,?,?)",
                   [owner, snapshot.fetchedAt.timeIntervalSince1970, "poll", window.usedPercent,
                    window.resetsAt.timeIntervalSince1970, snapshot.creditBalance])
        return try load(accountID: id, asOf: snapshot.fetchedAt)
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
        try scan(db, owner: owner)
        var value = try history(db, owner: owner, now: now)
        let local = try packet(db, owner: owner, account: accountID, now: now)
        value.packet = local
        value.encodedPacket = local.encoded()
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
    }

    private func scan(_ db: Database, owner: String) throws {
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
            for case let url as URL in files where url.pathExtension == "jsonl" {
                try Task.checkCancellation()
                do {
                    let cursor = try importFile(url, db: db, owner: owner)
                    if cursor.owner == nil { skipped += 1 }
                    if cursor.incomplete { partial = true }
                } catch is CancellationError { throw CancellationError() }
                catch is StoreError { throw StoreError.database }
                catch { partial = true }
            }
            if failed { partial = true }
        }
    }

    private func importFile(_ url: URL, db: Database, owner: String) throws -> Cursor {
        var info = stat()
        guard lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { throw CocoaError(.fileReadUnknown) }
        let key = digest("\(owner)/\(info.st_dev)/\(info.st_ino)/\(info.st_birthtimespec.tv_sec)/\(info.st_birthtimespec.tv_nsec)")
        var state = Cursor()
        try db.run("SELECT state FROM cursors WHERE file=?", [key]) { row in
            let text = String(cString: sqlite3_column_text(row, 0))
            state = try JSONDecoder().decode(Cursor.self, from: Data(text.utf8))
        }
        let modified = Double(info.st_mtimespec.tv_sec) + Double(info.st_mtimespec.tv_nsec) / 1e9
        if state.modified == modified && state.size == info.st_size { return state }
        if info.st_size <= state.size { state = Cursor() }
        guard let stream = fopen(url.path, "r") else { throw CocoaError(.fileReadUnknown) }
        var buffer: UnsafeMutablePointer<CChar>?
        var capacity = 0
        defer { free(buffer); fclose(stream) }
        guard fseeko(stream, state.offset, SEEK_SET) == 0 else { throw CocoaError(.fileReadUnknown) }
        try db.transaction {
            while state.offset < info.st_size {
                try Task.checkCancellation()
                let count = getline(&buffer, &capacity, stream)
                guard count > 0, let buffer else { throw CocoaError(.fileReadUnknown) }
                guard buffer[count - 1] == 10 else { break }
                state.offset += Int64(count)
                let line = Data(bytesNoCopy: buffer, count: count, deallocator: .none)
                // Rollout headers precede potentially very large tool outputs.
                let head = line.prefix(256)
                guard Self.markers.contains(where: { head.range(of: $0) != nil }) else { continue }
                do { try Self.read(line, state: &state, db: db, owner: owner) }
                catch is StoreError { throw StoreError.database }
                catch { state.incomplete = true }
            }
            state.size = info.st_size
            state.modified = modified
            let value = String(decoding: try JSONEncoder().encode(state), as: UTF8.self)
            try db.run("INSERT OR REPLACE INTO cursors VALUES(?,?)", [key, value])
        }
        return state
    }

    private static let markers = ["session_meta","turn_context","token_count"].map { Data("\"\($0)\"".utf8) }

    private static func read(_ line: Data, state: inout Cursor, db: Database, owner: String) throws {
        typealias Object = [String: Any]
        guard let event = try JSONSerialization.jsonObject(with: line) as? Object,
              let payload = event["payload"] as? Object else { return }
        switch event["type"] as? String {
        case "session_meta":
            state.owner = (payload["creator_account_id"] as? String).map(digest)
            state.session = (payload["id"] as? String).map(digest)
            state.model = nil
        case "turn_context":
            state.model = state.owner == owner ? payload["model"] as? String : nil
        case "event_msg":
            guard payload["type"] as? String == "token_count", state.owner == owner else { return }
            guard let session = state.session, let stamp = event["timestamp"] as? String,
                  let date = (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(stamp))
                      ?? (try? Date.ISO8601FormatStyle().parse(stamp)) else { state.incomplete = true; return }
            let time = date.timeIntervalSince1970
            var used: Double?
            if let limits = payload["rate_limits"] as? Object, (limits["limit_id"] as? String ?? "codex") == "codex" {
                let window = ["primary","secondary"].compactMap { limits[$0] as? Object }
                    .first { $0["window_minutes"] as? Int == 10080 }
                used = window?["used_percent"] as? Double
                let credits = (limits["credits"] as? Object)?["balance"]
                let balance = credits as? String ?? (credits as? NSNumber)?.stringValue
                try db.run("INSERT OR IGNORE INTO readings VALUES(?,?,?,?,?,?)",
                           [owner, time, session, used, window?["resets_at"] as? Double, balance])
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
            let fields = ["input_tokens","cached_input_tokens","output_tokens","reasoning_output_tokens","total_tokens"]
            let counter = fields.map { String(total[$0] as? Int ?? 0) }.joined(separator: "/")
            try db.run("INSERT OR IGNORE INTO usage VALUES(?,?,?,?,?,?,?,?,?,?)",
                       [owner, session, counter, time, state.model, input - cached, cached,
                        output, reasoning, used.map { $0 == 100 ? 1 : 0 }])
        default: break
        }
    }


    // Read only account-scoped rows. Polling while idle must never count as
    // work or supply activity coverage for the allowance heatmap.
    private func packet(_ db: Database, owner: String, account: String, now: Date) throws -> HistoryPacket {
        var packet = HistoryPacket(account: account, now: now)
        let end = now.timeIntervalSince1970
        let start = end - HistoryWindow.duration
        try db.run("""
            SELECT CAST(stamp/3600 AS INTEGER)*3600,session,count(*),sum(fresh),sum(cached),
                   sum(output),sum(reasoning),sum(exhausted)
            FROM usage WHERE owner=? AND stamp BETWEEN ? AND ? GROUP BY 1,2 ORDER BY 1,2
            """, [owner, start, end]) { row in
                let session = String(cString: sqlite3_column_text(row,1))
                guard let id = Data(base64Encoded: session), id.count >= 8 else { return }
                let tag = id.withUnsafeBytes { Int($0.loadUnaligned(as: Int64.self).littleEndian) }
                var values = [Int(sqlite3_column_int64(row,0)),tag]
                for column: Int32 in 2...7 { values.append(Int(sqlite3_column_int64(row,column))) }
                packet.activity.append(values)
            }
        // Preserve the start and end of observed stretches, including sparse
        // hours. Account polls must not turn idle hours into activity.
        try db.run("""
            SELECT stamp,used,reset FROM readings
            WHERE owner=? AND stamp BETWEEN ? AND ? AND source != 'poll'
              AND used BETWEEN 0 AND 100 AND reset BETWEEN stamp AND stamp+604801
            ORDER BY stamp,source
            """, [owner,start-3600,end]) { row in
                let point = [Int(sqlite3_column_double(row,0)), Int((sqlite3_column_double(row,1)*1000).rounded()),
                             Int(sqlite3_column_double(row,2))]
                packet.observe(point)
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
        for endpoint in ["min","max"] {
            try db.run("""
                SELECT \(endpoint)(stamp),credits FROM readings
                WHERE owner=? AND stamp BETWEEN ? AND ? AND credits IS NOT NULL
                GROUP BY CAST(stamp/86400 AS INTEGER) ORDER BY 1
                """, [owner,start,end]) { row in
                    guard let amount = Double(String(cString: sqlite3_column_text(row,1))),
                          (0...1_000_000_000).contains(amount) else { return }
                    packet.credits.append([Int(sqlite3_column_double(row,0)), Int((amount * 1e6).rounded())])
                }
        }
        return packet
    }

    private func history(_ db: Database, owner: String, now: Date) throws -> WorkloadHistory {
        var hours = [WorkloadHour]()
        let end = now.timeIntervalSince1970
        try db.run("""
            SELECT CAST(stamp/3600 AS INTEGER)*3600, count(*), sum(fresh), sum(cached),
                   sum(output), sum(reasoning), sum(exhausted)
            FROM usage WHERE owner=? AND stamp<=? GROUP BY 1 ORDER BY 1
            """, [owner,end]) { row in
            func value(_ i: Int32) -> Int { Int(sqlite3_column_int64(row,i)) }
            hours.append(WorkloadHour(date: Date(timeIntervalSince1970: sqlite3_column_double(row,0)),
                updates: value(1), fresh: value(2), cached: value(3), output: value(4),
                reasoning: value(5), exhausted: value(6)))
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
