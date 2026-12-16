import Foundation

/// Configuration bounds for Stage 2 feasibility & cooldown masking (`PHASE-D D2`).
public struct FeasibilityMaskConfiguration: Equatable, Sendable {
    public let minDwellDurations: [BehaviourID: TimeInterval]
    public let cooldownDurations: [BehaviourID: TimeInterval]

    public init(
        minDwellDurations: [BehaviourID: TimeInterval] = FeasibilityMaskConfiguration.defaultMinDwellDurations,
        cooldownDurations: [BehaviourID: TimeInterval] = FeasibilityMaskConfiguration.defaultCooldownDurations
    ) {
        var sanitizedDwells: [BehaviourID: TimeInterval] = [:]
        for (id, value) in minDwellDurations {
            sanitizedDwells[id] = value.isFinite ? min(max(0.0, value), 600.0) : 0.0
        }
        var sanitizedCooldowns: [BehaviourID: TimeInterval] = [:]
        for (id, value) in cooldownDurations {
            sanitizedCooldowns[id] = value.isFinite ? min(max(0.0, value), 3_600.0) : 0.0
        }
        self.minDwellDurations = sanitizedDwells
        self.cooldownDurations = sanitizedCooldowns
    }

    public func minDwell(for behaviour: BehaviourID) -> TimeInterval {
        minDwellDurations[behaviour] ?? 0.0
    }

    public func cooldown(for behaviour: BehaviourID) -> TimeInterval {
        cooldownDurations[behaviour] ?? 0.0
    }

    public static let defaultMinDwellDurations: [BehaviourID: TimeInterval] = [
        .idle: 1.5,
        .lookAround: 1.5,
        .wander: 2.0,
        .sit: 18.0,
        .sleep: 10.0,
        .workFocus: 1.0
    ]

    public static let defaultCooldownDurations: [BehaviourID: TimeInterval] = [
        .lookAround: 3.0,
        .wander: 4.0,
        .sit: 12.0,
        .sleep: 20.0,
        .greet: 240.0
    ]
}

/// Snapshot of dwell timers, cooldowns, settings, and Stage 1 safety state evaluated by `FeasibilityMask`.
public struct FeasibilityContext: Equatable, Sendable {
    public let now: Date
    public let currentBehaviour: BehaviourID
    public let currentBehaviourEnteredAt: Date
    public let cooldownUntilByBehaviour: [BehaviourID: Date]
    public let isAutonomousMovementEnabled: Bool
    public let isAutonomousSleepingEnabled: Bool
    public let hasValidWanderTarget: Bool
    public let allowsAutonomousCues: Bool
    public let safetyDecision: SafetyGateDecision

    public init(
        now: Date,
        currentBehaviour: BehaviourID,
        currentBehaviourEnteredAt: Date,
        cooldownUntilByBehaviour: [BehaviourID: Date] = [:],
        isAutonomousMovementEnabled: Bool = true,
        isAutonomousSleepingEnabled: Bool = true,
        hasValidWanderTarget: Bool = true,
        allowsAutonomousCues: Bool = true,
        safetyDecision: SafetyGateDecision = .unrestricted
    ) {
        self.now = now
        self.currentBehaviour = currentBehaviour
        self.currentBehaviourEnteredAt = currentBehaviourEnteredAt
        self.cooldownUntilByBehaviour = cooldownUntilByBehaviour
        self.isAutonomousMovementEnabled = isAutonomousMovementEnabled
        self.isAutonomousSleepingEnabled = isAutonomousSleepingEnabled
        self.hasValidWanderTarget = hasValidWanderTarget
        self.allowsAutonomousCues = allowsAutonomousCues
        self.safetyDecision = safetyDecision
    }
}

/// Reason a candidate behaviour was masked out in Stage 2 (`FeasibilityMask`).
public enum FeasibilityRejectionReason: String, Equatable, Sendable, CaseIterable {
    case safetyGateBlocked
    case minDwellActive
    case cooldownActive
    case movementDisabled
    case sleepingDisabled
    case noValidWanderTarget
    case ambientCuesDisallowed
}

