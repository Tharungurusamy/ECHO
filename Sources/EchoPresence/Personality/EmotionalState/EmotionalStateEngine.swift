import Foundation

/// Gradually evolving, bounded emotional simulation engine anchored to a `PersonalityProfile`'s baseline.
/// Performs no per-frame polling or background timers; decays smoothly upon discrete evaluations/stimuli.
public final class EmotionalStateEngine: @unchecked Sendable {
    public private(set) var configuration: PersonalityConfiguration
    public private(set) var profile: PersonalityProfile
    public private(set) var state: EmotionalState
    public private(set) var baseline: EmotionalState

    private let nowProvider: @Sendable () -> Date
    private var lastUpdateTimestamp: Date
    private var lastInteractionStimulusTimestamp: Date?

    public init(
        profile: PersonalityProfile = .balanced,
        configuration: PersonalityConfiguration = PersonalityConfiguration(),
        initialState: EmotionalState? = nil,
        nowProvider: @escaping @Sendable () -> Date = Date.init
    ) {
        self.profile = profile
        self.configuration = configuration
        self.nowProvider = nowProvider
        let computedBaseline = Self.baseline(for: profile.traits)
        self.baseline = computedBaseline
        self.state = initialState ?? computedBaseline
        self.lastUpdateTimestamp = nowProvider()
    }

    /// Updates the active `PersonalityProfile` smoothly by adjusting the homeostatic baseline without abrupt spikes.
    public func updateProfile(_ newProfile: PersonalityProfile) {
        advanceDecay()
        profile = newProfile
        baseline = Self.baseline(for: newProfile.traits)
    }

    public func updateConfiguration(_ newConfiguration: PersonalityConfiguration) {
        advanceDecay()
        configuration = newConfiguration
    }

    /// Applies smooth exponential half-life decay toward `baseline` without oscillation.
    @discardableResult
    public func advanceDecay(to timestamp: Date? = nil) -> EmotionalState {
        let now = timestamp ?? nowProvider()
        let elapsed = max(0.0, now.timeIntervalSince(lastUpdateTimestamp))
        lastUpdateTimestamp = now

        guard elapsed > 0 else {
            return state
        }

        let retention = pow(0.5, elapsed / configuration.emotionHalfLifeSeconds)
        state = EmotionalState(
            valence: baseline.valence + (state.valence - baseline.valence) * retention,
            energy: baseline.energy + (state.energy - baseline.energy) * retention,
            calmness: baseline.calmness + (state.calmness - baseline.calmness) * retention,
            engagement: baseline.engagement + (state.engagement - baseline.engagement) * retention
        )
        return state
    }

