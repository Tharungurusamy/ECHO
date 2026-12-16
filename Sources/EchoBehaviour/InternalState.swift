import Foundation

/// Configuration bounds governing ECHO's 6-variable homeostatic `InternalState` (`PHASE-D D3` -> `PHASE-K K2`).
/// Explicit rule: `InternalState` is strictly a mechanical behaviour-modulation signal, never sentience or emotion.
public struct InternalStateConfiguration: Equatable, Sendable {
    public let baselineEnergy: Double
    public let baselineEngagement: Double
    public let baselineCuriosity: Double
    public let baselineFocus: Double
    public let baselinePlayfulness: Double
    public let baselineCalmness: Double
    public let halfLifeSeconds: TimeInterval
    public let wanderEnergyDrainPerMinute: Double
    public let sleepEnergyRecoveryPerMinute: Double
    public let sitEnergyRecoveryPerMinute: Double
    public let interactionEngagementBoost: Double
    public let interactionCuriosityBoost: Double
    public let cueCuriosityDelta: Double

    public init(
        baselineEnergy: Double = 0.70,
        baselineEngagement: Double = 0.50,
        baselineCuriosity: Double = 0.55,
        baselineFocus: Double = 0.60,
        baselinePlayfulness: Double = 0.50,
        baselineCalmness: Double = 0.55,
        halfLifeSeconds: TimeInterval = 180.0,
        wanderEnergyDrainPerMinute: Double = 0.08,
        sleepEnergyRecoveryPerMinute: Double = 0.20,
        sitEnergyRecoveryPerMinute: Double = 0.06,
        interactionEngagementBoost: Double = 0.16,
        interactionCuriosityBoost: Double = 0.08,
        cueCuriosityDelta: Double = -0.04
    ) {
        self.baselineEnergy = BehaviourValueNormalizer.clampUnit(baselineEnergy, fallback: 0.70)
        self.baselineEngagement = BehaviourValueNormalizer.clampUnit(baselineEngagement, fallback: 0.50)
        self.baselineCuriosity = BehaviourValueNormalizer.clampUnit(baselineCuriosity, fallback: 0.55)
        self.baselineFocus = BehaviourValueNormalizer.clampUnit(baselineFocus, fallback: 0.60)
        self.baselinePlayfulness = BehaviourValueNormalizer.clampUnit(baselinePlayfulness, fallback: 0.50)
        self.baselineCalmness = BehaviourValueNormalizer.clampUnit(baselineCalmness, fallback: 0.55)
        self.halfLifeSeconds = halfLifeSeconds.isFinite
            ? min(max(10.0, halfLifeSeconds), 3_600.0)
            : 180.0
        self.wanderEnergyDrainPerMinute = wanderEnergyDrainPerMinute.isFinite
            ? min(max(0.0, wanderEnergyDrainPerMinute), 1.0)
            : 0.08
        self.sleepEnergyRecoveryPerMinute = sleepEnergyRecoveryPerMinute.isFinite
            ? min(max(0.0, sleepEnergyRecoveryPerMinute), 1.0)
            : 0.20
        self.sitEnergyRecoveryPerMinute = sitEnergyRecoveryPerMinute.isFinite
            ? min(max(0.0, sitEnergyRecoveryPerMinute), 1.0)
            : 0.06
        self.interactionEngagementBoost = interactionEngagementBoost.isFinite
            ? min(max(0.0, interactionEngagementBoost), 0.5)
            : 0.16
        self.interactionCuriosityBoost = interactionCuriosityBoost.isFinite
            ? min(max(0.0, interactionCuriosityBoost), 0.5)
            : 0.08
        self.cueCuriosityDelta = cueCuriosityDelta.isFinite
            ? min(max(-0.5, cueCuriosityDelta), 0.5)
            : -0.04
    }

