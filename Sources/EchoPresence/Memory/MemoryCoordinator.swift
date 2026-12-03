import Foundation

/// High-level local coordinator managing controlled memory creation, deduplication,
/// conflict preservation, retrieval, relationships, lifecycle retention, and privacy controls.
@MainActor
public final class MemoryCoordinator: MemoryContextProviding, MemoryCandidateSubmitting {
    public private(set) var configuration: MemoryConfiguration
    public private(set) var allowsAutomaticCandidateProcessing: Bool
    public private(set) var storeStatus: MemoryStoreStatus
    public private(set) var lastMaintenanceReport: MemoryMaintenanceReport?
    public private(set) var lastMaintenanceAt: Date?
    public private(set) var rejectedReviewEnqueueCountSinceLaunch: Int = 0

    public let repository: any MemoryRepository
    public let retrievalService: MemoryRetrievalService

    private let nowProvider: @Sendable () -> Date

    public init(
        repository: any MemoryRepository,
        storeStatus: MemoryStoreStatus? = nil,
        nowProvider: @escaping @Sendable () -> Date = Date.init
    ) {
        self.repository = repository
        self.configuration = repository.configuration
        self.allowsAutomaticCandidateProcessing = repository.configuration.allowsAutomaticCandidateProcessing
        if let storeStatus {
            self.storeStatus = storeStatus
        } else if let sqliteStore = repository as? SQLiteMemoryStore,
                  let url = sqliteStore.storageURL {
            self.storeStatus = .persistentSQLite(
                storageURL: url,
                recoveredFromCorruption: sqliteStore.didRecoverFromCorruption
            )
        } else {
            self.storeStatus = .ephemeralFallback(
                intendedURL: repository.storageURL,
                errorDescription: "In-memory store active"
            )
        }
        self.nowProvider = nowProvider
        self.retrievalService = MemoryRetrievalService(repository: repository, nowProvider: nowProvider)
    }

    /// Creates a repository-backed coordinator using ECHO's default Application Support SQLite store.
    public convenience init(
        storageURL: URL = SQLiteMemoryStore.defaultStorageURL(),
        configuration: MemoryConfiguration = MemoryConfiguration(),
        nowProvider: @escaping @Sendable () -> Date = Date.init
    ) throws {
        let store = try SQLiteMemoryStore(storageURL: storageURL, configuration: configuration)
        self.init(
            repository: store,
            storeStatus: .persistentSQLite(
                storageURL: storageURL,
                recoveredFromCorruption: store.didRecoverFromCorruption
            ),
            nowProvider: nowProvider
        )
    }

    // MARK: - Privacy & Policy Controls

    public func setAutomaticCandidateProcessingEnabled(_ enabled: Bool) {
        allowsAutomaticCandidateProcessing = enabled
    }

    public func shutdown() {
        repository.shutdown()
    }

    // MARK: - Controlled Creation & Deduplication

    @discardableResult
    public func createExplicitMemory(
        category: MemoryCategory,
        content: String,
        confidence: Double = 1.0,
        importance: Double = 0.70,
        expiresAt: Date? = nil,
        tags: [String] = [],
        provenanceNote: String? = nil,
        summaryKey: String? = nil,
        at timestamp: Date? = nil
    ) throws -> MemoryRecord {
        let candidate = MemoryCandidate(
            category: category,
            content: content,
            source: .explicitUser,
            confidence: confidence,
            importance: importance,
            expiresAt: expiresAt,
            tags: tags,
            provenanceNote: provenanceNote,
            summaryKey: summaryKey,
            allowsOverwritingExplicit: false
        )
        let outcome = try submitCandidate(candidate, at: timestamp)
        switch outcome {
        case .created(let record), .deduplicated(let record), .conflictPreserved(_, let record):
            return record
        case .rejectedDisabled:
            throw MemoryError.automaticProcessingDisabled
        }
    }

