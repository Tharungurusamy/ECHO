import CoreGraphics
import Foundation
import Testing
@testable import EchoBehaviour

private struct StubAdvisoryProvider: BehaviourScoreProvider {
    let scores: [BehaviourID: Double]

    func scoreBehaviours(
        snapshot: BehaviourScoreContextSnapshot,
        candidates: [BehaviourID]
    ) -> [BehaviourID: Double]? {
        scores
    }
}

@Suite("Milestone D3 — InternalState Seed, UtilityScorer & DecisionTelemetry Tests")
struct EchoBehaviourD3Tests {
    @Test("InternalState clamps inputs, recovers energy during rest, drains during wander, and decays toward baseline")
    func internalStateBoundsDecayAndStimuli() {
        var now = Date(timeIntervalSince1970: 5_000)
        let invalid = InternalState(energy: 2.5, engagement: -0.4, curiosity: .nan, updatedAt: now)
        #expect(invalid.energy == 1.0)
        #expect(invalid.engagement == 0.0)
        #expect(invalid.curiosity == 0.55)

        let config = InternalStateConfiguration(
            baselineEnergy: 0.70,
            baselineEngagement: 0.50,
            baselineCuriosity: 0.55,
            halfLifeSeconds: 120.0,
            wanderEnergyDrainPerMinute: 0.12,
            sleepEnergyRecoveryPerMinute: 0.25
        )
        var engine = InternalStateEngine(configuration: config, initialTime: now)

        // Active wandering over 2 minutes reduces energy monotonically within [0, 1].
        now = now.addingTimeInterval(120.0)
        let afterWander = engine.advance(to: now, activeBehaviour: .wander)
        #expect(afterWander.energy < 0.70)
        #expect(afterWander.energy >= 0.0)

        // Sleep recovers energy cleanly toward/above drained level.
        now = now.addingTimeInterval(120.0)
        let afterSleep = engine.advance(to: now, activeBehaviour: .sleep)
        #expect(afterSleep.energy > afterWander.energy)
        #expect(afterSleep.energy <= 1.0)

        // Interaction stimulus boosts engagement & curiosity cleanly while staying bounded.
        now = now.addingTimeInterval(10.0)
        let afterInteraction = engine.applyStimulus(.userInteraction, at: now, activeBehaviour: .idle)
        #expect(afterInteraction.engagement > afterSleep.engagement)
        #expect(afterInteraction.engagement <= 1.0)
        #expect(afterInteraction.curiosity <= 1.0)
    }

    @Test("UtilityScorer blends base rules, optional NN advisory, clamped learning deltas, and never bypasses Stage 1/2 masks")
    func utilityScorerBlendingBoundsAndSafetyNonBypassability() {
        let now = Date(timeIntervalSince1970: 15_000)
        let energized = InternalState(energy: 0.90, engagement: 0.75, curiosity: 0.80, updatedAt: now)
        let browserSnapshot = BehaviourScoreContextSnapshot(
            timestamp: now,
            contextCategoryName: "browser",
            activityStateName: "active",
            internalState: energized
        )

        // NullBehaviourScoreProvider keeps advisory nil while producing bounded deterministic base scores.
        let baseline = UtilityScorer.score(
            snapshot: browserSnapshot,
            scoreProvider: NullBehaviourScoreProvider(),
            learningDeltas: [.wander: 5.0, .sit: -5.0]
        )
        #expect(baseline.advisoryNNScores == nil)
        #expect(baseline.learningDeltas[.wander] == 0.5)
        #expect(baseline.learningDeltas[.sit] == -0.5)
        #expect((baseline.finalScores[.wander] ?? 0.0) > (baseline.finalScores[.sleep] ?? 0.0))

        // Even with advisory NN recommending wander = 1.0 + +0.5 learning delta, active typing in Stage 1 blocks wander completely.
        let advisory = StubAdvisoryProvider(scores: [.wander: 1.0, .sit: 0.9])
        var arbitrator = BehaviourArbitrator(
            configuration: BehaviourArbitratorConfiguration(
                decisionCadenceHz: 2.5,
                safetyGate: SafetyGateConfiguration(typingSuppressionWindow: 3.0)
            ),
            initialTime: now
        )
        let blockedStep = arbitrator.evaluateAutonomousTick(
            safetyInput: SafetyGateInput(typingInactivitySeconds: 0.3),
            contextSnapshot: browserSnapshot,
            scoreProvider: advisory,
            learningDeltas: [.wander: 0.5],
            now: now.addingTimeInterval(0.4)
        )
        #expect(blockedStep.directive.behaviourID == .workFocus)
        #expect(blockedStep.directive.priority == .safetyOverride)
        #expect(blockedStep.feasibilityResult.maskedReasons[.wander]?.contains(.safetyGateBlocked) == true)
        #expect(blockedStep.scoreBreakdown?.advisoryNNScores?[.wander] == 1.0)
    }

