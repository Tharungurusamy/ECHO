import Foundation

/// Privacy-safe coarse context & state snapshot passed to Stage 3 `UtilityScorer` and advisory providers (`PHASE-D D3`).
/// Contains zero raw keystrokes, bundle IDs, window titles, paths, or screen pixels.
public struct BehaviourScoreContextSnapshot: Equatable, Codable, Sendable {
    public let timestamp: Date
    public let contextCategoryName: String
    public let isFullscreen: Bool
    public let activityStateName: String
    public let awayDurationSeconds: TimeInterval
    public let typingInactivitySeconds: TimeInterval?
    public let isQuietModeEnabled: Bool
    public let isAutonomousMovementEnabled: Bool
    public let wanderProbabilityMultiplier: Double
    public let idleDurationMultiplier: Double
    public let ambientCueFrequencyMultiplier: Double
    public let allowsWanderingByPolicy: Bool
    public let allowsAmbientCuesByPolicy: Bool
    public let internalState: InternalState

    public init(
        timestamp: Date = Date(),
        contextCategoryName: String = "unknown",
        isFullscreen: Bool = false,
        activityStateName: String = "active",
        awayDurationSeconds: TimeInterval = 0.0,
        typingInactivitySeconds: TimeInterval? = nil,
        isQuietModeEnabled: Bool = false,
        isAutonomousMovementEnabled: Bool = true,
        wanderProbabilityMultiplier: Double = 1.0,
        idleDurationMultiplier: Double = 1.0,
        ambientCueFrequencyMultiplier: Double = 1.0,
        allowsWanderingByPolicy: Bool = true,
        allowsAmbientCuesByPolicy: Bool = true,
        internalState: InternalState = InternalState()
    ) {
        self.timestamp = timestamp
        self.contextCategoryName = contextCategoryName
        self.isFullscreen = isFullscreen
        self.activityStateName = activityStateName
        self.awayDurationSeconds = awayDurationSeconds.isFinite ? max(0.0, awayDurationSeconds) : 0.0
        if let typingInactivitySeconds, typingInactivitySeconds.isFinite {
            self.typingInactivitySeconds = max(0.0, typingInactivitySeconds)
        } else {
            self.typingInactivitySeconds = nil
        }
        self.isQuietModeEnabled = isQuietModeEnabled
        self.isAutonomousMovementEnabled = isAutonomousMovementEnabled
        self.wanderProbabilityMultiplier = wanderProbabilityMultiplier.isFinite ? max(0.0, wanderProbabilityMultiplier) : 1.0
        self.idleDurationMultiplier = idleDurationMultiplier.isFinite ? max(0.1, idleDurationMultiplier) : 1.0
        self.ambientCueFrequencyMultiplier = ambientCueFrequencyMultiplier.isFinite ? max(0.0, ambientCueFrequencyMultiplier) : 1.0
        self.allowsWanderingByPolicy = allowsWanderingByPolicy
        self.allowsAmbientCuesByPolicy = allowsAmbientCuesByPolicy
        self.internalState = internalState
    }
}

/// Optional advisory NN/model scoring provider (`PHASE-E` fills this; returns `nil` during pure-Swift `PHASE-D`).
public protocol BehaviourScoreProvider: Sendable {
    func scoreBehaviours(
        snapshot: BehaviourScoreContextSnapshot,
        candidates: [BehaviourID]
    ) -> [BehaviourID: Double]?
}

/// Default offline provider returning `nil` so Stage 3 operates deterministically without Python/NN dependencies.
public struct NullBehaviourScoreProvider: BehaviourScoreProvider {
    public init() {}

    public func scoreBehaviours(
        snapshot: BehaviourScoreContextSnapshot,
        candidates: [BehaviourID]
    ) -> [BehaviourID: Double]? {
        nil
    }
}

/// Weighting & clamping configuration for Stage 3 hybrid utility scoring (`PHASE-D D3`).
public struct UtilityScorerConfiguration: Equatable, Codable, Sendable {
    public let baseWeight: Double
    public let nnAdvisoryWeight: Double
    public let awaySleepDelay: TimeInterval
    public static let maxRapidLearningDelta: Double = 0.5

    public init(
        baseWeight: Double = 1.0,
        nnAdvisoryWeight: Double = 0.35,
        awaySleepDelay: TimeInterval = 30.0
    ) {
        self.baseWeight = baseWeight.isFinite ? min(max(0.0, baseWeight), 2.0) : 1.0
        self.nnAdvisoryWeight = nnAdvisoryWeight.isFinite ? min(max(0.0, nnAdvisoryWeight), 1.0) : 0.35
        self.awaySleepDelay = awaySleepDelay.isFinite ? min(max(1.0, awaySleepDelay), 600.0) : 30.0
    }
}

/// Explainable candidate score decomposition emitted by `UtilityScorer`.
public struct UtilityScoreBreakdown: Equatable, Sendable {
    public let baseRuleScores: [BehaviourID: Double]
    public let advisoryNNScores: [BehaviourID: Double]?
    public let learningDeltas: [BehaviourID: Double]
    public let finalScores: [BehaviourID: Double]
}

