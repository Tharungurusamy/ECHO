import Foundation

/// Normalized `0.0...1.0` core traits defining ECHO's behavioral identity.
public struct PersonalityTraits: Sendable, Equatable {
    public let playfulness: Double
    public let curiosity: Double
    public let calmness: Double
    public let sociability: Double
    public let activityTendency: Double
    public let expressiveness: Double
    public let independence: Double

    public static let balanced = PersonalityTraits()

    public init(
        playfulness: Double = 0.50,
        curiosity: Double = 0.55,
        calmness: Double = 0.55,
        sociability: Double = 0.50,
        activityTendency: Double = 0.45,
        expressiveness: Double = 0.55,
        independence: Double = 0.50
    ) {
        self.playfulness = Self.clampUnit(playfulness, fallback: 0.50)
        self.curiosity = Self.clampUnit(curiosity, fallback: 0.55)
        self.calmness = Self.clampUnit(calmness, fallback: 0.55)
        self.sociability = Self.clampUnit(sociability, fallback: 0.50)
        self.activityTendency = Self.clampUnit(activityTendency, fallback: 0.45)
        self.expressiveness = Self.clampUnit(expressiveness, fallback: 0.55)
        self.independence = Self.clampUnit(independence, fallback: 0.50)
    }

    private static func clampUnit(_ value: Double, fallback: Double) -> Double {
        guard value.isFinite else { return fallback }
        return min(max(value, 0.0), 1.0)
    }
}

/// Built-in personality preset configurations using a single unified trait model.
public enum PersonalityPreset: String, Sendable, Equatable, CaseIterable {
    case balanced
    case calm
    case playful
    case curious

    public var profile: PersonalityProfile {
        switch self {
        case .balanced:
            return PersonalityProfile(
                name: "Balanced",
                preset: .balanced,
                traits: PersonalityTraits(
                    playfulness: 0.50,
                    curiosity: 0.55,
                    calmness: 0.55,
                    sociability: 0.50,
                    activityTendency: 0.45,
                    expressiveness: 0.55,
                    independence: 0.50
                )
            )
        case .calm:
            return PersonalityProfile(
                name: "Calm",
                preset: .calm,
                traits: PersonalityTraits(
                    playfulness: 0.25,
                    curiosity: 0.35,
                    calmness: 0.85,
                    sociability: 0.40,
                    activityTendency: 0.25,
                    expressiveness: 0.35,
                    independence: 0.65
                )
            )
        case .playful:
            return PersonalityProfile(
                name: "Playful",
                preset: .playful,
                traits: PersonalityTraits(
                    playfulness: 0.85,
                    curiosity: 0.65,
                    calmness: 0.35,
                    sociability: 0.80,
                    activityTendency: 0.75,
                    expressiveness: 0.85,
                    independence: 0.35
                )
            )
        case .curious:
            return PersonalityProfile(
                name: "Curious",
                preset: .curious,
                traits: PersonalityTraits(
                    playfulness: 0.55,
                    curiosity: 0.90,
                    calmness: 0.50,
                    sociability: 0.65,
                    activityTendency: 0.60,
                    expressiveness: 0.65,
                    independence: 0.45
                )
            )
        }
    }
}

/// Named, validated personality profile combining traits and preset identity.
public struct PersonalityProfile: Sendable, Equatable {
    public let name: String
    public let preset: PersonalityPreset?
    public let traits: PersonalityTraits

    public static let balanced = PersonalityPreset.balanced.profile

    public init(
        name: String = "Balanced",
        preset: PersonalityPreset? = nil,
        traits: PersonalityTraits = PersonalityTraits()
    ) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.name = trimmed.isEmpty ? "Custom" : trimmed
        self.preset = preset
        self.traits = traits
    }
}

/// Bounded tuning for how personality baselines, emotional decay, and behavioral modulation operate.
public struct PersonalityConfiguration: Sendable, Equatable {
    public let isEnabled: Bool
    public let emotionHalfLifeSeconds: TimeInterval
    public let stimulusSensitivity: Double
    public let minimumStimulusInterval: TimeInterval
    public let maxModulationStrength: Double

    public init(
        isEnabled: Bool = true,
        emotionHalfLifeSeconds: TimeInterval = 90.0,
        stimulusSensitivity: Double = 0.55,
        minimumStimulusInterval: TimeInterval = 0.75,
        maxModulationStrength: Double = 1.0
    ) {
        self.isEnabled = isEnabled
        self.emotionHalfLifeSeconds = emotionHalfLifeSeconds.isFinite
            ? min(max(10.0, emotionHalfLifeSeconds), 3_600.0)
            : 90.0
        self.stimulusSensitivity = stimulusSensitivity.isFinite
            ? min(max(0.0, stimulusSensitivity), 1.0)
            : 0.55
        self.minimumStimulusInterval = minimumStimulusInterval.isFinite
            ? min(max(0.1, minimumStimulusInterval), 30.0)
            : 0.75
        self.maxModulationStrength = maxModulationStrength.isFinite
            ? min(max(0.0, maxModulationStrength), 1.0)
            : 1.0
    }
}
