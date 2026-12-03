import Foundation

/// Semantic category distinguishing distinct types of retained ECHO memory.
public enum MemoryCategory: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case preference
    case fact
    case experience
    case routine
    case personality
}

/// Provenance tracking how a memory originated; explicit user records carry higher authority than inferred ones.
public enum MemorySource: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case explicitUser
    case coarseExperience
    case derivedSummary
    case imported

    /// Higher rank indicates stronger provenance reliability.
    public var reliabilityRank: Int {
        switch self {
        case .explicitUser: return 4
        case .imported: return 3
        case .derivedSummary: return 2
        case .coarseExperience: return 1
        }
    }

    public var isAuthoritative: Bool {
        self == .explicitUser
    }
}

/// Lifecycle state governing visibility to retrieval and maintenance pruning.
public enum MemoryStatus: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case active
    case archived
    case superseded
    case deleted
}

/// Lightweight directed relationship types linking persisted memories.
public enum MemoryRelationshipType: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case relatedTo
    case supports
    case supersedes
    case contradicts
    case derivedFrom
}

/// Validated directed edge between two persisted memory records.
public struct MemoryRelationship: Codable, Sendable, Equatable, Hashable {
    public let id: UUID
    public let sourceID: UUID
    public let targetID: UUID
    public let type: MemoryRelationshipType
    public let createdAt: Date

    public init(
        id: UUID = UUID(),
        sourceID: UUID,
        targetID: UUID,
        type: MemoryRelationshipType,
        createdAt: Date = Date()
    ) throws {
        guard sourceID != targetID else {
            throw MemoryError.relationshipSelfReference
        }
        self.id = id
        self.sourceID = sourceID
        self.targetID = targetID
        self.type = type
        self.createdAt = createdAt
    }
}

/// Errors thrown cleanly across memory validation, SQLite persistence, relationships, and import/export.
public enum MemoryError: Error, Equatable, Sendable {
    case validationFailed(String)
    case notFound(UUID)
    case conflictWithExplicitMemory(existingID: UUID)
    case relationshipSelfReference
    case relationshipLimitExceeded(UUID)
    case storageLimitExceeded(limit: Int)
    case corruptStorage(String)
    case databaseFailure(String)
    case importValidationFailed(String)
    case exportSizeExceeded(limit: Int)
    case automaticProcessingDisabled
    case reviewItemNotFound(UUID)
    case reviewItemAlreadyResolved(UUID)
    case explicitConfirmationRequired
    case staleReviewTarget(matchedRecordID: UUID?, reason: String)
}

/// Bounded configuration governing privacy, capacity, retention, and storage safety for ECHO's memory subsystem.
public struct MemoryConfiguration: Sendable, Equatable {
    public static let currentSchemaVersion: Int = 3

    public let isMemoryCreationEnabled: Bool
    public let allowsAutomaticCandidateProcessing: Bool
    public let maxMemoryCount: Int
    public let maxRelationshipsPerMemory: Int
    public let maxContentLength: Int
    public let maxTagsPerMemory: Int
    public let maxTagLength: Int
    public let maxRetrievalLimit: Int
    public let maxExportBytes: Int
    public let staleExperienceArchiveAge: TimeInterval
    public let deletedPurgeAge: TimeInterval
    public let recoverOnCorruption: Bool
    public let maxPendingReviewItems: Int
    public let resolvedReviewRetentionAge: TimeInterval
    public let lifecycleMaintenanceInterval: TimeInterval

