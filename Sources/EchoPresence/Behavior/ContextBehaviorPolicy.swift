import Foundation

/// Per-category behavior multipliers and suppression gates driven by passive desktop context.
public struct ContextBehaviorRule: Sendable, Equatable {
    public let wanderProbabilityMultiplier: Double
    public let idleDurationMultiplier: Double
    public let allowsWandering: Bool
    public let allowsAmbientCues: Bool

    public static let neutral = ContextBehaviorRule(
        wanderProbabilityMultiplier: 1.0,
        idleDurationMultiplier: 1.0,
        allowsWandering: true,
        allowsAmbientCues: true
    )

    public init(
        wanderProbabilityMultiplier: Double = 1.0,
        idleDurationMultiplier: Double = 1.0,
        allowsWandering: Bool = true,
        allowsAmbientCues: Bool = true
    ) {
        self.wanderProbabilityMultiplier = min(max(0.0, wanderProbabilityMultiplier), 2.0)
        self.idleDurationMultiplier = min(max(0.5, idleDurationMultiplier), 4.0)
        self.allowsWandering = allowsWandering
        self.allowsAmbientCues = allowsAmbientCues
    }
}

/// Deterministic, configurable policy layer mapping `DesktopContext` into autonomous behavior constraints.
public struct ContextBehaviorPolicy: Sendable, Equatable {
    public let rulesByCategory: [DesktopContextCategory: ContextBehaviorRule]
    public let fullscreenSuppressesWandering: Bool
    public let fullscreenSuppressesAmbientCues: Bool

    public static let defaultRulesByCategory: [DesktopContextCategory: ContextBehaviorRule] = [
        .development: ContextBehaviorRule(
            wanderProbabilityMultiplier: 0.30,
            idleDurationMultiplier: 1.60,
            allowsWandering: true,
            allowsAmbientCues: true
        ),
        .communication: ContextBehaviorRule(
            wanderProbabilityMultiplier: 0.20,
            idleDurationMultiplier: 1.60,
            allowsWandering: false,
            allowsAmbientCues: false
        ),
        .creative: ContextBehaviorRule(
            wanderProbabilityMultiplier: 0.40,
            idleDurationMultiplier: 1.40,
            allowsWandering: true,
            allowsAmbientCues: false
        ),
        .productivity: ContextBehaviorRule(
            wanderProbabilityMultiplier: 0.30,
            idleDurationMultiplier: 1.70,
            allowsWandering: true,
            allowsAmbientCues: false
        ),
        .browser: ContextBehaviorRule(
            wanderProbabilityMultiplier: 0.75,
            idleDurationMultiplier: 1.15,
            allowsWandering: true,
            allowsAmbientCues: true
        ),
        .media: ContextBehaviorRule(
            wanderProbabilityMultiplier: 1.15,
            idleDurationMultiplier: 0.90,
            allowsWandering: true,
            allowsAmbientCues: true
        ),
        .other: .neutral,
        .unknown: .neutral,
    ]

    public static let `default` = ContextBehaviorPolicy()

    public init(
        rulesByCategory: [DesktopContextCategory: ContextBehaviorRule] = defaultRulesByCategory,
        fullscreenSuppressesWandering: Bool = true,
        fullscreenSuppressesAmbientCues: Bool = true
    ) {
        self.rulesByCategory = rulesByCategory
        self.fullscreenSuppressesWandering = fullscreenSuppressesWandering
        self.fullscreenSuppressesAmbientCues = fullscreenSuppressesAmbientCues
    }

    /// Computes effective autonomous behavior constraints for the supplied `DesktopContext`.
    public func effectiveRule(for context: DesktopContext) -> ContextBehaviorRule {
        guard context.isContextAvailable else {
            return .neutral
        }

        let base = rulesByCategory[context.contextCategory] ?? .neutral
        guard context.isFullscreen else {
            return base
        }

        return ContextBehaviorRule(
            wanderProbabilityMultiplier: fullscreenSuppressesWandering ? 0.0 : base.wanderProbabilityMultiplier,
            idleDurationMultiplier: max(base.idleDurationMultiplier, 1.5),
            allowsWandering: fullscreenSuppressesWandering ? false : base.allowsWandering,
            allowsAmbientCues: fullscreenSuppressesAmbientCues ? false : base.allowsAmbientCues
        )
    }
}
