import Foundation

/// Deterministic, privacy-first pipeline orchestrating normalization, segmentation, signal extraction,
/// classification, scoring, eligibility gating, duplicate/conflict analysis, and controlled A12 submission.
///
/// This engine accepts only explicitly supplied text and submits candidates exclusively through
/// `MemoryCoordinator` using `.derivedSummary` provenance (never `.explicitUser` or direct SQLite access).
@MainActor
public final class MemoryCandidateEngine {
    public private(set) var configuration: MemoryIntelligenceConfiguration
    public let memoryCoordinator: MemoryCoordinator

    public var isProcessingEnabled: Bool {
        memoryCoordinator.configuration.isMemoryCreationEnabled && memoryCoordinator.allowsAutomaticCandidateProcessing
    }

    private let normalizer = MemoryTextNormalizer()
    private let segmenter = MemoryStatementSegmenter()
    private let signalAnalyzer = MemorySignalAnalyzer()
    private let classifier = MemoryCategoryClassifier()
    private let scorer = MemoryCandidateScorer()
    private let eligibilityPolicy = MemoryCandidateEligibilityPolicy()
    private let duplicateAnalyzer = MemoryDuplicateAnalyzer()
    private let nowProvider: @Sendable () -> Date

    public init(
        memoryCoordinator: MemoryCoordinator,
        configuration: MemoryIntelligenceConfiguration = MemoryIntelligenceConfiguration(),
        nowProvider: @escaping @Sendable () -> Date = Date.init
    ) {
        self.memoryCoordinator = memoryCoordinator
        self.configuration = configuration
        self.nowProvider = nowProvider
    }

    public func updateConfiguration(_ newConfiguration: MemoryIntelligenceConfiguration) {
        configuration = newConfiguration
    }

    /// Respects A12's single authoritative candidate-processing enable flag.
    public func setAutomaticCandidateProcessingEnabled(_ enabled: Bool) {
        memoryCoordinator.setAutomaticCandidateProcessingEnabled(enabled)
    }

    /// Evaluates explicitly supplied text into structured `CandidateDecision`s and submits
    /// eligible novel candidates via `MemoryCoordinator` unless `dryRun` or disabled gates prevent mutation.
    @discardableResult
    public func processText(
        _ rawText: String,
        dryRun: Bool? = nil,
        enqueuePendingReview: Bool = true
    ) throws -> CandidateBatchResult {
        let effectiveDryRun = dryRun ?? configuration.defaultDryRun
        let now = nowProvider()

        guard isProcessingEnabled else {
            return CandidateBatchResult(
                isProcessingEnabled: false,
                wasDryRun: effectiveDryRun,
                decisions: [],
                reasonCodes: [.processingDisabled],
                timestamp: now
            )
        }

        switch normalizer.validateRawInput(rawText, configuration: configuration) {
        case .invalid(let reason):
            let rejectedDecision = CandidateDecision(
                statement: "",
                proposedCategory: nil,
                qualityScore: 0.0,
                classificationConfidence: 0.0,
                eligibility: CandidateEligibilityResult(isEligible: false, rejectionReasons: [reason]),
                duplicateAnalysis: .noMatch,
                status: .rejected,
                candidate: nil,
                submissionOutcome: nil,
                reasonCodes: [reason],
                timestamp: now,
                wasDryRun: effectiveDryRun
            )
            return CandidateBatchResult(
                isProcessingEnabled: true,
                wasDryRun: effectiveDryRun,
                decisions: [rejectedDecision],
                reasonCodes: [reason],
                timestamp: now
            )

        case .valid(let validatedText):
            let segmented = segmenter.segment(validatedText, configuration: configuration)
            var workingRecords = try memoryCoordinator.repository.fetchAll(includeDeleted: false)
            var decisions: [CandidateDecision] = []
            var batchReasons: [MemoryReasonCode] = segmented.wasTruncated ? [.inputTruncatedToStatementLimit] : []

            for segment in segmented.segments {
                let decision = try evaluateSingleSegment(
                    segment,
                    effectiveDryRun: effectiveDryRun,
                    enqueuePendingReview: enqueuePendingReview,
                    now: now,
                    workingRecords: &workingRecords
                )
                decisions.append(decision)
                batchReasons.append(contentsOf: decision.reasonCodes)
            }

            return CandidateBatchResult(
                isProcessingEnabled: true,
                wasDryRun: effectiveDryRun,
                decisions: decisions,
                reasonCodes: uniqueReasons(batchReasons),
                timestamp: now
            )
        }
    }

