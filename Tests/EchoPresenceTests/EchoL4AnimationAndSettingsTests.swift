import AppKit
import Foundation
import SpriteKit
import Testing
@testable import EchoPresence

@Suite("Milestone L4 — Listening Envelope Animation & Voice Settings Persistence Tests")
struct EchoL4AnimationAndSettingsTests {
    @Test("CharacterAnimationCoordinator.updateListeningIntensity modulates chestCore & head without interrupting .face blinking")
    @MainActor
    func updateListeningIntensityModulatesAndPreservesBlink() {
        let character = EchoCharacterNode()
        let coordinator = CharacterAnimationCoordinator(
            configuration: AnimationConfiguration(talkIntensityDeadband: 0.05, talkTweenDuration: 0)
        )
        coordinator.attach(to: character)
        coordinator.startIdle()

        // Rejected outside .expressiveListen.
        #expect(coordinator.updateListeningIntensity(0.8) == false)

        // Enter listen immediately and modulate intensity directly.
        #expect(coordinator.enterListen(immediate: true) == true)
        #expect(coordinator.state == .animating(.expressiveListen))
        #expect(coordinator.channelOccupancies[.face] == nil)

        // Non-trivial audio envelope schedules chestCore & subtle head tilt actions without blocking .face blinking.
        #expect(coordinator.updateListeningIntensity(0.80) == true)
        #expect(abs(coordinator.currentListenIntensity - 0.80) < 0.001)
        #expect(character.torso.chestCore.action(forKey: CharacterAnimationActions.ActionKey.expressiveListenCore) != nil)
        #expect(character.headPivot.action(forKey: CharacterAnimationActions.ActionKey.expressiveListen) != nil)

        // Direct immediate envelope application updates visual scale/alpha without modifying .face eyes.
        CharacterAnimationActions.applyListeningEnvelope(
            on: character,
            clampedIntensity: 0.80,
            personalityIntensity: 1.0,
            duration: 0
        )
        #expect(character.torso.chestCore.xScale > 1.08)
        #expect(character.torso.chestCore.alpha > 0.90)

        // Deadband filters micro-jitter (< 0.05).
        #expect(coordinator.updateListeningIntensity(0.82) == false)

        // Returning to silence (0.0) wakes silence guard cleanly.
        #expect(coordinator.updateListeningIntensity(0.0) == true)
        #expect(coordinator.currentListenIntensity == 0.0)
        CharacterAnimationActions.applyListeningEnvelope(
            on: character,
            clampedIntensity: 0.0,
            personalityIntensity: 1.0,
            duration: 0
        )
        #expect(abs(character.torso.chestCore.xScale - 1.0) < 0.001)

        // Autonomous blink still acquires .face cleanly during .expressiveListen.
        #expect(coordinator.triggerBlinkIfPermitted() == true)

        // NaN & extreme values clamp safely into [0, 1].
        #expect(coordinator.updateListeningIntensity(.nan) == false)
        #expect(coordinator.updateListeningIntensity(5.0) == true)
        #expect(coordinator.currentListenIntensity == 1.0)

        // Exiting listen clears listen tracking cleanly.
        #expect(coordinator.exitExpressiveToIdle(immediate: true) == true)
        #expect(coordinator.state == .idle)
        #expect(coordinator.currentListenIntensity == 0.0)
    }

    @Test("EchoBehaviorController.updateListeningIntensity emits .listeningIntensityUpdated only while .listening")
    @MainActor
    func behaviorControllerListeningEnvelopeForwarding() {
        let controller = EchoBehaviorController(configuration: BehaviorConfiguration(isAutonomousMovementEnabled: false))
        let character = EchoCharacterNode()
        let coordinator = CharacterAnimationCoordinator(
            configuration: AnimationConfiguration(talkIntensityDeadband: 0.05, talkTweenDuration: 0)
        )
        coordinator.attach(to: character)
        coordinator.startIdle()
        controller.onBehaviorEvent = { event in
            let accepted = coordinator.handleBehaviorEvent(event)
            controller.reconcileEventDispatch(event, accepted: accepted)
        }
        controller.start()

        // Rejected when idle.
        #expect(controller.updateListeningIntensity(0.6) == false)

        #expect(controller.beginListening(allowDuringHover: true) == true)
        #expect(controller.activeExpressionSession == .listening)
        #expect(coordinator.enterListen(immediate: true) == true)

        #expect(controller.updateListeningIntensity(0.75) == true)
        #expect(abs(coordinator.currentListenIntensity - 0.75) < 0.001)
        #expect(controller.endExpressiveSession(immediate: true) == true)
    }

    @Test("EchoSettings decodes legacy pre-L4 JSON cleanly with voice defaults and persists new Voice preferences")
    @MainActor
    func echoSettingsVoiceDefaultsAndBackwardCompatibility() throws {
        // Legacy 15-field JSON (prior to PHASE-L L4 voice keys).
        let legacyJSON = """
        {
          "isDesktopPresenceVisible": true,
          "isAutonomousBehaviorEnabled": false,
          "windowLevel": "floating",
          "windowOpacity": 0.9,
          "characterScale": 1.1,
          "menuBarOnlyMode": true,
          "adaptiveIdleFPS": true,
          "isActivityMonitoringEnabled": true,
          "allowsAutomaticMemoryProcessing": false,
          "personalityPreset": "calm",
          "llmProviderId": "openai",
          "llmDefaultTier": "fast",
          "llmFastModel": "gpt-4o-mini",
          "llmReasoningModel": "gpt-4o"
        }
        """
        let decoded = try JSONDecoder().decode(EchoSettings.self, from: Data(legacyJSON.utf8))
        #expect(decoded.menuBarOnlyMode == true)
        #expect(decoded.personalityPreset == .calm)
        #expect(decoded.isVoiceEnabled == true)
        #expect(decoded.isVoiceMuted == false)
        #expect(decoded.preferredVoiceIdentifier == "")
        #expect(decoded.pushToTalkShortcutEnabled == true)

        // SettingsStore persists updated voice preferences & trims voice ID cleanly.
        let suite = "com.echo.tests.l4.settings.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = SettingsStore(userDefaults: defaults)
        store.update {
            $0.isVoiceEnabled = true
            $0.isVoiceMuted = true
            $0.preferredVoiceIdentifier = "  com.apple.voice.compact.en-US.Samantha  "
            $0.pushToTalkShortcutEnabled = false
        }

        let reloaded = SettingsStore(userDefaults: defaults)
        #expect(reloaded.settings.isVoiceEnabled == true)
        #expect(reloaded.settings.isVoiceMuted == true)
        #expect(reloaded.settings.preferredVoiceIdentifier == "com.apple.voice.compact.en-US.Samantha")
        #expect(reloaded.settings.pushToTalkShortcutEnabled == false)
    }
}
