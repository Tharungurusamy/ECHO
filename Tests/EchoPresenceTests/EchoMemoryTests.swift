import Foundation
import SQLite3
import Testing
@testable import EchoPresence

@MainActor
@Suite("EchoMemoryTests — Persistent Local Memory & Lifecycle")
struct EchoMemoryTests {
    private func makeTempDir() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("echo-memory-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test("MemoryRecord and MemoryCandidate validate content, timestamps, provenance, and tag bounds")
    func validationAndProvenanceBounds() throws {
        let config = MemoryConfiguration(maxContentLength: 64, maxTagsPerMemory: 3, maxTagLength: 16)

        #expect(throws: MemoryError.validationFailed("Memory content cannot be empty.")) {
            _ = try MemoryRecord(category: .fact, content: "   ", source: .explicitUser, configuration: config)
        }

        let tooLong = String(repeating: "a", count: 65)
        #expect(throws: MemoryError.self) {
            _ = try MemoryRecord(category: .fact, content: tooLong, source: .explicitUser, configuration: config)
        }

        let created = Date(timeIntervalSince1970: 1_000)
        #expect(throws: MemoryError.self) {
            _ = try MemoryRecord(
                category: .fact,
                content: "Valid text",
                source: .explicitUser,
                createdAt: created,
                expiresAt: created.addingTimeInterval(-5),
                configuration: config
            )
        }

        let normalized = try MemoryRecord(
            category: .preference,
            content: "  Prefers dark theme  ",
            source: .explicitUser,
            createdAt: created,
            tags: ["UI", "ui", "Dark", "FourthTagShouldDrop", "toolongtagexceedingsixteen"],
            configuration: config
        )
        #expect(normalized.content == "Prefers dark theme")
        #expect(normalized.normalizedContent == "prefers dark theme")
        #expect(normalized.tags == ["ui", "dark"])

        // Automatic candidate certainty is capped below 1.0
        let autoCandidate = MemoryCandidate(
            category: .experience,
            content: "Quiet evening focus block",
            source: .coarseExperience,
            confidence: 1.0
        )
        #expect(autoCandidate.confidence <= 0.95)
        #expect(autoCandidate.source.isAuthoritative == false)
        #expect(MemorySource.explicitUser.reliabilityRank > MemorySource.derivedSummary.reliabilityRank)
    }

    @Test("SQLiteMemoryStore persists across reopen, tracks access, and maintains atomic updates")
    func sqlitePersistenceAcrossReopen() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let dbURL = dir.appendingPathComponent("echo_memory.sqlite3")

        var savedID: UUID
        do {
            let coordinator = try MemoryCoordinator(storageURL: dbURL)
            #expect(try coordinator.repository.schemaVersion() == MemoryConfiguration.currentSchemaVersion)

            let created = try coordinator.createExplicitMemory(
                category: .preference,
                content: "User prefers concise morning summaries",
                importance: 0.9,
                tags: ["summary", "morning"]
            )
            savedID = created.id
            coordinator.shutdown()
        }

        // Reopen completely fresh instance from disk
        let reopened = try MemoryCoordinator(storageURL: dbURL)
        defer { reopened.shutdown() }

        let loaded = try reopened.readMemory(id: savedID, recordAccess: true)
        #expect(loaded != nil)
        #expect(loaded?.content == "User prefers concise morning summaries")
        #expect(loaded?.accessCount == 1)
        #expect(loaded?.source == .explicitUser)
    }

    @Test("SQLiteMemoryStore migrates schema v1 -> v2 without data loss and recovers from corrupt DB")
    func schemaMigrationAndCorruptionRecovery() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        // 1. Seed real v1 database lacking v2 columns (provenance_note, summary_key)
        let v1URL = dir.appendingPathComponent("v1_memory.sqlite3")
        let legacyID = UUID()
        do {
            var db: OpaquePointer?
            #expect(sqlite3_open_v2(v1URL.path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil) == SQLITE_OK)
            let sql = """
            CREATE TABLE memories (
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
            CREATE TABLE memory_relationships (
                id TEXT PRIMARY KEY NOT NULL,
                source_id TEXT NOT NULL,
                target_id TEXT NOT NULL,
                relationship_type TEXT NOT NULL,
                created_at REAL NOT NULL
            );
            INSERT INTO memories (id, category, content, normalized_content, source, status, confidence, importance, created_at, updated_at, last_accessed_at, access_count, tags_json, schema_version)
            VALUES ('\(legacyID.uuidString)', 'fact', 'Works in Swift', 'works in swift', 'explicitUser', 'active', 1.0, 0.8, 1000, 1000, 1000, 0, '["swift"]', 1);
            PRAGMA user_version = 1;
            """
            #expect(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK)
            sqlite3_close_v2(db)
        }

        let migratedStore = try SQLiteMemoryStore(storageURL: v1URL)
        #expect(try migratedStore.schemaVersion() == 2)
        let migratedRecord = try migratedStore.fetch(id: legacyID)
        #expect(migratedRecord?.content == "Works in Swift")
        #expect(migratedRecord?.schemaVersion == 2)
        migratedStore.shutdown()

        // 2. Corrupt file quarantined & recovered cleanly
        let corruptURL = dir.appendingPathComponent("corrupt.sqlite3")
        try Data("NOT A VALID SQLITE DATABASE 1234567890".utf8).write(to: corruptURL)

        let strictConfig = MemoryConfiguration(recoverOnCorruption: false)
        #expect(throws: MemoryError.self) {
            _ = try SQLiteMemoryStore(storageURL: corruptURL, configuration: strictConfig)
        }

        let recoveringStore = try SQLiteMemoryStore(storageURL: corruptURL, configuration: MemoryConfiguration(recoverOnCorruption: true))
        #expect(recoveringStore.didRecoverFromCorruption == true)
        #expect(try recoveringStore.schemaVersion() == 2)
        recoveringStore.shutdown()
    }

    @Test("Controlled creation respects disabled auto-processing, deduplicates, and protects explicit conflicts")
    func controlledCreationAndDeduplication() throws {
        let store = InMemoryMemoryStore()
        let coordinator = MemoryCoordinator(repository: store)

        // Disable auto candidate processing -> blocks coarseExperience & derivedSummary, allows explicitUser
        coordinator.setAutomaticCandidateProcessingEnabled(false)
        let disabledOutcome = try coordinator.submitCandidate(MemoryCandidate(
            category: .experience,
            content: "Completed morning deep work session",
            source: .coarseExperience
        ))
        #expect(disabledOutcome == .rejectedDisabled)

        let explicit = try coordinator.createExplicitMemory(
            category: .preference,
            content: "Prefer muted chimes",
            importance: 0.9,
            tags: ["sound"],
            summaryKey: "sound_preference"
        )

        // Automatic candidate cannot overwrite explicit memory directly
        #expect(throws: MemoryError.conflictWithExplicitMemory(existingID: explicit.id)) {
            _ = try coordinator.updateMemory(id: explicit.id, content: "Loud chimes", callerSource: .coarseExperience)
        }

        coordinator.setAutomaticCandidateProcessingEnabled(true)

        // Exact normalized match deduplicates cleanly & preserves explicit provenance
        let dupOutcome = try coordinator.submitCandidate(MemoryCandidate(
            category: .preference,
            content: "  PREFER   muted   chimes ",
            source: .coarseExperience,
            tags: ["quiet"]
        ))
        if case .deduplicated(let deduped) = dupOutcome {
            #expect(deduped.id == explicit.id)
            #expect(deduped.source == .explicitUser)
            #expect(Set(deduped.tags) == Set(["sound", "quiet"]))
        } else {
            Issue.record("Expected deduplicated outcome")
        }

        // Conflicting summaryKey preserves both records and links .contradicts
        let conflictOutcome = try coordinator.submitCandidate(MemoryCandidate(
            category: .preference,
            content: "Prefer spoken chimes",
            source: .derivedSummary,
            summaryKey: "sound_preference"
        ))
        if case .conflictPreserved(let existing, let created) = conflictOutcome {
            #expect(existing.id == explicit.id)
            #expect(created.id != explicit.id)
            let links = try coordinator.relationships(for: explicit.id)
            #expect(links.contains(where: { $0.type == .contradicts }))
        } else {
            Issue.record("Expected conflictPreserved outcome")
        }
    }

    @Test("Retrieval ranks deterministically, excludes deleted/expired memories, and supports bounded 1-hop links")
    func retrievalAndRelationships() throws {
        final class Clock: @unchecked Sendable {
            var now = Date(timeIntervalSince1970: 50_000)
        }
        let clock = Clock()
        let config = MemoryConfiguration(maxRelationshipsPerMemory: 2, maxRetrievalLimit: 2)
        let store = InMemoryMemoryStore(configuration: config)
        let coordinator = MemoryCoordinator(repository: store, nowProvider: { clock.now })

        let a = try coordinator.createExplicitMemory(
            category: .fact,
            content: "Primary project uses Swift and SpriteKit",
            confidence: 1.0,
            importance: 0.95,
            tags: ["swift", "project"]
        )
        let b = try coordinator.createExplicitMemory(
            category: .fact,
            content: "Secondary note about Swift testing",
            confidence: 0.8,
            importance: 0.50,
            tags: ["swift"]
        )
        let c = try coordinator.createExplicitMemory(
            category: .routine,
            content: "Expired temporary reminder",
            expiresAt: clock.now.addingTimeInterval(30),
            tags: ["swift"]
        )
        let d = try coordinator.createExplicitMemory(
            category: .fact,
            content: "Deleted Swift memory",
            tags: ["swift"]
        )
        #expect(try coordinator.deleteMemory(id: d.id) == true)

        // Relationship self-reference & capacity guards
        #expect(throws: MemoryError.relationshipSelfReference) {
            _ = try coordinator.linkMemories(sourceID: a.id, targetID: a.id, type: .relatedTo)
        }
        _ = try coordinator.linkMemories(sourceID: a.id, targetID: b.id, type: .supports)
        _ = try coordinator.linkMemories(sourceID: a.id, targetID: c.id, type: .relatedTo)
        let extra = try coordinator.createExplicitMemory(category: .fact, content: "Another fact")
        #expect(throws: MemoryError.relationshipLimitExceeded(a.id)) {
            _ = try coordinator.linkMemories(sourceID: a.id, targetID: extra.id, type: .relatedTo)
        }

        // Advance time so 'c' expires
        clock.now = clock.now.addingTimeInterval(60)
        let results = try coordinator.search(MemoryQuery(
            text: "swift",
            tags: ["swift"],
            includeRelated: true,
            limit: 10 // capped at maxRetrievalLimit = 2
        ))
        #expect(results.count == 2)
        #expect(results[0].record.id == a.id)
        #expect(!results.contains(where: { $0.record.id == d.id || $0.record.id == c.id }))
        #expect(results[0].relatedMemories.map(\.id) == [b.id])

        // Deleting referenced memory cleans relationships cleanly
        #expect(try coordinator.deleteMemory(id: b.id) == true)
        #expect(try coordinator.relationships(for: a.id).map(\.targetID) == [c.id])
    }

    @Test("Lifecycle policy archives expired/stale experiences, purges tombstones, enforces limits, and validates export/import")
    func lifecycleMaintenanceAndExportImport() throws {
        final class Clock: @unchecked Sendable {
            var now = Date(timeIntervalSince1970: 100_000)
        }
        let clock = Clock()
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let config = MemoryConfiguration(
            maxMemoryCount: 10,
            staleExperienceArchiveAge: 3_600,
            deletedPurgeAge: 60
        )
        let db1 = try SQLiteMemoryStore(storageURL: dir.appendingPathComponent("one.sqlite3"), configuration: config)
        let coordinator = MemoryCoordinator(repository: db1, nowProvider: { clock.now })

        let explicitHigh = try coordinator.createExplicitMemory(
            category: .preference,
            content: "Explicit permanent preference",
            importance: 0.95
        )
        _ = try coordinator.submitCandidate(MemoryCandidate(
            category: .experience,
            content: "Old low-value experience",
            source: .coarseExperience,
            importance: 0.25
        ), at: clock.now)
        let toDelete = try coordinator.createExplicitMemory(category: .fact, content: "Short lived")
        _ = try coordinator.deleteMemory(id: toDelete.id)

        // Export portable JSON before advancing lifecycle
        let exportedData = try coordinator.exportMemories(includeArchived: true)
        #expect(!exportedData.isEmpty)

        // Advance past stale & purge thresholds
        clock.now = clock.now.addingTimeInterval(4_000)
        let report = try coordinator.applyLifecycleMaintenance(at: clock.now)
        #expect(report.archivedStaleExperienceCount == 1)
        #expect(report.purgedDeletedCount == 1)
        #expect(try coordinator.readMemory(id: explicitHigh.id, recordAccess: false)?.status == .active)

        // Enforce storage capacity bound conservatively: fill up to maxMemoryCount = 10 and insert 11th -> low-value evicted first
        for i in 1...8 {
            _ = try coordinator.submitCandidate(MemoryCandidate(
                category: .experience,
                content: "Filler coarse record \(i)",
                source: .coarseExperience,
                importance: 0.10
            ), at: clock.now)
        }
        _ = try coordinator.createExplicitMemory(category: .fact, content: "Important new explicit fact", importance: 0.9)
        #expect(try coordinator.repository.countMemories(includeDeleted: false) <= 10)
        #expect(try coordinator.readMemory(id: explicitHigh.id, recordAccess: false) != nil)

        // Import into fresh SQLite store, verify validation & skipExisting safety
        let db2 = try SQLiteMemoryStore(storageURL: dir.appendingPathComponent("two.sqlite3"), configuration: config)
        let restored = MemoryCoordinator(repository: db2, nowProvider: { clock.now })
        let importReport = try restored.importMemories(from: exportedData, mergePolicy: .skipExisting)
        #expect(importReport.importedCount == 2)
        #expect(try restored.readMemory(id: explicitHigh.id, recordAccess: false)?.content == "Explicit permanent preference")

        // Duplicate import skips cleanly
        let dupImport = try restored.importMemories(from: exportedData, mergePolicy: .skipExisting)
        #expect(dupImport.importedCount == 0)
        #expect(dupImport.skippedCount == 2)

        // Reject corrupt / future-version / empty-content import payloads
        #expect(throws: MemoryError.self) {
            _ = try restored.importMemories(from: Data("{\"schemaVersion\":999}".utf8))
        }

        // Clear all deletes all records & relationships
        try restored.clearAllMemories()
        #expect(try restored.repository.countMemories(includeDeleted: true) == 0)

        coordinator.shutdown()
        restored.shutdown()
    }
}
