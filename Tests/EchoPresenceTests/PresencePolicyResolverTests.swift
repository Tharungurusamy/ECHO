import Foundation
import Testing
@testable import EchoPresence

@Suite("PresencePolicyResolverTests — Activity & Context Policy Combination")
struct PresencePolicyResolverTests {
    private let resolver = PresencePolicyResolver.default
    private let contextPolicy = ContextBehaviorPolicy.default
    private let activityPolicy = ActivityBehaviorPolicy.default

    @Test("ActivityBehaviorPolicy defines expected rules across all ActivityState cases")
    func activityPolicyPerStateRules() {
        let active = activityPolicy.rule(for: .active)
        #expect(active.wanderProbabilityMultiplier < 0.5)
        #expect(active.allowsAmbientCues == false)

        let idle = activityPolicy.rule(for: .idle)
        #expect(idle.allowsWandering == true)
        #expect(idle.allowsAmbientCues == true)
        #expect(idle.wanderProbabilityMultiplier > active.wanderProbabilityMultiplier)

        let away = activityPolicy.rule(for: .away)
        #expect(away.allowsAmbientCues == false)
        #expect(away.idleDurationMultiplier > 1.2)

        let locked = activityPolicy.rule(for: .locked)
        #expect(locked.allowsWandering == false)
        #expect(locked.allowsAmbientCues == false)
        #expect(locked.behaviorModeOverride == .paused)

        let sleeping = activityPolicy.rule(for: .sleeping)
        #expect(sleeping.allowsWandering == false)
        #expect(sleeping.allowsAmbientCues == false)
        #expect(sleeping.behaviorModeOverride == .paused)

        let unknown = activityPolicy.rule(for: .unknown)
        #expect(unknown.allowsWandering == true)
        #expect(unknown.wanderProbabilityMultiplier <= 1.0)
    }

    @Test("PresencePolicyResolver resolves conservatively when context and activity disagree")
    func conservativeConflictResolution() {
        // Relaxed media context + active user -> active restraint wins
        let mediaContext = DesktopContext(
            foregroundApplicationName: "Spotify",
            foregroundBundleIdentifier: "com.spotify.client",
            contextCategory: .media
        )
        let activeWithMedia = resolver.resolve(
            context: mediaContext,
            activityState: .active,
            contextPolicy: contextPolicy,
            activityPolicy: activityPolicy,
            isUserInteracting: false,
            isWindowVisible: true
        )
        #expect(activeWithMedia.wanderProbabilityMultiplier == 0.25)
        #expect(activeWithMedia.allowsAmbientCues == false)
        #expect(activeWithMedia.idleDurationMultiplier == 1.50)

        // Communication context (no wander) + idle user -> communication restraint wins
        let commContext = DesktopContext(
            foregroundApplicationName: "Zoom",
            foregroundBundleIdentifier: "us.zoom.xos",
            contextCategory: .communication
        )
        let idleWithComm = resolver.resolve(
            context: commContext,
            activityState: .idle,
            contextPolicy: contextPolicy,
            activityPolicy: activityPolicy,
            isUserInteracting: false,
            isWindowVisible: true
        )
        #expect(idleWithComm.allowsWandering == false)
        #expect(idleWithComm.allowsAmbientCues == false)
        #expect(idleWithComm.wanderProbabilityMultiplier == 0.0)
        #expect(idleWithComm.idleDurationMultiplier == 1.60)
    }

    @Test("Interaction, hidden window, locked, and sleeping overrides take strict precedence")
    func strictPriorityOverrides() {
        let mediaContext = DesktopContext(
            foregroundApplicationName: "Spotify",
            foregroundBundleIdentifier: "com.spotify.client",
            contextCategory: .media
        )

        let interacting = resolver.resolve(
            context: mediaContext,
            activityState: .idle,
            contextPolicy: contextPolicy,
            activityPolicy: activityPolicy,
            isUserInteracting: true,
            isWindowVisible: true
        )
        #expect(interacting.allowsAutonomousBehavior == false)
        #expect(interacting.behaviorModeOverride == .observing)
        #expect(interacting.suspendsAnimationLoops == false)

        let hidden = resolver.resolve(
            context: mediaContext,
            activityState: .idle,
            contextPolicy: contextPolicy,
            activityPolicy: activityPolicy,
            isUserInteracting: true,
            isWindowVisible: false
        )
        #expect(hidden.allowsAutonomousBehavior == false)
        #expect(hidden.behaviorModeOverride == .paused)
        #expect(hidden.suspendsAnimationLoops == true)

        let sleeping = resolver.resolve(
            context: mediaContext,
            activityState: .sleeping,
            contextPolicy: contextPolicy,
            activityPolicy: activityPolicy,
            isUserInteracting: false,
            isWindowVisible: true
        )
        #expect(sleeping.allowsAutonomousBehavior == false)
        #expect(sleeping.behaviorModeOverride == .paused)
        #expect(sleeping.suspendsAnimationLoops == true)

        let locked = resolver.resolve(
            context: mediaContext,
            activityState: .locked,
            contextPolicy: contextPolicy,
            activityPolicy: activityPolicy,
            isUserInteracting: false,
            isWindowVisible: true
        )
        #expect(locked.allowsAutonomousBehavior == false)
        #expect(locked.behaviorModeOverride == .paused)
        #expect(locked.suspendsAnimationLoops == false)
    }
}
