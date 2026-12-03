import Foundation
import Testing
@testable import EchoPresence

@MainActor
@Suite("EchoMemoryCandidateEngineTests — A13 Intelligent Candidate Pipeline")
struct EchoMemoryCandidateEngineTests {
    private func makeIsolatedEngine(
        intelligenceConfig: MemoryIntelligenceConfiguration = MemoryIntelligenceConfiguration(),
        memoryConfig: MemoryConfiguration = MemoryConfiguration(),
        now: Date = Date(timeIntervalSince1970: 200_000)
    ) -> (engine: MemoryCandidateEngine, coordinator: MemoryCoordinator) {
        let store = InMemoryMemoryStore(configuration: memoryConfig)
        let coordinator = MemoryCoordinator(repository: store, nowProvider: { now })
        let engine = MemoryCandidateEngine(
            memoryCoordinator: coordinator,
            configuration: intelligenceConfig,
            nowProvider: { now }
        )
        return (engine, coordinator)
    }

    // MARK: - A. Input Validation

    @Test("Input validation rejects empty, whitespace, oversized, and malformed control inputs cleanly")
    func inputValidationBoundaries() throws {
        let config = MemoryIntelligenceConfiguration(maxInputLength: 100)
        let (engine, coordinator) = makeIsolatedEngine(intelligenceConfig: config)

        let empty = try engine.processText("")
        #expect(empty.decisions.first?.status == .rejected)
        #expect(empty.reasonCodes == [.emptyInputRejected])

        let whitespace = try engine.processText("   \n\t   ")
        #expect(whitespace.decisions.first?.status == .rejected)
        #expect(whitespace.reasonCodes == [.emptyInputRejected])

        let oversized = try engine.processText(String(repeating: "I prefer dark mode. ", count: 10))
        #expect(oversized.decisions.first?.status == .rejected)
        #expect(oversized.reasonCodes == [.oversizedInputRejected])
        #expect(oversized.decisions.first?.statement == "")

        let malformed = try engine.processText("I prefer\u{0000}dark mode.")
        #expect(malformed.decisions.first?.status == .rejected)
        #expect(malformed.reasonCodes == [.malformedInputRejected])

        // Verify zero records persisted from invalid inputs
        #expect(try coordinator.repository.countMemories(includeDeleted: true) == 0)
    }

    // MARK: - B. Text Normalization

    @Test("Text normalizer handles whitespace, smart quotes, Unicode NFC, and conservative comparisons")
    func textNormalization() {
        let normalizer = MemoryTextNormalizer()
        let decomposed = "Cafe\u{0301}"
        let sample = normalizer.normalizeStatement("  I\u{2019}m   preferring   \(decomposed)   tea!!  ")

        #expect(sample.normalizedText.contains("Caf\u{00E9}"))
        #expect(!sample.normalizedText.hasSuffix("!!"))
        #expect(sample.comparisonText == "i am preferring café tea")
    }

    // MARK: - C. Statement Segmentation

    @Test("Statement segmenter splits sentences and lines while preserving abbreviations, decimals, and quotes")
    func statementSegmentation() {
        let segmenter = MemoryStatementSegmenter()
        let config = MemoryIntelligenceConfiguration(maxStatementsPerInput: 4)

        let input = """
        I prefer dark mode. Dr. Smith recommended Swift v1.5 for macOS.
        "Wait. Inside quotes." I usually work late!
        Line three preference. Extra dropped statement.
        """
        let result = segmenter.segment(input, configuration: config)
        #expect(result.wasTruncated == true)
        #expect(result.segments.count == 4)
        #expect(result.segments[0] == "I prefer dark mode.")
        #expect(result.segments[1] == "Dr. Smith recommended Swift v1.5 for macOS.")
        #expect(result.segments[2].contains("\"Wait. Inside quotes.\""))
        #expect(result.segments[3] == "Line three preference.")
    }

    // MARK: - D. Category Classification

