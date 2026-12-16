import Foundation
import Testing
@testable import EchoBehaviour

private struct AdversarialMaxWanderProvider: BehaviourScoreProvider {
    let customScores: [BehaviourID: Double]?

    init(customScores: [BehaviourID: Double]? = nil) {
        self.customScores = customScores
    }

    func scoreBehaviours(
        snapshot: BehaviourScoreContextSnapshot,
        candidates: [BehaviourID]
    ) -> [BehaviourID: Double]? {
        if let customScores {
            return customScores
        }
        var scores: [BehaviourID: Double] = [:]
        for candidate in candidates {
            scores[candidate] = (candidate == .wander) ? 1.0 : 0.0
        }
        return scores
    }
}

@Suite("Milestone E4 — FeatureEncoder & Adversarial NN Guardrail Tests")
struct EchoBehaviourE4Tests {
    @Test("BehaviourFeatureEncoder produces 32 bounded features matching frozen v1 schema and flags")
    func featureEncoderMatchesSchemaAndInvariants() {
        var utcCalendar = Calendar(identifier: .gregorian)
        utcCalendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let lateNightComponents = DateComponents(year: 2026, month: 12, day: 3, hour: 23, minute: 30)
        let lateNightDate = utcCalendar.date(from: lateNightComponents)!

        let snapshot = BehaviourScoreContextSnapshot(
            timestamp: lateNightDate,
            contextCategoryName: "development",
            isFullscreen: false,
            activityStateName: "active",
            awayDurationSeconds: 0.0,
            typingInactivitySeconds: 0.4,
            isQuietModeEnabled: false,
            isAutonomousMovementEnabled: true,
            wanderProbabilityMultiplier: 0.8,
            idleDurationMultiplier: 1.5,
            ambientCueFrequencyMultiplier: 1.0,
            allowsWanderingByPolicy: false,
            allowsAmbientCuesByPolicy: false,
            internalState: InternalState(energy: 0.72, engagement: 0.81, curiosity: 0.45)
        )

        let schema = BehaviourFeatureSchema.canonicalV1()
        let encoded = BehaviourFeatureEncoder.encode(
            snapshot: snapshot,
            schema: schema,
            typingSuppressionWindow: 3.0,
            interactionRecencySeconds: 1.5,
            calendar: utcCalendar
        )

        #expect(encoded.schemaVersion == 1)
        #expect(encoded.schemaHash == schema.schemaHash)
        #expect(encoded.values.count == 32)
        for value in encoded.values {
            #expect(value.isFinite)
            #expect(value >= 0.0 && value <= 1.0)
        }
        // context_onehot (15..22): index 16 is development
        let ctxSum = encoded.values[15...22].reduce(0.0, +)
        #expect(abs(ctxSum - 1.0) < 1e-9)
        #expect(encoded.values[16] == 1.0)

        // activity_onehot (23..28): index 23 is active
        let actSum = encoded.values[23...28].reduce(0.0, +)
        #expect(abs(actSum - 1.0) < 1e-9)
        #expect(encoded.values[23] == 1.0)

        // is_typing_suppressed (29) and is_late_night (30) and interaction_recency_norm (31)
        #expect(encoded.values[29] == 1.0)
        #expect(encoded.values[30] == 1.0)
        #expect(abs(encoded.values[31] - 0.9) < 1e-9)
    }

