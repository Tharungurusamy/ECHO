import CoreGraphics
import Foundation

/// Bounded behavioral adjustments derived from ECHO's personality profile and emotional state.
public struct PersonalityBehaviorAdjustment: Sendable, Equatable {
    public let wanderProbabilityMultiplier: Double
    public let idleDurationMultiplier: Double
    public let settlingDurationMultiplier: Double
    public let ambientCueFrequencyMultiplier: Double
    public let reactionIntensity: CGFloat
    public let observesBeforeWanderProbability: Double

    public static let neutral = PersonalityBehaviorAdjustment(
        wanderProbabilityMultiplier: 1.0,
        idleDurationMultiplier: 1.0,
        settlingDurationMultiplier: 1.0,
        ambientCueFrequencyMultiplier: 1.0,
        reactionIntensity: 1.0,
        observesBeforeWanderProbability: 0.0
    )

    public init(
        wanderProbabilityMultiplier: Double = 1.0,
        idleDurationMultiplier: Double = 1.0,
        settlingDurationMultiplier: Double = 1.0,
        ambientCueFrequencyMultiplier: Double = 1.0,
        reactionIntensity: CGFloat = 1.0,
        observesBeforeWanderProbability: Double = 0.0
    ) {
        self.wanderProbabilityMultiplier = Self.clamp(wanderProbabilityMultiplier, min: 0.60, max: 1.35, fallback: 1.0)
        self.idleDurationMultiplier = Self.clamp(idleDurationMultiplier, min: 0.75, max: 1.45, fallback: 1.0)
        self.settlingDurationMultiplier = Self.clamp(settlingDurationMultiplier, min: 0.80, max: 1.50, fallback: 1.0)
        self.ambientCueFrequencyMultiplier = Self.clamp(ambientCueFrequencyMultiplier, min: 0.60, max: 1.40, fallback: 1.0)
        self.reactionIntensity = CGFloat(Self.clamp(Double(reactionIntensity), min: 0.70, max: 1.30, fallback: 1.0))
        self.observesBeforeWanderProbability = Self.clamp(observesBeforeWanderProbability, min: 0.0, max: 0.35, fallback: 0.0)
    }

    private static func clamp(_ value: Double, min lower: Double, max upper: Double, fallback: Double) -> Double {
        guard value.isFinite else { return fallback }
        return Swift.min(Swift.max(value, lower), upper)
    }
}

/// Pure policy translator converting `PersonalityProfile` and `EmotionalState` into subtle, bounded adjustments.
public struct PersonalityBehaviorPolicy: Sendable, Equatable {
    public static let `default` = PersonalityBehaviorPolicy()

    public init() {}

    /// Evaluates subtle adjustments centered cleanly on the Balanced baseline (`1.0` when neutral & balanced).
    public func evaluate(
        profile: PersonalityProfile,
        emotionalState: EmotionalState,
        configuration: PersonalityConfiguration
    ) -> PersonalityBehaviorAdjustment {
        guard configuration.isEnabled, configuration.maxModulationStrength > 0 else {
            return .neutral
        }

        let strength = configuration.maxModulationStrength
        let traits = profile.traits
        let balancedTraits = PersonalityTraits.balanced
        let balancedEmotion = EmotionalStateEngine.baseline(for: balancedTraits)

        let dPlayfulness = traits.playfulness - balancedTraits.playfulness
        let dCuriosity = traits.curiosity - balancedTraits.curiosity
        let dCalmness = traits.calmness - balancedTraits.calmness
        let dActivity = traits.activityTendency - balancedTraits.activityTendency
        let dExpressiveness = traits.expressiveness - balancedTraits.expressiveness
        let dSociability = traits.sociability - balancedTraits.sociability

        let dValence = emotionalState.valence - balancedEmotion.valence
        let dEnergy = emotionalState.energy - balancedEmotion.energy
        let dEmoCalmness = emotionalState.calmness - balancedEmotion.calmness
        let dEngagement = emotionalState.engagement - balancedEmotion.engagement

        let rawWanderDelta = (dActivity * 0.45) + (dPlayfulness * 0.25) - (dCalmness * 0.25)
            + (dEnergy * 0.30) + (dValence * 0.10) - (dEmoCalmness * 0.15)
        let rawIdleDelta = (dCalmness * 0.45) - (dActivity * 0.30) - (dPlayfulness * 0.15)
            + (dEmoCalmness * 0.25) - (dEnergy * 0.20)
        let rawSettlingDelta = (dCalmness * 0.55) - (dPlayfulness * 0.20) + (dEmoCalmness * 0.25)
        let rawAmbientDelta = (dCuriosity * 0.35) + (dPlayfulness * 0.25) - (dCalmness * 0.20)
            + (dEngagement * 0.25) + (dEnergy * 0.15)
        let rawIntensityDelta = (dExpressiveness * 0.35) + (dPlayfulness * 0.25) + (dSociability * 0.10)
            + (dValence * 0.20) + (dEnergy * 0.15) - (dEmoCalmness * 0.15)

        let observeBias = max(0.0, (dCuriosity * 0.45) + (dEngagement * 0.20)) * strength

        return PersonalityBehaviorAdjustment(
            wanderProbabilityMultiplier: 1.0 + rawWanderDelta * strength,
            idleDurationMultiplier: 1.0 + rawIdleDelta * strength,
            settlingDurationMultiplier: 1.0 + rawSettlingDelta * strength,
            ambientCueFrequencyMultiplier: 1.0 + rawAmbientDelta * strength,
            reactionIntensity: CGFloat(1.0 + rawIntensityDelta * strength),
            observesBeforeWanderProbability: observeBias
        )
    }
}