    @Test("Classifier deterministically categorizes preference, fact, routine, experience, personality and leaves vague text unclassified")
    func classificationCategories() {
        let normalizer = MemoryTextNormalizer()
        let analyzer = MemorySignalAnalyzer()
        let classifier = MemoryCategoryClassifier()
        let config = MemoryIntelligenceConfiguration()

        func classify(_ raw: String) -> CategoryClassificationResult {
            classifier.classify(analysis: analyzer.analyze(normalizer.normalizeStatement(raw)), configuration: config)
        }

        #expect(classify("I prefer minimal interfaces.").category == .preference)
        #expect(classify("My laptop runs macOS.").category == .fact)
        #expect(classify("I usually review my work in the morning.").category == .routine)
        #expect(classify("I'm currently building a desktop companion.").category == .experience)
        #expect(classify("I consider myself highly organized.").category == .personality)

        // Unclassified / vague third-party text should NOT be forced into a category
        let vague = classify("The weather outside looks overcast.")
        #expect(vague.category == nil)
        #expect(vague.reasonCodes.contains(.classificationUnresolved))

        // Conflicting category cues lower confidence cleanly
        let ambiguous = classify("I prefer usually working every morning and I study computer science.")
        #expect(ambiguous.category == nil || ambiguous.hasConflictingCategorySignals)
    }

    // MARK: - E. Quality Scoring

    @Test("Quality scorer evaluates durable signals higher than temporary, uncertain, or generic text deterministically")
    func deterministicQualityScoring() {
        let normalizer = MemoryTextNormalizer()
        let analyzer = MemorySignalAnalyzer()
        let classifier = MemoryCategoryClassifier()
        let scorer = MemoryCandidateScorer()
        let config = MemoryIntelligenceConfiguration()

        func score(_ raw: String) -> CandidateQualityScore {
            let analysis = analyzer.analyze(normalizer.normalizeStatement(raw))
            let cls = classifier.classify(analysis: analysis, configuration: config)
            return scorer.score(analysis: analysis, classification: cls)
        }

        let durablePref = score("I prefer short explanations.")
        let durableRoutine = score("I usually work out every Monday.")
        let projectContinuity = score("I recently completed a project using Swift.")
        let temporary = score("I prefer dark mode right now.")
        let uncertain = score("Maybe I like minimal interfaces.")

        #expect(durablePref.score >= 0.58 && durablePref.score <= 1.0)
        #expect(durableRoutine.score >= 0.58)
        #expect(projectContinuity.score >= 0.58)
        #expect(temporary.score < durablePref.score)
        #expect(temporary.reasonCodes.contains(.temporaryContextPenalty))
        #expect(uncertain.score < durablePref.score)
        #expect(uncertain.reasonCodes.contains(.uncertaintyPenalty))

        // Identical runs produce identical scores
        #expect(score("I study computer science.") == score("I study computer science."))
    }

    // MARK: - F. Eligibility Policy & Privacy Boundaries

    @Test("Eligibility rejects sensitive personal attributes, mixed sensitive content, temporary context, and disabled state")
    func eligibilityPrivacySafeguards() throws {
        let (engine, coordinator) = makeIsolatedEngine()

        // Sensitive health/political/credential statements must be rejected and redacted
        let medical = try engine.processText("I prefer mornings because of my depression.")
        #expect(medical.decisions.count == 1)
        #expect(medical.decisions[0].status == .rejected)
        #expect(medical.decisions[0].statement == "[redacted]")
        #expect(medical.decisions[0].reasonCodes.contains(.sensitiveContentRejected))
        #expect(!medical.redactedSummary.contains("depression"))

        let politics = try engine.processText("I consider myself a loyal political party supporter.")
        #expect(politics.decisions[0].status == .rejected)
        #expect(politics.decisions[0].reasonCodes.contains(.sensitiveContentRejected))

        let temporary = try engine.processText("I like coffee right now.")
        #expect(temporary.decisions[0].status == .rejected)
        #expect(temporary.decisions[0].reasonCodes.contains(.temporaryContextPenalty))

        let uncertain = try engine.processText("Maybe I prefer quiet workspaces.")
        #expect(uncertain.decisions[0].status == .rejected)
        #expect(uncertain.decisions[0].reasonCodes.contains(.uncertaintyPenalty))

        #expect(try coordinator.repository.countMemories(includeDeleted: true) == 0)
    }

    // MARK: - G. Duplicate & Conflict Analysis