    /// Processes a coarse, bounded stimulus with spam damping so repeated interactions never accumulate wildly.
    @discardableResult
    public func apply(stimulus: EmotionalStimulus, at timestamp: Date? = nil) -> EmotionalState {
        let now = timestamp ?? nowProvider()
        _ = advanceDecay(to: now)

        guard configuration.isEnabled, configuration.stimulusSensitivity > 0 else {
            return state
        }

        var interactionDamping = 1.0
        if isRateLimitedInteractionStimulus(stimulus) {
            if let last = lastInteractionStimulusTimestamp {
                let delta = max(0.0, now.timeIntervalSince(last))
                if delta < configuration.minimumStimulusInterval {
                    // Diminish impact smoothly on rapid repeated clicks/hovers rather than accumulating.
                    interactionDamping = max(0.15, delta / configuration.minimumStimulusInterval) * 0.35
                }
            }
            lastInteractionStimulusTimestamp = now
        }

        let gain = configuration.stimulusSensitivity * interactionDamping
        let socialGain = 0.70 + (profile.traits.sociability * 0.50)
        let expressivenessGain = 0.75 + (profile.traits.expressiveness * 0.45)

        var dValence = 0.0
        var dEnergy = 0.0
        var dCalmness = 0.0
        var dEngagement = 0.0

        switch stimulus {
        case .hovered(let isHovering):
            if isHovering {
                dValence = 0.04 * gain * socialGain
                dEngagement = 0.14 * gain * socialGain
                dCalmness = -0.04 * gain
            } else {
                dEngagement = -0.06 * gain
                dCalmness = 0.03 * gain
            }

        case .tapped:
            dValence = 0.10 * gain * expressivenessGain
            dEnergy = 0.07 * gain
            dCalmness = -0.08 * gain
            dEngagement = 0.16 * gain * socialGain

        case .dragStarted:
            dValence = -0.03 * gain * (1.1 - profile.traits.calmness * 0.5)
            dEnergy = 0.04 * gain
            dCalmness = -0.10 * gain
            dEngagement = 0.10 * gain

        case .dragReleased:
            dValence = 0.03 * gain
            dCalmness = 0.06 * gain

        case .autonomousWanderInterrupted:
            dValence = -0.04 * gain * (1.0 - profile.traits.calmness * 0.4)
            dCalmness = -0.05 * gain
            dEngagement = 0.08 * gain

        case .autonomousWanderCompleted:
            dValence = 0.03 * gain
            dEnergy = -0.04 * gain
            dCalmness = 0.04 * gain

        case .activityChanged(let activityState):
            switch activityState {
            case .active:
                dEngagement = -0.03 * configuration.stimulusSensitivity
                dCalmness = 0.04 * configuration.stimulusSensitivity
            case .idle:
                dEnergy = 0.03 * configuration.stimulusSensitivity
                dCalmness = 0.03 * configuration.stimulusSensitivity
            case .away:
                dEnergy = -0.06 * configuration.stimulusSensitivity
                dCalmness = 0.10 * configuration.stimulusSensitivity
                dEngagement = -0.10 * configuration.stimulusSensitivity
            case .locked, .sleeping:
                dEnergy = 0.05 * configuration.stimulusSensitivity
                dCalmness = 0.15 * configuration.stimulusSensitivity
                dEngagement = -0.15 * configuration.stimulusSensitivity
            case .unknown:
                break
            }

        case .contextChanged(let category):
            switch category {
            case .development, .productivity:
                dCalmness = 0.06 * configuration.stimulusSensitivity
                dEngagement = -0.03 * configuration.stimulusSensitivity
            case .communication:
                dCalmness = 0.08 * configuration.stimulusSensitivity
                dEngagement = -0.05 * configuration.stimulusSensitivity
            case .creative:
                dCalmness = 0.05 * configuration.stimulusSensitivity
            case .media:
                dValence = 0.04 * configuration.stimulusSensitivity
                dCalmness = 0.02 * configuration.stimulusSensitivity
            case .browser, .other, .unknown:
                break
            }
        }

        // Clamp single-step shifts strictly so state evolves gradually without sudden spikes.
        let clampedValence = clampDelta(dValence, limit: 0.18)
        let clampedEnergy = clampDelta(dEnergy, limit: 0.15)
        let clampedCalmness = clampDelta(dCalmness, limit: 0.15)
        let clampedEngagement = clampDelta(dEngagement, limit: 0.20)

        state = EmotionalState(
            valence: state.valence + clampedValence,
            energy: state.energy + clampedEnergy,
            calmness: state.calmness + clampedCalmness,
            engagement: state.engagement + clampedEngagement
        )
        return state
    }

    public static func baseline(for traits: PersonalityTraits) -> EmotionalState {
        EmotionalState(
            valence: 0.05 + (traits.playfulness * 0.20) + (traits.calmness * 0.10),
            energy: 0.30 + (traits.activityTendency * 0.35) + (traits.playfulness * 0.15),
            calmness: 0.25 + (traits.calmness * 0.60) - (traits.playfulness * 0.10),
            engagement: 0.25 + (traits.sociability * 0.35) + (traits.curiosity * 0.15)
        )
    }

    private func isRateLimitedInteractionStimulus(_ stimulus: EmotionalStimulus) -> Bool {
        switch stimulus {
        case .hovered, .tapped, .dragStarted, .dragReleased, .autonomousWanderInterrupted:
            return true
        case .autonomousWanderCompleted, .activityChanged, .contextChanged:
            return false
        }
    }

    private func clampDelta(_ delta: Double, limit: Double) -> Double {
        min(max(delta, -limit), limit)
    }
}