/// Result of Stage 2 feasibility evaluation showing allowed candidates and per-behaviour block reasons.
public struct FeasibilityMaskResult: Equatable, Sendable {
    public let allowedBehaviours: Set<BehaviourID>
    public let maskedReasons: [BehaviourID: [FeasibilityRejectionReason]]
    public let dwellRemainingForCurrent: TimeInterval

    public func isAllowed(_ behaviour: BehaviourID) -> Bool {
        allowedBehaviours.contains(behaviour)
    }
}

/// Pure deterministic Stage 2 feasibility & cooldown filter (`EchoBehaviour`).
public enum FeasibilityMask {
    public static let defaultAutonomousCandidates: [BehaviourID] = [
        .idle,
        .lookAround,
        .wander,
        .sit,
        .sleep
    ]

    public static func evaluate(
        candidates: [BehaviourID] = defaultAutonomousCandidates,
        context: FeasibilityContext,
        configuration: FeasibilityMaskConfiguration = FeasibilityMaskConfiguration()
    ) -> FeasibilityMaskResult {
        let requiredDwell = configuration.minDwell(for: context.currentBehaviour)
        let elapsedDwell = max(0.0, context.now.timeIntervalSince(context.currentBehaviourEnteredAt))
        let dwellRemaining = max(0.0, requiredDwell - elapsedDwell)

        if !context.safetyDecision.allowsAutonomousBehavior {
            let overrideID = context.safetyDecision.overrideBehaviour ?? .idle
            var masked: [BehaviourID: [FeasibilityRejectionReason]] = [:]
            for candidate in candidates where candidate != overrideID {
                masked[candidate] = [.safetyGateBlocked]
            }
            return FeasibilityMaskResult(
                allowedBehaviours: [overrideID],
                maskedReasons: masked,
                dwellRemainingForCurrent: dwellRemaining
            )
        }

        var allowed: Set<BehaviourID> = []
        var masked: [BehaviourID: [FeasibilityRejectionReason]] = [:]

        for candidate in candidates {
            var reasons: [FeasibilityRejectionReason] = []

            if candidate != context.currentBehaviour && dwellRemaining > 0.0001 {
                reasons.append(.minDwellActive)
            }

            if candidate != context.currentBehaviour,
               let cooldownUntil = context.cooldownUntilByBehaviour[candidate],
               cooldownUntil > context.now {
                reasons.append(.cooldownActive)
            }

            switch candidate {
            case .wander:
                if !context.isAutonomousMovementEnabled || !context.safetyDecision.allowsWandering {
                    reasons.append(.movementDisabled)
                }
                if !context.hasValidWanderTarget {
                    reasons.append(.noValidWanderTarget)
                }
            case .sleep:
                if !context.isAutonomousSleepingEnabled {
                    reasons.append(.sleepingDisabled)
                }
            case .lookAround:
                if !context.allowsAutonomousCues || !context.safetyDecision.allowsAmbientCues {
                    reasons.append(.ambientCuesDisallowed)
                }
            case .greet:
                if !context.allowsAutonomousCues || !context.safetyDecision.allowsAmbientCues {
                    reasons.append(.ambientCuesDisallowed)
                }
            case .idle, .sit, .workFocus, .listen, .think, .talk:
                break
            }

            if reasons.isEmpty {
                allowed.insert(candidate)
            } else {
                masked[candidate] = reasons
            }
        }

        // Always keep `.idle` as a guaranteed safe fallback if current behaviour became unfeasible.
        if allowed.isEmpty {
            allowed.insert(.idle)
            masked[.idle] = nil
        }

        return FeasibilityMaskResult(
            allowedBehaviours: allowed,
            maskedReasons: masked,
            dwellRemainingForCurrent: dwellRemaining
        )
    }
}
