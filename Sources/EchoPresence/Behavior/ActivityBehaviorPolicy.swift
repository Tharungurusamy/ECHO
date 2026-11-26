import Foundation

/// Bounded autonomous behavior constraints derived from coarse `ActivityState`.
public struct ActivityBehaviorRule: Sendable, Equatable {
    public let wanderProbabilityMultiplier: Double
    public let idleDurationMultiplier: Double
    public let allowsWandering: Bool
    public let allowsAmbientCues: Bool
    public let behaviorModeOverride: PresenceMode?

    public static let neutral = ActivityBehaviorRule(
        wanderProbabilityMultiplier: 1.0,
        idleDurationMultiplier: 1.0,
        allowsWandering: true,
        allowsAmbientCues: true,
        behaviorModeOverride: nil
    )

    public init(
        wanderProbabilityMultiplier: Double = 1.0,
        idleDurationMultiplier: Double = 1.0,
        allowsWandering: Bool = true,
        allowsAmbientCues: Bool = true,
        behaviorModeOverride: PresenceMode? = nil
    ) {
        self.wanderProbabilityMultiplier = min(max(0.0, wanderProbabilityMultiplier), 2.0)
        self.idleDurationMultiplier = min(max(0.5, idleDurationMultiplier), 4.0)
        self.allowsWandering = allowsWandering
        self.allowsAmbientCues = allowsAmbientCues
        self.behaviorModeOverride = behaviorModeOverride
    }
}

/// Configurable policy mapping `ActivityState` to non-intrusive behavior constraints.
public struct ActivityBehaviorPolicy: Sendable, Equatable {
    public let rulesByState: [ActivityState: ActivityBehaviorRule]

    public static let defaultRulesByState: [ActivityState: ActivityBehaviorRule] = [
        .active: ActivityBehaviorRule(
            wanderProbabilityMultiplier: 0.25,
            idleDurationMultiplier: 1.50,
            allowsWandering: true,
            allowsAmbientCues: false,
            behaviorModeOverride: nil
        ),
        .idle: ActivityBehaviorRule(
            wanderProbabilityMultiplier: 0.85,
            idleDurationMultiplier: 1.00,
            allowsWandering: true,
            allowsAmbientCues: true,
            behaviorModeOverride: nil
        ),
        .away: ActivityBehaviorRule(
            wanderProbabilityMultiplier: 0.35,
            idleDurationMultiplier: 1.80,
            allowsWandering: true,
            allowsAmbientCues: false,
            behaviorModeOverride: nil
        ),
        .locked: ActivityBehaviorRule(
            wanderProbabilityMultiplier: 0.0,
            idleDurationMultiplier: 2.00,
            allowsWandering: false,
            allowsAmbientCues: false,
            behaviorModeOverride: .paused
        ),
        .sleeping: ActivityBehaviorRule(
            wanderProbabilityMultiplier: 0.0,
            idleDurationMultiplier: 2.00,
            allowsWandering: false,
            allowsAmbientCues: false,
            behaviorModeOverride: .paused
        ),
        .unknown: ActivityBehaviorRule(
            wanderProbabilityMultiplier: 1.00,
            idleDurationMultiplier: 1.00,
            allowsWandering: true,
            allowsAmbientCues: true,
            behaviorModeOverride: nil
        ),
    ]

    public static let `default` = ActivityBehaviorPolicy()

    public init(rulesByState: [ActivityState: ActivityBehaviorRule] = defaultRulesByState) {
        self.rulesByState = rulesByState
    }

    /// Returns the rule for the given `ActivityState`, falling back conservatively to `.unknown`.
    public func rule(for state: ActivityState) -> ActivityBehaviorRule {
        rulesByState[state]
            ?? Self.defaultRulesByState[state]
            ?? Self.defaultRulesByState[.unknown]!
    }
}
