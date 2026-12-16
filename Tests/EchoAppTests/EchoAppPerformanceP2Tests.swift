import EchoBehaviour
import EchoPlatform
import EchoPresence
import Foundation
import Testing
@testable import EchoApp

@Suite("Milestone P2 — Swift Hot-Path Latency & Accelerated Soak Tests", .serialized)
struct EchoAppPerformanceP2Tests {
    @Test("2,400-tick BehaviourArbitrator + UtilityScorer + FeatureEncoder + Telemetry soak completes under tight latency & bounded storage")
    func accelerated2400TickSoak() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("echo-p2-soak-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let logURL = tempDir.appendingPathComponent("soak_telemetry.jsonl")
        let telemetry = DecisionTelemetryLogger(
            configuration: DecisionTelemetryConfiguration(
                isEnabled: true,
                flushThreshold: 16,
                maxBufferedRecords: 128,
                maxLogFileBytes: 262_144
            ),
            logFileURL: logURL
        )

        let baseDate = Date(timeIntervalSince1970: 1_765_800_000)
        var arbiter = BehaviourArbitrator(initialTime: baseDate)
        let schema = BehaviourFeatureSchema.canonicalV1()
        let clock = ContinuousClock()
        let started = clock.now

        for tick in 0..<2400 {
            let now = baseDate.addingTimeInterval(Double(tick) * 0.5)
            let isTyping = (tick % 20) < 10
            let snapshot = BehaviourScoreContextSnapshot(
                timestamp: now,
                contextCategoryName: isTyping ? "development" : "browser",
                isFullscreen: false,
                activityStateName: "active",
                awayDurationSeconds: 0.0,
                typingInactivitySeconds: isTyping ? 0.5 : 12.0,
                isQuietModeEnabled: false,
                isAutonomousMovementEnabled: true,
                allowsWanderingByPolicy: !isTyping,
                allowsAmbientCuesByPolicy: !isTyping,
                internalState: arbiter.internalState
            )

            let encoded = BehaviourFeatureEncoder.encode(snapshot: snapshot, schema: schema)
            #expect(encoded.values.count == 32)
            #expect(encoded.values.allSatisfy { $0.isFinite && $0 >= 0.0 && $0 <= 1.0 })

            let scores = UtilityScorer.score(
                candidates: FeasibilityMask.defaultAutonomousCandidates,
                snapshot: snapshot
            )
            let step = arbiter.evaluateTick(
                safetyInput: SafetyGateInput(
                    isWindowVisible: true,
                    isQuietModeEnabled: false,
                    typingInactivitySeconds: isTyping ? 0.5 : 12.0
                ),
                utilityScores: scores.finalScores,
                now: now
            )

            let record = DecisionTelemetryRecord(
                traceID: UUID(),
                timestamp: now,
                contextSnapshot: snapshot,
                candidateScores: scores.finalScores,
                maskedReasons: step.feasibilityResult.maskedReasons,
                chosenBehaviour: step.directive.behaviourID,
                priorityTier: step.directive.priority,
                hysteresisReason: step.hysteresisResult.reason,
                didSwitch: step.didSwitch,
                outcome: "soak_tick"
            )
            telemetry.record(record)
        }

        _ = telemetry.flush()
        let elapsed = clock.now - started
        let totalMs = Double(elapsed.components.seconds) * 1000.0
            + Double(elapsed.components.attoseconds) / 1_000_000_000_000_000.0
        let meanTickMs = totalMs / 2400.0

        // Must sustain well under 1.0 ms mean per decision tick (2-5 Hz headroom)
        #expect(meanTickMs < 1.0)
        #expect(telemetry.pendingCount <= 128)
        let attrs = try FileManager.default.attributesOfItem(atPath: logURL.path)
        let fileSize = (attrs[.size] as? NSNumber)?.intValue ?? 0
        #expect(fileSize <= 262_144 * 2)
    }
}
