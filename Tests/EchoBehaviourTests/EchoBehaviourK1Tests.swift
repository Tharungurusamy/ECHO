import Foundation
import Testing
@testable import EchoBehaviour

@Suite("EchoBehaviour K1 Personality Priors & Bounded Stage 3 Alignment")
struct EchoBehaviourK1Tests {
    @Test("PersonalityBehaviourPriors clamps biases to [-0.25, +0.25] and multipliers to [0.5, 1.5]")
    func priorsClampBoundsStrictly() {
        let extreme = PersonalityBehaviourPriors(
            wanderUtilityBias: 1.8,
            lookAroundUtilityBias: -2.0,
            sitUtilityBias: .nan,
            wanderMultiplier: 5.0,
            ambientCueMultiplier: 0.05,
            sitMultiplier: .infinity,
            baselineEnergy: 2.0,
            baselineEngagement: -1.0,
            baselineCuriosity: .nan
        )

        #expect(extreme.wanderUtilityBias == 0.25)
        #expect(extreme.lookAroundUtilityBias == -0.25)
        #expect(extreme.sitUtilityBias == 0.0)
        #expect(extreme.wanderMultiplier == 1.5)
        #expect(extreme.ambientCueMultiplier == 0.5)
        #expect(extreme.sitMultiplier == 1.0)
        #expect(extreme.baselineEnergy == 1.0)
        #expect(extreme.baselineEngagement == 0.0)
        #expect(extreme.baselineCuriosity == 0.55)
    }

    @Test("Rapid Learning deltas ([-0.5, +0.5]) outweigh PersonalityBehaviourPriors while SafetyGate stays authoritative")
    func rapidLearningOutweighsPriorsAndSafetyRemainsNonBypassable() {
        let now = Date(timeIntervalSince1970: 1_700_100_000)
        let playfulPriors = PersonalityBehaviourPriors(
            wanderUtilityBias: 0.25,
            lookAroundUtilityBias: 0.15,
            sitUtilityBias: -0.20,
            wanderMultiplier: 1.4
        )
        let snapshot = BehaviourScoreContextSnapshot(
            contextCategoryName: "development",
            activityStateName: "active",
            isAutonomousMovementEnabled: true,
            allowsWanderingByPolicy: true,
            allowsAmbientCuesByPolicy: true
        )

        let baseline = UtilityScorer.score(snapshot: snapshot)
        let withPlayfulPrior = UtilityScorer.score(snapshot: snapshot, personalityPriors: playfulPriors)
        let withRapidLearningStop = UtilityScorer.score(
            snapshot: snapshot,
            learningDeltas: [.wander: -0.50],
            personalityPriors: playfulPriors
        )

        let baseWander = baseline.finalScores[.wander] ?? 0.0
        let priorWander = withPlayfulPrior.finalScores[.wander] ?? 0.0
        let overriddenWander = withRapidLearningStop.finalScores[.wander] ?? 0.0

        #expect(priorWander > baseWander)
        #expect(overriddenWander < baseWander)

        // Stage 1 Safety Gate still blocks `.wander` unconditionally even under max +0.25 personality prior!
        var arbitrator = BehaviourArbitrator(initialTime: now)
        let step = arbitrator.evaluateTick(
            safetyInput: SafetyGateInput(isQuietModeEnabled: false, typingInactivitySeconds: 0.5),
            utilityScores: withPlayfulPrior.finalScores,
            now: now.addingTimeInterval(1.0)
        )
        #expect(!step.safetyDecision.allowsAutonomousBehavior)
        #expect(step.directive.behaviourID != .wander)
    }
}
