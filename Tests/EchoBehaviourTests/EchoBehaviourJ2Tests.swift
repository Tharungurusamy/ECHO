import Foundation
import Testing
@testable import EchoBehaviour

@Suite("EchoBehaviour J2 Rapid Learning Policy Deltas & Safety")
struct EchoBehaviourJ2Tests {
    @Test("BehaviourPolicyDelta strictly clamps into [-0.5, +0.5] and handles non-finite inputs")
    func clampsDeltaAndNormalizesScopes() {
        let high = BehaviourPolicyDelta(id: "d1", targetKey: "wander", contextScope: "coding", delta: 2.5)
        let low = BehaviourPolicyDelta(id: "d2", targetKey: "wander", contextScope: "IDE", delta: -1.8)
        let nanDelta = BehaviourPolicyDelta(id: "d3", targetKey: "sit", contextScope: "*", delta: .nan)
        let infDelta = BehaviourPolicyDelta(id: "d4", targetKey: "ambient_cue", contextScope: "", delta: .infinity)

        #expect(high.delta == 0.5)
        #expect(low.delta == -0.5)
        #expect(nanDelta.delta == 0.0)
        #expect(infDelta.delta == 0.0)
        #expect(high.contextScope == "development")
        #expect(low.contextScope == "development")
        #expect(nanDelta.contextScope == "global")
        #expect(infDelta.targetKey == "look_around")
        #expect(infDelta.targetBehaviourID == .lookAround)
    }

    @Test("BehaviourPolicyDeltaStore scopes modifiers by context and clamps combined stacking")
    func storeScopesAndClampsCombinedDeltas() {
        let codingStop = BehaviourPolicyDelta(
            id: "coding-wander",
            targetKey: "wander",
            contextScope: "coding",
            delta: -0.40
        )
        let globalReduce = BehaviourPolicyDelta(
            id: "global-wander",
            targetKey: "wander",
            contextScope: "global",
            delta: -0.30
        )
        let store = BehaviourPolicyDeltaStore(deltas: [codingStop, globalReduce])

        let devDeltas = store.resolvedBehaviourDeltas(forContextCategory: "development")
        let browserDeltas = store.resolvedBehaviourDeltas(forContextCategory: "browser")

        // `-0.40 + -0.30` must clamp strictly at `-0.50` in development!
        #expect(devDeltas[.wander] == -0.5)
        // Browser only matches `global` (`-0.30`).
        #expect(abs((browserDeltas[.wander] ?? 0.0) - (-0.30)) < 0.0001)
    }

    @Test("Stage 3 utility breakdown reflects deltas immediately while Stage 1 safety gate stays non-bypassable")
    func stage1SafetyGateNeverBypassedByMaxPositiveDelta() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let store = BehaviourPolicyDeltaStore(deltas: [
            BehaviourPolicyDelta(id: "max-wander", targetKey: "wander", contextScope: "global", delta: 0.99)
        ])

        let deltas = store.resolvedBehaviourDeltas(forContextCategory: "development")
        #expect(deltas[.wander] == 0.5)

        let baselineBreakdown = UtilityScorer.score(
            snapshot: BehaviourScoreContextSnapshot(
                contextCategoryName: "development",
                activityStateName: "active",
                isAutonomousMovementEnabled: true,
                allowsWanderingByPolicy: true,
                allowsAmbientCuesByPolicy: true
            )
        )
        let boostedBreakdown = UtilityScorer.score(
            snapshot: BehaviourScoreContextSnapshot(
                contextCategoryName: "development",
                activityStateName: "active",
                isAutonomousMovementEnabled: true,
                allowsWanderingByPolicy: true,
                allowsAmbientCuesByPolicy: true
            ),
            learningDeltas: deltas
        )
        #expect(boostedBreakdown.learningDeltas[.wander] == 0.5)
        #expect((boostedBreakdown.finalScores[.wander] ?? 0.0) > (baselineBreakdown.finalScores[.wander] ?? 0.0))

        // Active typing must override even max +0.5 wander delta inside BehaviourArbitrator Stage 1!
        var arbitrator = BehaviourArbitrator(initialTime: now)
        let typingStep = arbitrator.evaluateTick(
            safetyInput: SafetyGateInput(isQuietModeEnabled: false, typingInactivitySeconds: 0.5),
            utilityScores: boostedBreakdown.finalScores,
            now: now.addingTimeInterval(1.0)
        )
        #expect(!typingStep.safetyDecision.allowsAutonomousBehavior)
        #expect(typingStep.directive.behaviourID != .wander)

        // Quiet Mode must also override even max +0.5 wander delta!
        let quietStep = arbitrator.evaluateTick(
            safetyInput: SafetyGateInput(isQuietModeEnabled: true, typingInactivitySeconds: 15.0),
            utilityScores: boostedBreakdown.finalScores,
            now: now.addingTimeInterval(2.0)
        )
        #expect(!quietStep.safetyDecision.allowsAutonomousBehavior)
        #expect(quietStep.directive.behaviourID == .workFocus)
    }
}
