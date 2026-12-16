import CoreGraphics
import Foundation

/// Configuration governing `BehaviourArbitrator` cadence and Stage 1/2/3/4 boundaries (`PHASE-D D2–D3`).
public struct BehaviourArbitratorConfiguration: Equatable, Sendable {
    /// Target evaluation frequency (`2–5 Hz` default band; clamped `1.0...10.0 Hz`).
    public let decisionCadenceHz: Double
    public let safetyGate: SafetyGateConfiguration
    public let feasibility: FeasibilityMaskConfiguration
    public let hysteresis: HysteresisConfiguration
    public let internalState: InternalStateConfiguration
    public let utilityScorer: UtilityScorerConfiguration

    public var tickInterval: TimeInterval {
        1.0 / decisionCadenceHz
    }

    public init(
        decisionCadenceHz: Double = 2.5,
        safetyGate: SafetyGateConfiguration = SafetyGateConfiguration(),
        feasibility: FeasibilityMaskConfiguration = FeasibilityMaskConfiguration(),
        hysteresis: HysteresisConfiguration = HysteresisConfiguration(),
        internalState: InternalStateConfiguration = InternalStateConfiguration(),
        utilityScorer: UtilityScorerConfiguration = UtilityScorerConfiguration()
    ) {
        self.decisionCadenceHz = decisionCadenceHz.isFinite
            ? min(max(1.0, decisionCadenceHz), 10.0)
            : 2.5
        self.safetyGate = safetyGate
        self.feasibility = feasibility
        self.hysteresis = hysteresis
        self.internalState = internalState
        self.utilityScorer = utilityScorer
    }
}

/// Output snapshot produced by a single deterministic arbitration step in `BehaviourArbitrator`.
public struct BehaviourArbitrationStep: Equatable, Sendable {
    public let directive: BehaviourDirective
    public let didSwitch: Bool
    public let safetyDecision: SafetyGateDecision
    public let feasibilityResult: FeasibilityMaskResult
    public let hysteresisResult: HysteresisTransitionResult
    public let scoreBreakdown: UtilityScoreBreakdown?
    public let internalState: InternalState
}

/// Pure deterministic Stage 1 -> Stage 2 -> Stage 3 -> Stage 4 behaviour arbitration engine (`EchoBehaviour`).
/// Tracks cooldowns, minimum dwell timers, anti-flicker hysteresis, `InternalState` seed, and the interruption/resume stack
/// with zero `AppKit`, `SpriteKit`, audio, or network dependencies.
public struct BehaviourArbitrator: Equatable, Sendable {
    public private(set) var configuration: BehaviourArbitratorConfiguration
    public private(set) var currentDirective: BehaviourDirective
    public private(set) var currentBehaviourEnteredAt: Date
    public private(set) var cooldownUntilByBehaviour: [BehaviourID: Date] = [:]
    public private(set) var interruptionStack = InterruptionResumeStack()
    public private(set) var internalStateEngine: InternalStateEngine
    public private(set) var lastSafetyDecision: SafetyGateDecision = .unrestricted
    public private(set) var lastFeasibilityResult: FeasibilityMaskResult?
    public private(set) var lastHysteresisResult: HysteresisTransitionResult?
    public private(set) var lastScoreBreakdown: UtilityScoreBreakdown?
    public private(set) var lastPopOutcome: InterruptionPopOutcome?

    public var internalState: InternalState {
        internalStateEngine.state
    }

    public init(
        configuration: BehaviourArbitratorConfiguration = BehaviourArbitratorConfiguration(),
        initialState: InternalState? = nil,
        initialTime: Date = Date()
    ) {
        self.configuration = configuration
        self.internalStateEngine = InternalStateEngine(
            configuration: configuration.internalState,
            initialState: initialState,
            initialTime: initialTime
        )
        self.currentDirective = BehaviourDirective(
            behaviourID: .idle,
            priority: .autonomousIdle,
            issuedAt: initialTime
        )
        self.currentBehaviourEnteredAt = initialTime
    }

