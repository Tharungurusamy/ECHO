import Foundation

/// Deterministic, explainable bounded quality scorer separate from hard eligibility gates.
///
/// Scoring formula (`0.0...1.0`):
/// - Positive: first-person ownership (+0.18), category durability (+0.24..+0.30),
///   classification confidence (+0.18 * conf), explicit remember cue (+0.16), specificity (+0.15 for >= 4 words).
/// - Penalties: temporary context (-0.38), uncertainty (-0.28), conditional (-0.22),
///   conflicting category signals (-0.20), low specificity (-0.18), weak ownership (-0.18).
public struct MemoryCandidateScorer: Sendable {
    public init() {}

    public func score(
        analysis: MemorySignalAnalysis,
        classification: CategoryClassificationResult
    ) -> CandidateQualityScore {
        guard !analysis.hasSensitiveRisk else {
            return CandidateQualityScore(
                score: 0.0,
                positiveContribution: 0.0,
                penaltyContribution: 1.0,
                reasonCodes: [.sensitiveContentRejected]
            )
        }

        var positive = 0.0
        var penalty = 0.0
        var reasons: [MemoryReasonCode] = []

        if analysis.hasFirstPersonOwnership {
            positive += 0.18
        } else {
            penalty += 0.18
            reasons.append(.weakOwnershipPenalty)
        }

        if let category = classification.category {
            switch category {
            case .preference, .routine:
                positive += 0.30
            case .fact, .experience:
                positive += 0.26
            case .personality:
                positive += 0.24
            }
            positive += 0.18 * classification.confidence
        }

        if analysis.hasExplicitMemoryRequest {
            positive += 0.16
            reasons.append(.explicitMemoryRequestSignal)
        }

        let tokenCount = analysis.statement.tokens.count
        if tokenCount >= 4 {
            positive += 0.15
        } else if tokenCount == 3 {
            positive += 0.05
        } else {
            penalty += 0.18
            reasons.append(.lowSpecificityPenalty)
        }

        if analysis.hasTemporaryContext {
            penalty += 0.38
            reasons.append(.temporaryContextPenalty)
        }
        if analysis.hasUncertainty {
            penalty += 0.28
            reasons.append(.uncertaintyPenalty)
        }
        if analysis.hasConditional {
            penalty += 0.22
            reasons.append(.conditionalPenalty)
        }
        if classification.hasConflictingCategorySignals {
            penalty += 0.20
            reasons.append(.conflictingSignalsPenalty)
        }

        let netScore = min(max(0.0, positive - penalty), 1.0)
        return CandidateQualityScore(
            score: netScore,
            positiveContribution: positive,
            penaltyContribution: penalty,
            reasonCodes: reasons
        )
    }
}
