import AppKit
import EchoBehaviour
import EchoBridge
import EchoPlatform
import EchoPresence
import Foundation
import Testing
@testable import EchoApp

@MainActor
private final class MockL4StatusItemProvider: StatusItemProviding {
    var menu: NSMenu?
    var isVisible: Bool = false

    func configureButton(title: String, systemSymbolName: String?, accessibilityDescription: String) {}

    func invalidate() {
        isVisible = false
        menu = nil
    }
}

@Suite("Milestone L4 — Voice Settings, Mute Toggle, Live Envelopes & Route Recovery App Tests", .serialized)
struct EchoAppL4Tests {
    @Test("StatusBarController Mute Voice Output toggle & SettingsViewModel voice preferences control hotkey and TTS playback")
    @MainActor
    func muteToggleAndVoiceSettingsSynchronization() async throws {
        let suiteName = "com.echo.tests.l4.settings.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("echo-app-l4-settings-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let settingsStore = SettingsStore(userDefaults: defaults)
        let hotkey = InMemoryPushToTalkHotkey()
        let mockTTS = MockTTSProvider(simulatedDurationPerSentenceNs: 2_000_000_000, simulatedEnvelopeRMS: 0.25)

        let delegate = AppDelegate(
            configuration: AppConfiguration(appName: "ECHO", activationPolicy: .prohibited),
            contextMonitor: EchoContextMonitor(configuration: ContextConfiguration(isMonitoringEnabled: false)),
            activityMonitor: EchoActivityMonitor(configuration: ActivityConfiguration(isActivityMonitoringEnabled: false)),
            settingsStore: settingsStore,
            keychainStore: InMemoryKeychainStore(),
            statusItemProviderFactory: { MockL4StatusItemProvider() },
            settingsActivationHandler: { _ in },
            installPopoverEventMonitors: false,
            activationPolicyApplier: { _ in },
            quitHandler: {},
            memoryStorageURL: tempDir.appendingPathComponent("echo_memory.sqlite3"),
            startsSidecarOnLaunch: false,
            pushToTalkHotkey: hotkey,
            ttsProvider: mockTTS,
            enableVoiceOutput: true
        )
        delegate.applicationWillFinishLaunching(Notification(name: NSApplication.willFinishLaunchingNotification, object: nil))
        delegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification, object: nil))
        defer {
            delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification, object: NSApplication.shared))
        }

        // SettingsTab count invariant remains strictly 3 tabs.
        #expect(SettingsTab.allCases == [.presence, .behavior, .memory])
        #expect(hotkey.isRegistered == true)

        // Tray Menu has Mute Voice Output item & reflects mute state live.
        let statusBar = try #require(delegate.statusBarController)
        let muteItem = try #require(statusBar.menu.item(withTag: StatusBarController.MenuTag.toggleVoiceMute.rawValue))
        #expect(muteItem.state == .off)

        // Enqueue TTS sentence directly while checking AppDelegate mute behavior without AVSpeech XPC contention.
        delegate.speechPlaybackCoordinator.enqueue(sentence: "This should be muted right away.")
        let speakDeadline = Date().addingTimeInterval(5.0)
        while !mockTTS.isSpeaking && Date() < speakDeadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(mockTTS.isSpeaking == true)

        delegate.toggleVoiceMute()
        statusBar.refresh()
        #expect(settingsStore.settings.isVoiceMuted == true)
        #expect(muteItem.state == .on)
        #expect(mockTTS.stopCallCount >= 1)

        // Opening Behavior tab surfaces System Default voice & binds settings updates to hotkey registration.
        delegate.openSettings(tab: .behavior)
        let settingsVM = try #require(delegate.settingsWindowController.activeViewModel)
        #expect(settingsVM.availableVoices.first?.id == "")
        #expect(settingsVM.availableVoices.first?.name == "System Default")
        settingsVM.updateSettings { $0.pushToTalkShortcutEnabled = false }
        #expect(hotkey.isRegistered == false)

        settingsVM.updateSettings { $0.pushToTalkShortcutEnabled = true }
        #expect(hotkey.isRegistered == true)

        // Disabling Voice Mode blocks mic capture with clean recovery guidance and unregisters hotkey.
        settingsVM.updateSettings { $0.isVoiceEnabled = false }
        #expect(hotkey.isRegistered == false)
        let blocked = await delegate.startVoiceCapture()
        #expect(blocked.isGranted == false)
        #expect(blocked.recoveryMessage?.contains("disabled") == true)
    }

    @Test("AppDelegate routes live mic & TTS RMS envelopes into CharacterAnimationCoordinator and recovers across AirPods hot-swap")
    @MainActor
    func liveAudioEnvelopesAndAirPodsRouteRecovery() async throws {
        let suiteName = "com.echo.tests.l4.live.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("echo-app-l4-live-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let permProvider = InMemoryMicrophonePermissionProvider(status: .authorized)
        let capture = MockAudioInputCapture()
        let routeMonitor = MockAudioRouteMonitor()
        let audioEngine = AudioSessionEngine(
            configuration: AudioSessionConfiguration(
                targetSampleRate: 16_000.0,
                vadRmsThreshold: 0.04,
                vadMinSpeechFrames: 1,
                silenceTimeoutSeconds: 2.0
            ),
            permissionManager: AudioPermissionManager(provider: permProvider),
            captureProvider: capture,
            routeMonitor: routeMonitor
        )
        let mockTTS = MockTTSProvider(simulatedDurationPerSentenceNs: 220_000_000, simulatedEnvelopeRMS: 0.25)

        let delegate = AppDelegate(
            configuration: AppConfiguration(appName: "ECHO", activationPolicy: .prohibited),
            contextMonitor: EchoContextMonitor(configuration: ContextConfiguration(isMonitoringEnabled: false)),
            activityMonitor: EchoActivityMonitor(configuration: ActivityConfiguration(isActivityMonitoringEnabled: false)),
            settingsStore: SettingsStore(userDefaults: defaults),
            keychainStore: InMemoryKeychainStore(),
            settingsActivationHandler: { _ in },
            installPopoverEventMonitors: false,
            activationPolicyApplier: { _ in },
            quitHandler: {},
            memoryStorageURL: tempDir.appendingPathComponent("echo_memory.sqlite3"),
            startsSidecarOnLaunch: false,
            audioSessionEngine: audioEngine,
            autoTranscribeVoice: false,
            ttsProvider: mockTTS,
            enableVoiceOutput: true
        )
        delegate.applicationWillFinishLaunching(Notification(name: NSApplication.willFinishLaunchingNotification, object: nil))
        delegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification, object: nil))
        defer {
            delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification, object: NSApplication.shared))
        }

        let coordinator = try #require(delegate.renderer.scene?.animationCoordinator)
        let started = await delegate.startVoiceCapture()
        #expect(started.isGranted == true)
        #expect(delegate.behaviorController.activeExpressionSession == .listening)
        #expect(coordinator.enterListen(immediate: true) == true)

        // Live mic samples modulate listening intensity via AudioSessionEngine -> BehaviorController -> AnimationCoordinator.
        let t0 = Date()
        capture.emit(samples: Array(repeating: Float(0.24), count: 256), sampleRate: 16_000.0, at: t0)
        capture.emit(samples: Array(repeating: Float(0.24), count: 256), sampleRate: 16_000.0, at: t0.addingTimeInterval(0.05))
        let listenDeadline = Date().addingTimeInterval(1.0)
        while coordinator.currentListenIntensity <= 0.05 && Date() < listenDeadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(coordinator.currentListenIntensity > 0.1)

        // Simulated AirPods route swap restarts capture seamlessly without breaking listening session.
        routeMonitor.simulateRouteChange(.inputChanged)
        #expect(capture.startCount == 2)
        #expect(capture.isCapturing == true)
        #expect(audioEngine.state == .listening)

        _ = delegate.stopVoiceCaptureIfActive()

        // Active talking phase receives TTS RMS envelope updates -> modulates currentTalkIntensity > 0.
        delegate.syncBehaviorToChatPhase(.talking, talkIntensity: 0.25)
        delegate.speechPlaybackCoordinator.enqueue(sentence: "Speaking with live envelope!")
        let talkDeadline = Date().addingTimeInterval(1.0)
        while coordinator.currentTalkIntensity <= 0.30 && Date() < talkDeadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(coordinator.currentTalkIntensity > 0.30)

        delegate.cancelVoiceCapture()
    }
}
