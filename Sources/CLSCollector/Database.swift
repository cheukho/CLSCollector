import CSQLite
import Foundation

final class MessageDatabase {
    private var connection: OpaquePointer?
    private let bundleID: String
    private(set) var repairedLegacyRows = 0

    init(path: String, bundleID: String) throws {
        self.bundleID = bundleID

        let fileURL = URL(fileURLWithPath: path)
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )

        let flags = SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2(path, &connection, flags, nil) == SQLITE_OK else {
            let message = connection.flatMap { String(cString: sqlite3_errmsg($0)) }
                ?? "无法打开数据库"
            sqlite3_close(connection)
            connection = nil
            throw CLIError(message)
        }

        sqlite3_busy_timeout(connection, 5_000)
        try execute("PRAGMA journal_mode = WAL;")
        try execute("PRAGMA synchronous = NORMAL;")
        try execute("""
            CREATE TABLE IF NOT EXISTS telegram_messages (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                source TEXT NOT NULL DEFAULT '财联社',
                bundle_id TEXT NOT NULL,
                published_at TEXT,
                displayed_time TEXT,
                content TEXT NOT NULL,
                content_hash TEXT NOT NULL UNIQUE,
                extraction_method TEXT NOT NULL,
                captured_at TEXT NOT NULL,
                raw_text TEXT
            );
            """)
        try execute("""
            CREATE INDEX IF NOT EXISTS idx_telegram_messages_published_at
            ON telegram_messages(published_at DESC);
            """)
        try execute("""
            CREATE INDEX IF NOT EXISTS idx_telegram_messages_captured_at
            ON telegram_messages(captured_at DESC);
            """)
        repairedLegacyRows = try repairLegacyFallbackRows()
    }

    deinit {
        sqlite3_close(connection)
    }

    @discardableResult
    func insert(_ record: CapturedMessageRecord) throws -> Bool {
        let sql = """
            INSERT OR IGNORE INTO telegram_messages (
                bundle_id, published_at, displayed_time, content, content_hash,
                extraction_method, captured_at, raw_text
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?);
            """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(connection, sql, -1, &statement, nil) == SQLITE_OK else {
            throw databaseError()
        }
        defer { sqlite3_finalize(statement) }

        bind(record.bundleID, to: 1, in: statement)
        bind(record.publishedAt.map(TimestampFormatter.iso8601.string(from:)), to: 2, in: statement)
        bind(record.displayedTime, to: 3, in: statement)
        bind(record.content, to: 4, in: statement)
        bind(record.contentHash, to: 5, in: statement)
        bind(record.extractionMethod, to: 6, in: statement)
        bind(TimestampFormatter.iso8601.string(from: record.capturedAt), to: 7, in: statement)
        bind(record.rawText, to: 8, in: statement)

        guard sqlite3_step(statement) == SQLITE_DONE else {
            throw databaseError()
        }
        return sqlite3_changes(connection) > 0
    }

    func allRecords() throws -> [CapturedMessageRecord] {
        let sql = """
            SELECT source, bundle_id, published_at, displayed_time, content,
                   content_hash, extraction_method, captured_at, raw_text
            FROM telegram_messages
            ORDER BY COALESCE(published_at, captured_at), id;
            """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(connection, sql, -1, &statement, nil) == SQLITE_OK else {
            throw databaseError()
        }
        defer { sqlite3_finalize(statement) }

        var records: [CapturedMessageRecord] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            guard let source = columnText(statement, at: 0),
                  let storedBundleID = columnText(statement, at: 1),
                  let content = columnText(statement, at: 4),
                  let contentHash = columnText(statement, at: 5),
                  let extractionMethod = columnText(statement, at: 6),
                  let capturedAtText = columnText(statement, at: 7),
                  let capturedAt = TimestampFormatter.iso8601.date(
                    from: capturedAtText
                  ) else {
                continue
            }

            let publishedAt = columnText(statement, at: 2).flatMap {
                TimestampFormatter.iso8601.date(from: $0)
            }
            records.append(
                CapturedMessageRecord(
                    source: source,
                    bundleID: storedBundleID,
                    publishedAt: publishedAt,
                    displayedTime: columnText(statement, at: 3),
                    content: content,
                    contentHash: contentHash,
                    extractionMethod: extractionMethod,
                    capturedAt: capturedAt,
                    rawText: columnText(statement, at: 8) ?? ""
                )
            )
        }
        return records
    }

    private func repairLegacyFallbackRows() throws -> Int {
        let selectSQL = """
            SELECT id, source, bundle_id, published_at, displayed_time, content,
                   extraction_method, captured_at, raw_text
            FROM telegram_messages
            WHERE extraction_method = 'accessibility_text_fallback'
              AND displayed_time IS NOT NULL
              AND raw_text IS NOT NULL
              AND raw_text <> content;
            """
        var selectStatement: OpaquePointer?
        guard sqlite3_prepare_v2(
            connection,
            selectSQL,
            -1,
            &selectStatement,
            nil
        ) == SQLITE_OK else {
            throw databaseError()
        }
        defer { sqlite3_finalize(selectStatement) }

        var repairs: [(Int64, CapturedMessageRecord)] = []
        while sqlite3_step(selectStatement) == SQLITE_ROW {
            guard let source = columnText(selectStatement, at: 1),
                  let storedBundleID = columnText(selectStatement, at: 2),
                  let displayedTime = columnText(selectStatement, at: 4),
                  let extractionMethod = columnText(selectStatement, at: 6),
                  let capturedAtText = columnText(selectStatement, at: 7),
                  let capturedAt = TimestampFormatter.iso8601.date(from: capturedAtText),
                  let rawText = columnText(selectStatement, at: 8) else {
                continue
            }

            let normalizedRaw = TextNormalizer.normalize(rawText)
            guard !normalizedRaw.hasPrefix(displayedTime) else {
                continue
            }
            let candidate = MessageCandidate(
                publishedAt: nil,
                displayedTime: nil,
                content: normalizedRaw,
                rawText: rawText,
                extractionMethod: extractionMethod
            )
            repairs.append(
                (
                    sqlite3_column_int64(selectStatement, 0),
                    CapturedMessageRecord(
                        candidate: candidate,
                        bundleID: storedBundleID,
                        capturedAt: capturedAt
                    )
                )
            )
            _ = source
        }

        guard !repairs.isEmpty else { return 0 }
        let updateSQL = """
            UPDATE telegram_messages
            SET published_at = NULL,
                displayed_time = NULL,
                content = ?,
                content_hash = ?
            WHERE id = ?;
            """
        var repaired = 0
        for (id, record) in repairs {
            var updateStatement: OpaquePointer?
            guard sqlite3_prepare_v2(
                connection,
                updateSQL,
                -1,
                &updateStatement,
                nil
            ) == SQLITE_OK else {
                throw databaseError()
            }
            defer { sqlite3_finalize(updateStatement) }

            bind(record.content, to: 1, in: updateStatement)
            bind(record.contentHash, to: 2, in: updateStatement)
            sqlite3_bind_int64(updateStatement, 3, id)
            if sqlite3_step(updateStatement) == SQLITE_DONE,
               sqlite3_changes(connection) > 0 {
                repaired += 1
            }
        }
        return repaired
    }

    private func execute(_ sql: String) throws {
        var errorPointer: UnsafeMutablePointer<CChar>?
        guard sqlite3_exec(connection, sql, nil, nil, &errorPointer) == SQLITE_OK else {
            let message = errorPointer.map { String(cString: $0) } ?? "SQLite 执行失败"
            sqlite3_free(errorPointer)
            throw CLIError(message)
        }
    }

    private func databaseError() -> Error {
        let message = connection.flatMap { String(cString: sqlite3_errmsg($0)) }
            ?? "SQLite 操作失败"
        return CLIError(message)
    }

    private func bind(_ value: String?, to index: Int32, in statement: OpaquePointer?) {
        guard let value else {
            sqlite3_bind_null(statement, index)
            return
        }
        sqlite3_bind_text(statement, index, value, -1, Self.sqliteTransient)
    }

    private func columnText(
        _ statement: OpaquePointer?,
        at index: Int32
    ) -> String? {
        guard sqlite3_column_type(statement, index) != SQLITE_NULL,
              let pointer = sqlite3_column_text(statement, index) else {
            return nil
        }
        return String(cString: pointer)
    }

    private static let sqliteTransient = unsafeBitCast(
        -1,
        to: sqlite3_destructor_type.self
    )

}
