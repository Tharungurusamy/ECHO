import Foundation

/// Deterministic lexical analyzer comparing eligible candidates against existing persisted memories.
/// Produces diagnostic duplicate/conflict outcomes without modifying repository state or claiming semantic NLU.
public struct MemoryDuplicateAnalyzer: Sendable {
    private static let stopwords: Set<String> = [
        "i", "my", "me", "mine", "myself", "the", "a", "an", "to", "in", "on", "at",
        "for", "of", "with", "am", "is", "are", "was", "were", "be", "prefer", "like",
        "love", "enjoy", "dislike", "hate", "favor", "use", "using", "usually",
        "normally", "typically", "always", "actually", "currently", "recently",
        "consider", "tend", "really", "very", "do", "does", "did", "not", "no", "longer"
    ]

    private static let opposingPairs: [(String, String)] = [
        ("dark", "light"),
        ("morning", "night"),
        ("morning", "evening"),
        ("early", "late"),
        ("minimal", "detailed"),
        ("minimal", "verbose"),
        ("short", "long"),
        ("quiet", "loud"),
        ("enable", "disable"),
        ("always", "never"),
    ]

    private let normalizer = MemoryTextNormalizer()
    private let signalAnalyzer = MemorySignalAnalyzer()

    public init() {}

    /// Compares a statement against existing active/archived memories (never reading `.deleted`).
    public func analyze(
        analysis: MemorySignalAnalysis,
        category: MemoryCategory,
        existingRecords: [MemoryRecord],
        configuration: MemoryIntelligenceConfiguration
    ) -> DuplicateAnalysisResult {
        let candidateStorageNorm = MemoryRecord.normalize(text: analysis.statement.normalizedText)
        let candidateComparison = analysis.statement.comparisonText
        let candidateTopicTokens = extractContentTokens(from: analysis.statement.tokens)

        var bestNearDuplicate: (record: MemoryRecord, similarity: Double)?
        var bestConflict: (record: MemoryRecord, similarity: Double, isSupersession: Bool)?

        for record in existingRecords where record.status != .deleted {
            // 1. Exact storage-normalized duplicate
            if record.category == category && record.normalizedContent == candidateStorageNorm {
                var reasons: [MemoryReasonCode] = [.exactDuplicateDetected]
                if record.source.isAuthoritative {
                    reasons.append(.explicitMemoryProtected)
                }
                return DuplicateAnalysisResult(
                    relation: .exactDuplicate,
                    matchedRecordID: record.id,
                    similarity: 1.0,
                    protectsExplicitMemory: record.source.isAuthoritative,
                    reasonCodes: reasons
                )
            }

            let recordNormalized = normalizer.normalizeStatement(record.content)

            // 2. Expanded comparison duplicate (e.g. "I'm" == "I am", punctuation differences)
            if record.category == category && recordNormalized.comparisonText == candidateComparison {
                var reasons: [MemoryReasonCode] = [.normalizedDuplicateDetected]
                if record.source.isAuthoritative {
                    reasons.append(.explicitMemoryProtected)
                }
                return DuplicateAnalysisResult(
                    relation: .normalizedDuplicate,
                    matchedRecordID: record.id,
                    similarity: 1.0,
                    protectsExplicitMemory: record.source.isAuthoritative,
                    reasonCodes: reasons
                )
            }

            guard record.category == category else { continue }

            let recordSignal = signalAnalyzer.analyze(recordNormalized)
            let recordTopicTokens = extractContentTokens(from: recordNormalized.tokens)

            // 3. Potential contradiction / polarity flip or opposing attribute on shared topic anchor
            let sharedAnchorSimilarity = jaccardSimilarity(candidateTopicTokens, recordTopicTokens)
            let hasNegationFlip = (analysis.hasNegation != recordSignal.hasNegation) && sharedAnchorSimilarity >= 0.65
            let hasOpposingTokens = containsOpposingPair(candidateTopicTokens, recordTopicTokens) && sharedAnchorSimilarity >= 0.25

            if hasNegationFlip || hasOpposingTokens || (analysis.hasCorrection && sharedAnchorSimilarity >= 0.45) {
                let isSupersession = analysis.hasCorrection && !record.source.isAuthoritative
                let effectiveSim = max(sharedAnchorSimilarity, 0.60)
                if bestConflict == nil || effectiveSim > bestConflict!.similarity {
                    bestConflict = (record, effectiveSim, isSupersession)
                }
                continue
            }

            // 4. Lexical near-duplicate uncertainty
            let fullTokenSimilarity = jaccardSimilarity(Set(analysis.statement.tokens), Set(recordNormalized.tokens))
            let combinedSim = max(sharedAnchorSimilarity, fullTokenSimilarity)
            if combinedSim >= configuration.nearDuplicateSimilarityThreshold {
                if bestNearDuplicate == nil || combinedSim > bestNearDuplicate!.similarity {
                    bestNearDuplicate = (record, combinedSim)
                }
            }
        }

        if let conflict = bestConflict {
            var reasons: [MemoryReasonCode] = [
                conflict.isSupersession ? .potentialSupersessionDetected : .potentialConflictDetected
            ]
            if conflict.record.source.isAuthoritative {
                reasons.append(.explicitMemoryProtected)
            }
            return DuplicateAnalysisResult(
                relation: conflict.isSupersession ? .potentialSupersession : .potentialConflict,
                matchedRecordID: conflict.record.id,
                similarity: conflict.similarity,
                protectsExplicitMemory: conflict.record.source.isAuthoritative,
                reasonCodes: reasons
            )
        }

        if let nearDup = bestNearDuplicate {
            var reasons: [MemoryReasonCode] = [.nearDuplicateDetected]
            if nearDup.record.source.isAuthoritative {
                reasons.append(.explicitMemoryProtected)
            }
            return DuplicateAnalysisResult(
                relation: .nearDuplicateUncertainty,
                matchedRecordID: nearDup.record.id,
                similarity: nearDup.similarity,
                protectsExplicitMemory: nearDup.record.source.isAuthoritative,
                reasonCodes: reasons
            )
        }

        return .noMatch
    }

    private func extractContentTokens(from tokens: [String]) -> Set<String> {
        Set(tokens.filter { !Self.stopwords.contains($0) && $0.count >= 2 })
    }

    private func jaccardSimilarity(_ lhs: Set<String>, _ rhs: Set<String>) -> Double {
        guard !lhs.isEmpty || !rhs.isEmpty else { return 0.0 }
        let unionCount = lhs.union(rhs).count
        guard unionCount > 0 else { return 0.0 }
        return Double(lhs.intersection(rhs).count) / Double(unionCount)
    }

    private func containsOpposingPair(_ lhs: Set<String>, _ rhs: Set<String>) -> Bool {
        for (a, b) in Self.opposingPairs {
            if (lhs.contains(a) && rhs.contains(b)) || (lhs.contains(b) && rhs.contains(a)) {
                return true
            }
        }
        return false
    }
}