/// Pure deterministic Stage 3 hybrid utility scorer (`EchoBehaviour`).
/// `Score(b) = w_base * BaseRuleUtility(b) + w_nn * ValidatedNNScore(b) + clamp(RapidLearningDelta(b), -0.5, +0.5)`
public enum UtilityScorer {
    public static func score(
        candidates: [BehaviourID] = FeasibilityMask.defaultAutonomousCandidates,
        snapshot: BehaviourScoreContextSnapshot,
        scoreProvider: (any BehaviourScoreProvider)? = nil,
        learningDeltas: [BehaviourID: Double] = [:],
        personalityPriors: PersonalityBehaviourPriors = .neutral,
        configuration: UtilityScorerConfiguration = UtilityScorerConfiguration()
    ) -> UtilityScoreBreakdown {
        let state = snapshot.internalState
        let advisory = scoreProvider?.scoreBehaviours(snapshot: snapshot, candidates: candidates)

        var baseScores: [BehaviourID: Double] = [:]
        var clampedDeltas: [BehaviourID: Double] = [:]
        var finalScores: [BehaviourID: Double] = [:]

        let deltaBound = UtilityScorerConfiguration.maxRapidLearningDelta

        for candidate in candidates {
            let base = baseRuleUtility(
                for: candidate,
                snapshot: snapshot,
                internalState: state,
                awaySleepDelay: configuration.awaySleepDelay
            )
            baseScores[candidate] = base

            let rawNN = advisory?[candidate]
            let validNN: Double
            if let rawNN, rawNN.isFinite {
                validNN = BehaviourValueNormalizer.clampUnit(rawNN)
            } else {
                validNN = 0.0
            }

            let rawDelta = learningDeltas[candidate] ?? 0.0
            let clampedDelta = rawDelta.isFinite
                ? min(max(rawDelta, -deltaBound), deltaBound)
                : 0.0
            if clampedDelta != 0.0 {
                clampedDeltas[candidate] = clampedDelta
            }

            let priorBias = PersonalityBehaviourPriors.clampBias(
                personalityPriors.utilityBiases[candidate] ?? 0.0
            )
            let combined = (configuration.baseWeight * base)
                + (advisory != nil ? configuration.nnAdvisoryWeight * validNN : 0.0)
                + clampedDelta
                + priorBias
            finalScores[candidate] = min(max(combined, 0.0), 2.0)
        }

        return UtilityScoreBreakdown(
            baseRuleScores: baseScores,
            advisoryNNScores: advisory,
            learningDeltas: clampedDeltas,
            finalScores: finalScores
        )
    }

    public static func baseRuleUtility(
        for behaviour: BehaviourID,
        snapshot: BehaviourScoreContextSnapshot,
        internalState: InternalState,
        awaySleepDelay: TimeInterval = 30.0
    ) -> Double {
        let calmBias = min(max(snapshot.idleDurationMultiplier, 0.75), 1.60)
        let isFocusedWork = snapshot.isQuietModeEnabled
            || snapshot.isFullscreen
            || snapshot.contextCategoryName == "development"
            || snapshot.contextCategoryName == "communication"

        switch behaviour {
        case .idle:
            let tirednessBonus = (1.0 - internalState.energy) * 0.14
            let focusBonus = isFocusedWork ? 0.12 : 0.0
            return BehaviourValueNormalizer.clampUnit(0.42 + tirednessBonus + focusBonus)

        case .lookAround:
            guard snapshot.allowsAmbientCuesByPolicy else { return 0.0 }
            let raw = (0.18 + internalState.curiosity * 0.42 + internalState.engagement * 0.16)
                * min(max(snapshot.ambientCueFrequencyMultiplier, 0.4), 1.4)
            return BehaviourValueNormalizer.clampUnit(isFocusedWork ? raw * 0.70 : raw)

        case .wander:
            guard snapshot.isAutonomousMovementEnabled && snapshot.allowsWanderingByPolicy else {
                return 0.0
            }
            if snapshot.activityStateName == "away" || snapshot.activityStateName == "sleeping" || snapshot.activityStateName == "locked" {
                return 0.0
            }
            let raw = (0.12 + internalState.energy * 0.44 + internalState.engagement * 0.18)
                * min(max(snapshot.wanderProbabilityMultiplier, 0.0), 1.35)
            return BehaviourValueNormalizer.clampUnit(isFocusedWork ? raw * 0.55 : raw)

        case .sit:
            if snapshot.activityStateName == "away" || snapshot.activityStateName == "sleeping" || snapshot.activityStateName == "locked" {
                return 0.05
            }
            let restNeed = (1.0 - internalState.energy) * 0.45
            let raw = (0.18 + restNeed) * min(max(calmBias, 0.8), 1.35)
            return BehaviourValueNormalizer.clampUnit(raw)

        case .sleep:
            guard snapshot.activityStateName == "away", snapshot.awayDurationSeconds >= awaySleepDelay else {
                return 0.0
            }
            let overtime = min(1.0, (snapshot.awayDurationSeconds - awaySleepDelay) / 60.0)
            return BehaviourValueNormalizer.clampUnit(0.76 + overtime * 0.22 + (1.0 - internalState.energy) * 0.10)

        case .workFocus:
            return snapshot.isQuietModeEnabled ? 1.0 : 0.0

        case .greet, .listen, .think, .talk:
            return 0.0
        }
    }
}
