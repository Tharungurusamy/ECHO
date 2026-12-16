import EchoBehaviour
import EchoPresence
import Foundation
import SpriteKit
import Testing

@Suite("Milestone M4 — Visor Perceiving Indicator & Multimodal Opt-In Setting Tests")
struct EchoM4IndicatorAndSettingsTests {
    @Test("CharacterHeadNode perceptionBadge starts hidden and illuminates cleanly without disrupting idle or posture")
    @MainActor
    func visorPerceptionBadgeLifecycle() {
        let character = EchoCharacterNode()
        let coordinator = CharacterAnimationCoordinator()
        coordinator.attach(to: character)
        coordinator.startIdle()

        #expect(character.head.perceptionBadge.isHidden == true)
        #expect(character.head.perceptionBadge.alpha == 0.0)
        #expect(coordinator.isPerceivingActive == false)

        // Activate Perceiving badge during idle / posture without changing locomotion or posture state.
        #expect(coordinator.enterSit())
        coordinator.setPerceivingActive(true)
        #expect(coordinator.isPerceivingActive == true)
        #expect(coordinator.posture == .sitting)
        #expect(character.head.perceptionBadge.isHidden == false)
        #expect(character.head.perceptionBadge.action(forKey: CharacterAnimationActions.ActionKey.perceptionBadgePulse) != nil)

        // Deactivate cleanly restores hidden lens while preserving posture.
        coordinator.setPerceivingActive(false)
        #expect(coordinator.isPerceivingActive == false)
        #expect(coordinator.posture == .sitting)
        #expect(character.head.perceptionBadge.isHidden == true)
        #expect(character.head.perceptionBadge.alpha == 0.0)
        #expect(character.head.perceptionBadge.action(forKey: CharacterAnimationActions.ActionKey.perceptionBadgePulse) == nil)

        // Stop clears badge even if active.
        coordinator.setPerceivingActive(true)
        #expect(character.head.perceptionBadge.isHidden == false)
        coordinator.stop(immediate: true)
        #expect(coordinator.isPerceivingActive == false)
        #expect(character.head.perceptionBadge.isHidden == true)
    }

    @Test("EchoSettings defaults isPerceptionMultimodalConsentEnabled to false and preserves legacy JSON decoding")
    func multimodalSettingDefaultOffAndBackwardCompatibility() throws {
        #expect(EchoSettings.default.isPerceptionMultimodalConsentEnabled == false)

        var custom = EchoSettings.default
        custom.isPerceptionMultimodalConsentEnabled = true
        let encoded = try JSONEncoder().encode(custom)
        let decoded = try JSONDecoder().decode(EchoSettings.self, from: encoded)
        #expect(decoded.isPerceptionMultimodalConsentEnabled == true)

        // Legacy M1-M3 JSON without isPerceptionMultimodalConsentEnabled decodes safely to false.
        let legacyJSON = """
        {
          "isDesktopPresenceVisible": true,
          "isPerceptionTier0Enabled": true,
          "isPerceptionTier1Enabled": true,
          "isPerceptionTier2Enabled": true
        }
        """
        let legacyData = try #require(legacyJSON.data(using: .utf8))
        let decodedLegacy = try JSONDecoder().decode(EchoSettings.self, from: legacyData)
        #expect(decodedLegacy.isPerceptionTier2Enabled == true)
        #expect(decodedLegacy.isPerceptionMultimodalConsentEnabled == false)
    }
}