    @Test("Duplicate analyzer detects exact, normalized, near-duplicate, and contradiction/supersession without mutating explicit records")
    func duplicateAndConflictDetection() throws {
        let (engine, coordinator) = makeIsolatedEngine()

        // Seed explicit user preference
        let explicitPref = try coordinator.createExplicitMemory(
            category: .preference,
            content: "I prefer dark mode.",
            importance: 0.95
        )
        let explicitNotifications = try coordinator.createExplicitMemory(
            category: .preference,
            content: "I like desktop notifications.",
            importance: 0.90
        )

        // Exact & normalized duplicate -> .duplicate
        let exact = try engine.processText("I prefer dark mode.")
        #expect(exact.decisions[0].status == .duplicate)
        #expect(exact.decisions[0].duplicateAnalysis.relation == .exactDuplicate)
        #expect(exact.decisions[0].duplicateAnalysis.protectsExplicitMemory == true)

        // Near-duplicate with uncertain equivalence -> .deferred
        let near = try engine.processText("I like using dark mode.")
        #expect(near.decisions[0].status == .deferred)
        #expect(near.decisions[0].duplicateAnalysis.relation == .nearDuplicateUncertainty)

        // Potential contradiction ("light" vs "dark", negation flip) -> .conflictReview, leaving explicit untouched
        let opposing = try engine.processText("I prefer light mode.")
        #expect(opposing.decisions[0].status == .conflictReview)
        #expect(opposing.decisions[0].duplicateAnalysis.relation == .potentialConflict)
        #expect(opposing.decisions[0].duplicateAnalysis.protectsExplicitMemory == true)

        let negated = try engine.processText("I do not like desktop notifications.")
        #expect(negated.decisions[0].status == .conflictReview)
        #expect(negated.decisions[0].duplicateAnalysis.relation == .potentialConflict)

        // Explicit memories remain intact and unmodified
        #expect(try coordinator.readMemory(id: explicitPref.id, recordAccess: false)?.content == "I prefer dark mode.")
        #expect(try coordinator.readMemory(id: explicitNotifications.id, recordAccess: false)?.content == "I like desktop notifications.")
        #expect(try coordinator.repository.countMemories(includeDeleted: false) == 2)
    }

    // MARK: - H & I. Integration, Dry-Run, Controls & Persistence Reopen

    @Test("Full pipeline persists multi-statement eligible memories via A12 SQLite, honors dry-run, and obeys disable/enable controls")
    func fullPipelineSQLiteIntegrationAndControls() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("echo-a13-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let dbURL = dir.appendingPathComponent("echo_a13.sqlite3")
        let coordinator = try MemoryCoordinator(storageURL: dbURL)
        let engine = MemoryCandidateEngine(
            memoryCoordinator: coordinator,
            nowProvider: { Date(timeIntervalSince1970: 300_000) }
        )

        let text = "I prefer dark mode. I study computer science. I usually work late."

        // 1. Dry-run evaluates and accepts decisions WITHOUT touching persistent SQLite store
        let dryResult = try engine.processText(text, dryRun: true)
        #expect(dryResult.wasDryRun == true)
        #expect(dryResult.acceptedCount == 3)
        #expect(dryResult.submittedCount == 0)
        #expect(dryResult.decisions.allSatisfy { $0.reasonCodes.contains(.dryRunSimulated) })
        #expect(try coordinator.repository.countMemories(includeDeleted: true) == 0)

        // 2. Disabled automatic candidate processing blocks submission through A12 control API
        engine.setAutomaticCandidateProcessingEnabled(false)
        let disabledResult = try engine.processText(text, dryRun: false)
        #expect(disabledResult.isProcessingEnabled == false)
        #expect(disabledResult.reasonCodes == [.processingDisabled])
        #expect(try coordinator.repository.countMemories(includeDeleted: true) == 0)

        // 3. Re-enabled live run persists validated .derivedSummary candidates via A12 coordinator
        engine.setAutomaticCandidateProcessingEnabled(true)
        let liveResult = try engine.processText(text, dryRun: false)
        #expect(liveResult.acceptedCount == 3)
        #expect(liveResult.submittedCount == 3)
        #expect(liveResult.decisions.allSatisfy { $0.candidate?.source == .derivedSummary })

        // Close and reopen fresh SQLite coordinator to verify true persistence across restarts
        coordinator.shutdown()
        let reopenedCoordinator = try MemoryCoordinator(storageURL: dbURL)
        defer { reopenedCoordinator.shutdown() }

        let persisted = try reopenedCoordinator.listMemories()
        #expect(persisted.count == 3)
        #expect(persisted.allSatisfy { $0.source == .derivedSummary })
        #expect(Set(persisted.map(\.category)) == Set([.preference, .fact, .routine]))

        // Re-evaluating the same text against reopened DB classifies all 3 cleanly as .duplicate
        let reopenedEngine = MemoryCandidateEngine(memoryCoordinator: reopenedCoordinator)
        let repeatCheck = try reopenedEngine.processText(text, dryRun: false)
        #expect(repeatCheck.decisions.allSatisfy { $0.status == .duplicate })
        #expect(repeatCheck.submittedCount == 0)
    }

