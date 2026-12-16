import CoreGraphics
import Foundation
import Testing
@testable import EchoBehaviour

@Suite("Milestone D1 — EchoBehaviour Pure Module & Stage 1 Hard Safety Gate Tests")
struct EchoBehaviourModuleTests {

    @Test("BehaviourID taxonomy, priority ordering, and BehaviourDirective clamping remain deterministic")
    func taxonomyAndDirectiveBounds() {
        #expect(BehaviourID.allCases.count == 10)
        #expect(BehaviourID.idle.isAutonomous == true)
        #expect(BehaviourID.wander.isAutonomous == true)
        #expect(BehaviourID.workFocus.isAutonomous == true)
        #expect(BehaviourID.listen.isAutonomous == false)
        #expect(BehaviourID.talk.isAutonomous == false)

        #expect(BehaviourPriorityTier.autonomousIdle < .expressiveReaction)
        #expect(.expressiveReaction < .voiceOrChat)
        #expect(.voiceOrChat < .directInteraction)
        #expect(.directInteraction < .safetyOverride)

        let overflow = BehaviourDirective(behaviourID: .wander, priority: .autonomousIdle, intensity: 2.5)
        #expect(overflow.intensity == 1.0)
        let nanDirective = BehaviourDirective(behaviourID: .idle, priority: .autonomousIdle, intensity: .nan)
        #expect(nanDirective.intensity == 0.0)
        #expect(BehaviourValueNormalizer.clampTalkIntensity(-.infinity) == 0.0)
        #expect(BehaviourValueNormalizer.clampTalkIntensity(.infinity) == 1.0)
    }

    @Test("HardSafetyGate enforces precedence across hidden, sleep, lock, interaction, voice, Quiet Mode, and active typing")
    func hardSafetyGateRulesAndPrecedence() {
        let config = SafetyGateConfiguration(typingSuppressionWindow: 3.0, suppressesCursorReactionWhileTyping: true)

        let baseline = HardSafetyGate.evaluate(input: SafetyGateInput(), configuration: config)
        #expect(baseline == .unrestricted)

        let hidden = HardSafetyGate.evaluate(
            input: SafetyGateInput(isWindowVisible: false, typingInactivitySeconds: 0.2),
            configuration: config
        )
        #expect(hidden.overrideBehaviour == .sleep)
        #expect(hidden.allowsAutonomousBehavior == false)
        #expect(hidden.allowsCursorReaction == false)
        #expect(hidden.blockReasons.contains(.windowHidden))
        #expect(hidden.blockReasons.contains(.activeTyping))

        let interacting = HardSafetyGate.evaluate(
            input: SafetyGateInput(isUserInteracting: true),
            configuration: config
        )
        #expect(interacting.overrideBehaviour == .lookAround)
        #expect(interacting.allowsAutonomousBehavior == false)
        #expect(interacting.allowsCursorReaction == true)

        let voice = HardSafetyGate.evaluate(
            input: SafetyGateInput(isVoiceActive: true),
            configuration: config
        )
        #expect(voice.overrideBehaviour == .listen)
        #expect(voice.allowsAutonomousBehavior == false)
        #expect(voice.allowsCursorReaction == false)

        let quiet = HardSafetyGate.evaluate(
            input: SafetyGateInput(isQuietModeEnabled: true),
            configuration: config
        )
        #expect(quiet.overrideBehaviour == .workFocus)
        #expect(quiet.allowsAutonomousBehavior == false)
        #expect(quiet.allowsCursorReaction == false)
        #expect(quiet.blockReasons == [.quietMode])

        let typing = HardSafetyGate.evaluate(
            input: SafetyGateInput(typingInactivitySeconds: 1.2),
            configuration: config
        )
        #expect(typing.overrideBehaviour == .workFocus)
        #expect(typing.isActivelyTyping == true)
        #expect(typing.allowsAutonomousBehavior == false)
        #expect(typing.allowsWandering == false)
        #expect(typing.allowsAmbientCues == false)
        #expect(typing.allowsCursorReaction == false)

        let typingExpired = HardSafetyGate.evaluate(
            input: SafetyGateInput(typingInactivitySeconds: 3.0),
            configuration: config
        )
        #expect(typingExpired.overrideBehaviour == nil)
        #expect(typingExpired.isActivelyTyping == false)
        #expect(typingExpired.allowsAutonomousBehavior == true)
    }
}
