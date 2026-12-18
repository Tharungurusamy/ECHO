import AppKit
import EchoBehaviour
import EchoBridge
import EchoPlatform
import EchoPresence
import Foundation
import Testing
@testable import EchoApp

@Suite("Milestone L3 — Sentence-Chunked TTS Playback & <150ms Barge-In Tests")
struct EchoAppL3Tests {
    private final class CancelRecorder: @unchecked Sendable {
        private let lock = NSLock()
        private var ids: [String] = []

        func record(_ id: String) {
            lock.lock()
            ids.append(id)
            lock.unlock()
        }

        func snapshot() -> [String] {
            lock.lock()
            defer { lock.unlock() }
            return ids
        }
    }

    @Test("Streamed LLM reply queues sentence-chunked TTS and triggerBargeIn halts audio + SSE <150ms while entering .listen")
    @MainActor
    func streamedReplySpeaksAndBargeInInterruptsFast() async throws {
        let suiteName = "com.echo.tests.l3.barge.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("echo-app-l3-barge-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let cancelRecorder = CancelRecorder()
        let mockTTS = MockTTSProvider(simulatedDurationPerSentenceNs: 350_000_000)
        let l3Settings = SettingsStore(userDefaults: defaults)
        l3Settings.update { $0.isAutoReadRepliesEnabled = true }

        let delegate = AppDelegate(
            configuration: AppConfiguration(appName: "ECHO", activationPolicy: .prohibited),
            contextMonitor: EchoContextMonitor(configuration: ContextConfiguration(isMonitoringEnabled: false)),
            activityMonitor: EchoActivityMonitor(configuration: ActivityConfiguration(isActivityMonitoringEnabled: false)),
            settingsStore: l3Settings,
            keychainStore: InMemoryKeychainStore(),
            settingsActivationHandler: { _ in },
            chatStreamHandler: { _ in
                AsyncThrowingStream { continuation in
                    continuation.yield(.token(BridgeCognitiveTokenEvent(delta: "First sentence done. ", index: 0)))
                    continuation.yield(.token(BridgeCognitiveTokenEvent(delta: "Second ongoing phrase ", index: 1)))
                    let t = Task {
                        try? await Task.sleep(for: .seconds(5))
                        continuation.finish()
                    }
                    continuation.onTermination = { _ in t.cancel() }
                }
            },
            chatCancelHandler: { reqId in
                cancelRecorder.record(reqId)
                return BridgeCognitiveCancelResponse(accepted: true, requestId: reqId, status: "cancelled")
            },
            installPopoverEventMonitors: false,
            activationPolicyApplier: { _ in },
            quitHandler: {},
            memoryStorageURL: tempDir.appendingPathComponent("echo_memory.sqlite3"),
            startsSidecarOnLaunch: false,
            ttsProvider: mockTTS,
            enableVoiceOutput: true
        )
        delegate.applicationWillFinishLaunching(Notification(name: NSApplication.willFinishLaunchingNotification, object: nil))
        delegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification, object: nil))
        defer {
            delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification, object: NSApplication.shared))
        }

        delegate.openChatPopover()
        let vm = try #require(delegate.chatPopoverController.activeViewModel)
        vm.draftInput = "Tell me a long story"
        let streamTask = vm.submitMessage()

        // Wait until first sentence begins speaking and stream is active.
        let speakDeadline = Date().addingTimeInterval(2.0)
        while !mockTTS.isSpeaking && Date() < speakDeadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(mockTTS.spokenSentences == ["First sentence done."])
        #expect(vm.isSending == true)

        // Barge-in interrupts TTS, cancels SSE stream, and enters .listen (<150 ms).
        let clock = ContinuousClock()
        let bargeInElapsed = clock.measure {
            delegate.triggerBargeIn()
        }
        await streamTask?.value

        let comps = bargeInElapsed.components
        let elapsedMs = (Double(comps.seconds) + Double(comps.attoseconds) / 1e18) * 1000.0
        #expect(elapsedMs < 150.0)
        #expect(delegate.speechPlaybackCoordinator.isSpeaking == false)
        #expect(mockTTS.stopCallCount >= 1)
        #expect(vm.phase == .listening)
        #expect(delegate.behaviorController.activeExpressionSession == .listening)
        #expect(delegate.behaviorController.arbitrator.currentDirective.behaviourID == .listen)

        let cancelDeadline = Date().addingTimeInterval(2.0)
        while cancelRecorder.snapshot().isEmpty && Date() < cancelDeadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(!cancelRecorder.snapshot().isEmpty)
    }

    @Test("Speaker-echo floor prevents self-triggering barge-in while loud user speech VAD interrupts playback cleanly")
    @MainActor
    func speakerEchoThresholdAndVadBargeIn() async throws {
        let suiteName = "com.echo.tests.l3.echo.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("echo-app-l3-echo-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let capture = MockAudioInputCapture()
        let audioEngine = AudioSessionEngine(
            configuration: AudioSessionConfiguration(
                targetSampleRate: 16_000.0,
                vadRmsThreshold: 0.02,
                vadMinSpeechFrames: 2,
                silenceTimeoutSeconds: 2.0
            ),
            permissionManager: AudioPermissionManager(provider: InMemoryMicrophonePermissionProvider(status: .authorized)),
            captureProvider: capture
        )
        let mockTTS = MockTTSProvider(simulatedDurationPerSentenceNs: 450_000_000)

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
            pushToTalkHotkey: InMemoryPushToTalkHotkey(),
            ttsProvider: mockTTS,
            ttsConfiguration: TTSConfiguration(bargeInRmsFloor: 0.08),
            enableVoiceOutput: true
        )
        delegate.applicationWillFinishLaunching(Notification(name: NSApplication.willFinishLaunchingNotification, object: nil))
        delegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification, object: nil))
        defer {
            delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification, object: NSApplication.shared))
        }

        _ = await delegate.startVoiceCapture()
        delegate.speechPlaybackCoordinator.enqueue(sentence: "ECHO is currently speaking this sentence.")

        let speakDeadline = Date().addingTimeInterval(2.0)
        while !mockTTS.isSpeaking && Date() < speakDeadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(delegate.speechPlaybackCoordinator.isSpeaking == true)

        // 1. Sub-floor speaker echo (0.04 < bargeInRmsFloor 0.08) MUST NOT stop playback.
        let t0 = Date()
        capture.emit(samples: Array(repeating: Float(0.04), count: 256), at: t0.addingTimeInterval(0.02))
        capture.emit(samples: Array(repeating: Float(0.04), count: 256), at: t0.addingTimeInterval(0.04))
        try await Task.sleep(for: .milliseconds(40))
        #expect(delegate.speechPlaybackCoordinator.isSpeaking == true)

        // 2. User speaking above floor (0.14 >= 0.08) across 2 speech frames triggers automatic barge-in!
        capture.emit(samples: Array(repeating: Float(0.14), count: 256), at: t0.addingTimeInterval(0.08))
        capture.emit(samples: Array(repeating: Float(0.14), count: 256), at: t0.addingTimeInterval(0.10))

        let stopDeadline = Date().addingTimeInterval(2.0)
        while delegate.speechPlaybackCoordinator.isSpeaking && Date() < stopDeadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(delegate.speechPlaybackCoordinator.isSpeaking == false)
        #expect(mockTTS.stopCallCount >= 1)
    }
}
