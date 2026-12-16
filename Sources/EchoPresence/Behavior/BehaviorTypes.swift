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

/// Sustained resting posture directives requested at the behavior layer.
public enum BehaviorPostureDirective: String, Sendable, Equatable, CaseIterable {
    case neutral
    case sitting
    case sleeping
}

/// Reasons for discrete greeting requests emitted at the behavior layer.
public enum BehaviorGreetingReason: String, Sendable, Equatable {
    case workstationWakeOrUnlock
    case visibilityReturn
    case explicitRequest
}

/// Active policy-gated expressive session intent tracked by `EchoBehaviorController`.
public enum BehaviorExpressionSessionState: String, Sendable, Equatable, CaseIterable {
    case none
    case listening
    case thinking
    case talking
}

/// Discrete animation preview triggers exposed to tray and Settings controls (`B5.4`).
public enum AnimationPreviewPreset: String, CaseIterable, Sendable, Identifiable {
    case idle = "Idle (Neutral)"
    case sit = "Sit"
    case sleep = "Sleep"
    case greet = "Greet (Wave)"
    case listen = "Listen"
    case think = "Think"
    case talkCalm = "Talk (Calm)"
    case talkEnergetic = "Talk (Energetic)"

    public var id: String { rawValue }
}

/// Events emitted by `EchoBehaviorController` for observation and animation hooks.
public enum BehaviorEvent: Sendable, Equatable {
    case modeChanged(from: PresenceMode, to: PresenceMode)
    case wanderRequested(target: CGPoint)
    case ambientCueTriggered(BehaviorAmbientCue)
    case postureRequested(BehaviorPostureDirective)
    case greetingRequested(reason: BehaviorGreetingReason)
    case listeningStarted
    case listeningIntensityUpdated(intensity: CGFloat)
    case thinkingStarted
    case talkingStarted(intensity: CGFloat)
    case talkingIntensityUpdated(intensity: CGFloat)
    case expressiveSessionEnded(immediate: Bool)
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
    public let sitProbability: Double
    public let postureDwellDuration: TimeInterval
    public let awaySleepDelay: TimeInterval
    public let allowsAutonomousSleeping: Bool
    public let greetCooldown: TimeInterval
    public let greetReturnAbsenceDuration: TimeInterval
    public let maxListeningDuration: TimeInterval
    public let maxThinkingDuration: TimeInterval
    public let maxTalkingDuration: TimeInterval
    /// Optional active decision-loop cadence (`2–5 Hz`, clamped `1.0...10.0 Hz`); `nil` preserves low-energy coalesced idle timers (`A14`).
    public let decisionCadenceHz: Double?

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
        wanderSpeedPointsPerSecond: CGFloat? = nil,
        sitProbability: Double = 0.30,
        postureDwellDuration: TimeInterval = 18.0,
        awaySleepDelay: TimeInterval = 30.0,
        allowsAutonomousSleeping: Bool = true,
        greetCooldown: TimeInterval = 240.0,
        greetReturnAbsenceDuration: TimeInterval = 180.0,
        maxListeningDuration: TimeInterval = 45.0,
        maxThinkingDuration: TimeInterval = 60.0,
        maxTalkingDuration: TimeInterval = 120.0,
        decisionCadenceHz: Double? = nil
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
        self.sitProbability = sitProbability.isFinite ? min(1.0, max(0.0, sitProbability)) : 0.30
        self.postureDwellDuration = postureDwellDuration.isFinite ? min(300.0, max(2.0, postureDwellDuration)) : 18.0
        self.awaySleepDelay = awaySleepDelay.isFinite ? min(600.0, max(5.0, awaySleepDelay)) : 30.0
        self.allowsAutonomousSleeping = allowsAutonomousSleeping
        self.greetCooldown = greetCooldown.isFinite ? min(3_600.0, max(30.0, greetCooldown)) : 240.0
        self.greetReturnAbsenceDuration = greetReturnAbsenceDuration.isFinite
            ? min(3_600.0, max(10.0, greetReturnAbsenceDuration))
            : 180.0
        self.maxListeningDuration = maxListeningDuration.isFinite
            ? min(600.0, max(1.0, maxListeningDuration))
            : 45.0
        self.maxThinkingDuration = maxThinkingDuration.isFinite
            ? min(600.0, max(1.0, maxThinkingDuration))
            : 60.0
        self.maxTalkingDuration = maxTalkingDuration.isFinite
            ? min(600.0, max(1.0, maxTalkingDuration))
            : 120.0
        if let decisionCadenceHz, decisionCadenceHz.isFinite {
            self.decisionCadenceHz = min(max(1.0, decisionCadenceHz), 10.0)
        } else {
            self.decisionCadenceHz = nil
        }
    }
}