    public init(
        isMemoryCreationEnabled: Bool = true,
        allowsAutomaticCandidateProcessing: Bool = true,
        maxMemoryCount: Int = 2_000,
        maxRelationshipsPerMemory: Int = 16,
        maxContentLength: Int = 1_000,
        maxTagsPerMemory: Int = 12,
        maxTagLength: Int = 48,
        maxRetrievalLimit: Int = 50,
        maxExportBytes: Int = 2 * 1024 * 1024,
        staleExperienceArchiveAge: TimeInterval = 30 * 86_400,
        deletedPurgeAge: TimeInterval = 7 * 86_400,
        recoverOnCorruption: Bool = true,
        maxPendingReviewItems: Int = 200,
        resolvedReviewRetentionAge: TimeInterval = 7 * 86_400,
        lifecycleMaintenanceInterval: TimeInterval = 6 * 3_600
    ) {
        self.isMemoryCreationEnabled = isMemoryCreationEnabled
        self.allowsAutomaticCandidateProcessing = allowsAutomaticCandidateProcessing
        self.maxMemoryCount = min(max(10, maxMemoryCount), 50_000)
        self.maxRelationshipsPerMemory = min(max(1, maxRelationshipsPerMemory), 64)
        self.maxContentLength = min(max(32, maxContentLength), 4_000)
        self.maxTagsPerMemory = min(max(1, maxTagsPerMemory), 32)
        self.maxTagLength = min(max(4, maxTagLength), 128)
        self.maxRetrievalLimit = min(max(1, maxRetrievalLimit), 200)
        self.maxExportBytes = min(max(4_096, maxExportBytes), 16 * 1024 * 1024)
        self.staleExperienceArchiveAge = staleExperienceArchiveAge.isFinite
            ? min(max(60.0, staleExperienceArchiveAge), 365 * 86_400)
            : 30 * 86_400
        self.deletedPurgeAge = deletedPurgeAge.isFinite
            ? min(max(0.0, deletedPurgeAge), 365 * 86_400)
            : 7 * 86_400
        self.recoverOnCorruption = recoverOnCorruption
        self.maxPendingReviewItems = min(max(10, maxPendingReviewItems), 2_000)
        self.resolvedReviewRetentionAge = resolvedReviewRetentionAge.isFinite
            ? min(max(60.0, resolvedReviewRetentionAge), 365 * 86_400)
            : 7 * 86_400
        self.lifecycleMaintenanceInterval = lifecycleMaintenanceInterval.isFinite
            ? min(max(300.0, lifecycleMaintenanceInterval), 7 * 86_400)
            : 6 * 3_600
    }
}

/// Validated persistent memory record stored in ECHO's local repository.
public struct MemoryRecord: Codable, Sendable, Equatable, Hashable {
    public let id: UUID
    public let category: MemoryCategory
    public let content: String
    public let normalizedContent: String
    public let source: MemorySource
    public let status: MemoryStatus
    public let confidence: Double
    public let importance: Double
    public let createdAt: Date
    public let updatedAt: Date
    public let lastAccessedAt: Date
    public let accessCount: Int
    public let expiresAt: Date?
    public let tags: [String]
    public let provenanceNote: String?
    public let summaryKey: String?
    public let schemaVersion: Int

    public init(
        id: UUID = UUID(),
        category: MemoryCategory,
        content: String,
        source: MemorySource,
        status: MemoryStatus = .active,
        confidence: Double = 0.8,
        importance: Double = 0.5,
        createdAt: Date = Date(),
        updatedAt: Date? = nil,
        lastAccessedAt: Date? = nil,
        accessCount: Int = 0,
        expiresAt: Date? = nil,
        tags: [String] = [],
        provenanceNote: String? = nil,
        summaryKey: String? = nil,
        schemaVersion: Int = MemoryConfiguration.currentSchemaVersion,
        configuration: MemoryConfiguration = MemoryConfiguration()
    ) throws {
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw MemoryError.validationFailed("Memory content cannot be empty.")
        }
        guard trimmed.count <= configuration.maxContentLength else {
            throw MemoryError.validationFailed("Memory content exceeds maximum length of \(configuration.maxContentLength) characters.")
        }
        guard confidence.isFinite, importance.isFinite else {
            throw MemoryError.validationFailed("Confidence and importance must be finite.")
        }
        if let expiresAt, expiresAt < createdAt {
            throw MemoryError.validationFailed("Expiration timestamp cannot precede creation timestamp.")
        }

        let resolvedUpdated = max(createdAt, updatedAt ?? createdAt)
        let resolvedAccessed = max(createdAt, lastAccessedAt ?? createdAt)

