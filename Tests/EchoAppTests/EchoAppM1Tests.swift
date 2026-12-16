import AppKit
import EchoBehaviour
import EchoBridge
import EchoPlatform
import EchoPresence
import Foundation
import Testing
@testable import EchoApp

@MainActor
private final class MockM1StatusItemProvider: StatusItemProviding {
    var menu: NSMenu?
    var isVisible: Bool = false

    func configureButton(title: String, systemSymbolName: String?, accessibilityDescription: String) {}

    func invalidate() {
        isVisible = false
        menu = nil
    }
}

@Suite("Milestone M1 — Perception Gate Onboarding UI, Tray Hook & Default-Off Settings Tests", .serialized)
struct EchoAppM1Tests {
    @Test("EchoSettings decodes legacy pre-M1 JSON with all Perception tiers disabled while preserving 3 SettingsTabs")
    @MainActor
    func legacySettingsDefaultOffPerception() throws {
        #expect(SettingsTab.allCases == [.presence, .behavior, .memory])

        let legacyJSON = """
        {
          "isDesktopPresenceVisible": true,
          "isAutonomousBehaviorEnabled": true,
          "windowLevel": "floating",
          "windowOpacity": 1.0,
          "characterScale": 1.0,
          "menuBarOnlyMode": false,
          "adaptiveIdleFPS": true,
          "isActivityMonitoringEnabled": true,
          "allowsAutomaticMemoryProcessing": true,
          "personalityPreset": "balanced",
          "llmProviderId": "openai",
          "llmDefaultTier": "fast",
          "llmFastModel": "gpt-4o-mini",
          "llmReasoningModel": "gpt-4o",
          "isVoiceEnabled": true,
          "isVoiceMuted": false,
          "preferredVoiceIdentifier": "",
          "pushToTalkShortcutEnabled": true
        }
        """
        let decoded = try JSONDecoder().decode(EchoSettings.self, from: Data(legacyJSON.utf8))
        #expect(decoded.isPerceptionTier0Enabled == false)
        #expect(decoded.isPerceptionTier1Enabled == false)
        #expect(decoded.isPerceptionTier2Enabled == false)
        #expect(decoded.perceptionCustomDenylistBundleIDs.isEmpty)
    }