    /// Evaluates one deterministic arbitration tick against Stage 1 safety gates, Stage 2 feasibility, and Stage 4 hysteresis.
    public mutating func evaluateTick(
        safetyInput: SafetyGateInput,
        utilityScores: [BehaviourID: Double],
        candidates: [BehaviourID] = FeasibilityMask.defaultAutonomousCandidates,
        isAutonomousMovementEnabled: Bool = true,
        isAutonomousSleepingEnabled: Bool = true,
        hasValidWanderTarget: Bool = true,
        allowsAutonomousCues: Bool = true,
        targetPointForWander: CGPoint? = nil,
        now: Date
    ) -> BehaviourArbitrationStep {
        let safety = HardSafetyGate.evaluate(
            input: safetyInput,
            configuration: configuration.safetyGate
        )
        lastSafetyDecision = safety

        let feasibilityContext = FeasibilityContext(
            now: now,
            currentBehaviour: currentDirective.behaviourID,
            currentBehaviourEnteredAt: currentBehaviourEnteredAt,
            cooldownUntilByBehaviour: cooldownUntilByBehaviour,
            isAutonomousMovementEnabled: isAutonomousMovementEnabled,
            isAutonomousSleepingEnabled: isAutonomousSleepingEnabled,
            hasValidWanderTarget: hasValidWanderTarget,
            allowsAutonomousCues: allowsAutonomousCues,
            safetyDecision: safety
        )

        let feasibility = FeasibilityMask.evaluate(
            candidates: candidates,
            context: feasibilityContext,
            configuration: configuration.feasibility
        )
        lastFeasibilityResult = feasibility

        let hysteresis: HysteresisTransitionResult
        if !safety.allowsAutonomousBehavior, let overrideID = safety.overrideBehaviour {
            let switched = overrideID != currentDirective.behaviourID
            hysteresis = HysteresisTransitionResult(
                selectedBehaviour: overrideID,
                didSwitch: switched,
                reason: .safetyOverride,
                currentScore: utilityScores[currentDirective.behaviourID] ?? 0.0,
                bestCandidateScore: utilityScores[overrideID] ?? 1.0
            )
        } else {
            hysteresis = HysteresisValidator.selectBehaviour(
                currentBehaviour: currentDirective.behaviourID,
                utilityScores: utilityScores,
                feasibility: feasibility,
                configuration: configuration.hysteresis
            )
        }
        lastHysteresisResult = hysteresis

        let selectedID = hysteresis.selectedBehaviour
        let priority: BehaviourPriorityTier = safety.allowsAutonomousBehavior
            ? (selectedID.isAutonomous ? .autonomousIdle : .expressiveReaction)
            : .safetyOverride
        let interruptionPolicy: BehaviourInterruptionPolicy = safety.allowsAutonomousBehavior
            ? .preemptible
            : .nonPreemptibleByAutonomous

        if hysteresis.didSwitch {
            let previousID = currentDirective.behaviourID
            recordCooldownIfConfigured(for: previousID, at: now)
            currentBehaviourEnteredAt = now
            currentDirective = BehaviourDirective(
                behaviourID: selectedID,
                priority: priority,
                targetPoint: selectedID == .wander ? targetPointForWander : nil,
                interruptionPolicy: interruptionPolicy,
                issuedAt: now
            )
        } else {
            // Keep existing `currentBehaviourEnteredAt` so min-dwell progresses steadily without resetting.
            if selectedID == currentDirective.behaviourID && currentDirective.priority != priority {
                currentDirective = BehaviourDirective(
                    behaviourID: selectedID,
                    priority: priority,
                    targetPoint: currentDirective.targetPoint,
                    intensity: currentDirective.intensity,
                    interruptionPolicy: interruptionPolicy,
                    issuedAt: now
                )
            }
        }

        return BehaviourArbitrationStep(
            directive: currentDirective,
            didSwitch: hysteresis.didSwitch,
            safetyDecision: safety,
            feasibilityResult: feasibility,
            hysteresisResult: hysteresis,
            scoreBreakdown: lastScoreBreakdown,
            internalState: internalStateEngine.state
        )
    }