        self.id = id
        self.category = category
        self.content = trimmed
        self.normalizedContent = Self.normalize(text: trimmed)
        self.source = source
        self.status = status
        self.confidence = min(max(0.0, confidence), 1.0)
        self.importance = min(max(0.0, importance), 1.0)
        self.createdAt = createdAt
        self.updatedAt = resolvedUpdated
        self.lastAccessedAt = resolvedAccessed
        self.accessCount = max(0, accessCount)
        self.expiresAt = expiresAt
        self.tags = Self.normalizeTags(tags, configuration: configuration)
        self.provenanceNote = Self.normalizeOptional(provenanceNote, maxLength: 240)
        self.summaryKey = Self.normalizeOptional(summaryKey, maxLength: 128)
        self.schemaVersion = max(1, schemaVersion)
    }

    public static func normalize(text: String) -> String {
        text
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
    }

    public static func normalizeTags(_ rawTags: [String], configuration: MemoryConfiguration) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for tag in rawTags {
            let clean = tag.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !clean.isEmpty, clean.count <= configuration.maxTagLength, !seen.contains(clean) else {
                continue
            }
            seen.insert(clean)
            result.append(clean)
            if result.count >= configuration.maxTagsPerMemory {
                break
            }
        }
        return result
    }

    private static func normalizeOptional(_ value: String?, maxLength: Int) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }
        if trimmed.count <= maxLength {
            return trimmed
        }
        return String(trimmed.prefix(maxLength))
    }

    public func withUpdatedFields(
        content: String? = nil,
        source: MemorySource? = nil,
        status: MemoryStatus? = nil,
        confidence: Double? = nil,
        importance: Double? = nil,
        updatedAt: Date? = nil,
        lastAccessedAt: Date? = nil,
        accessCount: Int? = nil,
        expiresAt: Date?? = nil,
        tags: [String]? = nil,
        provenanceNote: String?? = nil,
        summaryKey: String?? = nil,
        configuration: MemoryConfiguration = MemoryConfiguration()
    ) throws -> MemoryRecord {
        try MemoryRecord(
            id: id,
            category: category,
            content: content ?? self.content,
            source: source ?? self.source,
            status: status ?? self.status,
            confidence: confidence ?? self.confidence,
            importance: importance ?? self.importance,
            createdAt: createdAt,
            updatedAt: updatedAt ?? self.updatedAt,
            lastAccessedAt: lastAccessedAt ?? self.lastAccessedAt,
            accessCount: accessCount ?? self.accessCount,
            expiresAt: expiresAt ?? self.expiresAt,
            tags: tags ?? self.tags,
            provenanceNote: provenanceNote ?? self.provenanceNote,
            summaryKey: summaryKey ?? self.summaryKey,
            schemaVersion: MemoryConfiguration.currentSchemaVersion,
            configuration: configuration
        )
    }
}

/// Controlled candidate submitted by explicit user actions, approved behavioral summaries, or future AI pipelines.
public struct MemoryCandidate: Sendable, Equatable {
    public let category: MemoryCategory
    public let content: String
    public let source: MemorySource
    public let confidence: Double
    public let importance: Double
    public let expiresAt: Date?
    public let tags: [String]
    public let provenanceNote: String?
    public let summaryKey: String?
    public let allowsOverwritingExplicit: Bool

    public init(
        category: MemoryCategory,
        content: String,
        source: MemorySource,
        confidence: Double = 0.70,
        importance: Double = 0.50,
        expiresAt: Date? = nil,
        tags: [String] = [],
        provenanceNote: String? = nil,
        summaryKey: String? = nil,
        allowsOverwritingExplicit: Bool = false
    ) {
        self.category = category
        self.content = content
        self.source = source
        // Non-explicit candidates are never automatically treated as 100% factual certainty unless explicit.
        let cappedConfidence = source == .explicitUser ? confidence : min(confidence, 0.95)
        self.confidence = cappedConfidence.isFinite ? min(max(0.0, cappedConfidence), 1.0) : 0.5
        self.importance = importance.isFinite ? min(max(0.0, importance), 1.0) : 0.5
        self.expiresAt = expiresAt
        self.tags = tags
        self.provenanceNote = provenanceNote
        self.summaryKey = summaryKey
        self.allowsOverwritingExplicit = allowsOverwritingExplicit
    }
}

/// Result returned when submitting a controlled memory candidate.
public enum MemorySubmissionOutcome: Sendable, Equatable {
    case created(MemoryRecord)
    case deduplicated(MemoryRecord)
    case conflictPreserved(existing: MemoryRecord, createdCandidate: MemoryRecord)
    case rejectedDisabled
}

