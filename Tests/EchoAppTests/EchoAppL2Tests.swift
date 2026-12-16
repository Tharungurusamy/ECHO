import AppKit
import EchoBehaviour
import EchoBridge
import EchoPlatform
import EchoPresence
import Foundation
import Testing
@testable import EchoApp

@Suite("Milestone L2 — Streaming STT Transcription, Noise Gate & Cognitive Wiring Tests")
struct EchoAppL2Tests {
    private final class LLMCallRecorder: @unchecked Sendable {
        private let lock = NSLock()
        private var prompts: [String] = []

        func record(_ prompt: String) {
            lock.lock()
            prompts.append(prompt)
            lock.unlock()
        }

        func snapshot() -> [String] {
            lock.lock()
            defer { lock.unlock() }
            return prompts
        }
    }

    @Test("AppDelegate streams partial transcripts live into ChatPopoverViewModel and submits meaningful final utterance to CognitiveEngine")
    @MainActor
    func streamingPartialToCognitiveTurnSubmission() async throws {
        let suiteName = "com.echo.tests.l2.stt.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("echo-app-l2-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let recorder = LLMCallRecorder()
        let permProvider = InMemoryMicrophonePermissionProvider(status: .authorized)
        let capture = MockAudioInputCapture()
        let audioEngine = AudioSessionEngine(
            configuration: AudioSessionConfiguration(targetSampleRate: 16_000.0, silenceTimeoutSeconds: 1.0),
            permissionManager: AudioPermissionManager(provider: permProvider),
            captureProvider: capture
        )
        let mockSTT = MockSTTProvider(
            scriptedSegments: [
                TranscriptSegment(text: "Summarize", isFinal: false, confidence: 0.68),
                TranscriptSegment(text: "Summarize today's focus plan", isFinal: true, confidence: 0.95),
            ],
            stepDelayNanoseconds: 60_000_000
        )

        let delegate = AppDelegate(
            configuration: AppConfiguration(appName: "ECHO", activationPolicy: .prohibited),
            contextMonitor: EchoContextMonitor(configuration: ContextConfiguration(isMonitoringEnabled: false)),
            activityMonitor: EchoActivityMonitor(configuration: ActivityConfiguration(isActivityMonitoringEnabled: false)),
            settingsStore: SettingsStore(userDefaults: defaults),
            keychainStore: InMemoryKeychainStore(),
            settingsActivationHandler: { _ in },
            chatStreamHandler: { request in
                let latest = request.messages.last?.content ?? ""
                recorder.record(latest)
                return AsyncThrowingStream { continuation in
                    continuation.yield(.token(BridgeCognitiveTokenEvent(delta: "Focus on core APIs.", index: 0)))
                    continuation.yield(.done(BridgeCognitiveDoneEvent(
                        requestId: request.requestId ?? "req",
                        provider: "mock",
                        model: "mock",
                        finishReason: "stop",
                        emittedChunks: 1,
                        usage: nil
                    )))
                    continuation.finish()
                }
            },
            chatCancelHandler: { reqId in
                BridgeCognitiveCancelResponse(accepted: true, requestId: reqId, status: "cancelled")
            },
            installPopoverEventMonitors: false,
            activationPolicyApplier: { _ in },
            quitHandler: {},
            memoryStorageURL: tempDir.appendingPathComponent("echo_memory.sqlite3"),
            startsSidecarOnLaunch: false,
            audioSessionEngine: audioEngine,
            pushToTalkHotkey: InMemoryPushToTalkHotkey(),
            sttProvider: mockSTT,
            autoTranscribeVoice: true
        )
        delegate.applicationWillFinishLaunching(Notification(name: NSApplication.willFinishLaunchingNotification, object: nil))
        delegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification, object: nil))
        defer {
            delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification, object: NSApplication.shared))
        }

        let startOutcome = await delegate.startVoiceCapture()
        #expect(startOutcome.isGranted == true)
        let vm = try #require(delegate.chatPopoverController.activeViewModel)

        // Emit speech audio -> stop capture -> partial -> final -> CognitiveEngine submits once.
        capture.emit(samples: Array(repeating: Float(0.25), count: 512), sampleRate: 16_000.0)
        let captured = delegate.stopVoiceCaptureIfActive()
        #expect(captured?.samples.count == 512)

        // Wait for live partial transcript to appear before finalization, then full submission.
        let partialDeadline = Date().addingTimeInterval(2.0)
        while vm.partialTranscript != "Summarize" && recorder.snapshot().isEmpty && Date() < partialDeadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(vm.partialTranscript == "Summarize" || recorder.snapshot() == ["Summarize today's focus plan"])

        let deadline = Date().addingTimeInterval(3.0)
        while recorder.snapshot().isEmpty && Date() < deadline {
            try await Task.sleep(for: .milliseconds(15))
        }
        #expect(recorder.snapshot() == ["Summarize today's focus plan"])

        // Wait for assistant turn to settle.
        let replyDeadline = Date().addingTimeInterval(2.0)
        while (vm.turns.last?.isStreaming ?? true) && Date() < replyDeadline {
            try await Task.sleep(for: .milliseconds(15))
        }
        #expect(vm.turns.last?.role == .assistant)
        #expect(vm.turns.last?.content == "Focus on core APIs.")
        #expect(vm.partialTranscript.isEmpty)
        #expect(mockSTT.invocationCount == 1)
    }

    @Test("Empty/silence audio and noise-only transcripts trigger ZERO LLM calls and return cleanly to .idle")
    @MainActor
    func emptyAndNoiseAudioTriggersZeroLLMCalls() async throws {
        let suiteName = "com.echo.tests.l2.noise.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("echo-app-l2-noise-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let recorder = LLMCallRecorder()
        let permProvider = InMemoryMicrophonePermissionProvider(status: .authorized)
        let capture = MockAudioInputCapture()
        let audioEngine = AudioSessionEngine(
            permissionManager: AudioPermissionManager(provider: permProvider),
            captureProvider: capture
        )
        let noiseSTT = MockSTTProvider(
            scriptedSegments: [
                TranscriptSegment(text: "[BLANK_AUDIO]", isFinal: true, confidence: 0.40),
            ],
            stepDelayNanoseconds: 2_000_000
        )

        let delegate = AppDelegate(
            configuration: AppConfiguration(appName: "ECHO", activationPolicy: .prohibited),
            contextMonitor: EchoContextMonitor(configuration: ContextConfiguration(isMonitoringEnabled: false)),
            activityMonitor: EchoActivityMonitor(configuration: ActivityConfiguration(isActivityMonitoringEnabled: false)),
            settingsStore: SettingsStore(userDefaults: defaults),
            keychainStore: InMemoryKeychainStore(),
            settingsActivationHandler: { _ in },
            chatStreamHandler: { req in
                recorder.record(req.messages.last?.content ?? "")
                return AsyncThrowingStream { $0.finish() }
            },
            chatCancelHandler: { reqId in
                BridgeCognitiveCancelResponse(accepted: true, requestId: reqId, status: "cancelled")
            },
            installPopoverEventMonitors: false,
            activationPolicyApplier: { _ in },
            quitHandler: {},
            memoryStorageURL: tempDir.appendingPathComponent("echo_memory.sqlite3"),
            startsSidecarOnLaunch: false,
            audioSessionEngine: audioEngine,
            pushToTalkHotkey: InMemoryPushToTalkHotkey(),
            sttProvider: noiseSTT,
            autoTranscribeVoice: true
        )
        delegate.applicationWillFinishLaunching(Notification(name: NSApplication.willFinishLaunchingNotification, object: nil))
        delegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification, object: nil))
        defer {
            delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification, object: NSApplication.shared))
        }

        // Case 1: Sub-floor RMS silence skips STT and LLM completely.
        _ = await delegate.startVoiceCapture()
        capture.emit(samples: Array(repeating: Float(0.0005), count: 256), sampleRate: 16_000.0)
        _ = delegate.stopVoiceCaptureIfActive()
        try await Task.sleep(for: .milliseconds(80))
        #expect(noiseSTT.invocationCount == 0)
        #expect(recorder.snapshot().isEmpty)

        // Case 2: Loud non-speech sound transcribed as [BLANK_AUDIO] triggers 0 LLM calls and returns .idle.
        _ = await delegate.startVoiceCapture()
        capture.emit(samples: Array(repeating: Float(0.20), count: 256), sampleRate: 16_000.0)
        _ = delegate.stopVoiceCaptureIfActive()
        let waitDeadline = Date().addingTimeInterval(2.0)
        while noiseSTT.invocationCount == 0 && Date() < waitDeadline {
            try await Task.sleep(for: .milliseconds(15))
        }
        try await Task.sleep(for: .milliseconds(60))
        #expect(noiseSTT.invocationCount == 1)
        #expect(recorder.snapshot().isEmpty)
        #expect(delegate.chatPopoverController.activeViewModel?.phase == .idle)
        #expect(delegate.chatPopoverController.activeViewModel?.partialTranscript.isEmpty == true)
    }
}