    @discardableResult
    public func submitCandidate(
        _ candidate: MemoryCandidate,
        at timestamp: Date? = nil
    ) throws -> MemorySubmissionOutcome {
        guard configuration.isMemoryCreationEnabled else {
            return .rejectedDisabled
        }

        if (candidate.source == .coarseExperience || candidate.source == .derivedSummary),
           !allowsAutomaticCandidateProcessing {
            return .rejectedDisabled
        }

        let now = timestamp ?? nowProvider()
        let proposed = try MemoryRecord(
            category: candidate.category,
            content: candidate.content,
            source: candidate.source,
            status: .active,
            confidence: candidate.confidence,
            importance: candidate.importance,
            createdAt: now,
            updatedAt: now,
            lastAccessedAt: now,
            accessCount: 0,
            expiresAt: candidate.expiresAt,
            tags: candidate.tags,
            provenanceNote: candidate.provenanceNote,
            summaryKey: candidate.summaryKey,
            schemaVersion: MemoryConfiguration.currentSchemaVersion,
            configuration: configuration
        )

        // 1. Exact normalized content deduplication within category.
        if let existing = try repository.findNormalizedMatch(
            category: proposed.category,
            normalizedContent: proposed.normalizedContent,
            excludeID: nil
        ) {
            if existing.source.isAuthoritative && !proposed.source.isAuthoritative && !candidate.allowsOverwritingExplicit {
                // Preserve authoritative explicit provenance cleanly while merging compatible tags.
                let mergedTags = Array(Set(existing.tags).union(proposed.tags)).sorted()
                let refreshed = try existing.withUpdatedFields(
                    updatedAt: now,
                    tags: mergedTags,
                    configuration: configuration
                )
                try repository.upsert(refreshed)
                return .deduplicated(refreshed)
            }

            let mergedTags = Array(Set(existing.tags).union(proposed.tags)).sorted()
            let updatedSource: MemorySource = proposed.source.reliabilityRank > existing.source.reliabilityRank
                ? proposed.source
                : existing.source
            let resolvedExpires: Date? = proposed.expiresAt ?? existing.expiresAt
            let resolvedNote: String? = proposed.provenanceNote ?? existing.provenanceNote
            let resolvedSummaryKey: String? = proposed.summaryKey ?? existing.summaryKey
            let updated = try existing.withUpdatedFields(
                source: updatedSource,
                status: .active,
                confidence: max(existing.confidence, proposed.confidence),
                importance: max(existing.importance, proposed.importance),
                updatedAt: now,
                expiresAt: resolvedExpires,
                tags: mergedTags,
                provenanceNote: resolvedNote,
                summaryKey: resolvedSummaryKey,
                configuration: configuration
            )
            try repository.upsert(updated)
            return .deduplicated(updated)
        }

        // 2. Keyed slot conflict check (same summaryKey + category, different content):
        // never silently overwrite conflicting records; preserve both & link explicitly.
        if let summaryKey = proposed.summaryKey {
            let activeInCategory = try repository.fetchFiltered(
                category: proposed.category,
                source: nil,
                statuses: [.active],
                normalizedTextSubstring: nil,
                limit: configuration.maxMemoryCount
            )
            if let conflicting = activeInCategory.first(where: { $0.summaryKey == summaryKey && $0.normalizedContent != proposed.normalizedContent }) {
                try ensureCapacityBeforeInsert(at: now)
                try repository.upsert(proposed)
                let link = try MemoryRelationship(
                    sourceID: proposed.id,
                    targetID: conflicting.id,
                    type: .contradicts,
                    createdAt: now
                )
                try repository.addRelationship(link)
                return .conflictPreserved(existing: conflicting, createdCandidate: proposed)
            }
        }

        try ensureCapacityBeforeInsert(at: now)
        try repository.upsert(proposed)
        return .created(proposed)
    }

    // MARK: - Read, Update, List, Search, Delete

    public func readMemory(id: UUID, recordAccess: Bool = true) throws -> MemoryRecord? {
        guard let record = try repository.fetch(id: id), record.status != .deleted else {
            return nil
        }
        guard recordAccess else {
            return record
        }
        let now = nowProvider()
        let touched = try record.withUpdatedFields(
            lastAccessedAt: now,
            accessCount: record.accessCount + 1,
            configuration: configuration
        )
        try repository.upsert(touched)
        return touched
    }

