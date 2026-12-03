import Foundation

/// Bounded configuration governing input sizing, scoring thresholds, and duplicate comparison for A13.
public struct MemoryIntelligenceConfiguration: Sendable, Equatable {
    public let maxInputLength: Int
    public let maxStatementsPerInput: Int
    public let minStatementLength: Int
    public let minimumAcceptanceScore: Double
    public let minimumClassificationConfidence: Double
    public let maxCandidateConfidence: Double
    public let nearDuplicateSimilarityThreshold: Double
    public let defaultDryRun: Bool

    public init(
        maxInputLength: Int = 4_000,
        maxStatementsPerInput: Int = 12,
        minStatementLength: Int = 6,
        minimumAcceptanceScore: Double = 0.58,
        minimumClassificationConfidence: Double = 0.55,
        maxCandidateConfidence: Double = 0.88,
        nearDuplicateSimilarityThreshold: Double = 0.72,
        defaultDryRun: Bool = false
    ) {
        self.maxInputLength = min(max(64, maxInputLength), 32_000)
        self.maxStatementsPerInput = min(max(1, maxStatementsPerInput), 50)
        self.minStatementLength = min(max(3, minStatementLength), 100)
        self.minimumAcceptanceScore = Self.clampUnit(minimumAcceptanceScore, min: 0.10, max: 0.95, fallback: 0.58)
        self.minimumClassificationConfidence = Self.clampUnit(minimumClassificationConfidence, min: 0.10, max: 0.95, fallback: 0.55)
        self.maxCandidateConfidence = Self.clampUnit(maxCandidateConfidence, min: 0.10, max: 0.95, fallback: 0.88)
        self.nearDuplicateSimilarityThreshold = Self.clampUnit(nearDuplicateSimilarityThreshold, min: 0.40, max: 0.99, fallback: 0.72)
        self.defaultDryRun = defaultDryRun
    }

    private static func clampUnit(_ value: Double, min lower: Double, max upper: Double, fallback: Double) -> Double {
        guard value.isFinite else { return fallback }
        return Swift.min(Swift.max(value, lower), upper)
    }
}

/// Typed, privacy-safe explanation codes emitted by the A13 pipeline without exposing raw statement text.
public enum MemoryReasonCode: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case explicitPreferenceSignal = "explicit_preference_signal"
    case durableFactSignal = "durable_fact_signal"
    case routineSignal = "routine_signal"
    case projectContinuitySignal = "project_continuity_signal"
    case selfDescriptionSignal = "self_description_signal"
    case explicitMemoryRequestSignal = "explicit_memory_request_signal"
    case correctionSignal = "correction_signal"
    case negationSignal = "negation_signal"

    case temporaryContextPenalty = "temporary_context_penalty"
    case uncertaintyPenalty = "uncertainty_penalty"
    case conditionalPenalty = "conditional_penalty"
    case lowSpecificityPenalty = "low_specificity_penalty"
    case weakOwnershipPenalty = "weak_ownership_penalty"
    case conflictingSignalsPenalty = "conflicting_signals_penalty"

    case classificationConfidenceLow = "classification_confidence_low"
    case classificationUnresolved = "classification_unresolved"
    case candidateScoreBelowThreshold = "candidate_score_below_threshold"
    case sensitiveContentRejected = "sensitive_content_rejected"
    case emptyInputRejected = "empty_input_rejected"
    case malformedInputRejected = "malformed_input_rejected"
    case oversizedInputRejected = "oversized_input_rejected"
    case inputTruncatedToStatementLimit = "input_truncated_to_statement_limit"
    case capacityLimitBlocked = "capacity_limit_blocked"
    case reviewQueueCapacityFull = "review_queue_capacity_full"
    case processingDisabled = "processing_disabled"

    case exactDuplicateDetected = "duplicate_exact_match"
    case normalizedDuplicateDetected = "duplicate_normalized_match"
    case nearDuplicateDetected = "near_duplicate_uncertainty"
    case potentialConflictDetected = "potential_conflict_detected"
    case potentialSupersessionDetected = "potential_supersession_detected"
    case explicitMemoryProtected = "explicit_memory_protected"

    case candidateEligible = "candidate_eligible"
    case dryRunSimulated = "dry_run_simulated"
    case submittedToCoordinator = "submitted_to_coordinator"
}

/// Signal families identified deterministically from normalized statements.
public enum MemorySignalKind: String, Sendable, Equatable, Hashable, CaseIterable {
    case preference
    case fact
    case routine
    case experience
    case personalitySelfDescription
    case explicitMemoryRequest
    case negation
    case temporal
    case correction
    case uncertainty
    case conditional
    case temporaryContext
    case personalRelevance
    case sensitiveContent
}

