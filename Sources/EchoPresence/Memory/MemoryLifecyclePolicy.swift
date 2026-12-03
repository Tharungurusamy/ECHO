import Foundation

/// Outcome of a deterministic lifecycle maintenance pass across persisted memories and resolved review history.
public struct MemoryMaintenanceReport: Sendable, Equatable {
    public let archivedExpiredCount: Int
    public let archivedStaleExperienceCount: Int
    public let purgedDeletedCount: Int
    public let evictedCapacityCount: Int
    public let purgedResolvedReviewCount: Int

    public init(
        archivedExpiredCount: Int = 0,
        archivedStaleExperienceCount: Int = 0,
        purgedDeletedCount: Int = 0,
        evictedCapacityCount: Int = 0,
        purgedResolvedReviewCount: Int = 0
    ) {
        self.archivedExpiredCount = archivedExpiredCount
        self.archivedStaleExperienceCount = archivedStaleExperienceCount
        self.purgedDeletedCount = purgedDeletedCount
        self.evictedCapacityCount = evictedCapacityCount
        self.purgedResolvedReviewCount = purgedResolvedReviewCount
    }
}

/// Deterministic lifecycle policy governing expiration, stale low-value archival, and bounded storage pruning.
public struct MemoryLifecyclePolicy: Sendable, Equatable {
    public let configuration: MemoryConfiguration

    public init(configuration: MemoryConfiguration = MemoryConfiguration()) {
        self.configuration = configuration
    }

    /// Evaluates retention and pruning deterministically against `records` at timestamp `now`.
    /// When `reserveSlots > 0`, prunes lowest-priority expendable records down to `maxMemoryCount - reserveSlots`.
    @MainActor
    public func runMaintenance(
        on repository: any MemoryRepository,
        at now: Date,
        reserveSlots: Int = 0
    ) throws -> MemoryMaintenanceReport {
        var archivedExpired = 0
        var archivedStale = 0

        let allRecords = try repository.fetchAll(includeDeleted: true)
        for record in allRecords where record.status == .active {
            if let expiresAt = record.expiresAt, expiresAt <= now {
                let updated = try record.withUpdatedFields(
                    status: .archived,
                    updatedAt: now,
                    configuration: configuration
                )
                try repository.upsert(updated)
                archivedExpired += 1
                continue
            }

            // Archive old, low-importance coarse experiences unless high-value or authoritative.
            if record.source == .coarseExperience && !record.source.isAuthoritative && record.importance < 0.70 {
                let age = now.timeIntervalSince(record.lastAccessedAt)
                if age >= configuration.staleExperienceArchiveAge {
                    let updated = try record.withUpdatedFields(
                        status: .archived,
                        updatedAt: now,
                        configuration: configuration
                    )
                    try repository.upsert(updated)
                    archivedStale += 1
                }
            }
        }

        // Purge soft-deleted tombstones past purge retention age so deleted records stay gone cleanly.
        let purgeCutoff = configuration.deletedPurgeAge > 0
            ? now.addingTimeInterval(-configuration.deletedPurgeAge)
            : now
        let purgedDeleted = try repository.purgeDeleted(olderThan: purgeCutoff)

        // Enforce maxMemoryCount conservatively: evict archived/low-value records first while protecting active explicit memories.
        var evictedCount = 0
        let remaining = try repository.fetchAll(includeDeleted: false)
        let targetLimit = max(0, configuration.maxMemoryCount - max(0, reserveSlots))
        if remaining.count > targetLimit {
            let excess = remaining.count - targetLimit
            let expendable = remaining.filter { !$0.source.isAuthoritative || $0.status != .active }
            let evictionOrder = expendable.sorted { lhs, rhs in
                let lhsRank = evictionPriorityScore(for: lhs)
                let rhsRank = evictionPriorityScore(for: rhs)
                if lhsRank != rhsRank {
                    return lhsRank < rhsRank
                }
                return lhs.lastAccessedAt < rhs.lastAccessedAt
            }

            for victim in evictionOrder.prefix(excess) {
                if try repository.hardDelete(id: victim.id) {
                    evictedCount += 1
                }
            }
        }

        // Purge only resolved/dismissed review queue entries past retention; never evict .pending items.
        let reviewPurgeCutoff = configuration.resolvedReviewRetentionAge > 0
            ? now.addingTimeInterval(-configuration.resolvedReviewRetentionAge)
            : now
        let purgedResolvedReviewCount = try repository.purgeResolvedReviewItems(olderThan: reviewPurgeCutoff)

        return MemoryMaintenanceReport(
            archivedExpiredCount: archivedExpired,
            archivedStaleExperienceCount: archivedStale,
            purgedDeletedCount: purgedDeleted,
            evictedCapacityCount: evictedCount,
            purgedResolvedReviewCount: purgedResolvedReviewCount
        )
    }

    private func evictionPriorityScore(for record: MemoryRecord) -> Double {
        let statusBonus: Double = record.status == .active ? 2.0 : 0.0
        let authoritativeBonus: Double = record.source.isAuthoritative ? 3.0 : Double(record.source.reliabilityRank) * 0.25
        return statusBonus + authoritativeBonus + record.importance + (record.confidence * 0.5)
    }
}
