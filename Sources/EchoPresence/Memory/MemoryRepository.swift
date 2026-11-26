import Foundation

/// Abstraction over ECHO's persistent memory store so future RAG/vector layers can extend without replacing storage.
@MainActor
public protocol MemoryRepository: AnyObject {
    var configuration: MemoryConfiguration { get }
    var storageURL: URL? { get }

    func schemaVersion() throws -> Int
    func countMemories(includeDeleted: Bool) throws -> Int

    func upsert(_ record: MemoryRecord) throws
    func fetch(id: UUID) throws -> MemoryRecord?
    func fetchAll(includeDeleted: Bool) throws -> [MemoryRecord]
    func fetchFiltered(
        category: MemoryCategory?,
        source: MemorySource?,
        statuses: Set<MemoryStatus>,
        normalizedTextSubstring: String?,
        limit: Int
    ) throws -> [MemoryRecord]
    func findNormalizedMatch(
        category: MemoryCategory,
        normalizedContent: String,
        excludeID: UUID?
    ) throws -> MemoryRecord?

    func softDelete(id: UUID, at timestamp: Date) throws -> Bool
    func hardDelete(id: UUID) throws -> Bool
    func purgeDeleted(olderThan cutoff: Date) throws -> Int
    func clearAll() throws

    func addRelationship(_ relationship: MemoryRelationship) throws
    func removeRelationship(id: UUID) throws -> Bool
    func fetchRelationships(for memoryID: UUID) throws -> [MemoryRelationship]
    func fetchAllRelationships() throws -> [MemoryRelationship]

    func shutdown()
}

/// Ephemeral fallback repository used only if SQLite initialization fails or for isolated in-memory tests.
@MainActor
public final class InMemoryMemoryStore: MemoryRepository {
    public let configuration: MemoryConfiguration
    public let storageURL: URL? = nil

    private var records: [UUID: MemoryRecord] = [:]
    private var relationships: [UUID: MemoryRelationship] = [:]

    public init(configuration: MemoryConfiguration = MemoryConfiguration()) {
        self.configuration = configuration
    }

    public func schemaVersion() throws -> Int {
        MemoryConfiguration.currentSchemaVersion
    }

    public func countMemories(includeDeleted: Bool) throws -> Int {
        records.values.filter { includeDeleted || $0.status != .deleted }.count
    }

    public func upsert(_ record: MemoryRecord) throws {
        records[record.id] = record
    }

    public func fetch(id: UUID) throws -> MemoryRecord? {
        records[id]
    }

    public func fetchAll(includeDeleted: Bool) throws -> [MemoryRecord] {
        records.values
            .filter { includeDeleted || $0.status != .deleted }
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    public func fetchFiltered(
        category: MemoryCategory?,
        source: MemorySource?,
        statuses: Set<MemoryStatus>,
        normalizedTextSubstring: String?,
        limit: Int
    ) throws -> [MemoryRecord] {
        let validStatuses = statuses.subtracting([.deleted])
        let boundedLimit = min(max(1, limit), configuration.maxRetrievalLimit)
        return Array(
            records.values
                .filter { validStatuses.contains($0.status) }
                .filter { category == nil || $0.category == category }
                .filter { source == nil || $0.source == source }
                .filter { normalizedTextSubstring == nil || $0.normalizedContent.contains(normalizedTextSubstring!) }
                .sorted { $0.importance > $1.importance }
                .prefix(boundedLimit)
        )
    }

    public func findNormalizedMatch(
        category: MemoryCategory,
        normalizedContent: String,
        excludeID: UUID?
    ) throws -> MemoryRecord? {
        records.values
            .filter { $0.category == category && $0.normalizedContent == normalizedContent && $0.status != .deleted && $0.id != excludeID }
            .sorted { $0.source.reliabilityRank > $1.source.reliabilityRank }
            .first
    }

    public func softDelete(id: UUID, at timestamp: Date) throws -> Bool {
        guard let existing = records[id], existing.status != .deleted else { return false }
        records[id] = try existing.withUpdatedFields(status: .deleted, updatedAt: timestamp, configuration: configuration)
        relationships = relationships.filter { $0.value.sourceID != id && $0.value.targetID != id }
        return true
    }

    public func hardDelete(id: UUID) throws -> Bool {
        let existed = records.removeValue(forKey: id) != nil
        relationships = relationships.filter { $0.value.sourceID != id && $0.value.targetID != id }
        return existed
    }

    public func purgeDeleted(olderThan cutoff: Date) throws -> Int {
        let targets = records.values.filter { $0.status == .deleted && $0.updatedAt <= cutoff }.map(\.id)
        for id in targets {
            records.removeValue(forKey: id)
        }
        return targets.count
    }

    public func clearAll() throws {
        records.removeAll()
        relationships.removeAll()
    }

    public func addRelationship(_ relationship: MemoryRelationship) throws {
        guard relationship.sourceID != relationship.targetID else {
            throw MemoryError.relationshipSelfReference
        }
        guard let s = records[relationship.sourceID], s.status != .deleted else {
            throw MemoryError.notFound(relationship.sourceID)
        }
        guard let t = records[relationship.targetID], t.status != .deleted else {
            throw MemoryError.notFound(relationship.targetID)
        }
        if try fetchRelationships(for: relationship.sourceID).count >= configuration.maxRelationshipsPerMemory {
            throw MemoryError.relationshipLimitExceeded(relationship.sourceID)
        }
        if try fetchRelationships(for: relationship.targetID).count >= configuration.maxRelationshipsPerMemory {
            throw MemoryError.relationshipLimitExceeded(relationship.targetID)
        }
        let duplicate = relationships.values.contains {
            $0.sourceID == relationship.sourceID && $0.targetID == relationship.targetID && $0.type == relationship.type
        }
        if !duplicate {
            relationships[relationship.id] = relationship
        }
    }

    public func removeRelationship(id: UUID) throws -> Bool {
        relationships.removeValue(forKey: id) != nil
    }

    public func fetchRelationships(for memoryID: UUID) throws -> [MemoryRelationship] {
        relationships.values
            .filter { $0.sourceID == memoryID || $0.targetID == memoryID }
            .filter {
                (records[$0.sourceID]?.status ?? .deleted) != .deleted &&
                (records[$0.targetID]?.status ?? .deleted) != .deleted
            }
            .sorted { $0.createdAt > $1.createdAt }
    }

    public func fetchAllRelationships() throws -> [MemoryRelationship] {
        relationships.values
            .filter {
                (records[$0.sourceID]?.status ?? .deleted) != .deleted &&
                (records[$0.targetID]?.status ?? .deleted) != .deleted
            }
            .sorted { $0.createdAt < $1.createdAt }
    }

    public func shutdown() {}
}