/// Individual rule match emitted by `MemorySignalAnalyzer` without storing raw user strings in telemetry.
public struct MemorySignal: Sendable, Equatable {
    public let kind: MemorySignalKind
    public let ruleID: String
    public let weight: Double
    public let isPenalty: Bool

    public init(kind: MemorySignalKind, ruleID: String, weight: Double, isPenalty: Bool = false) {
        self.kind = kind
        self.ruleID = ruleID
        self.weight = weight.isFinite ? min(max(0.0, weight), 1.0) : 0.0
        self.isPenalty = isPenalty
    }
}

/// Normalized representation of a single candidate statement preserving both surface form and comparison form.
public struct NormalizedStatement: Sendable, Equatable {
    public let originalSegment: String
    public let normalizedText: String
    public let comparisonText: String
    public let tokens: [String]

    public init(originalSegment: String, normalizedText: String, comparisonText: String, tokens: [String]) {
        self.originalSegment = originalSegment
        self.normalizedText = normalizedText
        self.comparisonText = comparisonText
        self.tokens = tokens
    }
}

/// Deterministic signal extraction bundle produced prior to classification and scoring.
public struct MemorySignalAnalysis: Sendable, Equatable {
    public let statement: NormalizedStatement
    public let signals: [MemorySignal]
    public let hasNegation: Bool
    public let hasCorrection: Bool
    public let hasUncertainty: Bool
    public let hasConditional: Bool
    public let hasTemporaryContext: Bool
    public let hasSensitiveRisk: Bool
    public let hasFirstPersonOwnership: Bool
    public let hasExplicitMemoryRequest: Bool
    public let reasonCodes: [MemoryReasonCode]

    public init(
        statement: NormalizedStatement,
        signals: [MemorySignal],
        hasNegation: Bool,
        hasCorrection: Bool,
        hasUncertainty: Bool,
        hasConditional: Bool,
        hasTemporaryContext: Bool,
        hasSensitiveRisk: Bool,
        hasFirstPersonOwnership: Bool,
        hasExplicitMemoryRequest: Bool,
        reasonCodes: [MemoryReasonCode]
    ) {
        self.statement = statement
        self.signals = signals
        self.hasNegation = hasNegation
        self.hasCorrection = hasCorrection
        self.hasUncertainty = hasUncertainty
        self.hasConditional = hasConditional
        self.hasTemporaryContext = hasTemporaryContext
        self.hasSensitiveRisk = hasSensitiveRisk
        self.hasFirstPersonOwnership = hasFirstPersonOwnership
        self.hasExplicitMemoryRequest = hasExplicitMemoryRequest
        self.reasonCodes = reasonCodes
    }
}

/// Output of conservative category classification against A12's `MemoryCategory`.
public struct CategoryClassificationResult: Sendable, Equatable {
    public let category: MemoryCategory?
    public let confidence: Double
    public let reasonCodes: [MemoryReasonCode]
    public let supportingSignalIDs: [String]
    public let hasConflictingCategorySignals: Bool

    public init(
        category: MemoryCategory?,
        confidence: Double,
        reasonCodes: [MemoryReasonCode],
        supportingSignalIDs: [String],
        hasConflictingCategorySignals: Bool = false
    ) {
        self.category = category
        self.confidence = confidence.isFinite ? min(max(0.0, confidence), 1.0) : 0.0
        self.reasonCodes = reasonCodes
        self.supportingSignalIDs = supportingSignalIDs
        self.hasConflictingCategorySignals = hasConflictingCategorySignals
    }
}

/// Reproducible candidate quality assessment separate from eligibility gating.
public struct CandidateQualityScore: Sendable, Equatable {
    public let score: Double
    public let positiveContribution: Double
    public let penaltyContribution: Double
    public let reasonCodes: [MemoryReasonCode]

    public init(
        score: Double,
        positiveContribution: Double,
        penaltyContribution: Double,
        reasonCodes: [MemoryReasonCode]
    ) {
        self.score = score.isFinite ? min(max(0.0, score), 1.0) : 0.0
        self.positiveContribution = max(0.0, positiveContribution)
        self.penaltyContribution = max(0.0, penaltyContribution)
        self.reasonCodes = reasonCodes
    }
}

/// Independent pass/fail eligibility verdict with explicit typed rejection causes.
public struct CandidateEligibilityResult: Sendable, Equatable {
    public let isEligible: Bool
    public let rejectionReasons: [MemoryReasonCode]

    public init(isEligible: Bool, rejectionReasons: [MemoryReasonCode] = []) {
        self.isEligible = isEligible
        self.rejectionReasons = rejectionReasons
    }
}

