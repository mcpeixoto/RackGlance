import Foundation
import RackCore
import SQLite3

public enum Resolution: String, Sendable, CaseIterable { case raw, minute, quarterHour }

public struct SeriesPoint: Hashable, Sendable {
    public var timestamp: Date
    public var avg: Double
    public var min: Double
    public var max: Double
    public init(timestamp: Date, avg: Double, min: Double, max: Double) {
        self.timestamp = timestamp; self.avg = avg; self.min = min; self.max = max
    }
}

public struct MetricStoreError: Error, CustomStringConvertible, Sendable {
    public var code: Int32
    public var message: String
    public var description: String { "SQLite error \(code): \(message)" }
}

// SQLite copies the bytes immediately with this destructor, so Swift's temporary C strings are safe to bind.
private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

public final class MetricStore: @unchecked Sendable {
    private static let minuteSize: Double = 60
    private static let quarterSize: Double = 900
    private static let rawRetention: TimeInterval = 24 * 3600
    private static let minuteRetention: TimeInterval = 7 * 86400
    private static let quarterRetention: TimeInterval = 90 * 86400

    // Every access to `db` and the cached statements goes through `queue`: the sqlite handle
    // is opened without full mutex, and statements are not safe to share across threads.
    private let queue = DispatchQueue(label: "RackStore.MetricStore")
    private var db: OpaquePointer?
    private var insertStmt: OpaquePointer?

    public init(path: String) throws {
        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOMUTEX
        let rc = sqlite3_open_v2(path, &handle, flags, nil)
        guard rc == SQLITE_OK, let handle else {
            let msg = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "cannot open \(path)"
            sqlite3_close_v2(handle)
            throw MetricStoreError(code: rc, message: msg)
        }
        db = handle
        do {
            // In-memory databases answer "memory" here; that is expected, not an error.
            try exec("PRAGMA journal_mode=WAL;")
            try exec("PRAGMA synchronous=NORMAL;")
            sqlite3_busy_timeout(handle, 5000)
            try exec("""
                CREATE TABLE IF NOT EXISTS raw(host TEXT NOT NULL, key TEXT NOT NULL, ts REAL NOT NULL, v REAL NOT NULL);
                CREATE INDEX IF NOT EXISTS raw_host_key_ts ON raw(host, key, ts);
                CREATE TABLE IF NOT EXISTS minute(host TEXT NOT NULL, key TEXT NOT NULL, bucket REAL NOT NULL,
                    avg REAL NOT NULL, min REAL NOT NULL, max REAL NOT NULL, n INTEGER NOT NULL,
                    PRIMARY KEY(host, key, bucket));
                CREATE TABLE IF NOT EXISTS quarter(host TEXT NOT NULL, key TEXT NOT NULL, bucket REAL NOT NULL,
                    avg REAL NOT NULL, min REAL NOT NULL, max REAL NOT NULL, n INTEGER NOT NULL,
                    PRIMARY KEY(host, key, bucket));
                """)
            insertStmt = try prepare("INSERT INTO raw(host, key, ts, v) VALUES (?, ?, ?, ?);")
        } catch {
            sqlite3_close_v2(handle)
            db = nil
            throw error
        }
    }

    deinit {
        sqlite3_finalize(insertStmt)
        sqlite3_close_v2(db)
    }

    public func insert(hostID: UUID, sample: MetricSample) throws {
        try queue.sync {
            guard let stmt = insertStmt else { throw MetricStoreError(code: SQLITE_MISUSE, message: "store not open") }
            let host = hostID.uuidString
            let ts = sample.timestamp.timeIntervalSince1970
            try exec("BEGIN IMMEDIATE;")
            do {
                for (key, value) in sample.values where value.isFinite {
                    sqlite3_reset(stmt)
                    sqlite3_clear_bindings(stmt)
                    sqlite3_bind_text(stmt, 1, host, -1, SQLITE_TRANSIENT)
                    sqlite3_bind_text(stmt, 2, key.rawValue, -1, SQLITE_TRANSIENT)
                    sqlite3_bind_double(stmt, 3, ts)
                    sqlite3_bind_double(stmt, 4, value)
                    let rc = sqlite3_step(stmt)
                    guard rc == SQLITE_DONE else { throw lastError(rc) }
                }
                sqlite3_reset(stmt)
                try exec("COMMIT;")
            } catch {
                sqlite3_reset(stmt)
                try? exec("ROLLBACK;")
                throw error
            }
        }
    }

