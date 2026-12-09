import Foundation
import SQLite3

final class ActivityStore: @unchecked Sendable {
    static let shared = ActivityStore()
    private let lock = NSRecursiveLock()
    private var db: OpaquePointer?
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    private init() {
        let path = Config.home.appendingPathComponent("activity.sqlite").path
        if !FileManager.default.fileExists(atPath: path) {
            _ = FileManager.default.createFile(atPath: path, contents: nil, attributes: [.posixPermissions: 0o600])
        }
        guard sqlite3_open(path, &db) == SQLITE_OK else { close(); return }
        if !exec("""
            PRAGMA journal_mode=WAL;
            PRAGMA foreign_keys=ON;
            CREATE TABLE IF NOT EXISTS snapshots(snapshot_id INTEGER PRIMARY KEY, content TEXT NOT NULL,
                app TEXT NOT NULL, window_title TEXT NOT NULL, url TEXT NOT NULL, domain TEXT NOT NULL,
                captured_at REAL NOT NULL, last_seen_at REAL NOT NULL, duration_s REAL NOT NULL DEFAULT 0,
                sighting_count INTEGER NOT NULL DEFAULT 1, fingerprint TEXT NOT NULL);
            CREATE INDEX IF NOT EXISTS snapshot_hash ON snapshots(fingerprint,last_seen_at DESC);
            CREATE INDEX IF NOT EXISTS snapshots_seen ON snapshots(last_seen_at DESC);
            CREATE VIRTUAL TABLE IF NOT EXISTS snapshots_fts USING fts5(content, app, window_title, url, domain,
                content='snapshots', content_rowid='snapshot_id');
            CREATE TRIGGER IF NOT EXISTS snapshot_insert AFTER INSERT ON snapshots BEGIN
                INSERT INTO snapshots_fts(rowid,content,app,window_title,url,domain)
                VALUES(new.snapshot_id,new.content,new.app,new.window_title,new.url,new.domain);
            END;
            CREATE TRIGGER IF NOT EXISTS snapshot_update AFTER UPDATE OF content ON snapshots BEGIN
                INSERT INTO snapshots_fts(snapshots_fts,rowid,content,app,window_title,url,domain)
                VALUES('delete',old.snapshot_id,old.content,old.app,old.window_title,old.url,old.domain);
                INSERT INTO snapshots_fts(rowid,content,app,window_title,url,domain)
                VALUES(new.snapshot_id,new.content,new.app,new.window_title,new.url,new.domain);
            END;
            CREATE TRIGGER IF NOT EXISTS snapshot_delete AFTER DELETE ON snapshots BEGIN
                INSERT INTO snapshots_fts(snapshots_fts,rowid,content,app,window_title,url,domain)
                VALUES('delete',old.snapshot_id,old.content,old.app,old.window_title,old.url,old.domain);
            END;
            CREATE TABLE IF NOT EXISTS chronicle(level TEXT, period_key REAL, summary_text TEXT NOT NULL,
                snapshot_ids TEXT NOT NULL, is_dirty INTEGER NOT NULL DEFAULT 0, UNIQUE(level,period_key));
            CREATE VIRTUAL TABLE IF NOT EXISTS chronicle_fts USING fts5(summary_text,content='chronicle');
            CREATE TRIGGER IF NOT EXISTS chronicle_insert AFTER INSERT ON chronicle BEGIN
                INSERT INTO chronicle_fts(rowid,summary_text) VALUES(new.rowid,new.summary_text);
            END;
            CREATE TRIGGER IF NOT EXISTS chronicle_update AFTER UPDATE OF summary_text ON chronicle BEGIN
                INSERT INTO chronicle_fts(chronicle_fts,rowid,summary_text) VALUES('delete',old.rowid,old.summary_text);
                INSERT INTO chronicle_fts(rowid,summary_text) VALUES(new.rowid,new.summary_text);
            END;
            CREATE TRIGGER IF NOT EXISTS chronicle_delete AFTER DELETE ON chronicle BEGIN
                INSERT INTO chronicle_fts(chronicle_fts,rowid,summary_text) VALUES('delete',old.rowid,old.summary_text);
            END;
            """) { close(); return }
        let columns = Set(rows("PRAGMA table_info(snapshots)").compactMap { $0["name"] as? String })
        for column in ["focused_role", "focused_name"] where !columns.contains(column) {
            if !exec("ALTER TABLE snapshots ADD COLUMN \(column) TEXT NOT NULL DEFAULT ''") { close(); return }
        }
        prune()
    }

    struct Shot {
        let url: URL, time: Date, source: String
    }

    private static let shotsFolder = Config.home.appendingPathComponent("activity-shots")

    func keep(shot jpeg: Data, from source: String, at date: Date = Date()) {
        guard !Capture.shared.paused else { return }
        let file = Self.shotsFolder.appendingPathComponent("\(Int(date.timeIntervalSince1970 * 1000))-\(source).jpg")
        let files = FileManager.default
        guard (try? files.createDirectory(at: Self.shotsFolder, withIntermediateDirectories: true,
                                          attributes: [.posixPermissions: 0o700])) != nil,
              files.createFile(atPath: file.path, contents: jpeg, attributes: [.posixPermissions: 0o600])
        else { return Log.write("activity: could not keep a screenshot") }
    }