    @Test("DecisionTelemetryLogger obeys opt-in gating, buffers/flushes valid JSONL with 0700/0600 POSIX perms, and rotates large logs")
    func decisionTelemetryOptInBufferJSONLPermissionsAndRotation() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("echo_d3_telemetry_\(UUID().uuidString)", isDirectory: true)
        let logURL = tempDir
            .appendingPathComponent("telemetry", isDirectory: true)
            .appendingPathComponent("behaviour_decisions.jsonl", isDirectory: false)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let now = Date(timeIntervalSince1970: 25_000)
        let snapshot = BehaviourScoreContextSnapshot(timestamp: now, contextCategoryName: "development", activityStateName: "active")

        // 1. Disabled by default: zero disk files created even when records arrive.
        let logger = DecisionTelemetryLogger(
            configuration: DecisionTelemetryConfiguration(isEnabled: false, flushThreshold: 2, maxLogFileBytes: 4_096),
            logFileURL: logURL
        )
        let sampleRecord = DecisionTelemetryRecord(
            traceID: UUID(),
            timestamp: now,
            contextSnapshot: snapshot,
            candidateScores: [.idle: 0.55, .lookAround: 0.40],
            maskedReasons: [.sleep: [.sleepingDisabled]],
            chosenBehaviour: .idle,
            priorityTier: .autonomousIdle,
            hysteresisReason: .heldCurrentAsTopCandidate,
            didSwitch: false,
            outcome: "held"
        )
        logger.record(sampleRecord)
        #expect(logger.lastRecord == sampleRecord)
        #expect(logger.pendingCount == 0)
        #expect(!FileManager.default.fileExists(atPath: logURL.path))

        // 2. Opting in buffers until flushThreshold (2), writes valid JSONL lines, and applies 0700/0600 permissions.
        logger.setEnabled(true)
        logger.record(sampleRecord)
        #expect(logger.pendingCount == 1)
        logger.record(sampleRecord)
        #expect(logger.pendingCount == 0)
        #expect(logger.writtenRecordCount == 2)
        #expect(FileManager.default.fileExists(atPath: logURL.path))

        let parentAttrs = try FileManager.default.attributesOfItem(atPath: logURL.deletingLastPathComponent().path)
        let fileAttrs = try FileManager.default.attributesOfItem(atPath: logURL.path)
        #expect(((parentAttrs[.posixPermissions] as? NSNumber)?.intValue ?? 0) & 0o777 == 0o700)
        #expect(((fileAttrs[.posixPermissions] as? NSNumber)?.intValue ?? 0) & 0o777 == 0o600)

        let rawContent = try String(contentsOf: logURL, encoding: .utf8)
        let lines = rawContent.split(separator: "\n")
        #expect(lines.count == 2)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decodedFirst = try decoder.decode(DecisionTelemetryRecord.self, from: Data(lines[0].utf8))
        #expect(decodedFirst.chosenBehaviour == "idle")
        #expect(decodedFirst.contextSnapshot.contextCategoryName == "development")

        // 3. Exceeding maxLogFileBytes (4096) triggers clean rotation to `.prev.jsonl`.
        for _ in 0..<24 {
            logger.record(sampleRecord)
        }
        _ = logger.flush()
        let rotatedURL = logURL.deletingPathExtension().appendingPathExtension("prev.jsonl")
        #expect(FileManager.default.fileExists(atPath: rotatedURL.path))
    }
}
