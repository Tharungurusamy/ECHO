import Foundation

/// Extensible identifier for character animations across ECHO milestones.
public struct AnimationIdentifier: Hashable, Sendable, RawRepresentable {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public static let idleBreathing = AnimationIdentifier(rawValue: "idle.breathing")
    public static let idleBlink = AnimationIdentifier(rawValue: "idle.blink")
    public static let idleHeadMicroMove = AnimationIdentifier(rawValue: "idle.head_micro_move")
    public static let idleBodyMicroShift = AnimationIdentifier(rawValue: "idle.body_micro_shift")
    public static let locomotionWalk = AnimationIdentifier(rawValue: "locomotion.walk")
    public static let interactionGaze = AnimationIdentifier(rawValue: "interaction.gaze")
    public static let interactionPickedUp = AnimationIdentifier(rawValue: "interaction.picked_up")
    public static let interactionTapReact = AnimationIdentifier(rawValue: "interaction.tap_react")
    public static let behaviorAmbientCue = AnimationIdentifier(rawValue: "behavior.ambient_cue")
    public static let postureSit = AnimationIdentifier(rawValue: "posture.sit")
    public static let postureSleep = AnimationIdentifier(rawValue: "posture.sleep")
    public static let expressiveGreet = AnimationIdentifier(rawValue: "expressive.greet")
    public static let expressiveListen = AnimationIdentifier(rawValue: "expressive.listen")
    public static let expressiveThink = AnimationIdentifier(rawValue: "expressive.think")
    public static let expressiveTalk = AnimationIdentifier(rawValue: "expressive.talk")
    public static let resetToNeutral = AnimationIdentifier(rawValue: "system.reset_to_neutral")
}

/// Coarse activity bands decoupling persistent talk gesture loops from high-rate envelope updates.
public enum TalkActivityBand: String, Equatable, Hashable, Sendable {
    case silent
    case calm
    case energetic
}

/// Sustained resting postures exposed cleanly without overloading locomotion or behavior layers.
public enum ExpressivePostureState: String, Equatable, Hashable, Sendable {
    case neutral
    case sitting
    case sleeping
}

/// Rig channels allowing independent concurrent animations without unnecessary conflicts.
public enum AnimationChannel: String, CaseIterable, Hashable, Sendable {
    case body
    case head
    case face
    case arms
    case legs
    case shadow
}

/// Priority tiers governing animation arbitration on contested channels.
public struct AnimationPriority: Comparable, Hashable, Sendable {
    public let rawValue: Int

    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    public static let ambientIdle = AnimationPriority(rawValue: 10)
    public static let microBehaviour = AnimationPriority(rawValue: 20)
    public static let postureSustained = AnimationPriority(rawValue: 25)
    public static let responsive = AnimationPriority(rawValue: 50)
    public static let high = AnimationPriority(rawValue: 80)
    public static let critical = AnimationPriority(rawValue: 100)

    public static func < (lhs: AnimationPriority, rhs: AnimationPriority) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

/// High-level lifecycle state of the character animation coordinator.
public enum AnimationLifecycleState: Equatable, Sendable {
    case stopped
    case idle
    case animating(AnimationIdentifier)
    case transitioning(to: AnimationIdentifier)
    case paused
}

/// Descriptor for requesting an animation across one or more character rig channels.
public struct AnimationRequest: Equatable, Sendable {
    public let identifier: AnimationIdentifier
    public let channels: Set<AnimationChannel>
    public let priority: AnimationPriority
    public let isInterruptible: Bool

    public init(
        identifier: AnimationIdentifier,
        channels: Set<AnimationChannel>,
        priority: AnimationPriority,
        isInterruptible: Bool = true
    ) {
        self.identifier = identifier
        self.channels = channels
        self.priority = priority
        self.isInterruptible = isInterruptible
    }
}

/// Tracks active occupancy on an individual animation channel for conflict resolution & cleanup.
public struct ChannelOccupancy: Equatable, Sendable {
    public let identifier: AnimationIdentifier
    public let priority: AnimationPriority
    public let isInterruptible: Bool
    public let actionKey: String

    public init(
        identifier: AnimationIdentifier,
        priority: AnimationPriority,
        isInterruptible: Bool,
        actionKey: String
    ) {
        self.identifier = identifier
        self.priority = priority
        self.isInterruptible = isInterruptible
        self.actionKey = actionKey
    }
}

/// Injects controllable randomness for natural idle cadence and deterministic tests.
public protocol AnimationRandomSource: Sendable {
    func nextUnit() -> Double
}

public extension AnimationRandomSource {
    func nextInRange(_ lower: Double, _ upper: Double) -> Double {
        let clampedUnit = min(max(0.0, nextUnit()), 1.0)
        return lower + (upper - lower) * clampedUnit
    }
}

public struct SystemAnimationRandomSource: AnimationRandomSource {
    public init() {}

    public func nextUnit() -> Double {
        Double.random(in: 0.0...1.0)
    }
}
