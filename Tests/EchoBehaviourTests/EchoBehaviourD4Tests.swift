import CoreGraphics
import Foundation
import Testing
@testable import EchoBehaviour

private struct AdversarialScoreProvider: BehaviourScoreProvider {
    let score: Double
    func scoreBehaviours(snapshot: BehaviourScoreContextSnapshot, candidates: [BehaviourID]) -> [BehaviourID: Double]? {
        Dictionary(uniqueKeysWithValues: candidates.map { ($0, score) })
    }
}

@Suite("Milestone D4 — Config Loader & Multi-State Stress Invariant Tests")
struct EchoBehaviourD4Tests {
    @Test("BehaviourConfigLoader parses Resources/Config/default_behaviour.json, clamps extreme overrides, and falls back safely on malformed JSON")
    func configLoaderValidClampingAndFallback() throws {
        // Locate repository Resources/Config/default_behaviour.json from package root relative to #filePath.
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // EchoBehaviourTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // repo root
        let defaultJSONURL = repoRoot
            .appendingPathComponent("Resources", isDirectory: true)
            .appendingPathComponent("Config", isDirectory: true)
            .appendingPathComponent("default_behaviour.json", isDirectory: false)

        let loaded = BehaviourConfigLoader.load(fromFileURL: defaultJSONURL)
        #expect(loaded.wasFallback == false)
        #expect(loaded.errorDescription == nil)
        #expect(loaded.schemaVersion == 1)
        #expect(loaded.configuration.decisionCadenceHz == 2.5)
        #expect(loaded.configuration.safetyGate.typingSuppressionWindow == 3.0)
        #expect(loaded.configuration.feasibility.minDwell(for: .sit) == 18.0)
        #expect(loaded.configuration.feasibility.cooldown(for: .greet) == 240.0)
        #expect(loaded.configuration.hysteresis.switchThreshold == 0.15)
        #expect(loaded.configuration.hysteresis.maxStackDepth == 4)

        // Malformed JSON falls back cleanly without crashing.
        let malformedResult = BehaviourConfigLoader.load(fromData: Data("{not valid json".utf8), sourceDescription: "corrupt.json")
        #expect(malformedResult.wasFallback == true)
        #expect(malformedResult.errorDescription?.contains("corrupt.json") == true)
        #expect(malformedResult.configuration.decisionCadenceHz == 2.5)

        // Missing file falls back cleanly.
        let missingURL = repoRoot.appendingPathComponent("Resources/Config/nonexistent_behaviour.json")
        let missingResult = BehaviourConfigLoader.load(fromFileURL: missingURL)
        #expect(missingResult.wasFallback == true)
        #expect(missingResult.errorDescription != nil)

        // Extreme out-of-range JSON values are safely clamped.
        let extremeJSON = """
        {
          "schemaVersion": 2,
          "decisionCadenceHz": 999.0,
          "safetyGate": { "typingSuppressionWindow": -10.0, "suppressesCursorReactionWhileTyping": false },
          "hysteresis": { "switchThreshold": 5.0, "interruptionResumeMaxAge": 0.1, "maxStackDepth": 999 },
          "internalState": { "baselineEnergy": 5.0, "baselineEngagement": -2.0 }
        }
        """
        let clampedResult = BehaviourConfigLoader.load(fromData: Data(extremeJSON.utf8))
        #expect(clampedResult.wasFallback == false)
        #expect(clampedResult.schemaVersion == 2)
        #expect(clampedResult.configuration.decisionCadenceHz == 10.0)
        #expect(clampedResult.configuration.safetyGate.typingSuppressionWindow == 0.0)
        #expect(clampedResult.configuration.hysteresis.switchThreshold == 1.0)
        #expect(clampedResult.configuration.hysteresis.interruptionResumeMaxAge == 1.0)
        #expect(clampedResult.configuration.hysteresis.maxStackDepth == 16)
        #expect(clampedResult.configuration.internalState.baselineEnergy == 1.0)
        #expect(clampedResult.configuration.internalState.baselineEngagement == 0.0)
    }

