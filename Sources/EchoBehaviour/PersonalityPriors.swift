import Foundation

/// Bounded personality priors & homeostatic baselines synced from Python `PersonalityEngine` (`PHASE-K K1`).
///
/// Utility biases are strictly clamped into `[-0.25, +0.25]` so Stage 1 `HardSafetyGate`,
/// Stage 2 `FeasibilityMask`, and `PHASE-J` `[-0.5, +0.5]` Rapid Learning deltas remain authoritative.
public struct PersonalityBehaviourPriors: Equatable, Codable, Sendable {
    public static let maxUtilityBias: Double = 0.25

    public let wanderUtilityBias: Double
    public let lookAroundUtilityBias: Double
    public let sitUtilityBias: Double
    public let wanderMultiplier: Double
    public let ambientCueMultiplier: Double
    public let sitMultiplier: Double
    public let baselineEnergy: Double
    public let baselineEngagement: Double
    public let baselineCuriosity: Double
    public let baselineFocus: Double
    public let baselinePlayfulness: Double
    public let baselineCalmness: Double

    public static let neutral = PersonalityBehaviourPriors()

    public init(
        wanderUtilityBias: Double = 0.0,
        lookAroundUtilityBias: Double = 0.0,
        sitUtilityBias: Double = 0.0,
        wanderMultiplier: Double = 1.0,
        ambientCueMultiplier: Double = 1.0,
        sitMultiplier: Double = 1.0,
        baselineEnergy: Double = 0.70,
        baselineEngagement: Double = 0.50,
        baselineCuriosity: Double = 0.55,
        baselineFocus: Double = 0.60,
        baselinePlayfulness: Double = 0.50,
        baselineCalmness: Double = 0.55
    ) {
        self.wanderUtilityBias = Self.clampBias(wanderUtilityBias)
        self.lookAroundUtilityBias = Self.clampBias(lookAroundUtilityBias)
        self.sitUtilityBias = Self.clampBias(sitUtilityBias)
        self.wanderMultiplier = Self.clampMultiplier(wanderMultiplier)
        self.ambientCueMultiplier = Self.clampMultiplier(ambientCueMultiplier)
        self.sitMultiplier = Self.clampMultiplier(sitMultiplier)
        self.baselineEnergy = BehaviourValueNormalizer.clampUnit(baselineEnergy, fallback: 0.70)
        self.baselineEngagement = BehaviourValueNormalizer.clampUnit(baselineEngagement, fallback: 0.50)
        self.baselineCuriosity = BehaviourValueNormalizer.clampUnit(baselineCuriosity, fallback: 0.55)
        self.baselineFocus = BehaviourValueNormalizer.clampUnit(baselineFocus, fallback: 0.60)
        self.baselinePlayfulness = BehaviourValueNormalizer.clampUnit(baselinePlayfulness, fallback: 0.50)
        self.baselineCalmness = BehaviourValueNormalizer.clampUnit(baselineCalmness, fallback: 0.55)
    }

    public var utilityBiases: [BehaviourID: Double] {
        var result: [BehaviourID: Double] = [:]
        if wanderUtilityBias != 0.0 {
            result[.wander] = wanderUtilityBias
        }
        if lookAroundUtilityBias != 0.0 {
            result[.lookAround] = lookAroundUtilityBias
        }
        if sitUtilityBias != 0.0 {
            result[.sit] = sitUtilityBias
        }
        return result
    }

    public static func clampBias(_ value: Double) -> Double {
        guard value.isFinite else { return 0.0 }
        return min(max(value, -maxUtilityBias), maxUtilityBias)
    }

    public static func clampMultiplier(_ value: Double) -> Double {
        guard value.isFinite else { return 1.0 }
        return min(max(value, 0.5), 1.5)
    }
}