/// Policy controlling how validated JSON exports are merged back into local memory.
public enum MemoryImportPolicy: String, Sendable, Equatable {
    case skipExisting
    case mergeTagsWithoutOverwriting
}

/// Summary report describing imported, skipped, and rejected records.
public struct MemoryImportReport: Sendable, Equatable {
    public let importedCount: Int
    public let skippedCount: Int
    public let relationshipsImportedCount: Int

    public init(importedCount: Int, skippedCount: Int, relationshipsImportedCount: Int) {
        self.importedCount = importedCount
        self.skippedCount = skippedCount
        self.relationshipsImportedCount = relationshipsImportedCount
    }
}

/// Versioned portable JSON envelope for user-controlled memory export/import.
public struct MemoryExportEnvelope: Codable, Sendable, Equatable {
    public let schemaVersion: Int
    public let exportedAt: Date
    public let records: [MemoryRecord]
    public let relationships: [MemoryRelationship]

    public init(
        schemaVersion: Int = MemoryConfiguration.currentSchemaVersion,
        exportedAt: Date = Date(),
        records: [MemoryRecord],
        relationships: [MemoryRelationship]
    ) {
        self.schemaVersion = schemaVersion
        self.exportedAt = exportedAt
        self.records = records
        self.relationships = relationships
    }
}

/// Surfaces whether ECHO's persistent SQLite store is healthy or fell back to ephemeral storage.
public enum MemoryStoreStatus: Sendable, Equatable {
    case persistentSQLite(storageURL: URL, recoveredFromCorruption: Bool)
    case ephemeralFallback(intendedURL: URL?, errorDescription: String)
}

/// Pipeline classification indicating why a candidate entered human review.
public enum MemoryReviewDecisionKind: String, Codable, Sendable, Equatable, CaseIterable {
    case conflictReview
    case deferred
}

/// Duplicate/conflict relation captured when enqueuing a review item.
public enum MemoryReviewMatchRelation: String, Codable, Sendable, Equatable, CaseIterable {
    case nearDuplicateUncertainty
    case potentialConflict
    case potentialSupersession
}

/// Resolution lifecycle state for a queued memory review candidate.
public enum MemoryReviewResolution: String, Codable, Sendable, Equatable, CaseIterable {
    case pending
    case approvedAsNew
    case supersededMatched
    case dismissed
}

