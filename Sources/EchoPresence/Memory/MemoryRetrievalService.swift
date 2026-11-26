import Foundation

/// Structured retrieval query supporting category, tag, provenance, text, confidence, and relationship filters.
public struct MemoryQuery: Sendable, Equatable {
    public let text: String?
    public let categories: Set<MemoryCategory>?
    public let tags: Set<String>?
    public let sources: Set<MemorySource>?
    public let statuses: Set<MemoryStatus>
    public let minImportance: Double
    public let minConfidence: Double
    public let includeRelated: Bool
    public let limit: Int

    public init(
        text: String? = nil,
        categories: Set<MemoryCategory>? = nil,
        tags: Set<String>? = nil,
        sources: Set<MemorySource>? = nil,
        statuses: Set<MemoryStatus> = [.active],
        minImportance: Double = 0.0,
        minConfidence: Double = 0.0,
        includeRelated: Bool = false,
        limit: Int = 20
    ) {
        self.text = text?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.categories = categories
        if let tags {
            let normalized = Set(tags.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }.filter { !$0.isEmpty })
            self.tags = normalized.isEmpty ? nil : normalized
        } else {
            self.tags = nil
        }
        self.sources = sources
        // Deleted memories are never exposed through retrieval.
        self.statuses = statuses.subtracting([.deleted])
        self.minImportance = minImportance.isFinite ? min(max(0.0, minImportance), 1.0) : 0.0
        self.minConfidence = minConfidence.isFinite ? min(max(0.0, minConfidence), 1.0) : 0.0
        self.includeRelated = includeRelated
        self.limit = max(1, limit)
    }
}

/// Deterministic retrieval result paired with a bounded relevance score (`0.0...1.0`) and optional 1-hop links.
public struct MemorySearchResult: Sendable, Equatable {
    public let record: MemoryRecord
    public let score: Double
    public let relatedMemories: [MemoryRecord]

    public init(record: MemoryRecord, score: Double, relatedMemories: [MemoryRecord] = []) {
        self.record = record
        self.score = score.isFinite ? min(max(0.0, score), 1.0) : 0.0
        self.relatedMemories = relatedMemories
    }
}

/// Extensibility protocol allowing Phase B RAG / vector retrieval implementations to plug into ECHO cleanly.
@MainActor
public protocol MemoryContextProviding {
    func retrievalContext(for query: MemoryQuery) throws -> [MemorySearchResult]
}

/// Extensibility protocol allowing future LLM / behavioral pipelines to submit validated memory candidates.
@MainActor
public protocol MemoryCandidateSubmitting {
    func submitCandidate(_ candidate: MemoryCandidate, at timestamp: Date?) throws -> MemorySubmissionOutcome
}

/// Deterministic local retrieval and ranking service operating without embeddings or AI inference.
@MainActor
public final class MemoryRetrievalService: MemoryContextProviding {
    private let repository: any MemoryRepository
    private let nowProvider: @Sendable () -> Date

    public init(
        repository: any MemoryRepository,
        nowProvider: @escaping @Sendable () -> Date = Date.init
    ) {
        self.repository = repository
        self.nowProvider = nowProvider
    }

    public func retrievalContext(for query: MemoryQuery) throws -> [MemorySearchResult] {
        try search(query)
    }

