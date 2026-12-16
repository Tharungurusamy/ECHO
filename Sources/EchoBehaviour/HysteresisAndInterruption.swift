import Foundation

/// Configuration bounds for Stage 4 hysteresis anti-flicker and interruption resume stack (`PHASE-D D2`).
public struct HysteresisConfiguration: Equatable, Sendable {
    /// Minimum score advantage required over `currentBehaviour` before switching autonomous states.
    public let switchThreshold: Double

    /// Maximum age after which an interrupted autonomous state decays instead of snapping back on resume.
    public let interruptionResumeMaxAge: TimeInterval

    /// Maximum number of saved interruption frames kept on the bounded stack.
    public let maxStackDepth: Int

    public init(
        switchThreshold: Double = 0.15,
        interruptionResumeMaxAge: TimeInterval = 45.0,
        maxStackDepth: Int = 4
    ) {
        self.switchThreshold = switchThreshold.isFinite ? min(max(0.0, switchThreshold), 1.0) : 0.15
        self.interruptionResumeMaxAge = interruptionResumeMaxAge.isFinite
            ? min(max(1.0, interruptionResumeMaxAge), 600.0)
            : 45.0
        self.maxStackDepth = min(max(1, maxStackDepth), 16)
    }
}

/// Classification describing how an interrupted behaviour should be handled once the interrupting event finishes.
public enum ResumeEligibility: String, Equatable, Sendable {
    /// Directly resumable sustained posture or autonomous state (e.g., `.sit`, `.sleep`) if still valid.
    case resumable
    /// Transient goal-directed state (e.g., `.wander`) that should cleanly re-evaluate rather than snap blindly.
    case reevaluate
    /// Frame exceeded `interruptionResumeMaxAge` or was superseded; discard cleanly toward `.idle`.
    case expired
}

/// Lightweight frame recording an autonomous behaviour displaced by a higher-priority interruption (`greet`, `listen`, `talk`, `drag`).
public struct InterruptionFrame: Equatable, Sendable {
    public let directive: BehaviourDirective
    public let interruptedAt: Date
    public let remainingMinDwell: TimeInterval
    public let resumeEligibility: ResumeEligibility

    public init(
        directive: BehaviourDirective,
        interruptedAt: Date,
        remainingMinDwell: TimeInterval = 0.0,
        resumeEligibility: ResumeEligibility
    ) {
        self.directive = directive
        self.interruptedAt = interruptedAt
        self.remainingMinDwell = remainingMinDwell.isFinite ? max(0.0, remainingMinDwell) : 0.0
        self.resumeEligibility = resumeEligibility
    }
}

/// Result returned when resolving the interruption stack after an interactive/expressive episode ends.
public enum InterruptionPopOutcome: Equatable, Sendable {
    case empty
    case resume(InterruptionFrame)
    case reevaluate(InterruptionFrame)
    case expired(InterruptionFrame)
}

/// Bounded LIFO stack storing interrupted autonomous states (`PHASE-D D2`).
public struct InterruptionResumeStack: Equatable, Sendable {
    public private(set) var frames: [InterruptionFrame] = []

    public init(frames: [InterruptionFrame] = []) {
        self.frames = frames
    }

    public var isEmpty: Bool { frames.isEmpty }
    public var count: Int { frames.count }
    public var topFrame: InterruptionFrame? { frames.last }

    /// Records a displaced autonomous directive, coalescing consecutive identical behaviours and enforcing `maxDepth`.
    public mutating func push(_ frame: InterruptionFrame, maxDepth: Int = 4) {
        let clampedDepth = min(max(1, maxDepth), 16)
        if let last = frames.last, last.directive.behaviourID == frame.directive.behaviourID {
            frames[frames.count - 1] = frame
            return
        }
        frames.append(frame)
        if frames.count > clampedDepth {
            frames.removeFirst(frames.count - clampedDepth)
        }
    }