    @Test("Candidate engine enqueues non-sensitive conflicts for review, respects dryRun & capacity, and never enqueues sensitive text")
    func reviewQueueIntegrationAndPrivacySafeguards() throws {
        let config = MemoryConfiguration(maxPendingReviewItems: 10)
        let (engine, coordinator) = makeIsolatedEngine(memoryConfig: config)

        let explicitDark = try coordinator.createExplicitMemory(
            category: .preference,
            content: "I prefer dark mode.",
            importance: 0.95
        )

        // Dry-run conflict never mutates or enqueues into review queue.
        let dryConflict = try engine.processText("I prefer light mode.", dryRun: true)
        #expect(dryConflict.decisions[0].status == .conflictReview)
        #expect(dryConflict.decisions[0].reviewEnqueueOutcome == nil)
        #expect(try coordinator.listPendingReviewItems().isEmpty)

        // Live sensitive statement rejected by eligibility MUST NOT enqueue into review queue.
        let sensitive = try engine.processText("I prefer light mode because of my depression.", dryRun: false)
        #expect(sensitive.decisions[0].status == .rejected)
        #expect(sensitive.decisions[0].statement == "[redacted]")
        #expect(try coordinator.listPendingReviewItems().isEmpty)

        // Live conflict enqueues pending review item referencing explicitDark without altering explicit memory.
        let liveConflict = try engine.processText("I prefer light mode.", dryRun: false)
        #expect(liveConflict.decisions[0].status == .conflictReview)
        if case .enqueued(let queued) = liveConflict.decisions[0].reviewEnqueueOutcome {
            #expect(queued.matchedRecordID == explicitDark.id)
            #expect(queued.decisionKind == .conflictReview)
        } else {
            Issue.record("Expected candidate conflict to be enqueued for review")
        }
        #expect(try coordinator.listPendingReviewItems().count == 1)
        #expect(try coordinator.readMemory(id: explicitDark.id, recordAccess: false)?.content == "I prefer dark mode.")

        // Fill remaining 9 slots, then verify next candidate receives .rejectedCapacityFull & .reviewQueueCapacityFull reason.
        for i in 1...9 {
            let item = try MemoryReviewItem(
                proposedCategory: .fact,
                proposedContent: "Queued review placeholder \(i)",
                matchRelation: .nearDuplicateUncertainty,
                matchedRecordID: nil,
                similarity: 0.75,
                qualityScore: 0.70,
                classificationConfidence: 0.70,
                decisionKind: .deferred
            )
            _ = try coordinator.enqueueReviewCandidate(item)
        }

        let explicitSound = try coordinator.createExplicitMemory(
            category: .preference,
            content: "I like desktop chimes.",
            importance: 0.90
        )
        _ = explicitSound

        let overflowConflict = try engine.processText("I do not like desktop chimes.", dryRun: false)
        #expect(overflowConflict.decisions[0].status == .conflictReview)
        #expect(overflowConflict.decisions[0].reviewEnqueueOutcome == .rejectedCapacityFull(limit: 10, pendingCount: 10))
        #expect(overflowConflict.decisions[0].reasonCodes.contains(.reviewQueueCapacityFull))
        #expect(try coordinator.reviewQueueDiagnostics().rejectedEnqueueCountSinceLaunch == 1)
    }
}