    func shots(since date: Date) -> [Shot] {
        let files = (try? FileManager.default.contentsOfDirectory(at: Self.shotsFolder, includingPropertiesForKeys: nil)) ?? []
        return files.compactMap { url -> Shot? in
            let parts = url.deletingPathExtension().lastPathComponent.split(separator: "-", maxSplits: 1)
            guard parts.count == 2, let ms = Double(parts[0]) else { return nil }
            return Shot(url: url, time: Date(timeIntervalSince1970: ms / 1000), source: String(parts[1]))
        }.filter { $0.time >= date }.sorted { $0.time < $1.time }
    }

    func prune(now: Date = Date()) {
        for shot in shots(since: .distantPast) where now.timeIntervalSince(shot.time) > 86_400 {
            try? FileManager.default.removeItem(at: shot.url)
        }
        write("DELETE FROM snapshots WHERE last_seen_at<?", [now.timeIntervalSince1970 - 7 * 86_400])
    }

    func clear() -> Bool {
        try? FileManager.default.removeItem(at: Self.shotsFolder)
        return transaction { write("DELETE FROM snapshots") && write("DELETE FROM chronicle") }
    }

    private func close() {
        sqlite3_close(db)
        db = nil
    }

    private func exec(_ sql: String) -> Bool {
        guard let db else { return false }
        let result = sqlite3_exec(db, sql, nil, nil, nil)
        if result != SQLITE_OK { print("Activity SQLite error \(result)") }
        return result == SQLITE_OK
    }

    func transaction(_ work: () -> Bool) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard exec("BEGIN IMMEDIATE") else { return false }
        if work(), exec("COMMIT") { return true }
        _ = exec("ROLLBACK")
        return false
    }

    func rows(_ sql: String, _ values: [Any] = []) -> [JSON] {
        var result: [JSON] = []
        _ = statement(sql, values, onRow: { stmt in
            var row: JSON = [:]
            for i in 0..<sqlite3_column_count(stmt) {
                let name = String(cString: sqlite3_column_name(stmt, i))
                switch sqlite3_column_type(stmt, i) {
                case SQLITE_INTEGER: row[name] = Int(sqlite3_column_int64(stmt, i))
                case SQLITE_FLOAT: row[name] = sqlite3_column_double(stmt, i)
                case SQLITE_TEXT: row[name] = String(cString: sqlite3_column_text(stmt, i))
                default: break
                }
            }
            result.append(row)
        })
        return result
    }

    @discardableResult
    func write(_ sql: String, _ values: [Any] = []) -> Bool { statement(sql, values, onRow: { _ in }) }

    private func statement(_ sql: String, _ values: [Any], onRow: (OpaquePointer) -> Void) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { return false }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            print("Activity SQLite prepare error \(sqlite3_errcode(db))")
            return false
        }
        defer { sqlite3_finalize(stmt) }
        for (i, value) in values.enumerated() {
            let index = Int32(i + 1)
            let status: Int32
            switch value {
            case let text as String: status = sqlite3_bind_text(stmt, index, text, -1, Self.transient)
            case let number as Int: status = sqlite3_bind_int64(stmt, index, Int64(number))
            case let number as Double: status = sqlite3_bind_double(stmt, index, number)
            default: return false
            }
            guard status == SQLITE_OK else { return false }
        }
        var status = sqlite3_step(stmt)
        while status == SQLITE_ROW {
            onRow(stmt)
            status = sqlite3_step(stmt)
        }
        if status != SQLITE_DONE { print("Activity SQLite step error \(status)") }
        return status == SQLITE_DONE
    }

    func record(app: String, title: String, url: String, domain: String, content: String,
                focusRole: String, focusName: String,
                fingerprint: String, at date: Date, since: Date?, sameContent: Bool) {
        let now = date.timeIntervalSince1970
        let elapsed = since.map { date.timeIntervalSince($0) } ?? 0
        _ = transaction {
            if let existing = rows("""
                SELECT snapshot_id FROM snapshots WHERE fingerprint=? AND last_seen_at BETWEEN ? AND ?
                ORDER BY last_seen_at DESC LIMIT 1
                """, [fingerprint, now - 300, now]).first?["snapshot_id"] as? Int {
                return write("""
                    UPDATE snapshots SET last_seen_at=?, duration_s=duration_s+?, sighting_count=sighting_count+1
                    WHERE snapshot_id=?
                    """, [now, sameContent ? elapsed : 0, existing])
            } else if since != nil, let open = rows("""
                SELECT snapshot_id FROM snapshots WHERE app=? AND window_title=? AND url=? AND captured_at>=?
                ORDER BY last_seen_at DESC LIMIT 1
                """, [app, title, url, now - 300]).first?["snapshot_id"] as? Int {
                return write("""
                    UPDATE snapshots SET content=?, focused_role=?, focused_name=?, fingerprint=?, last_seen_at=?,
                    sighting_count=sighting_count+1 WHERE snapshot_id=?
                    """, [content, focusRole, focusName, fingerprint, now, open])
            } else {
                return write("""
                    INSERT INTO snapshots(content,app,window_title,url,domain,captured_at,last_seen_at,duration_s,fingerprint,
                    focused_role,focused_name) VALUES(?,?,?,?,?,?,?,?,?,?,?)
                    """, [content, app, title, url, domain, now, now, 0, fingerprint, focusRole, focusName])
            }
        }
    }
}