    @discardableResult
    public func updateMemory(
        id: UUID,
        content: String? = nil,
        importance: Double? = nil,
        confidence: Double? = nil,
        tags: [String]? = nil,
        expiresAt: Date?? = nil,
        status: MemoryStatus? = nil,
        callerSource: MemorySource = .explicitUser
    ) throws -> MemoryRecord {
        guard let existing = try repository.fetch(id: id), existing.status != .deleted else {
            throw MemoryError.notFound(id)
        }

        if existing.source.isAuthoritative && !callerSource.isAuthoritative {
            throw MemoryError.conflictWithExplicitMemory(existingID: id)
        }

        let now = nowProvider()
        let updated = try existing.withUpdatedFields(
            content: content,
            status: status,
            confidence: confidence,
            importance: importance,
            updatedAt: now,
            expiresAt: expiresAt,
            tags: tags,
            configuration: configuration
        )
        try repository.upsert(updated)
        return updated
    }

    @discardableResult
    public func deleteMemory(id: UUID) throws -> Bool {
        try repository.softDelete(id: id, at: nowProvider())
    }

    public func clearAllMemories() throws {
        try repository.clearAll()
    }

    public func listMemories(
        category: MemoryCategory? = nil,
        source: MemorySource? = nil,
        includeArchived: Bool = false
    ) throws -> [MemoryRecord] {
        let statuses: Set<MemoryStatus> = includeArchived ? [.active, .archived, .superseded] : [.active]
        return try repository.fetchFiltered(
            category: category,
            source: source,
            statuses: statuses,
            normalizedTextSubstring: nil,
            limit: configuration.maxMemoryCount
        )
    }

    public func search(_ query: MemoryQuery) throws -> [MemorySearchResult] {
        try retrievalService.search(query)
    }

    public func retrievalContext(for query: MemoryQuery) throws -> [MemorySearchResult] {
        try retrievalService.retrievalContext(for: query)
    }

    // MARK: - Lightweight Relationships

    @discardableResult
    public func linkMemories(
        sourceID: UUID,
        targetID: UUID,
        type: MemoryRelationshipType
    ) throws -> MemoryRelationship {
        let relationship = try MemoryRelationship(
            sourceID: sourceID,
            targetID: targetID,
            type: type,
            createdAt: nowProvider()
        )
        try repository.addRelationship(relationship)
        return relationship
    }

    @discardableResult
    public func unlinkMemories(relationshipID: UUID) throws -> Bool {
        try repository.removeRelationship(id: relationshipID)
    }

    public func relationships(for memoryID: UUID) throws -> [MemoryRelationship] {
        try repository.fetchRelationships(for: memoryID)
    }

    // MARK: - Lifecycle Maintenance

    @discardableResult
    public func applyLifecycleMaintenance(at timestamp: Date? = nil) throws -> MemoryMaintenanceReport {
        let now = timestamp ?? nowProvider()
        let policy = MemoryLifecyclePolicy(configuration: configuration)
        let report = try repository.performTransaction {
            try policy.runMaintenance(on: repository, at: now)
        }
        lastMaintenanceReport = report
        lastMaintenanceAt = now
        return report
    }

    // MARK: - Capacity-Safe Candidate Review Queue & Transactional Resolution

    public func listPendingReviewItems(limit: Int? = nil) throws -> [MemoryReviewItem] {
        let effectiveLimit = min(max(1, limit ?? configuration.maxPendingReviewItems), configuration.maxPendingReviewItems)
        return try repository.fetchReviewItems(resolution: .pending, limit: effectiveLimit)
    }

    public func reviewQueueDiagnostics() throws -> MemoryReviewDiagnostics {
        let pending = try repository.countPendingReviewItems()
        return MemoryReviewDiagnostics(
            pendingCount: pending,
            maxPendingItems: configuration.maxPendingReviewItems,
            rejectedEnqueueCountSinceLaunch: rejectedReviewEnqueueCountSinceLaunch
        )
    }