    public func series(hostID: UUID, key: MetricKey, from: Date, to: Date, resolution: Resolution) throws -> [SeriesPoint] {
        let sql: String
        switch resolution {
        case .raw: sql = "SELECT ts, v, v, v FROM raw WHERE host=? AND key=? AND ts BETWEEN ? AND ? ORDER BY ts;"
        case .minute: sql = "SELECT bucket, avg, min, max FROM minute WHERE host=? AND key=? AND bucket BETWEEN ? AND ? ORDER BY bucket;"
        case .quarterHour: sql = "SELECT bucket, avg, min, max FROM quarter WHERE host=? AND key=? AND bucket BETWEEN ? AND ? ORDER BY bucket;"
        }
        return try queue.sync {
            let stmt = try prepare(sql)
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_text(stmt, 1, hostID.uuidString, -1, SQLITE_TRANSIENT)
            sqlite3_bind_text(stmt, 2, key.rawValue, -1, SQLITE_TRANSIENT)
            sqlite3_bind_double(stmt, 3, from.timeIntervalSince1970)
            sqlite3_bind_double(stmt, 4, to.timeIntervalSince1970)
            var points: [SeriesPoint] = []
            while true {
                let rc = sqlite3_step(stmt)
                if rc == SQLITE_DONE { break }
                guard rc == SQLITE_ROW else { throw lastError(rc) }
                points.append(SeriesPoint(
                    timestamp: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 0)),
                    avg: sqlite3_column_double(stmt, 1),
                    min: sqlite3_column_double(stmt, 2),
                    max: sqlite3_column_double(stmt, 3)))
            }
            return points
        }
    }

    public static func resolution(for span: TimeInterval) -> Resolution {
        if span <= 3 * 3600 { return .raw }
        if span <= 3 * 86400 { return .minute }
        return .quarterHour
    }

    public func maintain(now: Date) throws {
        let nowTS = now.timeIntervalSince1970
        try queue.sync {
            try exec("BEGIN IMMEDIATE;")
            do {
                try exec(Self.rollupSQL(table: "minute", size: Self.minuteSize, now: nowTS))
                try exec(Self.rollupSQL(table: "quarter", size: Self.quarterSize, now: nowTS))
                try exec("DELETE FROM raw WHERE ts < \(nowTS - Self.rawRetention);")
                try exec("DELETE FROM minute WHERE bucket < \(nowTS - Self.minuteRetention);")
                try exec("DELETE FROM quarter WHERE bucket < \(nowTS - Self.quarterRetention);")
                try exec("COMMIT;")
            } catch {
                try? exec("ROLLBACK;")
                throw error
            }
        }
    }

    public func deleteHost(_ hostID: UUID) throws {
        try queue.sync {
            try exec("BEGIN IMMEDIATE;")
            do {
                for table in ["raw", "minute", "quarter"] {
                    let stmt = try prepare("DELETE FROM \(table) WHERE host=?;")
                    defer { sqlite3_finalize(stmt) }
                    sqlite3_bind_text(stmt, 1, hostID.uuidString, -1, SQLITE_TRANSIENT)
                    let rc = sqlite3_step(stmt)
                    guard rc == SQLITE_DONE else { throw lastError(rc) }
                }
                try exec("COMMIT;")
            } catch {
                try? exec("ROLLBACK;")
                throw error
            }
        }
    }

    // MARK: - Private

    /// A bucket is complete once its end is at or before `now`; the current one may still be filling.
    /// Using `now` rather than "the newest bucket seen" matters for a host that went offline:
    /// its last bucket would otherwise never roll up and vanish when raw is pruned.
    /// A written bucket is never rewritten (INSERT OR IGNORE, and the scan starts after the last
    /// stored bucket): raw rows older than 24h are pruned, so recomputing an old bucket would
    /// replace a full aggregate with a partial one.
    private static func rollupSQL(table: String, size: Double, now: Double) -> String {
        let bucket = "(CAST(r.ts / \(size) AS INTEGER) * \(size))"
        return """
            INSERT OR IGNORE INTO \(table)(host, key, bucket, avg, min, max, n)
            SELECT r.host, r.key, \(bucket), AVG(r.v), MIN(r.v), MAX(r.v), COUNT(*)
            FROM raw r
            WHERE \(bucket) + \(size) <= \(now)
              AND r.ts >= COALESCE((SELECT MAX(t.bucket) + \(size) FROM \(table) t WHERE t.host = r.host AND t.key = r.key), 0)
            GROUP BY r.host, r.key, \(bucket);
            """
    }

    private func exec(_ sql: String) throws {
        var err: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(db, sql, nil, nil, &err)
        if rc != SQLITE_OK {
            let msg = err.map { String(cString: $0) } ?? "unknown error"
            sqlite3_free(err)
            throw MetricStoreError(code: rc, message: msg)
        }
    }

    private func prepare(_ sql: String) throws -> OpaquePointer {
        var stmt: OpaquePointer?
        let rc = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
        guard rc == SQLITE_OK, let stmt else {
            sqlite3_finalize(stmt)
            throw lastError(rc)
        }
        return stmt
    }

    private func lastError(_ rc: Int32) -> MetricStoreError {
        MetricStoreError(code: rc, message: db.map { String(cString: sqlite3_errmsg($0)) } ?? "store not open")
    }
}
