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
        #expect(try migratedStore.schemaVersion() == 3)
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
        #expect(try recoveringStore.schemaVersion() == 3)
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

    @Test("Schema v2 -> v3 migration preserves memories, relationships, and ON DELETE SET NULL review foreign key")
    func schemaV2ToV3MigrationAndForeignKeys() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let v2URL = dir.appendingPathComponent("v2_memory.sqlite3")

        let sourceID = UUID()
        let targetID = UUID()
        let relID = UUID()

        do {
            var db: OpaquePointer?
            #expect(sqlite3_open_v2(v2URL.path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil) == SQLITE_OK)
            let sql = """
            PRAGMA foreign_keys = ON;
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
                schema_version INTEGER NOT NULL DEFAULT 2,
                provenance_note TEXT,
                summary_key TEXT
            );
            CREATE TABLE memory_relationships (
                id TEXT PRIMARY KEY NOT NULL,
                source_id TEXT NOT NULL REFERENCES memories(id) ON DELETE CASCADE,
                target_id TEXT NOT NULL REFERENCES memories(id) ON DELETE CASCADE,
                relationship_type TEXT NOT NULL,
                created_at REAL NOT NULL,
                CHECK (source_id != target_id),
                UNIQUE(source_id, target_id, relationship_type)
            );
            INSERT INTO memories (id, category, content, normalized_content, source, status, confidence, importance, created_at, updated_at, last_accessed_at, access_count, tags_json, schema_version, provenance_note, summary_key)
            VALUES
                ('\(sourceID.uuidString)', 'preference', 'Prefer dark mode', 'prefer dark mode', 'explicitUser', 'active', 1.0, 0.9, 1000, 1000, 1000, 2, '["ui"]', 2, 'user_set', 'theme'),
                ('\(targetID.uuidString)', 'fact', 'Uses macOS', 'uses macos', 'explicitUser', 'active', 1.0, 0.8, 1000, 1000, 1000, 0, '["os"]', 2, 'user_set', NULL);
            INSERT INTO memory_relationships (id, source_id, target_id, relationship_type, created_at)
            VALUES ('\(relID.uuidString)', '\(sourceID.uuidString)', '\(targetID.uuidString)', 'relatedTo', 1000);
            PRAGMA user_version = 2;
            """
            #expect(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK)
            sqlite3_close_v2(db)
        }

        let coordinator = try MemoryCoordinator(storageURL: v2URL)
        defer { coordinator.shutdown() }
        #expect(try coordinator.repository.schemaVersion() == 3)
        if case .persistentSQLite(let url, let recovered) = coordinator.storeStatus {
            #expect(url == v2URL)
            #expect(recovered == false)
        } else {
            Issue.record("Expected persistentSQLite store status")
        }

        let migratedSource = try coordinator.readMemory(id: sourceID, recordAccess: false)
        #expect(migratedSource?.content == "Prefer dark mode")
        #expect(migratedSource?.provenanceNote == "user_set")
        #expect(migratedSource?.summaryKey == "theme")
        #expect(try coordinator.relationships(for: sourceID).map(\.id) == [relID])

        // Foreign key ON DELETE SET NULL clears matchedRecordID cleanly on hard delete without losing review row.
        let reviewItem = try MemoryReviewItem(
            proposedCategory: .preference,
            proposedContent: "Prefer light mode",
            matchRelation: .potentialConflict,
            matchedRecordID: sourceID,
            similarity: 0.75,
            qualityScore: 0.85,
            classificationConfidence: 0.80,
            decisionKind: .conflictReview,
            createdAt: Date(timeIntervalSince1970: 2_000)
        )
        #expect(try coordinator.enqueueReviewCandidate(reviewItem) == .enqueued(reviewItem))
        #expect(try coordinator.repository.hardDelete(id: sourceID) == true)

        let fetchedReview = try coordinator.repository.fetchReviewItem(id: reviewItem.id)
        #expect(fetchedReview != nil)
        #expect(fetchedReview?.matchedRecordID == nil)
        #expect(fetchedReview?.resolution == .pending)
    }

    @Test("Review queue protects pending items at capacity, rejects overflow explicitly, and deduplicates refreshes")
    func reviewQueueCapacitySafetyAndPersistence() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let dbURL = dir.appendingPathComponent("review_cap.sqlite3")

        let config = MemoryConfiguration(maxPendingReviewItems: 10, resolvedReviewRetentionAge: 3_600)
        let coordinator = try MemoryCoordinator(storageURL: dbURL, configuration: config)

        var insertedIDs: [UUID] = []
        for index in 1...10 {
            let item = try MemoryReviewItem(
                proposedCategory: .preference,
                proposedContent: "Candidate preference number \(index)",
                matchRelation: .nearDuplicateUncertainty,
                matchedRecordID: nil,
                similarity: 0.75,
                qualityScore: 0.70,
                classificationConfidence: 0.70,
                decisionKind: .deferred,
                createdAt: Date(timeIntervalSince1970: TimeInterval(10_000 + index))
            )
            let outcome = try coordinator.enqueueReviewCandidate(item)
            if case .enqueued(let stored) = outcome {
                insertedIDs.append(stored.id)
            } else {
                Issue.record("Expected enqueued item \(index)")
            }
        }

        // Duplicate candidate matching (proposedCategory, normalizedContent) refreshes in place without burning slots.
        let dupRefresh = try MemoryReviewItem(
            proposedCategory: .preference,
            proposedContent: "  CANDIDATE preference   number 1 ",
            matchRelation: .potentialConflict,
            matchedRecordID: nil,
            similarity: 0.85,
            qualityScore: 0.92,
            classificationConfidence: 0.88,
            tags: ["refreshed"],
            decisionKind: .conflictReview,
            createdAt: Date(timeIntervalSince1970: 12_000)
        )
        let refreshOutcome = try coordinator.enqueueReviewCandidate(dupRefresh)
        if case .refreshed(let updated) = refreshOutcome {
            #expect(updated.id == insertedIDs[0])
            #expect(updated.qualityScore == 0.92)
            #expect(updated.tags.contains("refreshed"))
        } else {
            Issue.record("Expected in-place refresh at capacity")
        }

        // Novel 11th pending item is explicitly rejected without evicting any of the 10 pending entries.
        let overflowItem = try MemoryReviewItem(
            proposedCategory: .fact,
            proposedContent: "Overflow candidate 11",
            matchRelation: .potentialConflict,
            matchedRecordID: nil,
            similarity: 0.50,
            qualityScore: 0.80,
            classificationConfidence: 0.80,
            decisionKind: .conflictReview,
            createdAt: Date(timeIntervalSince1970: 13_000)
        )
        let overflowOutcome = try coordinator.enqueueReviewCandidate(overflowItem)
        #expect(overflowOutcome == .rejectedCapacityFull(limit: 10, pendingCount: 10))

        let diagnostics = try coordinator.reviewQueueDiagnostics()
        #expect(diagnostics.pendingCount == 10)
        #expect(diagnostics.maxPendingItems == 10)
        #expect(diagnostics.isAtCapacity == true)
        #expect(diagnostics.rejectedEnqueueCountSinceLaunch == 1)

        // All 10 original pending items remain intact across reopen.
        coordinator.shutdown()
        let reopened = try MemoryCoordinator(storageURL: dbURL, configuration: config)
        defer { reopened.shutdown() }
        let persistedPending = try reopened.listPendingReviewItems()
        #expect(persistedPending.count == 10)
        #expect(Set(persistedPending.map(\.id)) == Set(insertedIDs))
    }

    @Test("Review resolutions execute atomically, enforce explicit supersession guards, and roll back failures")
    func transactionalReviewResolutionsAndRollback() throws {
        final class Clock: @unchecked Sendable {
            var now = Date(timeIntervalSince1970: 50_000)
        }
        let clock = Clock()
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let config = MemoryConfiguration(maxRelationshipsPerMemory: 1, resolvedReviewRetentionAge: 3_600)
        let dbURL = dir.appendingPathComponent("review_tx.sqlite3")
        let coordinator = try MemoryCoordinator(storageURL: dbURL, configuration: config, nowProvider: { clock.now })
        defer { coordinator.shutdown() }

        let explicitDark = try coordinator.createExplicitMemory(
            category: .preference,
            content: "I prefer dark mode.",
            importance: 0.95
        )
        let explicitFont = try coordinator.createExplicitMemory(
            category: .preference,
            content: "I prefer monospace fonts.",
            importance: 0.90
        )
        let filler = try coordinator.createExplicitMemory(category: .fact, content: "Auxiliary note")

        // Enqueue conflict candidates for supersession, approval, and dismissal.
        let conflictDark = try MemoryReviewItem(
            proposedCategory: .preference,
            proposedContent: "I prefer light mode.",
            matchRelation: .potentialConflict,
            matchedRecordID: explicitDark.id,
            similarity: 0.72,
            qualityScore: 0.85,
            classificationConfidence: 0.84,
            decisionKind: .conflictReview,
            createdAt: clock.now
        )
        let conflictFont = try MemoryReviewItem(
            proposedCategory: .preference,
            proposedContent: "I prefer serif fonts.",
            matchRelation: .potentialConflict,
            matchedRecordID: explicitFont.id,
            similarity: 0.70,
            qualityScore: 0.82,
            classificationConfidence: 0.80,
            decisionKind: .conflictReview,
            createdAt: clock.now
        )
        let dismissCandidate = try MemoryReviewItem(
            proposedCategory: .fact,
            proposedContent: "I might sometimes use two monitors.",
            matchRelation: .nearDuplicateUncertainty,
            matchedRecordID: nil,
            similarity: 0.73,
            qualityScore: 0.65,
            classificationConfidence: 0.70,
            decisionKind: .deferred,
            createdAt: clock.now
        )

        _ = try coordinator.enqueueReviewCandidate(conflictDark)
        _ = try coordinator.enqueueReviewCandidate(conflictFont)
        _ = try coordinator.enqueueReviewCandidate(dismissCandidate)

        // 1. Explicit target cannot be superseded without explicitUserConfirmed == true.
        #expect(throws: MemoryError.explicitConfirmationRequired) {
            _ = try coordinator.resolveReviewItem(
                id: conflictDark.id,
                action: .supersedeMatched(explicitUserConfirmed: false)
            )
        }
        #expect(try coordinator.readMemory(id: explicitDark.id, recordAccess: false)?.status == .active)

        // 2. Relationship-limit failure during supersession rolls back new record, target mutation, and review status.
        _ = try coordinator.linkMemories(sourceID: explicitDark.id, targetID: filler.id, type: .relatedTo)
        let countBeforeRollback = try coordinator.repository.countMemories(includeDeleted: false)
        #expect(throws: MemoryError.relationshipLimitExceeded(explicitDark.id)) {
            _ = try coordinator.resolveReviewItem(
                id: conflictDark.id,
                action: .supersedeMatched(explicitUserConfirmed: true)
            )
        }
        #expect(try coordinator.repository.countMemories(includeDeleted: false) == countBeforeRollback)
        #expect(try coordinator.readMemory(id: explicitDark.id, recordAccess: false)?.status == .active)
        #expect(try coordinator.repository.fetchReviewItem(id: conflictDark.id)?.resolution == .pending)

        // Free relationship slot on explicitDark, advance clock cleanly, and verify atomic supersession succeeds.
        let relID = try coordinator.relationships(for: explicitDark.id).first!.id
        #expect(try coordinator.unlinkMemories(relationshipID: relID) == true)

        clock.now = clock.now.addingTimeInterval(10)
        let supersedeOutcome = try coordinator.resolveReviewItem(
            id: conflictDark.id,
            action: .supersedeMatched(explicitUserConfirmed: true),
            at: clock.now
        )
        if case .superseded(let resolvedItem, let replacement, let target, let relationship) = supersedeOutcome {
            #expect(resolvedItem.resolution == .supersededMatched)
            #expect(target.id == explicitDark.id)
            #expect(target.status == .superseded)
            #expect(replacement.content == "I prefer light mode.")
            #expect(relationship.type == .supersedes)
            #expect(try coordinator.readMemory(id: explicitDark.id, recordAccess: false)?.status == .superseded)
        } else {
            Issue.record("Expected atomic supersession outcome")
        }

        // Cannot resolve the same review item twice.
        #expect(throws: MemoryError.reviewItemAlreadyResolved(conflictDark.id)) {
            _ = try coordinator.resolveReviewItem(id: conflictDark.id, action: .dismiss)
        }

        // 3. Approve as new preserves explicitFont while adding non-duplicate record + .contradicts link.
        let approveOutcome = try coordinator.resolveReviewItem(
            id: conflictFont.id,
            action: .approveAsNew,
            at: clock.now
        )
        if case .approved(let approvedItem, let submission) = approveOutcome {
            #expect(approvedItem.resolution == .approvedAsNew)
            if case .created(let createdRecord) = submission {
                let links = try coordinator.relationships(for: createdRecord.id)
                #expect(links.contains(where: { $0.type == .contradicts && $0.targetID == explicitFont.id }))
            } else {
                Issue.record("Expected created submission outcome")
            }
            #expect(try coordinator.readMemory(id: explicitFont.id, recordAccess: false)?.status == .active)
        } else {
            Issue.record("Expected approveAsNew outcome")
        }

        // 4. Dismiss resolves queue entry without adding any new memory records.
        let memoryCountBeforeDismiss = try coordinator.repository.countMemories(includeDeleted: false)
        let dismissOutcome = try coordinator.resolveReviewItem(
            id: dismissCandidate.id,
            action: .dismiss,
            at: clock.now
        )
        if case .dismissed(let dismissedItem) = dismissOutcome {
            #expect(dismissedItem.resolution == .dismissed)
        }
        #expect(try coordinator.repository.countMemories(includeDeleted: false) == memoryCountBeforeDismiss)

        // 5. Stale / modified / deleted target checks block supersession cleanly.
        clock.now = clock.now.addingTimeInterval(20)
        let targetToModify = try coordinator.createExplicitMemory(category: .routine, content: "Works out at 7am")
        let targetToDelete = try coordinator.createExplicitMemory(category: .routine, content: "Reads nightly")

        let staleModifiedReview = try MemoryReviewItem(
            proposedCategory: .routine,
            proposedContent: "Works out at 8am",
            matchRelation: .potentialSupersession,
            matchedRecordID: targetToModify.id,
            similarity: 0.75,
            qualityScore: 0.85,
            classificationConfidence: 0.85,
            decisionKind: .conflictReview,
            createdAt: clock.now
        )
        let deletedTargetReview = try MemoryReviewItem(
            proposedCategory: .routine,
            proposedContent: "Reads in the morning",
            matchRelation: .potentialSupersession,
            matchedRecordID: targetToDelete.id,
            similarity: 0.75,
            qualityScore: 0.85,
            classificationConfidence: 0.85,
            decisionKind: .conflictReview,
            createdAt: clock.now
        )
        _ = try coordinator.enqueueReviewCandidate(staleModifiedReview)
        _ = try coordinator.enqueueReviewCandidate(deletedTargetReview)

        // Advance time and mutate one target, soft-delete the other.
        clock.now = clock.now.addingTimeInterval(30)
        _ = try coordinator.updateMemory(id: targetToModify.id, content: "Works out at 6am")
        _ = try coordinator.deleteMemory(id: targetToDelete.id)

        #expect(throws: MemoryError.staleReviewTarget(
            matchedRecordID: targetToModify.id,
            reason: "Matched memory record was modified after review item creation."
        )) {
            _ = try coordinator.resolveReviewItem(
                id: staleModifiedReview.id,
                action: .supersedeMatched(explicitUserConfirmed: true),
                at: clock.now
            )
        }
        #expect(throws: MemoryError.staleReviewTarget(
            matchedRecordID: targetToDelete.id,
            reason: "Matched memory record is no longer active."
        )) {
            _ = try coordinator.resolveReviewItem(
                id: deletedTargetReview.id,
                action: .supersedeMatched(explicitUserConfirmed: true),
                at: clock.now
            )
        }

        // 6. Lifecycle maintenance: pending entries stay even when old; resolved entries stay within 7d and prune after retention.
        let halfWayReport = try coordinator.applyLifecycleMaintenance(at: clock.now.addingTimeInterval(1_800))
        #expect(halfWayReport.purgedResolvedReviewCount == 0)
        #expect(try coordinator.listPendingReviewItems().count == 2)

        let afterRetention = try coordinator.applyLifecycleMaintenance(at: clock.now.addingTimeInterval(4_000))
        #expect(afterRetention.purgedResolvedReviewCount == 3)
        #expect(try coordinator.listPendingReviewItems().count == 2)
        #expect(coordinator.lastMaintenanceReport == afterRetention)
        #expect(coordinator.lastMaintenanceAt != nil)

        // 7. InMemoryMemoryStore transaction rollback parity on arbitrary failure.
        let memStore = InMemoryMemoryStore()
        let memCoord = MemoryCoordinator(repository: memStore)
        enum TestFailure: Error { case abort }
        #expect(throws: TestFailure.abort) {
            try memStore.performTransaction {
                _ = try memCoord.createExplicitMemory(category: .fact, content: "Should roll back")
                throw TestFailure.abort
            }
        }
        #expect(try memStore.countMemories(includeDeleted: true) == 0)
    }
}