    /// Enqueues a non-sensitive candidate for review without ever silently evicting unresolved `.pending` items.
    @discardableResult
    public func enqueueReviewCandidate(_ item: MemoryReviewItem) throws -> MemoryReviewEnqueueOutcome {
        let now = item.createdAt
        let validatedItem = try MemoryReviewItem(
            id: item.id,
            proposedCategory: item.proposedCategory,
            proposedContent: item.proposedContent,
            matchRelation: item.matchRelation,
            matchedRecordID: item.matchedRecordID,
            similarity: item.similarity,
            qualityScore: item.qualityScore,
            classificationConfidence: item.classificationConfidence,
            tags: item.tags,
            reasonCodeRawValues: item.reasonCodeRawValues,
            decisionKind: item.decisionKind,
            resolution: .pending,
            createdAt: item.createdAt,
            resolvedAt: nil,
            configuration: configuration
        )

        let outcome: MemoryReviewEnqueueOutcome = try repository.performTransaction {
            if let existing = try repository.findPendingReviewItem(
                category: validatedItem.proposedCategory,
                normalizedContent: validatedItem.normalizedContent
            ) {
                let refreshed = existing.refreshed(from: validatedItem, at: now, configuration: configuration)
                try repository.upsertReviewItem(refreshed)
                return .refreshed(refreshed)
            }

            let pendingCount = try repository.countPendingReviewItems()
            if pendingCount >= configuration.maxPendingReviewItems {
                // Prune only aged resolved entries; never silently evict unresolved .pending entries.
                let reviewCutoff = now.addingTimeInterval(-configuration.resolvedReviewRetentionAge)
                _ = try repository.purgeResolvedReviewItems(olderThan: reviewCutoff)
                return .rejectedCapacityFull(
                    limit: configuration.maxPendingReviewItems,
                    pendingCount: pendingCount
                )
            }

            try repository.upsertReviewItem(validatedItem)
            return .enqueued(validatedItem)
        }

        if case .rejectedCapacityFull = outcome {
            rejectedReviewEnqueueCountSinceLaunch += 1
        }
        return outcome
    }

