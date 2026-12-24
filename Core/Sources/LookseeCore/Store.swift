import Foundation
import SQLite3

/// Keeps what has been read on disk, so images are only looked at once.
public actor Store {
    public enum Failure: Error { case sqlite(String) }

    private nonisolated(unsafe) let database: OpaquePointer
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    public init(at url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var handle: OpaquePointer?
        guard sqlite3_open_v2(url.path(percentEncoded: false), &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK,
              let handle else { throw Failure.sqlite("Could not open \(url.lastPathComponent)") }
        database = handle
        // Another copy may be using the library for a moment. Wait instead of failing.
        sqlite3_busy_timeout(handle, 5000)
        let schema = """
            PRAGMA journal_mode = WAL;
            PRAGMA synchronous = NORMAL;
            CREATE TABLE IF NOT EXISTS images (
                id INTEGER PRIMARY KEY, path TEXT UNIQUE NOT NULL, modified REAL, created REAL, bytes INTEGER,
                width INTEGER, height INTEGER, screenshot INTEGER, stage INTEGER,
                lines BLOB, tags TEXT, summary TEXT, keywords TEXT
            );
            """
        guard sqlite3_exec(handle, schema, nil, nil, nil) == SQLITE_OK else {
            throw Failure.sqlite(String(cString: sqlite3_errmsg(handle)))
        }
        // Libraries from before pictures were looked at. Does nothing when the column is there.
        sqlite3_exec(handle, "ALTER TABLE images ADD COLUMN look BLOB", nil, nil, nil)
    }

    deinit { sqlite3_close_v2(database) }

    public func all() throws -> [ImageRecord] {
        let statement = try prepare("SELECT id, path, modified, created, bytes, width, height, screenshot, stage, lines, tags, summary, keywords, look FROM images")
        defer { sqlite3_finalize(statement) }
        let decoder = JSONDecoder()
        var records: [ImageRecord] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            func text(_ column: Int32) -> String { sqlite3_column_text(statement, column).map { String(cString: $0) } ?? "" }
            func list(_ column: Int32) -> [String] { text(column).split(separator: "\n").map(String.init) }
            func data(_ column: Int32) -> Data {
                sqlite3_column_blob(statement, column).map { Data(bytes: $0, count: Int(sqlite3_column_bytes(statement, column))) } ?? Data()
            }
            records.append(ImageRecord(
                id: sqlite3_column_int64(statement, 0), path: text(1),
                modified: Date(timeIntervalSince1970: sqlite3_column_double(statement, 2)),
                created: Date(timeIntervalSince1970: sqlite3_column_double(statement, 3)),
                byteCount: Int(sqlite3_column_int64(statement, 4)),
                width: Int(sqlite3_column_int64(statement, 5)), height: Int(sqlite3_column_int64(statement, 6)),
                isScreenshot: sqlite3_column_int(statement, 7) != 0,
                stage: ImageRecord.Stage(rawValue: Int(sqlite3_column_int(statement, 8))) ?? .found,
                lines: (try? decoder.decode([TextLine].self, from: data(9))) ?? [], tags: list(10), summary: text(11), keywords: list(12),
                look: data(13)
            ))
        }
        return records
    }

    /// Saves records and returns them with their identifiers filled in.
    @discardableResult
    public func save(_ records: [ImageRecord]) throws -> [ImageRecord] {
        guard !records.isEmpty else { return [] }
        try execute("BEGIN")
        do {
            let statement = try prepare("""
                INSERT INTO images (path, modified, created, bytes, width, height, screenshot, stage, lines, tags, summary, keywords, look)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(path) DO UPDATE SET modified = excluded.modified, created = excluded.created, bytes = excluded.bytes,
                    width = excluded.width, height = excluded.height, screenshot = excluded.screenshot, stage = excluded.stage,
                    lines = excluded.lines, tags = excluded.tags, summary = excluded.summary, keywords = excluded.keywords,
                    look = excluded.look
                RETURNING id
                """)
            defer { sqlite3_finalize(statement) }
            let encoder = JSONEncoder()
            var saved: [ImageRecord] = []
            for var record in records {
                sqlite3_reset(statement)
                sqlite3_bind_text(statement, 1, record.path, -1, Self.transient)
                sqlite3_bind_double(statement, 2, record.modified.timeIntervalSince1970)
                sqlite3_bind_double(statement, 3, record.created.timeIntervalSince1970)
                sqlite3_bind_int64(statement, 4, Int64(record.byteCount))
                sqlite3_bind_int64(statement, 5, Int64(record.width))
                sqlite3_bind_int64(statement, 6, Int64(record.height))
                sqlite3_bind_int(statement, 7, record.isScreenshot ? 1 : 0)
                sqlite3_bind_int(statement, 8, Int32(record.stage.rawValue))
                let lines = try encoder.encode(record.lines)
                _ = lines.withUnsafeBytes { sqlite3_bind_blob(statement, 9, $0.baseAddress, Int32($0.count), Self.transient) }
                sqlite3_bind_text(statement, 10, record.tags.joined(separator: "\n"), -1, Self.transient)
                sqlite3_bind_text(statement, 11, record.summary, -1, Self.transient)
                sqlite3_bind_text(statement, 12, record.keywords.joined(separator: "\n"), -1, Self.transient)
                _ = record.look.withUnsafeBytes { sqlite3_bind_blob(statement, 13, $0.baseAddress, Int32($0.count), Self.transient) }
                guard sqlite3_step(statement) == SQLITE_ROW else { throw failure }
                record.id = sqlite3_column_int64(statement, 0)
                saved.append(record)
            }
            sqlite3_reset(statement)
            try execute("COMMIT")
            return saved
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    public func delete(_ ids: [Int64]) throws {
        guard !ids.isEmpty else { return }
        try execute("BEGIN")
        let statement = try prepare("DELETE FROM images WHERE id = ?")
        for id in ids {
            sqlite3_reset(statement)
            sqlite3_bind_int64(statement, 1, id)
            sqlite3_step(statement)
        }
        sqlite3_finalize(statement)
        try execute("COMMIT")
    }

    private var failure: Failure { .sqlite(String(cString: sqlite3_errmsg(database))) }

    private func execute(_ sql: String) throws {
        guard sqlite3_exec(database, sql, nil, nil, nil) == SQLITE_OK else { throw failure }
    }

    private func prepare(_ sql: String) throws -> OpaquePointer {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK, let statement else { throw failure }
        return statement
    }
}