    /// Evaluates a full Stage 1 -> Stage 2 -> Stage 3 (`UtilityScorer`) -> Stage 4 autonomous tick, updating `InternalState` and optional telemetry.
    public mutating func evaluateAutonomousTick(
        safetyInput: SafetyGateInput,
        contextSnapshot: BehaviourScoreContextSnapshot,
        scoreProvider: (any BehaviourScoreProvider)? = nil,
        learningDeltas: [BehaviourID: Double] = [:],
        candidates: [BehaviourID] = FeasibilityMask.defaultAutonomousCandidates,
        hasValidWanderTarget: Bool = true,
        targetPointForWander: CGPoint? = nil,
        telemetryLogger: DecisionTelemetryLogger? = nil,
        outcomeLabel: String? = nil,
        now: Date
    ) -> BehaviourArbitrationStep {
        let updatedInternalState = internalStateEngine.advance(
            to: now,
            activeBehaviour: currentDirective.behaviourID
        )
        let syncedSnapshot = BehaviourScoreContextSnapshot(
            timestamp: now,
            contextCategoryName: contextSnapshot.contextCategoryName,
            isFullscreen: contextSnapshot.isFullscreen,
            activityStateName: contextSnapshot.activityStateName,
            awayDurationSeconds: contextSnapshot.awayDurationSeconds,
            typingInactivitySeconds: contextSnapshot.typingInactivitySeconds,
            isQuietModeEnabled: contextSnapshot.isQuietModeEnabled,
            isAutonomousMovementEnabled: contextSnapshot.isAutonomousMovementEnabled,
            wanderProbabilityMultiplier: contextSnapshot.wanderProbabilityMultiplier,
            idleDurationMultiplier: contextSnapshot.idleDurationMultiplier,
            ambientCueFrequencyMultiplier: contextSnapshot.ambientCueFrequencyMultiplier,
            allowsWanderingByPolicy: contextSnapshot.allowsWanderingByPolicy,
            allowsAmbientCuesByPolicy: contextSnapshot.allowsAmbientCuesByPolicy,
            internalState: updatedInternalState
        )

        let breakdown = UtilityScorer.score(
            candidates: candidates,
            snapshot: syncedSnapshot,
            scoreProvider: scoreProvider,
            learningDeltas: learningDeltas,
            configuration: configuration.utilityScorer
        )
        lastScoreBreakdown = breakdown

        let step = evaluateTick(
            safetyInput: safetyInput,
            utilityScores: breakdown.finalScores,
            candidates: candidates,
            isAutonomousMovementEnabled: syncedSnapshot.isAutonomousMovementEnabled && syncedSnapshot.allowsWanderingByPolicy,
            isAutonomousSleepingEnabled: true,
            hasValidWanderTarget: hasValidWanderTarget,
            allowsAutonomousCues: syncedSnapshot.allowsAmbientCuesByPolicy,
            targetPointForWander: targetPointForWander,
            now: now
        )

        if let telemetryLogger {
            let resolvedOutcome: String
            if let outcomeLabel {
                resolvedOutcome = outcomeLabel
            } else if !step.safetyDecision.allowsAutonomousBehavior {
                resolvedOutcome = "blocked_safety_gate"
            } else if step.didSwitch {
                resolvedOutcome = "switched"
            } else {
                resolvedOutcome = "held"
            }
            telemetryLogger.record(
                DecisionTelemetryRecord(
                    traceID: step.directive.decisionTraceID,
                    timestamp: now,
                    contextSnapshot: syncedSnapshot,
                    candidateScores: breakdown.finalScores,
                    maskedReasons: step.feasibilityResult.maskedReasons,
                    chosenBehaviour: step.directive.behaviourID,
                    priorityTier: step.directive.priority,
                    hysteresisReason: step.hysteresisResult.reason,
                    didSwitch: step.didSwitch,
                    outcome: resolvedOutcome
                )
            )
        }

        return step
    }

    @discardableResult
    public mutating func advanceInternalState(to now: Date) -> InternalState {
        internalStateEngine.advance(to: now, activeBehaviour: currentDirective.behaviourID)
    }

    @discardableResult
    public mutating func applyInternalStimulus(_ stimulus: InternalStateStimulus, at now: Date) -> InternalState {
        internalStateEngine.applyStimulus(stimulus, at: now, activeBehaviour: currentDirective.behaviourID)
    }

    public mutating func recordScoreBreakdown(_ breakdown: UtilityScoreBreakdown) {
        lastScoreBreakdown = breakdown
    }

    /// Synchronizes an externally triggered autonomous or safety transition while updating dwell & cooldowns.
    public mutating func transition(
        to directive: BehaviourDirective,
        at now: Date,
        recordPreviousCooldown: Bool = true
    ) {
        if directive.behaviourID != currentDirective.behaviourID {
            if recordPreviousCooldown {
                recordCooldownIfConfigured(for: currentDirective.behaviourID, at: now)
            }
            currentBehaviourEnteredAt = now
        }
        currentDirective = directive
    }

    /// Pushes any active resumable/re-evaluable autonomous behaviour before entering an interrupting directive (`greet`, `listen`, `think`, `talk`).
    @discardableResult
    public mutating func beginInterruption(
        with directive: BehaviourDirective,
        at now: Date
    ) -> InterruptionFrame? {
        let displaced = currentDirective
        var pushedFrame: InterruptionFrame?

        if displaced.behaviourID.isAutonomous && displaced.behaviourID != .idle && displaced.behaviourID != .workFocus {
            let requiredDwell = configuration.feasibility.minDwell(for: displaced.behaviourID)
            let elapsed = max(0.0, now.timeIntervalSince(currentBehaviourEnteredAt))
            let remaining = max(0.0, requiredDwell - elapsed)

            let eligibility: ResumeEligibility
            switch displaced.behaviourID {
            case .sit, .sleep:
                eligibility = .resumable
            case .wander, .lookAround:
                eligibility = .reevaluate
            case .idle, .workFocus, .greet, .listen, .think, .talk:
                eligibility = .expired
            }

            if eligibility != .expired {
                let frame = InterruptionFrame(
                    directive: displaced,
                    interruptedAt: now,
                    remainingMinDwell: remaining,
                    resumeEligibility: eligibility
                )
                interruptionStack.push(frame, maxDepth: configuration.hysteresis.maxStackDepth)
                pushedFrame = frame
            }
        }

        currentBehaviourEnteredAt = now
        currentDirective = directive
        recordCooldownIfConfigured(for: directive.behaviourID, at: now)
        return pushedFrame
    }