/// Validated queued memory review candidate persisted separately from active memories.
public struct MemoryReviewItem: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public let proposedCategory: MemoryCategory
    public let proposedContent: String
    public let normalizedContent: String
    public let matchRelation: MemoryReviewMatchRelation
    public let matchedRecordID: UUID?
    public let similarity: Double
    public let qualityScore: Double
    public let classificationConfidence: Double
    public let tags: [String]
    public let reasonCodeRawValues: [String]
    public let decisionKind: MemoryReviewDecisionKind
    public let resolution: MemoryReviewResolution
    public let createdAt: Date
    public let resolvedAt: Date?

    public init(
        id: UUID = UUID(),
        proposedCategory: MemoryCategory,
        proposedContent: String,
        matchRelation: MemoryReviewMatchRelation,
        matchedRecordID: UUID?,
        similarity: Double,
        qualityScore: Double,
        classificationConfidence: Double,
        tags: [String] = [],
        reasonCodeRawValues: [String] = [],
        decisionKind: MemoryReviewDecisionKind,
        resolution: MemoryReviewResolution = .pending,
        createdAt: Date = Date(),
        resolvedAt: Date? = nil,
        configuration: MemoryConfiguration = MemoryConfiguration()
    ) throws {
        let trimmed = proposedContent.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw MemoryError.validationFailed("Review item content cannot be empty.")
        }
        guard trimmed.count <= configuration.maxContentLength else {
            throw MemoryError.validationFailed("Review item content exceeds maximum length of \(configuration.maxContentLength) characters.")
        }

        self.id = id
        self.proposedCategory = proposedCategory
        self.proposedContent = trimmed
        self.normalizedContent = MemoryRecord.normalize(text: trimmed)
        self.matchRelation = matchRelation
        self.matchedRecordID = matchedRecordID
        self.similarity = similarity.isFinite ? min(max(0.0, similarity), 1.0) : 0.0
        self.qualityScore = qualityScore.isFinite ? min(max(0.0, qualityScore), 1.0) : 0.0
        self.classificationConfidence = classificationConfidence.isFinite ? min(max(0.0, classificationConfidence), 1.0) : 0.0
        self.tags = MemoryRecord.normalizeTags(tags, configuration: configuration)
        self.reasonCodeRawValues = Array(Set(reasonCodeRawValues)).sorted()
        self.decisionKind = decisionKind
        self.resolution = resolution
        self.createdAt = createdAt
        self.resolvedAt = resolvedAt
    }

    public func withResolution(
        _ resolution: MemoryReviewResolution,
        resolvedAt: Date?,
        matchedRecordID: UUID?? = nil,
        configuration: MemoryConfiguration = MemoryConfiguration()
    ) -> MemoryReviewItem {
        (try? MemoryReviewItem(
            id: id,
            proposedCategory: proposedCategory,
            proposedContent: proposedContent,
            matchRelation: matchRelation,
            matchedRecordID: matchedRecordID ?? self.matchedRecordID,
            similarity: similarity,
            qualityScore: qualityScore,
            classificationConfidence: classificationConfidence,
            tags: tags,
            reasonCodeRawValues: reasonCodeRawValues,
            decisionKind: decisionKind,
            resolution: resolution,
            createdAt: createdAt,
            resolvedAt: resolvedAt,
            configuration: configuration
        )) ?? self
    }

    public func refreshed(
        from incoming: MemoryReviewItem,
        at timestamp: Date,
        configuration: MemoryConfiguration = MemoryConfiguration()
    ) -> MemoryReviewItem {
        (try? MemoryReviewItem(
            id: id,
            proposedCategory: proposedCategory,
            proposedContent: incoming.proposedContent,
            matchRelation: incoming.matchRelation,
            matchedRecordID: incoming.matchedRecordID,
            similarity: incoming.similarity,
            qualityScore: max(qualityScore, incoming.qualityScore),
            classificationConfidence: max(classificationConfidence, incoming.classificationConfidence),
            tags: Array(Set(tags).union(incoming.tags)).sorted(),
            reasonCodeRawValues: Array(Set(reasonCodeRawValues).union(incoming.reasonCodeRawValues)).sorted(),
            decisionKind: incoming.decisionKind,
            resolution: .pending,
            createdAt: max(createdAt, timestamp),
            resolvedAt: nil,
            configuration: configuration
        )) ?? self
    }
}

/// Outcome of attempting to enqueue an eligible candidate for human review.
public enum MemoryReviewEnqueueOutcome: Sendable, Equatable {
    case enqueued(MemoryReviewItem)
    case refreshed(MemoryReviewItem)
    case rejectedCapacityFull(limit: Int, pendingCount: Int)
}

/// Explicit user review decision applied atomically to a `.pending` `MemoryReviewItem`.
public enum MemoryReviewAction: Sendable, Equatable {
    case approveAsNew
    case supersedeMatched(explicitUserConfirmed: Bool)
    case dismiss
}

/// Atomic outcome of resolving a queued `MemoryReviewItem`.
public enum MemoryReviewResolutionOutcome: Sendable, Equatable {
    case approved(reviewItem: MemoryReviewItem, submissionOutcome: MemorySubmissionOutcome)
    case superseded(
        reviewItem: MemoryReviewItem,
        replacement: MemoryRecord,
        supersededTarget: MemoryRecord,
        relationship: MemoryRelationship
    )
    case dismissed(reviewItem: MemoryReviewItem)
}

/// Surfaceable capacity and health metrics for ECHO's memory review queue.
public struct MemoryReviewDiagnostics: Sendable, Equatable {
    public let pendingCount: Int
    public let maxPendingItems: Int
    public let isAtCapacity: Bool
    public let rejectedEnqueueCountSinceLaunch: Int

    public init(
        pendingCount: Int,
        maxPendingItems: Int,
        rejectedEnqueueCountSinceLaunch: Int
    ) {
        self.pendingCount = max(0, pendingCount)
        self.maxPendingItems = max(1, maxPendingItems)
        self.isAtCapacity = pendingCount >= maxPendingItems
        self.rejectedEnqueueCountSinceLaunch = max(0, rejectedEnqueueCountSinceLaunch)
    }
}