    /// Resolves a `.pending` review item atomically through `MemoryRepository.performTransaction`.
    @discardableResult
    public func resolveReviewItem(
        id: UUID,
        action: MemoryReviewAction,
        at timestamp: Date? = nil
    ) throws -> MemoryReviewResolutionOutcome {
        let now = timestamp ?? nowProvider()
        return try repository.performTransaction {
            guard let item = try repository.fetchReviewItem(id: id) else {
                throw MemoryError.reviewItemNotFound(id)
            }
            guard item.resolution == .pending else {
                throw MemoryError.reviewItemAlreadyResolved(id)
            }

            let matchedRecord: MemoryRecord? = try item.matchedRecordID.flatMap {
                try repository.fetch(id: $0)
            }

            switch action {
            case .approveAsNew:
                guard configuration.isMemoryCreationEnabled else {
                    throw MemoryError.automaticProcessingDisabled
                }
                let candidate = MemoryCandidate(
                    category: item.proposedCategory,
                    content: item.proposedContent,
                    source: .explicitUser,
                    confidence: item.classificationConfidence,
                    importance: item.qualityScore,
                    expiresAt: nil,
                    tags: item.tags,
                    provenanceNote: "a14_review_approved",
                    summaryKey: nil,
                    allowsOverwritingExplicit: false
                )
                let outcome = try submitCandidate(candidate, at: now)
                let resolvedRecord: MemoryRecord
                switch outcome {
                case .created(let record), .deduplicated(let record), .conflictPreserved(_, let record):
                    resolvedRecord = record
                case .rejectedDisabled:
                    throw MemoryError.automaticProcessingDisabled
                }

                if (item.matchRelation == .potentialConflict || item.matchRelation == .potentialSupersession),
                   let matched = matchedRecord,
                   matched.status == .active,
                   matched.id != resolvedRecord.id {
                    let conflictLink = try MemoryRelationship(
                        sourceID: resolvedRecord.id,
                        targetID: matched.id,
                        type: .contradicts,
                        createdAt: now
                    )
                    try repository.addRelationship(conflictLink)
                }

                let updatedItem = item.withResolution(.approvedAsNew, resolvedAt: now, configuration: configuration)
                try repository.upsertReviewItem(updatedItem)
                return .approved(reviewItem: updatedItem, submissionOutcome: outcome)

            case .supersedeMatched(let explicitUserConfirmed):
                guard explicitUserConfirmed else {
                    throw MemoryError.explicitConfirmationRequired
                }
                guard let targetID = item.matchedRecordID, let matched = matchedRecord else {
                    throw MemoryError.staleReviewTarget(
                        matchedRecordID: item.matchedRecordID,
                        reason: "Matched memory record was deleted or no longer exists."
                    )
                }
                guard matched.status == .active else {
                    throw MemoryError.staleReviewTarget(
                        matchedRecordID: targetID,
                        reason: "Matched memory record is no longer active."
                    )
                }
                guard matched.updatedAt <= item.createdAt else {
                    throw MemoryError.staleReviewTarget(
                        matchedRecordID: targetID,
                        reason: "Matched memory record was modified after review item creation."
                    )
                }
                guard configuration.isMemoryCreationEnabled else {
                    throw MemoryError.automaticProcessingDisabled
                }

                let candidate = MemoryCandidate(
                    category: item.proposedCategory,
                    content: item.proposedContent,
                    source: .explicitUser,
                    confidence: item.classificationConfidence,
                    importance: item.qualityScore,
                    expiresAt: nil,
                    tags: item.tags,
                    provenanceNote: "a14_review_superseded",
                    summaryKey: nil,
                    allowsOverwritingExplicit: false
                )
                let outcome = try submitCandidate(candidate, at: now)
                let replacementRecord: MemoryRecord
                switch outcome {
                case .created(let record), .deduplicated(let record), .conflictPreserved(_, let record):
                    replacementRecord = record
                case .rejectedDisabled:
                    throw MemoryError.automaticProcessingDisabled
                }

                guard replacementRecord.id != matched.id else {
                    throw MemoryError.staleReviewTarget(
                        matchedRecordID: targetID,
                        reason: "Replacement record identity matches target record."
                    )
                }

                let supersededTarget = try matched.withUpdatedFields(
                    status: .superseded,
                    updatedAt: now,
                    configuration: configuration
                )
                try repository.upsert(supersededTarget)

                let supersedeLink = try MemoryRelationship(
                    sourceID: replacementRecord.id,
                    targetID: supersededTarget.id,
                    type: .supersedes,
                    createdAt: now
                )
                try repository.addRelationship(supersedeLink)

                let updatedItem = item.withResolution(.supersededMatched, resolvedAt: now, configuration: configuration)
                try repository.upsertReviewItem(updatedItem)
                return .superseded(
                    reviewItem: updatedItem,
                    replacement: replacementRecord,
                    supersededTarget: supersededTarget,
                    relationship: supersedeLink
                )

            case .dismiss:
                let updatedItem = item.withResolution(.dismissed, resolvedAt: now, configuration: configuration)
                try repository.upsertReviewItem(updatedItem)
                return .dismissed(reviewItem: updatedItem)
            }
        }
    }

    // MARK: - Portable Export & Validated Import

    public func exportMemories(includeArchived: Bool = true) throws -> Data {
        let records = try repository.fetchAll(includeDeleted: false)
            .filter { includeArchived || $0.status == .active }
        let includedIDs = Set(records.map(\.id))
        let relationships = try repository.fetchAllRelationships().filter {
            includedIDs.contains($0.sourceID) && includedIDs.contains($0.targetID)
        }

        let envelope = MemoryExportEnvelope(
            schemaVersion: MemoryConfiguration.currentSchemaVersion,
            exportedAt: nowProvider(),
            records: records,
            relationships: relationships
        )

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(envelope)
        guard data.count <= configuration.maxExportBytes else {
            throw MemoryError.exportSizeExceeded(limit: configuration.maxExportBytes)
        }
        return data
    }

