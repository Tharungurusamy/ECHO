import Foundation

/// Minimal, bounded 4-dimension computational emotional state model.
/// Represents non-sentient internal state variables solely for subtle behavioral variation.
public struct EmotionalState: Sendable, Equatable {
    /// Hedonic valence from negative (-1.0) to positive (+1.0).
    public let valence: Double
    /// Simulated energy reservoir (0.0 low ... 1.0 high).
    public let energy: Double
    /// Simulated composure (0.0 excited/restless ... 1.0 calm).
    public let calmness: Double
    /// Simulated social engagement (0.0 detached ... 1.0 attentive).
    public let engagement: Double

    public static let neutral = EmotionalState(
        valence: 0.15,
        energy: 0.55,
        calmness: 0.60,
        engagement: 0.45
    )

    public init(
        valence: Double = 0.15,
        energy: Double = 0.55,
        calmness: Double = 0.60,
        engagement: Double = 0.45
    ) {
        self.valence = Self.clamp(valence, min: -1.0, max: 1.0, fallback: 0.15)
        self.energy = Self.clamp(energy, min: 0.0, max: 1.0, fallback: 0.55)
        self.calmness = Self.clamp(calmness, min: 0.0, max: 1.0, fallback: 0.60)
        self.engagement = Self.clamp(engagement, min: 0.0, max: 1.0, fallback: 0.45)
    }

    private static func clamp(_ value: Double, min lower: Double, max upper: Double, fallback: Double) -> Double {
        guard value.isFinite else { return fallback }
        return Swift.min(Swift.max(value, lower), upper)
    }
}

/// Coarse, privacy-safe stimuli that nudged `EmotionalStateEngine` over time.
public enum EmotionalStimulus: Sendable, Equatable {
    case hovered(isHovering: Bool)
    case tapped
    case dragStarted
    case dragReleased
    case autonomousWanderInterrupted
    case autonomousWanderCompleted
    case activityChanged(ActivityState)
    case contextChanged(DesktopContextCategory)
}