    /// Returns a copy with all 6 baseline drift targets aligned to `PersonalityBehaviourPriors` (`K2`).
    public func updatingBaselines(from priors: PersonalityBehaviourPriors) -> InternalStateConfiguration {
        InternalStateConfiguration(
            baselineEnergy: priors.baselineEnergy,
            baselineEngagement: priors.baselineEngagement,
            baselineCuriosity: priors.baselineCuriosity,
            baselineFocus: priors.baselineFocus,
            baselinePlayfulness: priors.baselinePlayfulness,
            baselineCalmness: priors.baselineCalmness,
            halfLifeSeconds: halfLifeSeconds,
            wanderEnergyDrainPerMinute: wanderEnergyDrainPerMinute,
            sleepEnergyRecoveryPerMinute: sleepEnergyRecoveryPerMinute,
            sitEnergyRecoveryPerMinute: sitEnergyRecoveryPerMinute,
            interactionEngagementBoost: interactionEngagementBoost,
            interactionCuriosityBoost: interactionCuriosityBoost,
            cueCuriosityDelta: cueCuriosityDelta
        )
    }
}

/// Bounded `[0.0, 1.0]` 6-variable mechanical behaviour-modulation state (`PHASE-K K2`).
public struct InternalState: Equatable, Codable, Sendable {
    public let energy: Double
    public let engagement: Double
    public let curiosity: Double
    public let focus: Double
    public let playfulness: Double
    public let calmness: Double
    public let updatedAt: Date

    enum CodingKeys: String, CodingKey {
        case energy
        case engagement
        case curiosity
        case focus
        case playfulness
        case calmness
        case updatedAt
    }

    public init(
        energy: Double = 0.70,
        engagement: Double = 0.50,
        curiosity: Double = 0.55,
        focus: Double = 0.60,
        playfulness: Double = 0.50,
        calmness: Double = 0.55,
        updatedAt: Date = Date()
    ) {
        self.energy = BehaviourValueNormalizer.clampUnit(energy, fallback: 0.70)
        self.engagement = BehaviourValueNormalizer.clampUnit(engagement, fallback: 0.50)
        self.curiosity = BehaviourValueNormalizer.clampUnit(curiosity, fallback: 0.55)
        self.focus = BehaviourValueNormalizer.clampUnit(focus, fallback: 0.60)
        self.playfulness = BehaviourValueNormalizer.clampUnit(playfulness, fallback: 0.50)
        self.calmness = BehaviourValueNormalizer.clampUnit(calmness, fallback: 0.55)
        self.updatedAt = updatedAt
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let energy = try container.decodeIfPresent(Double.self, forKey: .energy) ?? 0.70
        let engagement = try container.decodeIfPresent(Double.self, forKey: .engagement) ?? 0.50
        let curiosity = try container.decodeIfPresent(Double.self, forKey: .curiosity) ?? 0.55
        let focus = try container.decodeIfPresent(Double.self, forKey: .focus) ?? 0.60
        let playfulness = try container.decodeIfPresent(Double.self, forKey: .playfulness) ?? 0.50
        let calmness = try container.decodeIfPresent(Double.self, forKey: .calmness) ?? 0.55
        let updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
        self.init(
            energy: energy,
            engagement: engagement,
            curiosity: curiosity,
            focus: focus,
            playfulness: playfulness,
            calmness: calmness,
            updatedAt: updatedAt
        )
    }
}

/// Discrete desktop/behaviour stimuli that shift all 6 `InternalState` dimensions smoothly within `[0.0, 1.0]`.
public enum InternalStateStimulus: Equatable, Sendable {
    case userInteraction
    case wanderCompleted
    case wanderInterrupted
    case ambientCueTriggered
    case voiceSessionEnded
    case contextChanged(isFocusedContext: Bool)
}

/// Deterministic 6-variable homeostatic updater for ECHO's bounded `InternalState` (`EchoBehaviour`, `K2`).
public struct InternalStateEngine: Equatable, Sendable {
    public private(set) var configuration: InternalStateConfiguration
    public private(set) var state: InternalState

