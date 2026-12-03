import Foundation

/// Conservative, deterministic classifier mapping extracted signals onto A12 `MemoryCategory` values.
public struct MemoryCategoryClassifier: Sendable {
    public init() {}

    public func classify(
        analysis: MemorySignalAnalysis,
        configuration: MemoryIntelligenceConfiguration
    ) -> CategoryClassificationResult {
        guard !analysis.hasSensitiveRisk else {
            return CategoryClassificationResult(
                category: nil,
                confidence: 0.0,
                reasonCodes: [.sensitiveContentRejected, .classificationUnresolved],
                supportingSignalIDs: []
            )
        }

        var categoryScores: [MemoryCategory: Double] = [:]
        var signalIDsByCategory: [MemoryCategory: [String]] = [:]

        for signal in analysis.signals where !signal.isPenalty {
            guard let targetCategory = mapSignalKindToCategory(signal.kind) else { continue }
            let existing = categoryScores[targetCategory] ?? 0.0
            // Sub-additive accumulation keeps multi-rule confidence bounded cleanly.
            categoryScores[targetCategory] = min(1.0, existing == 0 ? signal.weight : existing + signal.weight * 0.20)
            signalIDsByCategory[targetCategory, default: []].append(signal.ruleID)
        }

        guard !categoryScores.isEmpty else {
            return CategoryClassificationResult(
                category: nil,
                confidence: 0.0,
                reasonCodes: [.classificationUnresolved],
                supportingSignalIDs: []
            )
        }

        // Fixed deterministic category tie-break order so ties never fluctuate.
        let ordered = categoryScores.sorted { lhs, rhs in
            if abs(lhs.value - rhs.value) > 1e-6 {
                return lhs.value > rhs.value
            }
            return priorityOrder(lhs.key) < priorityOrder(rhs.key)
        }

        let top = ordered[0]
        var confidence = top.value
        var reasons = analysis.reasonCodes.filter {
            $0 == .explicitPreferenceSignal ||
            $0 == .durableFactSignal ||
            $0 == .routineSignal ||
            $0 == .projectContinuitySignal ||
            $0 == .selfDescriptionSignal
        }

        if analysis.hasFirstPersonOwnership {
            confidence += 0.06
        }
        if analysis.hasExplicitMemoryRequest {
            confidence += 0.06
        }

        var hasConflict = false
        if ordered.count > 1 {
            let runnerUp = ordered[1]
            if runnerUp.value >= 0.55 && (top.value - runnerUp.value) < 0.08 {
                hasConflict = true
                confidence -= 0.25
                reasons.append(.conflictingSignalsPenalty)
            }
        }

        let boundedConfidence = min(max(0.0, confidence), configuration.maxCandidateConfidence)
        guard boundedConfidence >= configuration.minimumClassificationConfidence else {
            reasons.append(.classificationConfidenceLow)
            return CategoryClassificationResult(
                category: nil,
                confidence: boundedConfidence,
                reasonCodes: deduplicateReasons(reasons),
                supportingSignalIDs: signalIDsByCategory[top.key] ?? [],
                hasConflictingCategorySignals: hasConflict
            )
        }

        return CategoryClassificationResult(
            category: top.key,
            confidence: boundedConfidence,
            reasonCodes: deduplicateReasons(reasons),
            supportingSignalIDs: signalIDsByCategory[top.key] ?? [],
            hasConflictingCategorySignals: hasConflict
        )
    }

    private func mapSignalKindToCategory(_ kind: MemorySignalKind) -> MemoryCategory? {
        switch kind {
        case .preference: return .preference
        case .fact: return .fact
        case .routine: return .routine
        case .experience: return .experience
        case .personalitySelfDescription: return .personality
        case .explicitMemoryRequest, .negation, .temporal, .correction,
             .uncertainty, .conditional, .temporaryContext, .personalRelevance, .sensitiveContent:
            return nil
        }
    }

    private func priorityOrder(_ category: MemoryCategory) -> Int {
        switch category {
        case .routine: return 0
        case .preference: return 1
        case .experience: return 2
        case .fact: return 3
        case .personality: return 4
        }
    }

    private func deduplicateReasons(_ input: [MemoryReasonCode]) -> [MemoryReasonCode] {
        var seen = Set<MemoryReasonCode>()
        return input.filter { seen.insert($0).inserted }
    }
}
