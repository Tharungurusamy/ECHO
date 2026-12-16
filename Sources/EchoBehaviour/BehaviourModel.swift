import CoreGraphics
import Foundation

/// Canonical behaviour taxonomy shared between Echo's decision engine, animation layer, and future AI scoring (`PHASE-D`).
public enum BehaviourID: String, CaseIterable, Codable, Sendable, Hashable {
    case idle
    case lookAround = "look_around"
    case wander
    case sit
    case sleep
    case greet
    case listen
    case think
    case talk
    case workFocus = "work_focus"

    /// Indicates whether this behaviour originates from autonomous background idling rather than user/agent interaction.
    public var isAutonomous: Bool {
        switch self {
        case .idle, .lookAround, .wander, .sit, .sleep, .workFocus:
            return true
        case .greet, .listen, .think, .talk:
            return false
        }
    }
}

/// Ordered authority tiers preventing lower-priority autonomous actions from preempting user or safety states.
public enum BehaviourPriorityTier: Int, Comparable, Codable, Sendable, CaseIterable {
    case autonomousIdle = 10
    case expressiveReaction = 30
    case voiceOrChat = 60
    case directInteraction = 80
    case safetyOverride = 100

    public static func < (lhs: BehaviourPriorityTier, rhs: BehaviourPriorityTier) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

/// Policy determining whether a higher or equal priority directive can replace an active behaviour.
public enum BehaviourInterruptionPolicy: String, Codable, Sendable, Equatable {
    case preemptible
    case nonPreemptibleByAutonomous
    case criticalOnly
}

/// Authoritative decision output emitted by ECHO's behaviour engine for downstream presence execution.
public struct BehaviourDirective: Equatable, Sendable {
    public let behaviourID: BehaviourID
    public let priority: BehaviourPriorityTier
    public let targetPoint: CGPoint?
    public let intensity: Double
    public let interruptionPolicy: BehaviourInterruptionPolicy
    public let decisionTraceID: UUID
    public let issuedAt: Date

    public init(
        behaviourID: BehaviourID,
        priority: BehaviourPriorityTier,
        targetPoint: CGPoint? = nil,
        intensity: Double = 1.0,
        interruptionPolicy: BehaviourInterruptionPolicy = .preemptible,
        decisionTraceID: UUID = UUID(),
        issuedAt: Date = Date()
    ) {
        self.behaviourID = behaviourID
        self.priority = priority
        self.targetPoint = targetPoint
        self.intensity = BehaviourValueNormalizer.clampUnit(intensity)
        self.interruptionPolicy = interruptionPolicy
        self.decisionTraceID = decisionTraceID
        self.issuedAt = issuedAt
    }
}

/// Pure deterministic scalar normalization helpers shared across behaviour and presence targets.
public enum BehaviourValueNormalizer {
    /// Clamps any scalar intensity into `[0.0, 1.0]`, mapping `NaN` and `-.infinity` to `0.0` and `+.infinity` to `1.0`.
    public static func clampTalkIntensity(_ raw: CGFloat) -> CGFloat {
        if raw.isNaN {
            return 0.0
        }
        if raw.isInfinite {
            return raw.sign == .minus ? 0.0 : 1.0
        }
        return min(max(raw, 0.0), 1.0)
    }

    /// Clamps a generic normalized control value into `[0.0, 1.0]`, treating non-finite values safely.
    public static func clampUnit(_ raw: Double, fallback: Double = 0.0) -> Double {
        if raw.isNaN {
            return fallback
        }
        if raw.isInfinite {
            return raw.sign == .minus ? 0.0 : 1.0
        }
        return min(max(raw, 0.0), 1.0)
    }
}