    public func search(_ query: MemoryQuery) throws -> [MemorySearchResult] {
        guard !query.statuses.isEmpty else {
            return []
        }

        let now = nowProvider()
        let boundedLimit = min(max(1, query.limit), repository.configuration.maxRetrievalLimit)
        let normalizedQuery = query.text.flatMap { text -> String? in
            let norm = MemoryRecord.normalize(text: text)
            return norm.isEmpty ? nil : norm
        }
        let queryTokens = normalizedQuery.map { Set($0.split(separator: " ").map(String.init)) } ?? []

        // Pull non-deleted records cleanly and evaluate deterministic filters + ranking.
        let candidates = try repository.fetchAll(includeDeleted: false)
        var scored: [(record: MemoryRecord, score: Double)] = []

        for record in candidates {
            guard query.statuses.contains(record.status) else { continue }
            if record.status == .active, let expiresAt = record.expiresAt, expiresAt <= now {
                continue
            }
            if let categories = query.categories, !categories.contains(record.category) {
                continue
            }
            if let sources = query.sources, !sources.contains(record.source) {
                continue
            }
            if record.importance < query.minImportance || record.confidence < query.minConfidence {
                continue
            }

            let recordTags = Set(record.tags)
            if let requiredTags = query.tags, !requiredTags.isSubset(of: recordTags) {
                continue
            }

            let lexicalScore: Double
            if let normalizedQuery {
                lexicalScore = computeLexicalRelevance(
                    normalizedQuery: normalizedQuery,
                    queryTokens: queryTokens,
                    record: record
                )
                guard lexicalScore > 0 else { continue }
            } else {
                lexicalScore = 1.0
            }

            let rankScore = computeDeterministicScore(
                for: record,
                lexicalRelevance: lexicalScore,
                now: now
            )
            scored.append((record, rankScore))
        }

        scored.sort { lhs, rhs in
            if abs(lhs.score - rhs.score) > 1e-9 {
                return lhs.score > rhs.score
            }
            if lhs.record.updatedAt != rhs.record.updatedAt {
                return lhs.record.updatedAt > rhs.record.updatedAt
            }
            return lhs.record.id.uuidString < rhs.record.id.uuidString
        }

        let topSlice = scored.prefix(boundedLimit)
        if !query.includeRelated {
            return topSlice.map { MemorySearchResult(record: $0.record, score: $0.score) }
        }

        var results: [MemorySearchResult] = []
        for entry in topSlice {
            let related = try fetchOneHopNeighbors(for: entry.record.id, now: now)
            results.append(MemorySearchResult(
                record: entry.record,
                score: entry.score,
                relatedMemories: related
            ))
        }
        return results
    }

    private func computeLexicalRelevance(
        normalizedQuery: String,
        queryTokens: Set<String>,
        record: MemoryRecord
    ) -> Double {
        if record.normalizedContent.contains(normalizedQuery) {
            return record.normalizedContent == normalizedQuery ? 1.0 : 0.85
        }
        if record.tags.contains(where: { $0.contains(normalizedQuery) }) {
            return 0.75
        }

        guard !queryTokens.isEmpty else { return 0.0 }
        let recordWords = Set(record.normalizedContent.split(separator: " ").map(String.init)).union(record.tags)
        let matched = queryTokens.intersection(recordWords).count
        guard matched > 0 else { return 0.0 }
        return 0.65 * (Double(matched) / Double(queryTokens.count))
    }

    private func computeDeterministicScore(
        for record: MemoryRecord,
        lexicalRelevance: Double,
        now: Date
    ) -> Double {
        let ageSeconds = max(0.0, now.timeIntervalSince(record.updatedAt))
        let recencyScore = exp(-ageSeconds / (14.0 * 86_400.0))
        let provenanceScore = Double(record.source.reliabilityRank) / 4.0

        let weighted = (0.28 * lexicalRelevance)
            + (0.27 * record.importance)
            + (0.18 * record.confidence)
            + (0.15 * recencyScore)
            + (0.12 * provenanceScore)
        return min(max(0.0, weighted), 1.0)
    }

    private func fetchOneHopNeighbors(for memoryID: UUID, now: Date) throws -> [MemoryRecord] {
        let links = try repository.fetchRelationships(for: memoryID)
        var neighbors: [MemoryRecord] = []
        var seen = Set<UUID>()
        for link in links {
            let neighborID = link.sourceID == memoryID ? link.targetID : link.sourceID
            guard !seen.contains(neighborID) else { continue }
            seen.insert(neighborID)
            if let record = try repository.fetch(id: neighborID),
               record.status != .deleted,
               !(record.status == .active && (record.expiresAt.map { $0 <= now } ?? false)) {
                neighbors.append(record)
            }
        }
        return neighbors
    }
}