    /// Resolves the interruption stack after an interactive/expressive episode ends, restoring or re-evaluating cleanly.
    @discardableResult
    public mutating func endInterruption(
        at now: Date,
        allowResume: Bool = true
    ) -> InterruptionPopOutcome {
        let outcome = interruptionStack.popOutcome(
            at: now,
            maxAge: configuration.hysteresis.interruptionResumeMaxAge
        )
        lastPopOutcome = outcome

        switch outcome {
        case .resume(let frame) where allowResume:
            currentDirective = BehaviourDirective(
                behaviourID: frame.directive.behaviourID,
                priority: frame.directive.priority,
                targetPoint: frame.directive.targetPoint,
                intensity: frame.directive.intensity,
                interruptionPolicy: frame.directive.interruptionPolicy,
                issuedAt: now
            )
            // Restore entry timestamp so remaining min-dwell honors pre-interruption elapsed time.
            let fullDwell = configuration.feasibility.minDwell(for: frame.directive.behaviourID)
            let restoredElapsed = max(0.0, fullDwell - frame.remainingMinDwell)
            currentBehaviourEnteredAt = now.addingTimeInterval(-restoredElapsed)
            lastHysteresisResult = HysteresisTransitionResult(
                selectedBehaviour: frame.directive.behaviourID,
                didSwitch: true,
                reason: .resumedFromInterruptionStack,
                currentScore: 1.0,
                bestCandidateScore: 1.0
            )
        case .reevaluate, .resume, .expired, .empty:
            currentDirective = BehaviourDirective(
                behaviourID: .idle,
                priority: .autonomousIdle,
                issuedAt: now
            )
            currentBehaviourEnteredAt = now
            if case .reevaluate = outcome {
                lastHysteresisResult = HysteresisTransitionResult(
                    selectedBehaviour: .idle,
                    didSwitch: true,
                    reason: .reevaluatedAfterInterruption,
                    currentScore: 0.0,
                    bestCandidateScore: 0.0
                )
            }
        }

        return outcome
    }

    public mutating func recordCooldown(
        for behaviour: BehaviourID,
        at now: Date,
        duration: TimeInterval? = nil
    ) {
        let resolvedDuration = duration ?? configuration.feasibility.cooldown(for: behaviour)
        guard resolvedDuration > 0 else { return }
        let targetUntil = now.addingTimeInterval(resolvedDuration)
        if let existing = cooldownUntilByBehaviour[behaviour], existing > targetUntil {
            return
        }
        cooldownUntilByBehaviour[behaviour] = targetUntil
    }

    public func isCooldownActive(for behaviour: BehaviourID, at now: Date) -> Bool {
        guard let until = cooldownUntilByBehaviour[behaviour] else { return false }
        return until > now
    }

    public func remainingDwell(at now: Date) -> TimeInterval {
        let required = configuration.feasibility.minDwell(for: currentDirective.behaviourID)
        let elapsed = max(0.0, now.timeIntervalSince(currentBehaviourEnteredAt))
        return max(0.0, required - elapsed)
    }

    public mutating func clearInterruptions() {
        interruptionStack.clear()
        lastPopOutcome = nil
    }

    public mutating func updateConfiguration(_ newConfiguration: BehaviourArbitratorConfiguration) {
        configuration = newConfiguration
    }

    public mutating func updateInternalStateConfiguration(_ newInternalConfig: InternalStateConfiguration) {
        internalStateEngine.updateConfiguration(newInternalConfig)
    }

    public mutating func restoreInternalState(_ restoredState: InternalState) {
        internalStateEngine.restore(state: restoredState)
    }

    public mutating func reset(at now: Date) {
        interruptionStack.clear()
        cooldownUntilByBehaviour.removeAll()
        internalStateEngine.reset(at: now)
        lastFeasibilityResult = nil
        lastHysteresisResult = nil
        lastScoreBreakdown = nil
        lastPopOutcome = nil
        lastSafetyDecision = .unrestricted
        currentDirective = BehaviourDirective(
            behaviourID: .idle,
            priority: .autonomousIdle,
            issuedAt: now
        )
        currentBehaviourEnteredAt = now
    }

    private mutating func recordCooldownIfConfigured(for behaviour: BehaviourID, at now: Date) {
        let duration = configuration.feasibility.cooldown(for: behaviour)
        guard duration > 0 else { return }
        recordCooldown(for: behaviour, at: now, duration: duration)
    }
}
