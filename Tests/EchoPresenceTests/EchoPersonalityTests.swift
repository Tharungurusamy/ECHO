import AppKit
import CoreGraphics
import Foundation
import SpriteKit
import Testing
@testable import EchoPresence

@MainActor
@Suite("EchoPersonalityTests — Personality, Emotional Simulation & Variation")
struct EchoPersonalityTests {
    private let screen = ScreenDescriptor(
        id: "primary",
        frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
        visibleFrame: CGRect(x: 0, y: 25, width: 1440, height: 850),
        isPrimary: true
    )

    @Test("PersonalityTraits, PersonalityConfiguration, EmotionalState, and Adjustment clamp out-of-range inputs cleanly")
    func validationAndBounds() {
        let traits = PersonalityTraits(
            playfulness: -2.0,
            curiosity: 4.5,
            calmness: .nan,
            sociability: .infinity,
            activityTendency: -0.1,
            expressiveness: 1.5,
            independence: 0.25
        )
        #expect(traits.playfulness == 0.0)
        #expect(traits.curiosity == 1.0)
        #expect(traits.calmness == 0.55)
        #expect(traits.sociability == 0.50)
        #expect(traits.activityTendency == 0.0)
        #expect(traits.expressiveness == 1.0)
        #expect(traits.independence == 0.25)

        let config = PersonalityConfiguration(
            emotionHalfLifeSeconds: 1.0,
            stimulusSensitivity: 9.0,
            minimumStimulusInterval: 0.0,
            maxModulationStrength: -1.0
        )
        #expect(config.emotionHalfLifeSeconds == 10.0)
        #expect(config.stimulusSensitivity == 1.0)
        #expect(config.minimumStimulusInterval == 0.1)
        #expect(config.maxModulationStrength == 0.0)

        let emotion = EmotionalState(valence: -9.0, energy: 3.0, calmness: .nan, engagement: -1.0)
        #expect(emotion.valence == -1.0)
        #expect(emotion.energy == 1.0)
        #expect(emotion.calmness == 0.60)
        #expect(emotion.engagement == 0.0)

        let adj = PersonalityBehaviorAdjustment(
            wanderProbabilityMultiplier: 5.0,
            idleDurationMultiplier: 0.1,
            settlingDurationMultiplier: 9.0,
            ambientCueFrequencyMultiplier: 0.0,
            reactionIntensity: 2.0,
            observesBeforeWanderProbability: 0.9
        )
        #expect(adj.wanderProbabilityMultiplier == 1.35)
        #expect(adj.idleDurationMultiplier == 0.75)
        #expect(adj.settlingDurationMultiplier == 1.50)
        #expect(adj.ambientCueFrequencyMultiplier == 0.60)
        #expect(adj.reactionIntensity == 1.30)
        #expect(adj.observesBeforeWanderProbability == 0.35)
    }

    @Test("Personality presets use unified trait model and yield coherent, bounded behavioral adjustments")
    func presetsAndPolicyEvaluation() {
        let policy = PersonalityBehaviorPolicy.default
        let config = PersonalityConfiguration()

        let balancedProfile = PersonalityPreset.balanced.profile
        let balancedAdj = policy.evaluate(
            profile: balancedProfile,
            emotionalState: EmotionalStateEngine.baseline(for: balancedProfile.traits),
            configuration: config
        )
        #expect(balancedAdj == .neutral)

        let calmProfile = PersonalityPreset.calm.profile
        let calmAdj = policy.evaluate(
            profile: calmProfile,
            emotionalState: EmotionalStateEngine.baseline(for: calmProfile.traits),
            configuration: config
        )
        #expect(calmAdj.wanderProbabilityMultiplier < 1.0)
        #expect(calmAdj.idleDurationMultiplier > 1.0)
        #expect(calmAdj.settlingDurationMultiplier > 1.0)
        #expect(calmAdj.reactionIntensity < 1.0)

        let playfulProfile = PersonalityPreset.playful.profile
        let playfulAdj = policy.evaluate(
            profile: playfulProfile,
            emotionalState: EmotionalStateEngine.baseline(for: playfulProfile.traits),
            configuration: config
        )
        #expect(playfulAdj.wanderProbabilityMultiplier > 1.0)
        #expect(playfulAdj.idleDurationMultiplier < 1.0)
        #expect(playfulAdj.reactionIntensity > 1.0)

        let curiousProfile = PersonalityPreset.curious.profile
        let curiousAdj = policy.evaluate(
            profile: curiousProfile,
            emotionalState: EmotionalStateEngine.baseline(for: curiousProfile.traits),
            configuration: config
        )
        #expect(curiousAdj.observesBeforeWanderProbability > 0.0)
        #expect(curiousAdj.ambientCueFrequencyMultiplier > 1.0)
    }

