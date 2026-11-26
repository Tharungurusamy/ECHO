import Foundation
import SQLite3

private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// Local, ACID-safe SQLite-backed `MemoryRepository` with versioned schema migrations,
/// POSIX directory/file protection (`0700`/`0600`), and corruption quarantine recovery.
@MainActor
public final class SQLiteMemoryStore: MemoryRepository {
    public let configuration: MemoryConfiguration
    public let storageURL: URL?
    public private(set) var didRecoverFromCorruption: Bool = false

    private var db: OpaquePointer?

    public static func defaultStorageURL() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport
            .appendingPathComponent("ECHO", isDirectory: true)
            .appendingPathComponent("memory", isDirectory: true)
            .appendingPathComponent("echo_memory.sqlite3", isDirectory: false)
    }

    public init(
        storageURL: URL = SQLiteMemoryStore.defaultStorageURL(),
        configuration: MemoryConfiguration = MemoryConfiguration()
    ) throws {
        self.storageURL = storageURL
        self.configuration = configuration
        try openAndInitialize(at: storageURL)
    }

    isolated deinit {
        shutdown()
    }

    public func shutdown() {
        if let handle = db {
            sqlite3_close_v2(handle)
            db = nil
        }
    }

    public func schemaVersion() throws -> Int {
        let db = try requireConnection()
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "PRAGMA user_version;", -1, &stmt, nil) == SQLITE_OK else {
            throw lastSQLiteError(on: db, context: "Failed to read schema user_version")
        }
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_step(stmt) == SQLITE_ROW else {
            throw lastSQLiteError(on: db, context: "Failed to step schema user_version")
        }
        return Int(sqlite3_column_int(stmt, 0))
    }

    public func countMemories(includeDeleted: Bool) throws -> Int {
        let db = try requireConnection()
        let sql = includeDeleted
            ? "SELECT COUNT(*) FROM memories;"
            : "SELECT COUNT(*) FROM memories WHERE status != 'deleted';"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw lastSQLiteError(on: db, context: "Failed to prepare memory count")
        }
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_step(stmt) == SQLITE_ROW else {
            throw lastSQLiteError(on: db, context: "Failed to step memory count")
        }
        return Int(sqlite3_column_int64(stmt, 0))
    }

    public func upsert(_ record: MemoryRecord) throws {
        let db = try requireConnection()
        let tagsJSON = try encodeTags(record.tags)

        let sql = """
        INSERT INTO memories (
            id, category, content, normalized_content, source, status,
            confidence, importance, created_at, updated_at, last_accessed_at,
            access_count, expires_at, tags_json, schema_version, provenance_note, summary_key
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(id) DO UPDATE SET
            category = excluded.category,
            content = excluded.content,
            normalized_content = excluded.normalized_content,
            source = excluded.source,
            status = excluded.status,
            confidence = excluded.confidence,
            importance = excluded.importance,
            updated_at = excluded.updated_at,
            last_accessed_at = excluded.last_accessed_at,
            access_count = excluded.access_count,
            expires_at = excluded.expires_at,
            tags_json = excluded.tags_json,
            schema_version = excluded.schema_version,
            provenance_note = excluded.provenance_note,
            summary_key = excluded.summary_key;
        """

        try inTransaction(db: db) {
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                throw lastSQLiteError(on: db, context: "Failed to prepare upsert")
            }
            defer { sqlite3_finalize(stmt) }

            bindText(stmt, index: 1, value: record.id.uuidString)
            bindText(stmt, index: 2, value: record.category.rawValue)
            bindText(stmt, index: 3, value: record.content)
            bindText(stmt, index: 4, value: record.normalizedContent)
            bindText(stmt, index: 5, value: record.source.rawValue)
            bindText(stmt, index: 6, value: record.status.rawValue)
            sqlite3_bind_double(stmt, 7, record.confidence)
            sqlite3_bind_double(stmt, 8, record.importance)
            sqlite3_bind_double(stmt, 9, record.createdAt.timeIntervalSince1970)
            sqlite3_bind_double(stmt, 10, record.updatedAt.timeIntervalSince1970)
            sqlite3_bind_double(stmt, 11, record.lastAccessedAt.timeIntervalSince1970)
            sqlite3_bind_int64(stmt, 12, Int64(record.accessCount))
            if let expiresAt = record.expiresAt {
                sqlite3_bind_double(stmt, 13, expiresAt.timeIntervalSince1970)
            } else {
                sqlite3_bind_null(stmt, 13)
            }
            bindText(stmt, index: 14, value: tagsJSON)
            sqlite3_bind_int(stmt, 15, Int32(record.schemaVersion))
            bindOptionalText(stmt, index: 16, value: record.provenanceNote)
            bindOptionalText(stmt, index: 17, value: record.summaryKey)

            guard sqlite3_step(stmt) == SQLITE_DONE else {
                throw lastSQLiteError(on: db, context: "Failed to step upsert")
            }
        }
    }

    public func fetch(id: UUID) throws -> MemoryRecord? {
        let db = try requireConnection()
        let sql = """
        SELECT id, category, content, source, status, confidence, importance,
               created_at, updated_at, last_accessed_at, access_count, expires_at,
               tags_json, schema_version, provenance_note, summary_key
        FROM memories WHERE id = ? LIMIT 1;
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw lastSQLiteError(on: db, context: "Failed to prepare fetch(id:)")
        }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, index: 1, value: id.uuidString)
        if sqlite3_step(stmt) == SQLITE_ROW {
            return try decodeRecord(stmt: stmt)
        }
        return nil
    }

    public func fetchAll(includeDeleted: Bool) throws -> [MemoryRecord] {
        let db = try requireConnection()
        let whereClause = includeDeleted ? "" : "WHERE status != 'deleted'"
        let sql = """
        SELECT id, category, content, source, status, confidence, importance,
               created_at, updated_at, last_accessed_at, access_count, expires_at,
               tags_json, schema_version, provenance_note, summary_key
        FROM memories
        \(whereClause)
        ORDER BY updated_at DESC, created_at DESC;
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw lastSQLiteError(on: db, context: "Failed to prepare fetchAll")
        }
        defer { sqlite3_finalize(stmt) }

        var records: [MemoryRecord] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            records.append(try decodeRecord(stmt: stmt))
        }
        return records
    }

    public func fetchFiltered(
        category: MemoryCategory?,
        source: MemorySource?,
        statuses: Set<MemoryStatus>,
        normalizedTextSubstring: String?,
        limit: Int
    ) throws -> [MemoryRecord] {
        let db = try requireConnection()
        let validStatuses = statuses.subtracting([.deleted])
        if validStatuses.isEmpty {
            return []
        }

        var conditions: [String] = []
        var bindings: [String] = []

        let placeholders = validStatuses.map { _ in "?" }.joined(separator: ", ")
        conditions.append("status IN (\(placeholders))")
        for status in validStatuses.sorted(by: { $0.rawValue < $1.rawValue }) {
            bindings.append(status.rawValue)
        }

        if let category {
            conditions.append("category = ?")
            bindings.append(category.rawValue)
        }
        if let source {
            conditions.append("source = ?")
            bindings.append(source.rawValue)
        }
        if let normalizedTextSubstring, !normalizedTextSubstring.isEmpty {
            conditions.append("normalized_content LIKE ?")
            bindings.append("%\(normalizedTextSubstring)%")
        }

        let boundedLimit = min(max(1, limit), configuration.maxRetrievalLimit)
        let sql = """
        SELECT id, category, content, source, status, confidence, importance,
               created_at, updated_at, last_accessed_at, access_count, expires_at,
               tags_json, schema_version, provenance_note, summary_key
        FROM memories
        WHERE \(conditions.joined(separator: " AND "))
        ORDER BY importance DESC, updated_at DESC
        LIMIT ?;
        """

        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw lastSQLiteError(on: db, context: "Failed to prepare fetchFiltered")
        }
        defer { sqlite3_finalize(stmt) }

        for (offset, value) in bindings.enumerated() {
            bindText(stmt, index: Int32(offset + 1), value: value)
        }
        sqlite3_bind_int(stmt, Int32(bindings.count + 1), Int32(boundedLimit))

        var records: [MemoryRecord] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            records.append(try decodeRecord(stmt: stmt))
        }
        return records
    }

    public func findNormalizedMatch(
        category: MemoryCategory,
        normalizedContent: String,
        excludeID: UUID?
    ) throws -> MemoryRecord? {
        let db = try requireConnection()
        let excludeClause = excludeID != nil ? "AND id != ?" : ""
        let sql = """
        SELECT id, category, content, source, status, confidence, importance,
               created_at, updated_at, last_accessed_at, access_count, expires_at,
               tags_json, schema_version, provenance_note, summary_key
        FROM memories
        WHERE category = ? AND normalized_content = ? AND status != 'deleted' \(excludeClause)
        ORDER BY CASE source
            WHEN 'explicitUser' THEN 4
            WHEN 'imported' THEN 3
            WHEN 'derivedSummary' THEN 2
            ELSE 1 END DESC, updated_at DESC
        LIMIT 1;
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw lastSQLiteError(on: db, context: "Failed to prepare findNormalizedMatch")
        }
        defer { sqlite3_finalize(stmt) }

        bindText(stmt, index: 1, value: category.rawValue)
        bindText(stmt, index: 2, value: normalizedContent)
        if let excludeID {
            bindText(stmt, index: 3, value: excludeID.uuidString)
        }

        if sqlite3_step(stmt) == SQLITE_ROW {
            return try decodeRecord(stmt: stmt)
        }
        return nil
    }

    public func softDelete(id: UUID, at timestamp: Date) throws -> Bool {
        let db = try requireConnection()
        var didChange = false
        try inTransaction(db: db) {
            let updateSQL = """
            UPDATE memories SET status = 'deleted', updated_at = ?
            WHERE id = ? AND status != 'deleted';
            """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, updateSQL, -1, &stmt, nil) == SQLITE_OK else {
                throw lastSQLiteError(on: db, context: "Failed to prepare softDelete")
            }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_double(stmt, 1, timestamp.timeIntervalSince1970)
            bindText(stmt, index: 2, value: id.uuidString)
            guard sqlite3_step(stmt) == SQLITE_DONE else {
                throw lastSQLiteError(on: db, context: "Failed to execute softDelete")
            }
            didChange = sqlite3_changes(db) > 0

            // Maintain relationship hygiene so no active link references a deleted record.
            let cleanupRelSQL = "DELETE FROM memory_relationships WHERE source_id = ? OR target_id = ?;"
            var relStmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, cleanupRelSQL, -1, &relStmt, nil) == SQLITE_OK else {
                throw lastSQLiteError(on: db, context: "Failed to prepare relationship cleanup")
            }
            defer { sqlite3_finalize(relStmt) }
            bindText(relStmt, index: 1, value: id.uuidString)
            bindText(relStmt, index: 2, value: id.uuidString)
            guard sqlite3_step(relStmt) == SQLITE_DONE else {
                throw lastSQLiteError(on: db, context: "Failed to cleanup relationships on softDelete")
            }
        }
        return didChange
    }

    public func hardDelete(id: UUID) throws -> Bool {
        let db = try requireConnection()
        var removed = false
        try inTransaction(db: db) {
            let sql = "DELETE FROM memories WHERE id = ?;"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                throw lastSQLiteError(on: db, context: "Failed to prepare hardDelete")
            }
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, index: 1, value: id.uuidString)
            guard sqlite3_step(stmt) == SQLITE_DONE else {
                throw lastSQLiteError(on: db, context: "Failed to execute hardDelete")
            }
            removed = sqlite3_changes(db) > 0
        }
        return removed
    }

    public func purgeDeleted(olderThan cutoff: Date) throws -> Int {
        let db = try requireConnection()
        var count = 0
        try inTransaction(db: db) {
            let sql = "DELETE FROM memories WHERE status = 'deleted' AND updated_at <= ?;"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                throw lastSQLiteError(on: db, context: "Failed to prepare purgeDeleted")
            }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_double(stmt, 1, cutoff.timeIntervalSince1970)
            guard sqlite3_step(stmt) == SQLITE_DONE else {
                throw lastSQLiteError(on: db, context: "Failed to execute purgeDeleted")
            }
            count = Int(sqlite3_changes(db))
        }
        return count
    }

    public func clearAll() throws {
        let db = try requireConnection()
        try inTransaction(db: db) {
            try execute(sql: "DELETE FROM memory_relationships;", on: db)
            try execute(sql: "DELETE FROM memories;", on: db)
        }
    }

    public func addRelationship(_ relationship: MemoryRelationship) throws {
        let db = try requireConnection()
        guard relationship.sourceID != relationship.targetID else {
            throw MemoryError.relationshipSelfReference
        }

        guard let source = try fetch(id: relationship.sourceID), source.status != .deleted else {
            throw MemoryError.notFound(relationship.sourceID)
        }
        guard let target = try fetch(id: relationship.targetID), target.status != .deleted else {
            throw MemoryError.notFound(relationship.targetID)
        }

        let sourceLinks = try fetchRelationships(for: relationship.sourceID)
        if sourceLinks.count >= configuration.maxRelationshipsPerMemory {
            throw MemoryError.relationshipLimitExceeded(relationship.sourceID)
        }
        let targetLinks = try fetchRelationships(for: relationship.targetID)
        if targetLinks.count >= configuration.maxRelationshipsPerMemory {
            throw MemoryError.relationshipLimitExceeded(relationship.targetID)
        }

        let sql = """
        INSERT INTO memory_relationships (id, source_id, target_id, relationship_type, created_at)
        VALUES (?, ?, ?, ?, ?)
        ON CONFLICT(source_id, target_id, relationship_type) DO NOTHING;
        """
        try inTransaction(db: db) {
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                throw lastSQLiteError(on: db, context: "Failed to prepare addRelationship")
            }
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, index: 1, value: relationship.id.uuidString)
            bindText(stmt, index: 2, value: relationship.sourceID.uuidString)
            bindText(stmt, index: 3, value: relationship.targetID.uuidString)
            bindText(stmt, index: 4, value: relationship.type.rawValue)
            sqlite3_bind_double(stmt, 5, relationship.createdAt.timeIntervalSince1970)
            guard sqlite3_step(stmt) == SQLITE_DONE else {
                throw lastSQLiteError(on: db, context: "Failed to execute addRelationship")
            }
        }
    }

    public func removeRelationship(id: UUID) throws -> Bool {
        let db = try requireConnection()
        var removed = false
        try inTransaction(db: db) {
            let sql = "DELETE FROM memory_relationships WHERE id = ?;"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                throw lastSQLiteError(on: db, context: "Failed to prepare removeRelationship")
            }
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, index: 1, value: id.uuidString)
            guard sqlite3_step(stmt) == SQLITE_DONE else {
                throw lastSQLiteError(on: db, context: "Failed to execute removeRelationship")
            }
            removed = sqlite3_changes(db) > 0
        }
        return removed
    }

    public func fetchRelationships(for memoryID: UUID) throws -> [MemoryRelationship] {
        let db = try requireConnection()
        let sql = """
        SELECT r.id, r.source_id, r.target_id, r.relationship_type, r.created_at
        FROM memory_relationships r
        JOIN memories s ON s.id = r.source_id AND s.status != 'deleted'
        JOIN memories t ON t.id = r.target_id AND t.status != 'deleted'
        WHERE r.source_id = ? OR r.target_id = ?
        ORDER BY r.created_at DESC;
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw lastSQLiteError(on: db, context: "Failed to prepare fetchRelationships")
        }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, index: 1, value: memoryID.uuidString)
        bindText(stmt, index: 2, value: memoryID.uuidString)

        var list: [MemoryRelationship] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            list.append(try decodeRelationship(stmt: stmt))
        }
        return list
    }

    public func fetchAllRelationships() throws -> [MemoryRelationship] {
        let db = try requireConnection()
        let sql = """
        SELECT r.id, r.source_id, r.target_id, r.relationship_type, r.created_at
        FROM memory_relationships r
        JOIN memories s ON s.id = r.source_id AND s.status != 'deleted'
        JOIN memories t ON t.id = r.target_id AND t.status != 'deleted'
        ORDER BY r.created_at ASC;
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw lastSQLiteError(on: db, context: "Failed to prepare fetchAllRelationships")
        }
        defer { sqlite3_finalize(stmt) }

        var list: [MemoryRelationship] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            list.append(try decodeRelationship(stmt: stmt))
        }
        return list
    }

    // MARK: - Open, Migration & Corruption Recovery

    private func openAndInitialize(at url: URL) throws {
        try ensureSecureDirectory(at: url.deletingLastPathComponent())

        do {
            try openVerifyAndMigrate(at: url)
        } catch let error as MemoryError {
            guard configuration.recoverOnCorruption else {
                throw error
            }
            try quarantineCorruptDatabase(at: url)
            didRecoverFromCorruption = true
            try openVerifyAndMigrate(at: url)
        }
    }

    private func openVerifyAndMigrate(at url: URL) throws {
        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE
        guard sqlite3_open_v2(url.path, &handle, flags, nil) == SQLITE_OK, let openedDB = handle else {
            let message = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "unknown error"
            if let handle { sqlite3_close_v2(handle) }
            throw MemoryError.corruptStorage("Unable to open memory database: \(message)")
        }

        do {
            try execute(sql: "PRAGMA foreign_keys = ON;", on: openedDB)
            try execute(sql: "PRAGMA journal_mode = WAL;", on: openedDB)
            try execute(sql: "PRAGMA synchronous = NORMAL;", on: openedDB)
            try verifyQuickCheck(on: openedDB)
            self.db = openedDB
            try applyMigrations(on: openedDB)
            try enforceFilePermissions(at: url)
        } catch {
            sqlite3_close_v2(openedDB)
            self.db = nil
            throw error
        }
    }

    private func verifyQuickCheck(on db: OpaquePointer) throws {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "PRAGMA quick_check;", -1, &stmt, nil) == SQLITE_OK else {
            throw MemoryError.corruptStorage("SQLite quick_check failed to prepare")
        }
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_step(stmt) == SQLITE_ROW,
              let cText = sqlite3_column_text(stmt, 0),
              String(cString: cText).lowercased() == "ok" else {
            throw MemoryError.corruptStorage("SQLite quick_check reported database corruption")
        }
    }

    private func applyMigrations(on db: OpaquePointer) throws {
        var version = try schemaVersion()

        if version > MemoryConfiguration.currentSchemaVersion {
            throw MemoryError.corruptStorage("Unsupported future memory schema version: \(version)")
        }

        if version == 0 {
            try inTransaction(db: db) {
                try createSchemaV1(on: db)
                try migrateV1ToV2(on: db)
            }
            version = 2
        } else if version == 1 {
            try inTransaction(db: db) {
                try migrateV1ToV2(on: db)
            }
            version = 2
        }
    }

    private func createSchemaV1(on db: OpaquePointer) throws {
        let v1SQL = """
        CREATE TABLE IF NOT EXISTS memories (
            id TEXT PRIMARY KEY NOT NULL,
            category TEXT NOT NULL,
            content TEXT NOT NULL,
            normalized_content TEXT NOT NULL,
            source TEXT NOT NULL,
            status TEXT NOT NULL,
            confidence REAL NOT NULL,
            importance REAL NOT NULL,
            created_at REAL NOT NULL,
            updated_at REAL NOT NULL,
            last_accessed_at REAL NOT NULL,
            access_count INTEGER NOT NULL DEFAULT 0,
            expires_at REAL,
            tags_json TEXT NOT NULL DEFAULT '[]',
            schema_version INTEGER NOT NULL DEFAULT 1
        );
        CREATE INDEX IF NOT EXISTS idx_memories_category_status ON memories(category, status);
        CREATE INDEX IF NOT EXISTS idx_memories_source_status ON memories(source, status);
        CREATE INDEX IF NOT EXISTS idx_memories_normalized ON memories(category, normalized_content, status);
        CREATE INDEX IF NOT EXISTS idx_memories_importance_updated ON memories(importance DESC, updated_at DESC);
        CREATE INDEX IF NOT EXISTS idx_memories_expires ON memories(expires_at) WHERE expires_at IS NOT NULL;

        CREATE TABLE IF NOT EXISTS memory_relationships (
            id TEXT PRIMARY KEY NOT NULL,
            source_id TEXT NOT NULL REFERENCES memories(id) ON DELETE CASCADE,
            target_id TEXT NOT NULL REFERENCES memories(id) ON DELETE CASCADE,
            relationship_type TEXT NOT NULL,
            created_at REAL NOT NULL,
            CHECK (source_id != target_id),
            UNIQUE(source_id, target_id, relationship_type)
        );
        CREATE INDEX IF NOT EXISTS idx_relationships_source ON memory_relationships(source_id);
        CREATE INDEX IF NOT EXISTS idx_relationships_target ON memory_relationships(target_id);
        PRAGMA user_version = 1;
        """
        try execute(sql: v1SQL, on: db)
    }

    private func migrateV1ToV2(on db: OpaquePointer) throws {
        if !(try columnExists(named: "provenance_note", inTable: "memories", on: db)) {
            try execute(sql: "ALTER TABLE memories ADD COLUMN provenance_note TEXT;", on: db)
        }
        if !(try columnExists(named: "summary_key", inTable: "memories", on: db)) {
            try execute(sql: "ALTER TABLE memories ADD COLUMN summary_key TEXT;", on: db)
        }
        let v2Finish = """
        CREATE INDEX IF NOT EXISTS idx_memories_summary_key
            ON memories(summary_key) WHERE summary_key IS NOT NULL;
        UPDATE memories SET schema_version = 2 WHERE schema_version < 2;
        PRAGMA user_version = 2;
        """
        try execute(sql: v2Finish, on: db)
    }

    private func columnExists(named column: String, inTable table: String, on db: OpaquePointer) throws -> Bool {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "PRAGMA table_info(\(table));", -1, &stmt, nil) == SQLITE_OK else {
            throw lastSQLiteError(on: db, context: "Failed to inspect table_info(\(table))")
        }
        defer { sqlite3_finalize(stmt) }
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let namePtr = sqlite3_column_text(stmt, 1),
               String(cString: namePtr) == column {
                return true
            }
        }
        return false
    }

    private func ensureSecureDirectory(at directoryURL: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(
            at: directoryURL,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directoryURL.path)
    }

    private func enforceFilePermissions(at url: URL) throws {
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    private func quarantineCorruptDatabase(at url: URL) throws {
        let fm = FileManager.default
        let suffix = ".corrupt-\(Int(Date().timeIntervalSince1970))"
        let basePath = url.path
        for ext in ["", "-wal", "-shm"] {
            let source = URL(fileURLWithPath: basePath + ext)
            guard fm.fileExists(atPath: source.path) else { continue }
            let quarantineURL = URL(fileURLWithPath: basePath + ext + suffix)
            if fm.fileExists(atPath: quarantineURL.path) {
                try? fm.removeItem(at: quarantineURL)
            }
            try fm.moveItem(at: source, to: quarantineURL)
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: quarantineURL.path)
        }
    }

    // MARK: - Helpers & Decoding

    private func requireConnection() throws -> OpaquePointer {
        guard let db else {
            throw MemoryError.databaseFailure("Memory database connection is closed.")
        }
        return db
    }

    private func execute(sql: String, on db: OpaquePointer) throws {
        var errMsg: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(db, sql, nil, nil, &errMsg)
        if rc != SQLITE_OK {
            let message = errMsg.map { String(cString: $0) } ?? String(cString: sqlite3_errmsg(db))
            sqlite3_free(errMsg)
            if rc == SQLITE_CORRUPT || rc == SQLITE_NOTADB {
                throw MemoryError.corruptStorage(message)
            }
            throw MemoryError.databaseFailure(message)
        }
    }

    private func inTransaction(db: OpaquePointer, _ work: () throws -> Void) throws {
        try execute(sql: "BEGIN IMMEDIATE;", on: db)
        do {
            try work()
            try execute(sql: "COMMIT;", on: db)
        } catch {
            try? execute(sql: "ROLLBACK;", on: db)
            throw error
        }
    }

    private func lastSQLiteError(on db: OpaquePointer, context: String) -> MemoryError {
        let code = sqlite3_errcode(db)
        let message = String(cString: sqlite3_errmsg(db))
        if code == SQLITE_CORRUPT || code == SQLITE_NOTADB {
            return .corruptStorage("\(context): \(message)")
        }
        return .databaseFailure("\(context): \(message)")
    }

    private func bindText(_ stmt: OpaquePointer?, index: Int32, value: String) {
        value.withCString { ptr in
            _ = sqlite3_bind_text(stmt, index, ptr, -1, sqliteTransient)
        }
    }

    private func bindOptionalText(_ stmt: OpaquePointer?, index: Int32, value: String?) {
        if let value {
            bindText(stmt, index: index, value: value)
        } else {
            sqlite3_bind_null(stmt, index)
        }
    }

    private func encodeTags(_ tags: [String]) throws -> String {
        let data = try JSONEncoder().encode(tags)
        return String(data: data, encoding: .utf8) ?? "[]"
    }

    private func decodeTags(from json: String) -> [String] {
        guard let data = json.data(using: .utf8),
              let decoded = try? JSONDecoder().decode([String].self, from: data) else {
            return []
        }
        return decoded
    }

    private func decodeRecord(stmt: OpaquePointer?) throws -> MemoryRecord {
        guard let idText = columnText(stmt, index: 0),
              let id = UUID(uuidString: idText),
              let catText = columnText(stmt, index: 1),
              let category = MemoryCategory(rawValue: catText),
              let content = columnText(stmt, index: 2),
              let srcText = columnText(stmt, index: 3),
              let source = MemorySource(rawValue: srcText),
              let statusText = columnText(stmt, index: 4),
              let status = MemoryStatus(rawValue: statusText) else {
            throw MemoryError.corruptStorage("Corrupt persisted memory row encountered.")
        }

        let confidence = sqlite3_column_double(stmt, 5)
        let importance = sqlite3_column_double(stmt, 6)
        let createdAt = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 7))
        let updatedAt = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 8))
        let lastAccessedAt = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 9))
        let accessCount = Int(sqlite3_column_int64(stmt, 10))
        let expiresAt: Date? = sqlite3_column_type(stmt, 11) == SQLITE_NULL
            ? nil
            : Date(timeIntervalSince1970: sqlite3_column_double(stmt, 11))
        let tagsJSON = columnText(stmt, index: 12) ?? "[]"
        let schemaVersion = Int(sqlite3_column_int(stmt, 13))
        let provenanceNote = columnText(stmt, index: 14)
        let summaryKey = columnText(stmt, index: 15)

        return try MemoryRecord(
            id: id,
            category: category,
            content: content,
            source: source,
            status: status,
            confidence: confidence,
            importance: importance,
            createdAt: createdAt,
            updatedAt: updatedAt,
            lastAccessedAt: lastAccessedAt,
            accessCount: accessCount,
            expiresAt: expiresAt,
            tags: decodeTags(from: tagsJSON),
            provenanceNote: provenanceNote,
            summaryKey: summaryKey,
            schemaVersion: schemaVersion,
            configuration: configuration
        )
    }

    private func decodeRelationship(stmt: OpaquePointer?) throws -> MemoryRelationship {
        guard let idText = columnText(stmt, index: 0),
              let id = UUID(uuidString: idText),
              let sourceText = columnText(stmt, index: 1),
              let sourceID = UUID(uuidString: sourceText),
              let targetText = columnText(stmt, index: 2),
              let targetID = UUID(uuidString: targetText),
              let typeText = columnText(stmt, index: 3),
              let type = MemoryRelationshipType(rawValue: typeText) else {
            throw MemoryError.corruptStorage("Corrupt memory relationship row encountered.")
        }
        let createdAt = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 4))
        return try MemoryRelationship(
            id: id,
            sourceID: sourceID,
            targetID: targetID,
            type: type,
            createdAt: createdAt
        )
    }

    private func columnText(_ stmt: OpaquePointer?, index: Int32) -> String? {
        guard sqlite3_column_type(stmt, index) != SQLITE_NULL,
              let ptr = sqlite3_column_text(stmt, index) else {
            return nil
        }
        return String(cString: ptr)
    }
}