/// Classification of how an eligible candidate compares to existing persisted records.
public enum MemoryDuplicateRelation: String, Sendable, Equatable {
    case none
    case exactDuplicate
    case normalizedDuplicate
    case nearDuplicateUncertainty
    case potentialConflict
    case potentialSupersession
}

/// Result of deterministic lexical duplicate and conflict comparison against active/archived records.
public struct DuplicateAnalysisResult: Sendable, Equatable {
    public let relation: MemoryDuplicateRelation
    public let matchedRecordID: UUID?
    public let similarity: Double
    public let protectsExplicitMemory: Bool
    public let reasonCodes: [MemoryReasonCode]

    public static let noMatch = DuplicateAnalysisResult(
        relation: .none,
        matchedRecordID: nil,
        similarity: 0.0,
        protectsExplicitMemory: false,
        reasonCodes: []
    )

    public init(
        relation: MemoryDuplicateRelation,
        matchedRecordID: UUID?,
        similarity: Double,
        protectsExplicitMemory: Bool,
        reasonCodes: [MemoryReasonCode]
    ) {
        self.relation = relation
        self.matchedRecordID = matchedRecordID
        self.similarity = similarity.isFinite ? min(max(0.0, similarity), 1.0) : 0.0
        self.protectsExplicitMemory = protectsExplicitMemory
        self.reasonCodes = reasonCodes
    }
}

/// Typed outcome state for a single analyzed statement.
public enum CandidateDecisionStatus: String, Sendable, Equatable {
    case accepted
    case rejected
    case duplicate
    case conflictReview
    case deferred
    case disabled
}

/// Structured audit record explaining how one candidate statement was evaluated.
public struct CandidateDecision: Sendable, Equatable {
    public let statement: String
    public let proposedCategory: MemoryCategory?
    public let qualityScore: Double
    public let classificationConfidence: Double
    public let eligibility: CandidateEligibilityResult
    public let duplicateAnalysis: DuplicateAnalysisResult
    public let status: CandidateDecisionStatus
    public let candidate: MemoryCandidate?
    public let submissionOutcome: MemorySubmissionOutcome?
    public let reasonCodes: [MemoryReasonCode]
    public let timestamp: Date
    public let wasDryRun: Bool
    public let reviewEnqueueOutcome: MemoryReviewEnqueueOutcome?

    public init(
        statement: String,
        proposedCategory: MemoryCategory?,
        qualityScore: Double,
        classificationConfidence: Double,
        eligibility: CandidateEligibilityResult,
        duplicateAnalysis: DuplicateAnalysisResult,
        status: CandidateDecisionStatus,
        candidate: MemoryCandidate?,
        submissionOutcome: MemorySubmissionOutcome?,
        reasonCodes: [MemoryReasonCode],
        timestamp: Date,
        wasDryRun: Bool,
        reviewEnqueueOutcome: MemoryReviewEnqueueOutcome? = nil
    ) {
        self.statement = statement
        self.proposedCategory = proposedCategory
        self.qualityScore = qualityScore
        self.classificationConfidence = classificationConfidence
        self.eligibility = eligibility
        self.duplicateAnalysis = duplicateAnalysis
        self.status = status
        self.candidate = candidate
        self.submissionOutcome = submissionOutcome
        self.reasonCodes = reasonCodes
        self.timestamp = timestamp
        self.wasDryRun = wasDryRun
        self.reviewEnqueueOutcome = reviewEnqueueOutcome
    }
}

/// Aggregated result returned by `MemoryCandidateEngine.processText(_:)`.
public struct CandidateBatchResult: Sendable, Equatable {
    public let isProcessingEnabled: Bool
    public let wasDryRun: Bool
    public let decisions: [CandidateDecision]
    public let reasonCodes: [MemoryReasonCode]
    public let timestamp: Date

    public var acceptedCount: Int {
        decisions.filter { $0.status == .accepted }.count
    }

    public var submittedCount: Int {
        decisions.filter { $0.submissionOutcome != nil }.count
    }

    public var rejectedCount: Int {
        decisions.filter { $0.status == .rejected }.count
    }

    /// Privacy-safe diagnostic summary containing only counts and reason codes (never user text).
    public var redactedSummary: String {
        let codes = reasonCodes.map(\.rawValue).joined(separator: ",")
        return "enabled=\(isProcessingEnabled) dryRun=\(wasDryRun) total=\(decisions.count) accepted=\(acceptedCount) submitted=\(submittedCount) rejected=\(rejectedCount) codes=[\(codes)]"
    }
}