    @discardableResult
    public func importMemories(
        from data: Data,
        mergePolicy: MemoryImportPolicy = .skipExisting
    ) throws -> MemoryImportReport {
        guard data.count <= configuration.maxExportBytes else {
            throw MemoryError.importValidationFailed("Import payload exceeds maximum allowed size of \(configuration.maxExportBytes) bytes.")
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let envelope: MemoryExportEnvelope
        do {
            envelope = try decoder.decode(MemoryExportEnvelope.self, from: data)
        } catch {
            throw MemoryError.importValidationFailed("Invalid memory export format: \(error.localizedDescription)")
        }

        guard envelope.schemaVersion >= 1, envelope.schemaVersion <= MemoryConfiguration.currentSchemaVersion else {
            throw MemoryError.importValidationFailed("Unsupported memory schema version: \(envelope.schemaVersion)")
        }

        var importedCount = 0
        var skippedCount = 0
        var mappedRecordIDs: [UUID: UUID] = [:]

        for rawRecord in envelope.records {
            guard rawRecord.status != .deleted else {
                skippedCount += 1
                continue
            }

            // Re-validate every imported record strictly against current configuration bounds.
            let validated = try MemoryRecord(
                id: rawRecord.id,
                category: rawRecord.category,
                content: rawRecord.content,
                source: rawRecord.source,
                status: rawRecord.status,
                confidence: rawRecord.confidence,
                importance: rawRecord.importance,
                createdAt: rawRecord.createdAt,
                updatedAt: rawRecord.updatedAt,
                lastAccessedAt: rawRecord.lastAccessedAt,
                accessCount: rawRecord.accessCount,
                expiresAt: rawRecord.expiresAt,
                tags: rawRecord.tags,
                provenanceNote: rawRecord.provenanceNote,
                summaryKey: rawRecord.summaryKey,
                schemaVersion: MemoryConfiguration.currentSchemaVersion,
                configuration: configuration
            )

            if let existingByID = try repository.fetch(id: validated.id), existingByID.status != .deleted {
                skippedCount += 1
                mappedRecordIDs[rawRecord.id] = existingByID.id
                continue
            }

            if let existingMatch = try repository.findNormalizedMatch(
                category: validated.category,
                normalizedContent: validated.normalizedContent,
                excludeID: nil
            ) {
                switch mergePolicy {
                case .skipExisting:
                    skippedCount += 1
                    mappedRecordIDs[rawRecord.id] = existingMatch.id
                    continue
                case .mergeTagsWithoutOverwriting:
                    let mergedTags = Array(Set(existingMatch.tags).union(validated.tags)).sorted()
                    let refreshed = try existingMatch.withUpdatedFields(
                        tags: mergedTags,
                        configuration: configuration
                    )
                    try repository.upsert(refreshed)
                    skippedCount += 1
                    mappedRecordIDs[rawRecord.id] = refreshed.id
                    continue
                }
            }

            try ensureCapacityBeforeInsert(at: nowProvider())
            try repository.upsert(validated)
            importedCount += 1
            mappedRecordIDs[rawRecord.id] = validated.id
        }

        var relationshipsImported = 0
        for rawRel in envelope.relationships {
            let sourceID = try mappedRecordIDs[rawRel.sourceID]
                ?? ((try repository.fetch(id: rawRel.sourceID)) != nil ? rawRel.sourceID : nil)
            let targetID = try mappedRecordIDs[rawRel.targetID]
                ?? ((try repository.fetch(id: rawRel.targetID)) != nil ? rawRel.targetID : nil)
            guard let sourceID, let targetID, sourceID != targetID else {
                continue
            }
            let validatedRel = try MemoryRelationship(
                id: rawRel.id,
                sourceID: sourceID,
                targetID: targetID,
                type: rawRel.type,
                createdAt: rawRel.createdAt
            )
            do {
                try repository.addRelationship(validatedRel)
                relationshipsImported += 1
            } catch {
                continue
            }
        }

        return MemoryImportReport(
            importedCount: importedCount,
            skippedCount: skippedCount,
            relationshipsImportedCount: relationshipsImported
        )
    }

    private func ensureCapacityBeforeInsert(at now: Date) throws {
        let count = try repository.countMemories(includeDeleted: false)
        guard count >= configuration.maxMemoryCount else { return }

        let policy = MemoryLifecyclePolicy(configuration: configuration)
        _ = try policy.runMaintenance(on: repository, at: now, reserveSlots: 1)
        let afterCount = try repository.countMemories(includeDeleted: false)
        if afterCount >= configuration.maxMemoryCount {
            throw MemoryError.storageLimitExceeded(limit: configuration.maxMemoryCount)
        }
    }
}