    public init(
        configuration: InternalStateConfiguration = InternalStateConfiguration(),
        initialState: InternalState? = nil,
        initialTime: Date = Date()
    ) {
        self.configuration = configuration
        self.state = initialState ?? InternalState(
            energy: configuration.baselineEnergy,
            engagement: configuration.baselineEngagement,
            curiosity: configuration.baselineCuriosity,
            focus: configuration.baselineFocus,
            playfulness: configuration.baselinePlayfulness,
            calmness: configuration.baselineCalmness,
            updatedAt: initialTime
        )
    }

    public mutating func updateConfiguration(_ newConfiguration: InternalStateConfiguration) {
        configuration = newConfiguration
    }

    public mutating func restore(state newState: InternalState) {
        state = newState
    }

    /// Applies pure homeostatic baseline drift across elapsed offline time on app relaunch (`K2`).
    @discardableResult
    public mutating func applyOfflineCatchUpDecay(to timestamp: Date) -> InternalState {
        let elapsed = max(0.0, timestamp.timeIntervalSince(state.updatedAt))
        guard elapsed > 0 else {
            return state
        }
        let retention = pow(0.5, elapsed / configuration.halfLifeSeconds)
        let drifted = Self.decayedTowardBaselines(
            state: state,
            configuration: configuration,
            retention: retention
        )
        // Extended away/offline intervals allow conservative energy restoration bounded cleanly at [0, 1].
        let offlineRestBonus = min(0.30, (elapsed / 3_600.0) * 0.12)
        state = InternalState(
            energy: min(1.0, max(drifted.energy, min(1.0, state.energy + offlineRestBonus))),
            engagement: drifted.engagement,
            curiosity: drifted.curiosity,
            focus: drifted.focus,
            playfulness: drifted.playfulness,
            calmness: drifted.calmness,
            updatedAt: timestamp
        )
        return state
    }

    /// Advances smooth homeostatic exponential decay and active-behaviour dynamics to `timestamp`.
    @discardableResult
    public mutating func advance(to timestamp: Date, activeBehaviour: BehaviourID) -> InternalState {
        let elapsed = max(0.0, timestamp.timeIntervalSince(state.updatedAt))
        guard elapsed > 0 else {
            return state
        }

        let retention = pow(0.5, elapsed / configuration.halfLifeSeconds)
        var (
            nextEnergy,
            nextEngagement,
            nextCuriosity,
            nextFocus,
            nextPlayfulness,
            nextCalmness
        ) = Self.decayedTowardBaselines(
            state: state,
            configuration: configuration,
            retention: retention
        )

        let elapsedMinutes = elapsed / 60.0
        switch activeBehaviour {
        case .wander:
            nextEnergy -= configuration.wanderEnergyDrainPerMinute * elapsedMinutes
            nextCuriosity += 0.03 * elapsedMinutes
            nextPlayfulness += 0.04 * elapsedMinutes
            nextFocus -= 0.02 * elapsedMinutes
        case .sleep:
            nextEnergy += configuration.sleepEnergyRecoveryPerMinute * elapsedMinutes
            nextEngagement -= 0.06 * elapsedMinutes
            nextCalmness += 0.04 * elapsedMinutes
            nextPlayfulness -= 0.03 * elapsedMinutes
        case .sit:
            nextEnergy += configuration.sitEnergyRecoveryPerMinute * elapsedMinutes
            nextCalmness += 0.03 * elapsedMinutes
        case .workFocus:
            nextEngagement -= 0.04 * elapsedMinutes
            nextCuriosity -= 0.03 * elapsedMinutes
            nextFocus += 0.06 * elapsedMinutes
            nextCalmness += 0.03 * elapsedMinutes
            nextPlayfulness -= 0.04 * elapsedMinutes
        case .listen, .think, .talk, .greet:
            nextEngagement += 0.05 * elapsedMinutes
            nextFocus += 0.04 * elapsedMinutes
            nextEnergy -= 0.02 * elapsedMinutes
        case .idle:
            // Long idle gently raises curiosity toward cap without exceeding baseline + headroom.
            let idleCuriosityCap = min(0.88, max(configuration.baselineCuriosity, 0.78))
            let curiosityIncrement = min(0.02 * elapsedMinutes, max(0.0, idleCuriosityCap - nextCuriosity))
            nextCuriosity += curiosityIncrement
        case .lookAround:
            nextCalmness += 0.01 * elapsedMinutes
        }

        state = InternalState(
            energy: nextEnergy,
            engagement: nextEngagement,
            curiosity: nextCuriosity,
            focus: nextFocus,
            playfulness: nextPlayfulness,
            calmness: nextCalmness,
            updatedAt: timestamp
        )
        return state
    }