    @Test("EmotionalStateEngine decays smoothly toward baseline and damps rapid repeated interaction stimuli")
    func emotionalDecayAndSpamDamping() {
        final class Clock: @unchecked Sendable {
            var now = Date(timeIntervalSince1970: 20_000)
        }
        let clock = Clock()
        let config = PersonalityConfiguration(
            emotionHalfLifeSeconds: 60.0,
            stimulusSensitivity: 0.8,
            minimumStimulusInterval: 2.0
        )
        let engine = EmotionalStateEngine(
            profile: PersonalityPreset.balanced.profile,
            configuration: config,
            nowProvider: { clock.now }
        )
        let base = engine.baseline

        // First tap moves valence/engagement smoothly upward
        let afterFirstTap = engine.apply(stimulus: .tapped, at: clock.now)
        #expect(afterFirstTap.valence > base.valence)
        #expect(afterFirstTap.engagement > base.engagement)

        // Rapid burst of 20 taps inside minimumStimulusInterval must remain bounded and damped
        for i in 1...20 {
            clock.now = clock.now.addingTimeInterval(0.05)
            _ = engine.apply(stimulus: .tapped, at: clock.now)
            let delta = engine.state.valence - base.valence
            #expect(delta <= 0.85)
            #expect(engine.state.valence <= 1.0)
            _ = i
        }

        // Prolonged time decay returns smoothly ~50% closer after one half-life (60s)
        let elevated = engine.state
        clock.now = clock.now.addingTimeInterval(60.0)
        let decayed = engine.advanceDecay(to: clock.now)
        let prevGap = abs(elevated.engagement - base.engagement)
        let nextGap = abs(decayed.engagement - base.engagement)
        #expect(abs(nextGap - (prevGap * 0.5)) < 0.01)

        // Prolonged inactivity / sleep elevates calmness without overshoot
        _ = engine.apply(stimulus: .activityChanged(.away), at: clock.now)
        let awayState = engine.apply(stimulus: .activityChanged(.sleeping), at: clock.now)
        #expect(awayState.calmness >= decayed.calmness)
    }

    @Test("PersonalityCoordinator ignores cursor coordinates, selects cues reproducibly, and switches presets safely")
    func coordinatorVariationAndPresetSwitching() {
        final class SeqRNG: @unchecked Sendable {
            var values: [Double] = [0.2, 0.9, 0.1, 0.8]
            var idx = 0
            func next() -> Double {
                let v = values[idx % values.count]
                idx += 1
                return v
            }
        }
        let rng = SeqRNG()
        let coordinator = PersonalityCoordinator(
            profile: PersonalityPreset.curious.profile,
            randomUnit: { rng.next() }
        )
        let beforeGaze = coordinator.currentEmotionalState

        // High-frequency cursor coordinate updates never mutate simulated emotion
        coordinator.recordInteraction(.cursorGazeUpdated(normalizedOffset: CGPoint(x: 0.7, y: -0.4)))
        #expect(coordinator.currentEmotionalState == beforeGaze)

        // Reproducible ambient cue selection
        #expect(coordinator.selectAmbientCue() == .curiousLook)
        #expect(coordinator.selectAmbientCue() == .subtlePerk)

        // Programmatic preset switching updates baseline & adjustments cleanly
        coordinator.setPreset(.calm)
        #expect(coordinator.profile.preset == .calm)
        #expect(coordinator.currentAdjustment.settlingDurationMultiplier > 1.0)
    }

