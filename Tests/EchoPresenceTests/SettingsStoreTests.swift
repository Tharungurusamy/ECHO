import CoreGraphics
import Foundation
import Testing
@testable import EchoPresence

@Suite("Milestone A14 Stage 2A — Settings Model & Store Tests")
struct SettingsStoreTests {
    private func makeIsolatedDefaults() -> (UserDefaults, String) {
        let suiteName = "com.echo.tests.settings.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        return (defaults, suiteName)
    }

    @Test("EchoSettings defaults preserve A1-A13 launch invariants and clamp out-of-range inputs")
    func defaultsAndClamping() throws {
        let defaults = EchoSettings.default
        #expect(defaults.isDesktopPresenceVisible == true)
        #expect(defaults.isAutonomousBehaviorEnabled == true)
        #expect(defaults.windowLevel == .floating)
        #expect(defaults.windowOpacity == 1.0)
        #expect(defaults.characterScale == 1.0)
        #expect(defaults.menuBarOnlyMode == false)
        #expect(defaults.adaptiveIdleFPS == true)
        #expect(defaults.isActivityMonitoringEnabled == true)
        #expect(defaults.allowsAutomaticMemoryProcessing == true)
        #expect(defaults.isEmotionAwarenessEnabled == false)
        #expect(defaults.personalityPreset == .balanced)
        #expect(defaults.savedWindowOrigin == nil)

        #expect(CodableWindowOrigin(x: .nan, y: 100) == nil)
        #expect(CodableWindowOrigin(x: 100, y: .infinity) == nil)
        let validOrigin = try #require(CodableWindowOrigin(point: CGPoint(x: -420, y: 210)))
        #expect(validOrigin.cgPoint == CGPoint(x: -420, y: 210))

        let clamped = EchoSettings(
            windowOpacity: 0.05,
            characterScale: 4.0
        )
        #expect(clamped.windowOpacity == DesktopWindowConfiguration.minOpacity)
        #expect(clamped.characterScale == DesktopWindowConfiguration.maxCharacterScale)

        let nonFinite = EchoSettings(
            windowOpacity: .nan,
            characterScale: -.infinity
        )
        #expect(nonFinite.windowOpacity == 1.0)
        #expect(nonFinite.characterScale == 1.0)
    }

    @Test("EchoSettings decoding fills missing keys from defaults and sanitizes extreme JSON values")
    func partialJSONDecoding() throws {
        let json = """
        {
          "characterScale": 9.5,
          "windowOpacity": 0.10,
          "personalityPreset": "curious",
          "menuBarOnlyMode": false
        }
        """
        let decoded = try JSONDecoder().decode(EchoSettings.self, from: Data(json.utf8))
        #expect(decoded.characterScale == DesktopWindowConfiguration.maxCharacterScale)
        #expect(decoded.windowOpacity == DesktopWindowConfiguration.minOpacity)
        #expect(decoded.personalityPreset == .curious)
        #expect(decoded.menuBarOnlyMode == false)
        #expect(decoded.isDesktopPresenceVisible == true)
        #expect(decoded.adaptiveIdleFPS == true)
        #expect(decoded.isEmotionAwarenessEnabled == false)
    }

    @Test("SettingsStore persists changes across instances, recovers from corruption, and resets cleanly")
    @MainActor
    func persistenceAndRecovery() throws {
        let (defaults, suiteName) = makeIsolatedDefaults()
        defer { UserDefaults.standard.removePersistentDomain(forName: suiteName) }

        let store = SettingsStore(userDefaults: defaults)
        #expect(store.didRecoverFromCorruptData == false)
        #expect(store.settings == .default)

        var emitted: [EchoSettings] = []
        store.onSettingsChanged = { emitted.append($0) }

        // Idempotent apply emits nothing.
        #expect(store.apply(.default) == false)
        #expect(emitted.isEmpty)

        let origin = try #require(CodableWindowOrigin(point: CGPoint(x: 320, y: 180)))
        let updated = store.update { settings in
            settings.isDesktopPresenceVisible = false
            settings.windowLevel = .desktop
            settings.windowOpacity = 0.72
            settings.characterScale = 1.25
            settings.menuBarOnlyMode = true
            settings.adaptiveIdleFPS = false
            settings.isEmotionAwarenessEnabled = true
            settings.personalityPreset = .playful
            settings.savedWindowOrigin = origin
        }
        #expect(updated == true)
        #expect(emitted.count == 1)

        // Second store instance loads persisted values identically.
        let reloaded = SettingsStore(userDefaults: defaults)
        #expect(reloaded.didRecoverFromCorruptData == false)
        #expect(reloaded.settings.isDesktopPresenceVisible == false)
        #expect(reloaded.settings.windowLevel == .desktop)
        #expect(reloaded.settings.windowOpacity == 0.72)
        #expect(reloaded.settings.characterScale == 1.25)
        #expect(reloaded.settings.menuBarOnlyMode == true)
        #expect(reloaded.settings.adaptiveIdleFPS == false)
        #expect(reloaded.settings.isEmotionAwarenessEnabled == true)
        #expect(reloaded.settings.personalityPreset == .playful)
        #expect(reloaded.settings.savedWindowOrigin == origin)

        reloaded.resetToDefaults()
        #expect(reloaded.settings == .default)

        // Corrupt JSON payload falls back cleanly to defaults and flags recovery.
        defaults.set(Data("not-valid-json".utf8), forKey: SettingsStore.defaultStorageKey)
        let recovered = SettingsStore(userDefaults: defaults)
        #expect(recovered.didRecoverFromCorruptData == true)
        #expect(recovered.settings == .default)
    }
}
