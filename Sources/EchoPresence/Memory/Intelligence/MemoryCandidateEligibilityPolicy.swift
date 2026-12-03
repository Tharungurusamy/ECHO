import Foundation

/// Independent eligibility gate enforcing privacy, safety, clarity, and A12 policy compliance.
/// A high numeric score never overrides a hard eligibility failure.
public struct MemoryCandidateEligibilityPolicy: Sendable {
    public init() {}

    public func evaluate(
        analysis: MemorySignalAnalysis,
        classification: CategoryClassificationResult,
        qualityScore: CandidateQualityScore,
        configuration: MemoryIntelligenceConfiguration,
        isProcessingEnabled: Bool
    ) -> CandidateEligibilityResult {
        var rejections: [MemoryReasonCode] = []

        if !isProcessingEnabled {
            rejections.append(.processingDisabled)
        }
        if analysis.hasSensitiveRisk {
            rejections.append(.sensitiveContentRejected)
        }
        if analysis.statement.normalizedText.count < configuration.minStatementLength {
            rejections.append(.malformedInputRejected)
        }
        if classification.category == nil {
            rejections.append(.classificationUnresolved)
        }
        if classification.confidence < configuration.minimumClassificationConfidence {
            rejections.append(.classificationConfidenceLow)
        }
        if analysis.hasTemporaryContext {
            rejections.append(.temporaryContextPenalty)
        }
        if analysis.hasUncertainty {
            rejections.append(.uncertaintyPenalty)
        }
        if analysis.hasConditional {
            rejections.append(.conditionalPenalty)
        }
        if !analysis.hasFirstPersonOwnership {
            rejections.append(.weakOwnershipPenalty)
        }
        if qualityScore.score < configuration.minimumAcceptanceScore {
            rejections.append(.candidateScoreBelowThreshold)
        }

        var seen = Set<MemoryReasonCode>()
        let uniqueRejections = rejections.filter { seen.insert($0).inserted }

        if uniqueRejections.isEmpty {
            return CandidateEligibilityResult(isEligible: true, rejectionReasons: [])
        }
        return CandidateEligibilityResult(isEligible: false, rejectionReasons: uniqueRejections)
    }
}