    @Test("EchoBehaviorController respects personality modulation while preserving PresencePolicyResolver authority")
    func behaviorIntegrationPreservesSafetyAndModulatesVariation() {
        final class Clock: @unchecked Sendable {
            var now = Date(timeIntervalSince1970: 30_000)
        }
        let clock = Clock()
        let windowController = DesktopWindowController(screenProvider: { [screen] })
        windowController.show()
        let movementController = EchoMovementController(windowController: windowController, screenProvider: { [screen] })
        let interactionController = EchoInteractionController(windowController: windowController, movementController: movementController)

        var wanderCount = 0
        var events: [BehaviorEvent] = []
        let personality = PersonalityCoordinator(
            profile: PersonalityPreset.curious.profile,
            nowProvider: { clock.now },
            randomUnit: { 0.05 }
        )
        let behavior = EchoBehaviorController(
            configuration: BehaviorConfiguration(
                minIdleDuration: 5.0,
                maxIdleDuration: 10.0,
                settlingDuration: 1.0,
                postInteractionCooldown: 5.0,
                wanderProbability: 0.8
            ),
            personalityCoordinator: personality,
            windowController: windowController,
            movementController: movementController,
            interactionController: interactionController,
            screenProvider: { [screen] },
            originProvider: { CGPoint(x: 500, y: 350) },
            wanderExecutor: { _ in
                wanderCount += 1
                return true
            },
            nowProvider: { clock.now },
            randomUnit: { 0.05 }
        )
        behavior.onBehaviorEvent = { events.append($0) }
        behavior.start()

        // 1. Curious profile triggers a pre-wander curious look once before wandering on next step
        behavior.evaluateNextBehaviorStep()
        #expect(wanderCount == 0)
        #expect(events.contains(.ambientCueTriggered(.curiousLook)))
        behavior.evaluateNextBehaviorStep()
        #expect(behavior.mode == .wandering)
        #expect(wanderCount == 1)

        // 2. Switching personality to .calm increases settling duration & never overrides cooldown or starts abrupt movement
        behavior.handleMovementEvent(.ended(outcome: .arrived(finalOrigin: CGPoint(x: 600, y: 350))))
        behavior.setPersonalityPreset(.calm)
        #expect(behavior.mode == .settling)
        #expect(behavior.effectiveSettlingDuration > 1.0)
        #expect(wanderCount == 1)

        // 3. Locked / Sleeping / Hidden / Interacting constraints STILL dominate Playful personality
        behavior.setPersonalityPreset(.playful)
        behavior.evaluateNextBehaviorStep() // -> .resting
        behavior.handleActivityEvent(.stateChanged(from: .unknown, to: .locked))
        #expect(behavior.mode == .paused)
        #expect(behavior.activePresencePolicy.allowsWandering == false)

        behavior.handleActivityEvent(.stateChanged(from: .locked, to: .idle))
        #expect(behavior.mode == .resting)

        // Communication context keeps wandering disabled even for Playful preset
        behavior.handleContextEvent(.contextUpdated(DesktopContext(
            foregroundApplicationName: "Slack",
            foregroundBundleIdentifier: "com.tinyspeck.slackmacgap",
            contextCategory: .communication
        )))
        #expect(behavior.activePresencePolicy.allowsWandering == false)
        #expect(behavior.activePresencePolicy.allowsAmbientCues == false)

        // Direct user interaction remains dominant
        interactionController.handle(.hoverEntered)
        behavior.handleInteractionEvent(.hoverChanged(isHovering: true))
        #expect(behavior.mode == .observing)
        behavior.setPersonalityPreset(.curious)
        #expect(behavior.mode == .observing)

        behavior.shutdown()
        movementController.shutdown()
        windowController.close()
    }

    @Test("CharacterAnimationCoordinator clamps external reaction intensity cleanly")
    func animationReactionIntensityClamping() {
        let scene = EchoRenderScene(size: CGSize(width: 240, height: 240))
        scene.didMove(to: SKView(frame: CGRect(x: 0, y: 0, width: 240, height: 240)))
        let coordinator = scene.animationCoordinator

        coordinator.updateReactionIntensity(2.5)
        #expect(coordinator.reactionIntensity == 1.30)
        coordinator.updateReactionIntensity(0.2)
        #expect(coordinator.reactionIntensity == 0.70)
        coordinator.updateReactionIntensity(.nan)
        #expect(coordinator.reactionIntensity == 1.0)

        coordinator.startIdle()
        coordinator.updateReactionIntensity(1.2)
        coordinator.handleInteractionEvent(.tapTriggered)
        #expect(coordinator.state == .animating(.interactionTapReact))

        coordinator.stop(immediate: true)
    }
}