    private func evaluateSingleSegment(
        _ segment: String,
        effectiveDryRun: Bool,
        enqueuePendingReview: Bool,
        now: Date,
        workingRecords: inout [MemoryRecord]
    ) throws -> CandidateDecision {
        let normalized = normalizer.normalizeStatement(segment)
        let signalAnalysis = signalAnalyzer.analyze(normalized)
        let classification = classifier.classify(analysis: signalAnalysis, configuration: configuration)
        let quality = scorer.score(analysis: signalAnalysis, classification: classification)
        let eligibility = eligibilityPolicy.evaluate(
            analysis: signalAnalysis,
            classification: classification,
            qualityScore: quality,
            configuration: configuration,
            isProcessingEnabled: true
        )

        // Never surface raw sensitive text back in decision records or logs.
        let safeStatementText = signalAnalysis.hasSensitiveRisk ? "[redacted]" : normalized.normalizedText

        guard eligibility.isEligible, let category = classification.category else {
            let combinedReasons = uniqueReasons(
                signalAnalysis.reasonCodes + classification.reasonCodes + quality.reasonCodes + eligibility.rejectionReasons
            )
            return CandidateDecision(
                statement: safeStatementText,
                proposedCategory: classification.category,
                qualityScore: quality.score,
                classificationConfidence: classification.confidence,
                eligibility: eligibility,
                duplicateAnalysis: .noMatch,
                status: .rejected,
                candidate: nil,
                submissionOutcome: nil,
                reasonCodes: combinedReasons,
                timestamp: now,
                wasDryRun: effectiveDryRun
            )
        }

        let dupAnalysis = duplicateAnalyzer.analyze(
            analysis: signalAnalysis,
            category: category,
            existingRecords: workingRecords,
            configuration: configuration
        )

        let baseReasons = signalAnalysis.reasonCodes
            + classification.reasonCodes
            + quality.reasonCodes
            + [.candidateEligible]
            + dupAnalysis.reasonCodes

        let safeConfidence = min(classification.confidence, configuration.maxCandidateConfidence)
        let candidate = MemoryCandidate(
            category: category,
            content: normalized.normalizedText,
            source: .derivedSummary,
            confidence: safeConfidence,
            importance: quality.score,
            expiresAt: nil,
            tags: deriveSafeTags(category: category, analysis: signalAnalysis),
            provenanceNote: "a13_candidate_engine",
            summaryKey: nil,
            allowsOverwritingExplicit: false
        )

        switch dupAnalysis.relation {
        case .exactDuplicate, .normalizedDuplicate:
            return CandidateDecision(
                statement: safeStatementText,
                proposedCategory: category,
                qualityScore: quality.score,
                classificationConfidence: safeConfidence,
                eligibility: eligibility,
                duplicateAnalysis: dupAnalysis,
                status: .duplicate,
                candidate: nil,
                submissionOutcome: nil,
                reasonCodes: uniqueReasons(baseReasons),
                timestamp: now,
                wasDryRun: effectiveDryRun
            )

        case .potentialConflict, .potentialSupersession:
            let decisionReasons = uniqueReasons(baseReasons)
            let reviewResult = try enqueueReviewIfNeeded(
                shouldEnqueue: !effectiveDryRun && enqueuePendingReview,
                candidate: candidate,
                dupAnalysis: dupAnalysis,
                decisionKind: .conflictReview,
                reasonCodes: decisionReasons,
                now: now
            )
            return CandidateDecision(
                statement: safeStatementText,
                proposedCategory: category,
                qualityScore: quality.score,
                classificationConfidence: safeConfidence,
                eligibility: eligibility,
                duplicateAnalysis: dupAnalysis,
                status: .conflictReview,
                candidate: candidate,
                submissionOutcome: nil,
                reasonCodes: uniqueReasons(decisionReasons + reviewResult.extraReasons),
                timestamp: now,
                wasDryRun: effectiveDryRun,
                reviewEnqueueOutcome: reviewResult.outcome
            )

        case .nearDuplicateUncertainty:
            let decisionReasons = uniqueReasons(baseReasons)
            let reviewResult = try enqueueReviewIfNeeded(
                shouldEnqueue: !effectiveDryRun && enqueuePendingReview,
                candidate: candidate,
                dupAnalysis: dupAnalysis,
                decisionKind: .deferred,
                reasonCodes: decisionReasons,
                now: now
            )
            return CandidateDecision(
                statement: safeStatementText,
                proposedCategory: category,
                qualityScore: quality.score,
                classificationConfidence: safeConfidence,
                eligibility: eligibility,
                duplicateAnalysis: dupAnalysis,
                status: .deferred,
                candidate: candidate,
                submissionOutcome: nil,
                reasonCodes: uniqueReasons(decisionReasons + reviewResult.extraReasons),
                timestamp: now,
                wasDryRun: effectiveDryRun,
                reviewEnqueueOutcome: reviewResult.outcome
            )

        case .none:
            if effectiveDryRun {
                if let simulatedRecord = try? MemoryRecord(
                    category: candidate.category,
                    content: candidate.content,
                    source: candidate.source,
                    confidence: candidate.confidence,
                    importance: candidate.importance,
                    createdAt: now,
                    tags: candidate.tags,
                    provenanceNote: candidate.provenanceNote,
                    configuration: memoryCoordinator.configuration
                ) {
                    workingRecords.append(simulatedRecord)
                }
                return CandidateDecision(
                    statement: safeStatementText,
                    proposedCategory: category,
                    qualityScore: quality.score,
                    classificationConfidence: safeConfidence,
                    eligibility: eligibility,
                    duplicateAnalysis: dupAnalysis,
                    status: .accepted,
                    candidate: candidate,
                    submissionOutcome: nil,
                    reasonCodes: uniqueReasons(baseReasons + [.dryRunSimulated]),
                    timestamp: now,
                    wasDryRun: true
                )
            }

            do {
                let outcome = try memoryCoordinator.submitCandidate(candidate, at: now)
                switch outcome {
                case .created(let record), .deduplicated(let record), .conflictPreserved(_, let record):
                    workingRecords.append(record)
                    return CandidateDecision(
                        statement: safeStatementText,
                        proposedCategory: category,
                        qualityScore: quality.score,
                        classificationConfidence: safeConfidence,
                        eligibility: eligibility,
                        duplicateAnalysis: dupAnalysis,
                        status: .accepted,
                        candidate: candidate,
                        submissionOutcome: outcome,
                        reasonCodes: uniqueReasons(baseReasons + [.submittedToCoordinator]),
                        timestamp: now,
                        wasDryRun: false
                    )
                case .rejectedDisabled:
                    return CandidateDecision(
                        statement: safeStatementText,
                        proposedCategory: category,
                        qualityScore: quality.score,
                        classificationConfidence: safeConfidence,
                        eligibility: CandidateEligibilityResult(isEligible: false, rejectionReasons: [.processingDisabled]),
                        duplicateAnalysis: dupAnalysis,
                        status: .disabled,
                        candidate: nil,
                        submissionOutcome: outcome,
                        reasonCodes: uniqueReasons(baseReasons + [.processingDisabled]),
                        timestamp: now,
                        wasDryRun: false
                    )
                }
            } catch MemoryError.storageLimitExceeded {
                return CandidateDecision(
                    statement: safeStatementText,
                    proposedCategory: category,
                    qualityScore: quality.score,
                    classificationConfidence: safeConfidence,
                    eligibility: CandidateEligibilityResult(isEligible: false, rejectionReasons: [.capacityLimitBlocked]),
                    duplicateAnalysis: dupAnalysis,
                    status: .deferred,
                    candidate: candidate,
                    submissionOutcome: nil,
                    reasonCodes: uniqueReasons(baseReasons + [.capacityLimitBlocked]),
                    timestamp: now,
                    wasDryRun: false
                )
            }
        }
    }