    @Test("2,000-tick adversarial & edge-case stress run preserves Stage 1–4 safety, stack, and state bounds invariants")
    func adversarialTwoThousandTickStressInvariants() {
        var now = Date(timeIntervalSince1970: 100_000)
        let config = BehaviourArbitratorConfiguration(
            decisionCadenceHz: 4.0,
            hysteresis: HysteresisConfiguration(switchThreshold: 0.15, interruptionResumeMaxAge: 45.0, maxStackDepth: 3)
        )
        var arbitrator = BehaviourArbitrator(configuration: config, initialTime: now)
        let provider = AdversarialScoreProvider(score: 1.0)

        let contexts = ["development", "communication", "browser", "media", "unknown"]
        let activities = ["active", "idle", "away", "sleeping", "locked"]

        for tick in 0..<2_000 {
            let dt: TimeInterval = (tick % 37 == 0) ? 50.0 : 0.4
            now = now.addingTimeInterval(dt)

            let typingAge: TimeInterval? = (tick % 5 == 0) ? 0.2 : 6.0
            let quietMode = (tick % 11 == 0)
            let hidden = (tick % 29 == 0)
            let interacting = (tick % 19 == 0)
            let activity = activities[tick % activities.count]
            let context = contexts[(tick * 3) % contexts.count]

            if tick % 17 == 0 {
                _ = arbitrator.beginInterruption(
                    with: BehaviourDirective(behaviourID: .listen, priority: .voiceOrChat, issuedAt: now),
                    at: now
                )
            } else if tick % 17 == 3 {
                _ = arbitrator.endInterruption(at: now)
            }

            let safetyInput = SafetyGateInput(
                isWindowVisible: !hidden,
                isSystemSleeping: activity == "sleeping",
                isSessionLocked: activity == "locked",
                isUserInteracting: interacting,
                isVoiceActive: false,
                isQuietModeEnabled: quietMode,
                typingInactivitySeconds: typingAge
            )

            let snapshot = BehaviourScoreContextSnapshot(
                timestamp: now,
                contextCategoryName: context,
                isFullscreen: (tick % 13 == 0),
                activityStateName: activity,
                awayDurationSeconds: (activity == "away") ? 45.0 : 0.0,
                typingInactivitySeconds: typingAge,
                isQuietModeEnabled: quietMode,
                isAutonomousMovementEnabled: (tick % 7 != 0),
                allowsWanderingByPolicy: context != "communication",
                allowsAmbientCuesByPolicy: context != "communication",
                internalState: arbitrator.internalState
            )

            let step = arbitrator.evaluateAutonomousTick(
                safetyInput: safetyInput,
                contextSnapshot: snapshot,
                scoreProvider: provider,
                learningDeltas: [.wander: 99.0, .sit: -99.0],
                hasValidWanderTarget: true,
                now: now
            )

            // Invariant 1: InternalState always finite and within [0.0, 1.0].
            #expect(step.internalState.energy >= 0.0 && step.internalState.energy <= 1.0)
            #expect(step.internalState.engagement >= 0.0 && step.internalState.engagement <= 1.0)
            #expect(step.internalState.curiosity >= 0.0 && step.internalState.curiosity <= 1.0)

            // Invariant 2: Interruption stack never exceeds maxStackDepth.
            #expect(arbitrator.interruptionStack.count <= config.hysteresis.maxStackDepth)

            // Invariant 3: Whenever Stage 1 blocks autonomous behavior, `.wander` and `.sit` are impossible even with NN=1.0 & delta=+99.
            if !step.safetyDecision.allowsAutonomousBehavior {
                #expect(step.directive.behaviourID != .wander)
                #expect(step.directive.behaviourID != .sit)
            }

            // Invariant 4: Rapid learning deltas are always bounded in [-0.5, +0.5].
            #expect((step.scoreBreakdown?.learningDeltas[.wander] ?? 0.0) <= 0.5)
            #expect((step.scoreBreakdown?.learningDeltas[.sit] ?? 0.0) >= -0.5)
        }
    }
}
