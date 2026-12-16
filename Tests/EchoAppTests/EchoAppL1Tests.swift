import AppKit
import EchoBehaviour
import EchoBridge
import EchoPlatform
import EchoPresence
import Foundation
import Testing
@testable import EchoApp

@Suite("Milestone L1 — Voice Activation, Mic Recovery UI & Listen Priority Tests")
struct EchoAppL1Tests {
    @Test("AppDelegate routes push-to-talk hotkey & mic capture into EchoBehaviour .listen state and unregisters cleanly on termination")
    @MainActor
    func pushToTalkActivatesListenBehaviourAndCleansUp() async throws {
        let suiteName = "com.echo.tests.l1.ptt.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("echo-app-l1-ptt-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let permProvider = InMemoryMicrophonePermissionProvider(status: .authorized)
        let capture = MockAudioInputCapture()
        let audioEngine = AudioSessionEngine(
            configuration: AudioSessionConfiguration(targetSampleRate: 16_000.0, silenceTimeoutSeconds: 1.5),
            permissionManager: AudioPermissionManager(provider: permProvider),
            captureProvider: capture
        )
        let hotkey = InMemoryPushToTalkHotkey()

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
            pushToTalkHotkey: hotkey
        )
        delegate.applicationWillFinishLaunching(Notification(name: NSApplication.willFinishLaunchingNotification, object: nil))
        delegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification, object: nil))

        #expect(hotkey.isRegistered == true)
        #expect(hotkey.registeredCombo == .optionSpace)

        // Start voice capture via AppDelegate (equivalent to hotkey or mic button press).
        let outcome = await delegate.startVoiceCapture()
        #expect(outcome.isGranted == true)
        #expect(capture.isCapturing == true)
        #expect(delegate.behaviorController.activeExpressionSession == .listening)
        #expect(delegate.behaviorController.arbitrator.currentDirective.behaviourID == .listen)
        #expect(delegate.behaviorController.arbitrator.currentDirective.priority == .voiceOrChat)
        #expect(delegate.chatPopoverController.activeViewModel?.isVoiceCapturing == true)

        // Feed audio samples and verify live RMS propagation without disk writes.
        capture.emit(samples: Array(repeating: Float(0.35), count: 256), sampleRate: 16_000.0)
        try await Task.sleep(for: .milliseconds(50))
        #expect((delegate.chatPopoverController.activeViewModel?.voiceInputLevel ?? 0.0) >= 0.30)

        let captured = delegate.stopVoiceCaptureIfActive()
        #expect(captured?.samples.count == 256)
        #expect(capture.isCapturing == false)
        #expect(delegate.chatPopoverController.activeViewModel?.isVoiceCapturing == false)

        // Push-to-talk hotkey simulatePress() -> capture starts -> simulateRelease() -> stops cleanly.
        hotkey.simulatePress()
        let pressDeadline = Date().addingTimeInterval(2.0)
        while !capture.isCapturing && Date() < pressDeadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(capture.isCapturing == true)
        hotkey.simulateRelease()
        #expect(capture.isCapturing == false)

        // Termination cleanly unregisters hotkey & clears RAM buffer.
        _ = await delegate.startVoiceCapture()
        delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification, object: NSApplication.shared))
        #expect(hotkey.isRegistered == false)
        #expect(audioEngine.bufferedSampleCount == 0)
    }

    @Test("Denied mic permission surfaces System Settings recovery link in ChatPopoverViewModel without crashing")
    @MainActor
    func deniedMicPermissionSurfacesSettingsRecovery() async throws {
        let suiteName = "com.echo.tests.l1.denied.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("echo-app-l1-denied-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let permProvider = InMemoryMicrophonePermissionProvider(status: .denied)
        let capture = MockAudioInputCapture()
        let audioEngine = AudioSessionEngine(
            permissionManager: AudioPermissionManager(provider: permProvider),
            captureProvider: capture
        )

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
            pushToTalkHotkey: InMemoryPushToTalkHotkey()
        )
        delegate.applicationWillFinishLaunching(Notification(name: NSApplication.willFinishLaunchingNotification, object: nil))
        delegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification, object: nil))
        defer {
            delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification, object: NSApplication.shared))
        }

        let outcome = await delegate.startVoiceCapture()
        #expect(outcome.isGranted == false)
        #expect(capture.startCount == 0)
        #expect(delegate.chatPopoverController.isPopoverOpen == true)
        #expect(delegate.chatPopoverController.activeViewModel?.isVoiceCapturing == false)
        #expect(delegate.chatPopoverController.activeViewModel?.permissionRecoveryURL == MicrophonePermissionOutcome.microphoneSettingsURL)
        #expect(delegate.chatPopoverController.activeViewModel?.errorBanner?.contains("System Settings") == true)

        // Also test standalone ChatPopoverViewModel openPermissionSettings() action with mocked URL opener.
        var openedURLs: [URL] = []
        let vm = ChatPopoverViewModel(
            streamHandler: { _ in AsyncThrowingStream { $0.finish() } },
            cancelHandler: { _ in BridgeCognitiveCancelResponse(accepted: false, requestId: "", status: "none") },
            openURLHandler: { url in
                openedURLs.append(url)
                return true
            }
        )
        vm.setVoiceCaptureState(
            isCapturing: false,
            recoveryMessage: outcome.recoveryMessage,
            recoveryURL: outcome.systemSettingsURL
        )
        #expect(vm.openPermissionSettings() == true)
        #expect(openedURLs == [MicrophonePermissionOutcome.microphoneSettingsURL])
    }
}
