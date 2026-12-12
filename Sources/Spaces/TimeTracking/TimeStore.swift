import Foundation
import SQLite3
import SpacesCore

/// Tiny SQLite event log (`time.sqlite`, the spec): `events(ts, space, bundle, kind)` + a `meta` key/value table
/// (heartbeat). System sqlite3 is used directly — GRDB would be a network dependency for four queries.
final class TimeStore {
    private var db: OpaquePointer?
    let url: URL
    private static let TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    init(url: URL) {
        self.url = url
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if sqlite3_open(url.path, &db) != SQLITE_OK { Log.error("time: can't open \(url.path)"); db = nil; return }
        exec("PRAGMA journal_mode=WAL")
        exec("CREATE TABLE IF NOT EXISTS events(id INTEGER PRIMARY KEY, ts REAL NOT NULL, space TEXT NOT NULL, bundle TEXT NOT NULL, kind TEXT NOT NULL)")
        exec("CREATE INDEX IF NOT EXISTS events_ts ON events(ts)")
        exec("CREATE TABLE IF NOT EXISTS meta(k TEXT PRIMARY KEY, v TEXT)")
        exec("INSERT OR IGNORE INTO meta(k, v) VALUES('schema', '1')")
    }
    deinit { sqlite3_close(db) }

    @discardableResult
    private func exec(_ sql: String) -> Bool {
        var err: UnsafeMutablePointer<CChar>?
        let ok = sqlite3_exec(db, sql, nil, nil, &err) == SQLITE_OK
        if !ok { Log.error("time: sql \(sql.prefix(60)): \(err.map { String(cString: $0) } ?? "?")"); sqlite3_free(err) }
        return ok
    }

    private func prepare(_ sql: String) -> OpaquePointer? {
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else { Log.error("time: prepare \(sql.prefix(60))"); return nil }
        return st
    }

    func append(_ e: TimeEvent) {
        guard let st = prepare("INSERT INTO events(ts, space, bundle, kind) VALUES(?,?,?,?)") else { return }
        defer { sqlite3_finalize(st) }
        sqlite3_bind_double(st, 1, e.ts)
        sqlite3_bind_text(st, 2, e.space, -1, Self.TRANSIENT)
        sqlite3_bind_text(st, 3, e.bundle, -1, Self.TRANSIENT)
        sqlite3_bind_text(st, 4, e.kind.rawValue, -1, Self.TRANSIENT)
        if sqlite3_step(st) != SQLITE_DONE { Log.error("time: insert failed") }
    }

    private func rows(_ st: OpaquePointer) -> [TimeEvent] {
        var out: [TimeEvent] = []
        while sqlite3_step(st) == SQLITE_ROW {
            func s(_ i: Int32) -> String { sqlite3_column_text(st, i).map { String(cString: $0) } ?? "" }
            guard let k = TimeEvent.Kind(rawValue: s(3)) else { continue }
            out.append(TimeEvent(ts: sqlite3_column_double(st, 0), space: s(1), bundle: s(2), kind: k))
        }
        return out
    }

    /// Events in [from, to) plus the last one before `from` (so a session already running at `from` counts).
    func events(from: Double, to: Double) -> [TimeEvent] {
        var out: [TimeEvent] = []
        if let st = prepare("SELECT ts, space, bundle, kind FROM events WHERE ts < ? ORDER BY ts DESC, id DESC LIMIT 1") {
            sqlite3_bind_double(st, 1, from); out += rows(st); sqlite3_finalize(st)
        }
        if let st = prepare("SELECT ts, space, bundle, kind FROM events WHERE ts >= ? AND ts < ? ORDER BY ts, id") {
            sqlite3_bind_double(st, 1, from); sqlite3_bind_double(st, 2, to); out += rows(st); sqlite3_finalize(st)
        }
        return out
    }

    func last(_ n: Int = 1) -> [TimeEvent] {
        guard let st = prepare("SELECT ts, space, bundle, kind FROM events ORDER BY ts DESC, id DESC LIMIT ?") else { return [] }
        defer { sqlite3_finalize(st) }
        sqlite3_bind_int(st, 1, Int32(n))
        return rows(st).reversed()
    }

    var count: Int {
        guard let st = prepare("SELECT COUNT(*) FROM events") else { return 0 }
        defer { sqlite3_finalize(st) }
        return sqlite3_step(st) == SQLITE_ROW ? Int(sqlite3_column_int64(st, 0)) : 0
    }

    func meta(_ k: String) -> String? {
        guard let st = prepare("SELECT v FROM meta WHERE k = ?") else { return nil }
        defer { sqlite3_finalize(st) }
        sqlite3_bind_text(st, 1, k, -1, Self.TRANSIENT)
        return sqlite3_step(st) == SQLITE_ROW ? sqlite3_column_text(st, 0).map { String(cString: $0) } : nil
    }

    func setMeta(_ k: String, _ v: String) {
        guard let st = prepare("INSERT INTO meta(k, v) VALUES(?, ?) ON CONFLICT(k) DO UPDATE SET v = excluded.v") else { return }
        defer { sqlite3_finalize(st) }
        sqlite3_bind_text(st, 1, k, -1, Self.TRANSIENT); sqlite3_bind_text(st, 2, v, -1, Self.TRANSIENT)
        sqlite3_step(st)
    }
}