    @Test("PerceptionOnboardingViewModel & lazy window sync opt-in toggles, denylist rules, and TCC links cleanly via AppDelegate")
    @MainActor
    func onboardingViewModelLazyWindowAndAppDelegateSync() throws {
        let suiteName = "com.echo.tests.m1.perception.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("echo-app-m1-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let settingsStore = SettingsStore(userDefaults: defaults)
        let tccProvider = InMemoryPerceptionTCCProvider(
            accessibilityStatus: .denied,
            screenCaptureStatus: .denied,
            grantOnPromptTiers: [.tier1AccessibilityText]
        )

        let delegate = AppDelegate(
            configuration: AppConfiguration(appName: "ECHO", activationPolicy: .prohibited),
            contextMonitor: EchoContextMonitor(configuration: ContextConfiguration(isMonitoringEnabled: false)),
            activityMonitor: EchoActivityMonitor(configuration: ActivityConfiguration(isActivityMonitoringEnabled: false)),
            settingsStore: settingsStore,
            keychainStore: InMemoryKeychainStore(),
            statusItemProviderFactory: { MockM1StatusItemProvider() },
            settingsActivationHandler: { _ in },
            installPopoverEventMonitors: false,
            activationPolicyApplier: { _ in },
            quitHandler: {},
            memoryStorageURL: tempDir.appendingPathComponent("echo_memory.sqlite3"),
            startsSidecarOnLaunch: false,
            perceptionTCCProvider: tccProvider
        )
        delegate.applicationWillFinishLaunching(Notification(name: NSApplication.willFinishLaunchingNotification, object: nil))
        delegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification, object: nil))
        defer {
            delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification, object: NSApplication.shared))
        }

        // Menu item exists and Perception window stays lazily unallocated until opened.
        let statusBar = try #require(delegate.statusBarController)
        #expect(statusBar.menu.item(withTag: StatusBarController.MenuTag.openPerceptionSettings.rawValue) != nil)
        #expect(delegate.perceptionOnboardingWindowController.isWindowOpen == false)
        #expect(delegate.perceptionGate.policy == .allDisabled)

        // Opening Settings -> Behavior keeps 3 tabs; clicking Perception opens lazy window.
        delegate.openSettings(tab: .behavior)
        let settingsVM = try #require(delegate.settingsWindowController.activeViewModel)
        settingsVM.openPerceptionSettings()
        #expect(delegate.perceptionOnboardingWindowController.isWindowOpen == true)

        let vm = try #require(delegate.perceptionOnboardingWindowController.activeViewModel)
        #expect(vm.isEnabled(for: .tier0AppMetadata) == false)
        #expect(vm.isEnabled(for: .tier1AccessibilityText) == false)
        #expect(vm.isEnabled(for: .tier2ScreenCapture) == false)
        #expect(vm.permissionStatus(for: .tier1AccessibilityText) == .denied)

        // Enabling Tier 1 & Tier 2 without TCC stays blocked with actionable System Settings guidance and 0 silent loops.
        vm.setTierEnabled(true, for: .tier1AccessibilityText)
        vm.setTierEnabled(true, for: .tier2ScreenCapture)
        #expect(delegate.perceptionGate.policy.isTier1AccessibilityEnabled == true)
        #expect(delegate.perceptionGate.policy.isTier2ScreenCaptureEnabled == true)

        let blockedDecision = delegate.perceptionGate.evaluate(tier: .tier1AccessibilityText, bundleIdentifier: "com.apple.TextEdit")
        #expect(blockedDecision.isAllowed == false)
        #expect(blockedDecision.settingsURL == SystemPerceptionTCCProvider.accessibilitySettingsURL)
        #expect(tccProvider.requestCount(for: .tier1AccessibilityText) == 0)

        // Explicit user-initiated "Request Access" grants Tier 1 while denied Tier 2 surfaces System Settings URL safely.
        #expect(vm.requestAccess(for: .tier1AccessibilityText) == .granted)
        #expect(delegate.perceptionGate.evaluate(tier: .tier1AccessibilityText, bundleIdentifier: "com.apple.TextEdit").isAllowed == true)
        #expect(vm.requestAccess(for: .tier2ScreenCapture) == .denied)
        #expect(vm.statusBanner?.isError == true)

        // Custom denylist add & remove sync live through SettingsStore to PerceptionGate.
        vm.customDenylistDraft = "com.custom.vault"
        #expect(vm.addCustomDenylistBundleID() == true)
        #expect(delegate.perceptionGate.evaluate(tier: .tier1AccessibilityText, bundleIdentifier: "com.custom.vault").isAllowed == false)

        vm.removeCustomDenylistBundleID("com.custom.vault")
        #expect(delegate.perceptionGate.evaluate(tier: .tier1AccessibilityText, bundleIdentifier: "com.custom.vault").isAllowed == true)

        // Built-in Keychain remains strictly blocked regardless.
        #expect(delegate.perceptionGate.evaluate(tier: .tier1AccessibilityText, bundleIdentifier: "com.apple.keychainaccess").isAllowed == false)

        // Verify System Settings URL opening helper resolves cleanly without launching System Settings in test.
        var openedURLs: [URL] = []
        let standaloneVM = PerceptionOnboardingViewModel(
            settingsStore: settingsStore,
            perceptionGate: delegate.perceptionGate,
            openURLHandler: { url in
                openedURLs.append(url)
                return true
            }
        )
        #expect(standaloneVM.openSystemSettings(for: .tier2ScreenCapture) == true)
        #expect(openedURLs == [SystemPerceptionTCCProvider.screenCaptureSettingsURL])

        // Closing window clears controller references cleanly.
        delegate.perceptionOnboardingWindowController.close()
        #expect(delegate.perceptionOnboardingWindowController.isWindowOpen == false)
        #expect(delegate.perceptionOnboardingWindowController.activeViewModel == nil)
    }
}