    /// Pops the top frame and evaluates whether it should resume, re-evaluate, or decay as expired.
    public mutating func popOutcome(at now: Date, maxAge: TimeInterval) -> InterruptionPopOutcome {
        guard let frame = frames.popLast() else {
            return .empty
        }
        let elapsed = max(0.0, now.timeIntervalSince(frame.interruptedAt))
        if elapsed > maxAge || frame.resumeEligibility == .expired {
            return .expired(
                InterruptionFrame(
                    directive: frame.directive,
                    interruptedAt: frame.interruptedAt,
                    remainingMinDwell: 0.0,
                    resumeEligibility: .expired
                )
            )
        }
        switch frame.resumeEligibility {
        case .resumable:
            return .resume(frame)
        case .reevaluate:
            return .reevaluate(frame)
        case .expired:
            return .expired(frame)
        }
    }

    public mutating func clear() {
        frames.removeAll()
    }
}

/// Reason emitted by Stage 4 `HysteresisValidator`.
public enum HysteresisDecisionReason: String, Equatable, Sendable {
    case heldCurrentDueToHysteresis
    case heldCurrentAsTopCandidate
    case switchedByScoreAdvantage
    case switchedCurrentUnfeasible
    case safetyOverride
    case resumedFromInterruptionStack
    case reevaluatedAfterInterruption
}

/// Output of Stage 4 hysteresis validation.
public struct HysteresisTransitionResult: Equatable, Sendable {
    public let selectedBehaviour: BehaviourID
    public let didSwitch: Bool
    public let reason: HysteresisDecisionReason
    public let currentScore: Double
    public let bestCandidateScore: Double
}

/// Pure deterministic Stage 4 hysteresis validator preventing state ping-pong under noisy score fluctuations (`EchoBehaviour`).
public enum HysteresisValidator {
    public static func selectBehaviour(
        currentBehaviour: BehaviourID,
        utilityScores: [BehaviourID: Double],
        feasibility: FeasibilityMaskResult,
        configuration: HysteresisConfiguration = HysteresisConfiguration()
    ) -> HysteresisTransitionResult {
        let sanitizedScores: [BehaviourID: Double] = utilityScores.mapValues { value in
            value.isFinite ? value : -Double.greatestFiniteMagnitude
        }

        let sortedAllowed = feasibility.allowedBehaviours.sorted { lhs, rhs in
            let lScore = sanitizedScores[lhs] ?? 0.0
            let rScore = sanitizedScores[rhs] ?? 0.0
            if lScore != rScore {
                return lScore > rScore
            }
            // Deterministic tie-breaker: prefer current behaviour first, then enum declaration/raw order.
            if lhs == currentBehaviour { return true }
            if rhs == currentBehaviour { return false }
            return lhs.rawValue < rhs.rawValue
        }

        let bestCandidate = sortedAllowed.first ?? .idle
        let bestScore = sanitizedScores[bestCandidate] ?? 0.0
        let currentScore = sanitizedScores[currentBehaviour] ?? 0.0

        guard feasibility.isAllowed(currentBehaviour) else {
            return HysteresisTransitionResult(
                selectedBehaviour: bestCandidate,
                didSwitch: bestCandidate != currentBehaviour,
                reason: .switchedCurrentUnfeasible,
                currentScore: currentScore,
                bestCandidateScore: bestScore
            )
        }

        if bestCandidate == currentBehaviour {
            return HysteresisTransitionResult(
                selectedBehaviour: currentBehaviour,
                didSwitch: false,
                reason: .heldCurrentAsTopCandidate,
                currentScore: currentScore,
                bestCandidateScore: currentScore
            )
        }

        let margin = bestScore - currentScore
        if margin > configuration.switchThreshold + 1e-9 {
            return HysteresisTransitionResult(
                selectedBehaviour: bestCandidate,
                didSwitch: true,
                reason: .switchedByScoreAdvantage,
                currentScore: currentScore,
                bestCandidateScore: bestScore
            )
        }

        return HysteresisTransitionResult(
            selectedBehaviour: currentBehaviour,
            didSwitch: false,
            reason: .heldCurrentDueToHysteresis,
            currentScore: currentScore,
            bestCandidateScore: bestScore
        )
    }
}
