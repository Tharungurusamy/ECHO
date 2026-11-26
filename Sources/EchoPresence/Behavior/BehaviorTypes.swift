import CoreGraphics
import Foundation

/// Discrete autonomous presence states for ECHO.
public enum PresenceMode: String, Sendable, Equatable, CaseIterable {
    case resting
    case observing
    case wandering
    case settling
    case paused
}

/// Subtle ambient cues requested at low priority while resting.
public enum BehaviorAmbientCue: String, Sendable, Equatable, CaseIterable {
    case curiousLook
    case subtlePerk
}

/// Events emitted by `EchoBehaviorController` for observation and animation hooks.
public enum BehaviorEvent: Sendable, Equatable {
    case modeChanged(from: PresenceMode, to: PresenceMode)
    case wanderRequested(target: CGPoint)
    case ambientCueTriggered(BehaviorAmbientCue)
}

/// Timing, spacing, and policy tuning for autonomous desktop presence.
public struct BehaviorConfiguration: Sendable, Equatable {
    public let minIdleDuration: TimeInterval
    public let maxIdleDuration: TimeInterval
    public let settlingDuration: TimeInterval
    public let postInteractionCooldown: TimeInterval
    public let minWanderDistance: CGFloat
    public let maxWanderDistance: CGFloat
    public let edgePadding: CGFloat
    public let wanderProbability: Double
    public let isAutonomousMovementEnabled: Bool
    public let allowsCrossDisplayWander: Bool
    public let wanderSpeedPointsPerSecond: CGFloat?

    public init(
        minIdleDuration: TimeInterval = 5.0,
        maxIdleDuration: TimeInterval = 12.0,
        settlingDuration: TimeInterval = 2.0,
        postInteractionCooldown: TimeInterval = 4.0,
        minWanderDistance: CGFloat = 80.0,
        maxWanderDistance: CGFloat = 260.0,
        edgePadding: CGFloat = 24.0,
        wanderProbability: Double = 0.55,
        isAutonomousMovementEnabled: Bool = true,
        allowsCrossDisplayWander: Bool = false,
        wanderSpeedPointsPerSecond: CGFloat? = nil
    ) {
        let clampedMinIdle = max(0.2, minIdleDuration)
        self.minIdleDuration = clampedMinIdle
        self.maxIdleDuration = max(clampedMinIdle, maxIdleDuration)
        self.settlingDuration = max(0.05, settlingDuration)
        self.postInteractionCooldown = max(0.0, postInteractionCooldown)

        let clampedMinDist = max(10.0, minWanderDistance)
        self.minWanderDistance = clampedMinDist
        self.maxWanderDistance = max(clampedMinDist, maxWanderDistance)
        self.edgePadding = max(0.0, edgePadding)
        self.wanderProbability = min(1.0, max(0.0, wanderProbability))
        self.isAutonomousMovementEnabled = isAutonomousMovementEnabled
        self.allowsCrossDisplayWander = allowsCrossDisplayWander
        if let speed = wanderSpeedPointsPerSecond {
            self.wanderSpeedPointsPerSecond = max(1.0, speed)
        } else {
            self.wanderSpeedPointsPerSecond = nil
        }
    }
}