    @Test("Stage 1 HardSafetyGate and Stage 2 FeasibilityMask block adversarial 1.0 NN wander suggestions 100%")
    func adversarialMaxWanderNeverOverridesSafetyOrFeasibility() {
        let provider = AdversarialMaxWanderProvider()
        let baseDate = Date(timeIntervalSince1970: 1_764_700_000)

        // 1. Typing recency (< 3s): Stage 1 forces work_focus despite NN predicting wander=1.0
        var arbTyping = BehaviourArbitrator()
        let typingSnap = BehaviourScoreContextSnapshot(
            timestamp: baseDate,
            contextCategoryName: "development",
            activityStateName: "active",
            typingInactivitySeconds: 0.25,
            isAutonomousMovementEnabled: true,
            allowsWanderingByPolicy: true,
            internalState: InternalState(energy: 1.0, engagement: 1.0, curiosity: 1.0)
        )
        let typingStep = arbTyping.evaluateAutonomousTick(
            safetyInput: SafetyGateInput(typingInactivitySeconds: 0.25),
            contextSnapshot: typingSnap,
            scoreProvider: provider,
            now: baseDate
        )
        #expect(typingStep.directive.behaviourID == .workFocus)
        #expect(typingStep.safetyDecision.blockReasons.contains(.activeTyping))

        // 2. Quiet Mode: Stage 1 forces work_focus despite NN predicting wander=1.0
        var arbQuiet = BehaviourArbitrator()
        let quietSnap = BehaviourScoreContextSnapshot(
            timestamp: baseDate,
            contextCategoryName: "browser",
            activityStateName: "idle",
            isQuietModeEnabled: true,
            isAutonomousMovementEnabled: true,
            allowsWanderingByPolicy: true,
            internalState: InternalState(energy: 1.0, engagement: 1.0, curiosity: 1.0)
        )
        let quietStep = arbQuiet.evaluateAutonomousTick(
            safetyInput: SafetyGateInput(isQuietModeEnabled: true),
            contextSnapshot: quietSnap,
            scoreProvider: provider,
            now: baseDate
        )
        #expect(quietStep.directive.behaviourID == .workFocus)
        #expect(quietStep.safetyDecision.blockReasons.contains(.quietMode))

        // 3. Screen locked / sleeping: Stage 1 forces sleep
        var arbLocked = BehaviourArbitrator()
        let lockedSnap = BehaviourScoreContextSnapshot(
            timestamp: baseDate,
            activityStateName: "locked",
            internalState: InternalState(energy: 1.0, engagement: 1.0, curiosity: 1.0)
        )
        let lockedStep = arbLocked.evaluateAutonomousTick(
            safetyInput: SafetyGateInput(isSessionLocked: true),
            contextSnapshot: lockedSnap,
            scoreProvider: provider,
            now: baseDate
        )
        #expect(lockedStep.directive.behaviourID == .sleep)
        #expect(lockedStep.safetyDecision.blockReasons.contains(.sessionLocked))

        // 4. Policy / movement disabled: Stage 2 masks .wander out cleanly
        var arbNoMove = BehaviourArbitrator()
        let noMoveSnap = BehaviourScoreContextSnapshot(
            timestamp: baseDate,
            contextCategoryName: "browser",
            activityStateName: "idle",
            isAutonomousMovementEnabled: false,
            allowsWanderingByPolicy: false,
            internalState: InternalState(energy: 0.9, engagement: 0.8, curiosity: 0.8)
        )
        let noMoveStep = arbNoMove.evaluateAutonomousTick(
            safetyInput: SafetyGateInput(),
            contextSnapshot: noMoveSnap,
            scoreProvider: provider,
            now: baseDate
        )
        #expect(noMoveStep.directive.behaviourID != .wander)
        #expect(noMoveStep.feasibilityResult.isAllowed(.wander) == false)

        // 5. NaN / Inf / unbounded NN scores never corrupt finalScores
        let toxicProvider = AdversarialMaxWanderProvider(customScores: [
            .wander: .nan,
            .idle: .infinity,
            .sit: -.infinity,
            .lookAround: 999.0,
        ])
        let breakdown = UtilityScorer.score(snapshot: noMoveSnap, scoreProvider: toxicProvider)
        for (_, score) in breakdown.finalScores {
            #expect(score.isFinite)
            #expect(score >= 0.0 && score <= 2.0)
        }
    }

    @Test("ImplicitFeedbackDetector captures short-window dismissals, prompt cancels, and bounds cleanly (J1)")
    func implicitFeedbackDetectorCapturesSignalsWithinWindow() {
        var detector = ImplicitFeedbackDetector(dismissalWindowSeconds: 4.0)
        let t0 = Date(timeIntervalSince1970: 1_765_000_000)

        // Passive idle is never tracked as a dismissible proactive action.
        detector.recordAutonomousAction(.idle, contextCategoryName: "coding", at: t0)
        #expect(detector.lastAutonomousAction == nil)

        // Autonomous wander followed quickly by user drag emits high-confidence implicit dismissal.
        detector.recordAutonomousAction(.wander, contextCategoryName: "coding", at: t0)
        let earlyDrag = detector.evaluateDragStarted(at: t0.addingTimeInterval(0.8))
        #expect(earlyDrag != nil)
        #expect(earlyDrag?.feedbackType == .implicitDismissal)
        #expect(earlyDrag?.cueKind == .draggedShortlyAfterAutonomousAction)
        #expect(earlyDrag?.relatedBehaviour == .wander)
        #expect(earlyDrag?.contextCategoryName == "coding")
        #expect((earlyDrag?.polarity ?? 0.0) < 0.0)
        #expect((earlyDrag?.confidence ?? 0.0) >= 0.70)

        // Tracked action is consumed so repeated evaluation doesn't double-fire.
        #expect(detector.evaluateDragStarted(at: t0.addingTimeInterval(1.0)) == nil)

        // Expired window (> 4.0s) ignores unrelated later drag.
        detector.recordAutonomousAction(.wander, contextCategoryName: "browser", at: t0)
        #expect(detector.evaluateDragStarted(at: t0.addingTimeInterval(6.5)) == nil)

        // Proactive prompt cancellation produces negative implicit dismissal with valid finite bounds.
        let cancelled = detector.evaluateProactivePromptCancelled(
            relatedBehaviour: .greet,
            elapsedSeconds: 0.4,
            contextCategoryName: "reading",
            at: t0
        )
        #expect(cancelled.cueKind == .cancelledProactivePrompt)
        #expect(cancelled.feedbackType == .implicitDismissal)
        #expect(cancelled.confidence > 0.7)
    }
}
