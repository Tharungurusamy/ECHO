import CoreGraphics
import Foundation

/// Unified bounded autonomous behavior constraints computed by combining context, activity, and personality policies.
public struct ResolvedPresencePolicy: Sendable, Equatable {
    public let allowsAutonomousBehavior: Bool
    public let allowsWandering: Bool
    public let allowsAmbientCues: Bool
    public let wanderProbabilityMultiplier: Double
    public let idleDurationMultiplier: Double
    public let settlingDurationMultiplier: Double
    public let reactionIntensity: CGFloat
    public let behaviorModeOverride: PresenceMode?
    public let suspendsAnimationLoops: Bool

    public static let conservativeDefault = ResolvedPresencePolicy(
        allowsAutonomousBehavior: true,
        allowsWandering: true,
        allowsAmbientCues: true,
        wanderProbabilityMultiplier: 1.00,
        idleDurationMultiplier: 1.00,
        settlingDurationMultiplier: 1.00,
        reactionIntensity: 1.00,
        behaviorModeOverride: nil,
        suspendsAnimationLoops: false
    )

    public init(
        allowsAutonomousBehavior: Bool,
        allowsWandering: Bool,
        allowsAmbientCues: Bool,
        wanderProbabilityMultiplier: Double,
        idleDurationMultiplier: Double,
        settlingDurationMultiplier: Double = 1.00,
        reactionIntensity: CGFloat = 1.00,
        behaviorModeOverride: PresenceMode?,
        suspendsAnimationLoops: Bool
    ) {
        self.allowsAutonomousBehavior = allowsAutonomousBehavior
        self.allowsWandering = allowsWandering
        self.allowsAmbientCues = allowsAmbientCues
        self.wanderProbabilityMultiplier = min(max(0.0, wanderProbabilityMultiplier), 2.0)
        self.idleDurationMultiplier = min(max(0.5, idleDurationMultiplier), 4.0)
        self.settlingDurationMultiplier = min(max(0.75, settlingDurationMultiplier), 2.0)
        self.reactionIntensity = min(max(0.70, reactionIntensity), 1.30)
        self.behaviorModeOverride = behaviorModeOverride
        self.suspendsAnimationLoops = suspendsAnimationLoops
    }
}

/// Deterministic, side-effect-free resolver combining context, activity, personality, interaction, and visibility state.
/// Conservative constraints always win when policies disagree, and direct user interaction always dominates.
public struct PresencePolicyResolver: Sendable, Equatable {
    public static let `default` = PresencePolicyResolver()

    public init() {}

    public func resolve(
        context: DesktopContext,
        activityState: ActivityState,
        contextPolicy: ContextBehaviorPolicy,
        activityPolicy: ActivityBehaviorPolicy,
        personalityAdjustment: PersonalityBehaviorAdjustment = .neutral,
        isUserInteracting: Bool,
        isWindowVisible: Bool
    ) -> ResolvedPresencePolicy {
        let contextRule = contextPolicy.effectiveRule(for: context)
        let activityRule = activityPolicy.rule(for: activityState)
        let baseIdleMultiplier = max(contextRule.idleDurationMultiplier, activityRule.idleDurationMultiplier)
        let combinedIdleMultiplier = min(max(baseIdleMultiplier * personalityAdjustment.idleDurationMultiplier, 0.5), 4.0)

        // 1. Hidden-window state always suppresses autonomous behavior and animation.
        guard isWindowVisible else {
            return ResolvedPresencePolicy(
                allowsAutonomousBehavior: false,
                allowsWandering: false,
                allowsAmbientCues: false,
                wanderProbabilityMultiplier: 0.0,
                idleDurationMultiplier: combinedIdleMultiplier,
                settlingDurationMultiplier: personalityAdjustment.settlingDurationMultiplier,
                reactionIntensity: personalityAdjustment.reactionIntensity,
                behaviorModeOverride: .paused,
                suspendsAnimationLoops: true
            )
        }

        // 2. Direct user interaction always has highest priority over autonomous decisions.
        if isUserInteracting {
            return ResolvedPresencePolicy(
                allowsAutonomousBehavior: false,
                allowsWandering: false,
                allowsAmbientCues: false,
                wanderProbabilityMultiplier: 0.0,
                idleDurationMultiplier: combinedIdleMultiplier,
                settlingDurationMultiplier: personalityAdjustment.settlingDurationMultiplier,
                reactionIntensity: personalityAdjustment.reactionIntensity,
                behaviorModeOverride: .observing,
                suspendsAnimationLoops: false
            )
        }

        // 3. System sleep and session lock strictly suppress autonomous movement.
        if activityState == .sleeping || activityState == .locked {
            return ResolvedPresencePolicy(
                allowsAutonomousBehavior: false,
                allowsWandering: false,
                allowsAmbientCues: false,
                wanderProbabilityMultiplier: 0.0,
                idleDurationMultiplier: combinedIdleMultiplier,
                settlingDurationMultiplier: personalityAdjustment.settlingDurationMultiplier,
                reactionIntensity: personalityAdjustment.reactionIntensity,
                behaviorModeOverride: .paused,
                suspendsAnimationLoops: activityState == .sleeping
            )
        }

        // 4. Combine context and activity policies conservatively, modulated gently by personality.
        let allowsWandering = contextRule.allowsWandering && activityRule.allowsWandering
        let allowsAmbientCues = contextRule.allowsAmbientCues && activityRule.allowsAmbientCues
        let baseWanderMultiplier = min(contextRule.wanderProbabilityMultiplier, activityRule.wanderProbabilityMultiplier)
        let modulatedWander = allowsWandering
            ? min(max(baseWanderMultiplier * personalityAdjustment.wanderProbabilityMultiplier, 0.0), 2.0)
            : 0.0

        return ResolvedPresencePolicy(
            allowsAutonomousBehavior: allowsWandering || allowsAmbientCues,
            allowsWandering: allowsWandering,
            allowsAmbientCues: allowsAmbientCues,
            wanderProbabilityMultiplier: modulatedWander,
            idleDurationMultiplier: combinedIdleMultiplier,
            settlingDurationMultiplier: personalityAdjustment.settlingDurationMultiplier,
            reactionIntensity: personalityAdjustment.reactionIntensity,
            behaviorModeOverride: activityRule.behaviorModeOverride,
            suspendsAnimationLoops: false
        )
    }
}