    /// Applies an instantaneous bounded stimulus delta after decaying smoothly to `timestamp`.
    @discardableResult
    public mutating func applyStimulus(
        _ stimulus: InternalStateStimulus,
        at timestamp: Date,
        activeBehaviour: BehaviourID
    ) -> InternalState {
        _ = advance(to: timestamp, activeBehaviour: activeBehaviour)

        var energy = state.energy
        var engagement = state.engagement
        var curiosity = state.curiosity
        var focus = state.focus
        var playfulness = state.playfulness
        var calmness = state.calmness

        switch stimulus {
        case .userInteraction:
            engagement += configuration.interactionEngagementBoost
            curiosity += configuration.interactionCuriosityBoost
            playfulness += 0.04
            energy -= 0.01
        case .wanderCompleted:
            energy -= min(0.05, configuration.wanderEnergyDrainPerMinute * 0.5)
            curiosity -= 0.03
        case .wanderInterrupted:
            engagement += 0.06
            focus += 0.04
        case .ambientCueTriggered:
            curiosity += configuration.cueCuriosityDelta
        case .voiceSessionEnded:
            engagement += 0.10
            focus += 0.05
            energy -= 0.02
        case .contextChanged(let isFocusedContext):
            if isFocusedContext {
                engagement -= 0.06
                curiosity -= 0.04
                focus += 0.08
                calmness += 0.04
                playfulness -= 0.05
            } else {
                curiosity += 0.04
                focus -= 0.04
                playfulness += 0.03
            }
        }

        state = InternalState(
            energy: energy,
            engagement: engagement,
            curiosity: curiosity,
            focus: focus,
            playfulness: playfulness,
            calmness: calmness,
            updatedAt: timestamp
        )
        return state
    }

    public mutating func reset(at timestamp: Date) {
        state = InternalState(
            energy: configuration.baselineEnergy,
            engagement: configuration.baselineEngagement,
            curiosity: configuration.baselineCuriosity,
            focus: configuration.baselineFocus,
            playfulness: configuration.baselinePlayfulness,
            calmness: configuration.baselineCalmness,
            updatedAt: timestamp
        )
    }

    private static func decayedTowardBaselines(
        state: InternalState,
        configuration: InternalStateConfiguration,
        retention: Double
    ) -> (energy: Double, engagement: Double, curiosity: Double, focus: Double, playfulness: Double, calmness: Double) {
        (
            configuration.baselineEnergy + (state.energy - configuration.baselineEnergy) * retention,
            configuration.baselineEngagement + (state.engagement - configuration.baselineEngagement) * retention,
            configuration.baselineCuriosity + (state.curiosity - configuration.baselineCuriosity) * retention,
            configuration.baselineFocus + (state.focus - configuration.baselineFocus) * retention,
            configuration.baselinePlayfulness + (state.playfulness - configuration.baselinePlayfulness) * retention,
            configuration.baselineCalmness + (state.calmness - configuration.baselineCalmness) * retention
        )
    }
}