    private func enqueueReviewIfNeeded(
        shouldEnqueue: Bool,
        candidate: MemoryCandidate,
        dupAnalysis: DuplicateAnalysisResult,
        decisionKind: MemoryReviewDecisionKind,
        reasonCodes: [MemoryReasonCode],
        now: Date
    ) throws -> (outcome: MemoryReviewEnqueueOutcome?, extraReasons: [MemoryReasonCode]) {
        guard shouldEnqueue else {
            return (nil, [])
        }
        let relation: MemoryReviewMatchRelation
        switch dupAnalysis.relation {
        case .potentialConflict:
            relation = .potentialConflict
        case .potentialSupersession:
            relation = .potentialSupersession
        case .nearDuplicateUncertainty:
            relation = .nearDuplicateUncertainty
        case .none, .exactDuplicate, .normalizedDuplicate:
            return (nil, [])
        }

        let reviewItem = try MemoryReviewItem(
            proposedCategory: candidate.category,
            proposedContent: candidate.content,
            matchRelation: relation,
            matchedRecordID: dupAnalysis.matchedRecordID,
            similarity: dupAnalysis.similarity,
            qualityScore: candidate.importance,
            classificationConfidence: candidate.confidence,
            tags: candidate.tags,
            reasonCodeRawValues: reasonCodes.map(\.rawValue),
            decisionKind: decisionKind,
            resolution: .pending,
            createdAt: now,
            resolvedAt: nil,
            configuration: memoryCoordinator.configuration
        )
        let outcome = try memoryCoordinator.enqueueReviewCandidate(reviewItem)
        if case .rejectedCapacityFull = outcome {
            return (outcome, [.reviewQueueCapacityFull])
        }
        return (outcome, [])
    }

    private func deriveSafeTags(category: MemoryCategory, analysis: MemorySignalAnalysis) -> [String] {
        var tags = [category.rawValue]
        if analysis.hasExplicitMemoryRequest {
            tags.append("explicit-cue")
        }
        if analysis.hasCorrection {
            tags.append("update")
        }
        return tags
    }

    private func uniqueReasons(_ input: [MemoryReasonCode]) -> [MemoryReasonCode] {
        var seen = Set<MemoryReasonCode>()
        return input.filter { seen.insert($0).inserted }
    }
}
