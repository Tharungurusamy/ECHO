import Foundation
import Testing
@testable import EchoPlatform

@Suite("Milestone L4 — Lock-Free Audio Envelope Smoother, Route Recovery & TTS Envelopes Tests")
struct AudioVoiceL4Tests {
    private final class EnvelopeRecorder: @unchecked Sendable {
        private let lock = NSLock()
        private var levels: [Float] = []

        func append(_ value: Float) {
            lock.lock()
            levels.append(value)
            lock.unlock()
        }

        func snapshot() -> [Float] {
            lock.lock()
            defer { lock.unlock() }
            return levels
        }
    }

    private final class RouteRecoveryRecorder: @unchecked Sendable {
        private let lock = NSLock()
        private var events: [(AudioRouteChangeReason, Bool)] = []

        func record(_ reason: AudioRouteChangeReason, _ succeeded: Bool) {
            lock.lock()
            events.append((reason, succeeded))
            lock.unlock()
        }

        func snapshot() -> [(AudioRouteChangeReason, Bool)] {
            lock.lock()
            defer { lock.unlock() }
            return events
        }
    }

    @Test("AtomicAudioEnvelopeSmoother clamps NaN/negative inputs, smooths attack faster than release, and stays lock-free under concurrency")
    func envelopeSmootherAttackReleaseAndConcurrency() async {
        let smoother = AtomicAudioEnvelopeSmoother(
            attackCoefficient: 0.60,
            releaseCoefficient: 0.20,
            noiseFloorRMS: 0.01,
            peakReferenceRMS: 0.25
        )
        #expect(smoother.currentLevel == 0.0)

        // Below noise floor stays silent; non-finite values clamp safely to 0.0.
        #expect(smoother.ingest(rms: 0.005) == 0.0)
        #expect(smoother.ingest(rms: .nan) == 0.0)
        #expect(smoother.ingest(rms: .infinity) == 0.0)
        #expect(smoother.ingest(rms: -0.5) == 0.0)

        // Attack reaches 0.60 on peak jump from 0.0 -> 1.0 normalized RMS.
        let step1 = smoother.ingest(rms: 0.30)
        #expect(abs(step1 - 0.60) < 0.001)

        // Release decays gently at releaseCoefficient (0.20): 0.60 * 0.80 = 0.48.
        let step2 = smoother.ingest(rms: 0.0)
        #expect(abs(step2 - 0.48) < 0.001)

        smoother.reset()
        #expect(smoother.currentLevel == 0.0)

        // Concurrent ingest from multiple tasks never produces NaN or out-of-range levels.
        await withTaskGroup(of: Void.self) { group in
            for worker in 0..<4 {
                group.addTask {
                    for iter in 0..<100 {
                        let rms = Float((worker * 31 + iter) % 40) * 0.01
                        let out = smoother.ingest(rms: rms)
                        #expect(out.isFinite && out >= 0.0 && out <= 1.0)
                    }
                }
            }
        }
        let finalLevel = smoother.currentLevel
        #expect(finalLevel.isFinite && finalLevel >= 0.0 && finalLevel <= 1.0)
    }

    @Test("AudioSessionEngine hot-swaps mic capture cleanly across simulated AirPods route changes and preserves prior RAM audio")
    func audioSessionEngineRouteRecoveryAndMissingHardwareError() async {
        let permProvider = InMemoryMicrophonePermissionProvider(status: .authorized)
        let capture = MockAudioInputCapture()
        let routeMonitor = MockAudioRouteMonitor()
        let recoveryRecorder = RouteRecoveryRecorder()
        let envelopeRecorder = EnvelopeRecorder()

        let engine = AudioSessionEngine(
            configuration: AudioSessionConfiguration(
                targetSampleRate: 16_000.0,
                maxBufferSeconds: 2.0,
                vadRmsThreshold: 0.04,
                vadMinSpeechFrames: 1,
                silenceTimeoutSeconds: 1.5,
                maxSessionSeconds: 10.0
            ),
            permissionManager: AudioPermissionManager(provider: permProvider),
            captureProvider: capture,
            routeMonitor: routeMonitor
        )
        engine.onEnvelopeLevelUpdated = { envelopeRecorder.append($0) }
        engine.onRouteRecovered = { reason, succeeded in
            recoveryRecorder.record(reason, succeeded)
        }

        let startTime = Date(timeIntervalSince1970: 1_765_010_000)
        let outcome = await engine.startSession(at: startTime)
        #expect(outcome.isGranted == true)
        #expect(routeMonitor.isMonitoring == true)
        #expect(capture.startCount == 1)

        // Capture initial speech frames before device hot-swap.
        let speech = Array(repeating: Float(0.20), count: 256)
        capture.emit(samples: speech, sampleRate: 16_000.0, at: startTime.addingTimeInterval(0.05))
        #expect(engine.bufferedSampleCount == 256)
        #expect(envelopeRecorder.snapshot().last ?? 0.0 > 0.2)

        // Simulate AirPods connecting mid-session -> seamless capture restart while preserving RAM buffer.
        routeMonitor.simulateRouteChange(.inputChanged)
        #expect(capture.stopCount == 1)
        #expect(capture.startCount == 2)
        #expect(capture.isCapturing == true)
        #expect(engine.state == .listening)
        #expect(engine.bufferedSampleCount == 256)
        #expect(recoveryRecorder.snapshot().last?.0 == .inputChanged)
        #expect(recoveryRecorder.snapshot().last?.1 == true)

        // Continuing capture appends seamlessly to existing buffered samples.
        capture.emit(samples: speech, sampleRate: 16_000.0, at: startTime.addingTimeInterval(0.10))
        #expect(engine.bufferedSampleCount == 512)

        // Simulate disconnect when no fallback input exists -> transitions safely to .error & resets envelope.
        capture.simulatedStartError = AudioSessionError.hardwareUnavailable("No input device")
        routeMonitor.simulateRouteChange(.outputChanged)
        #expect(engine.state == .error)
        #expect(engine.lastErrorDescription?.contains("Audio device changed") == true)
        #expect(envelopeRecorder.snapshot().last == 0.0)
        #expect(recoveryRecorder.snapshot().last?.0 == .outputChanged)
        #expect(recoveryRecorder.snapshot().last?.1 == false)
    }

    @Test("SpeechPlaybackCoordinator emits positive envelopes when unmuted and suppresses to 0.0 when muted or interrupted")
    func ttsCoordinatorEnvelopeEmissionAndMute() async throws {
        let mockTTS = MockTTSProvider(
            simulatedDurationPerSentenceNs: 120_000_000,
            simulatedEnvelopeRMS: 0.22
        )
        let coordinator = SpeechPlaybackCoordinator(
            provider: mockTTS,
            configuration: TTSConfiguration(volume: 1.0)
        )
        let recorder = EnvelopeRecorder()
        coordinator.onEnvelopeLevelUpdated = { recorder.append($0) }

        coordinator.enqueue(sentence: "Hello there!")
        let deadline = Date().addingTimeInterval(1.5)
        while coordinator.isSpeaking && Date() < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }

        let levels = recorder.snapshot()
        #expect(levels.contains { $0 > 0.1 })
        #expect(levels.last == 0.0)

        // Muting configuration (volume = 0.0) clamps envelope output to 0.0 immediately.
        let mutedRecorder = EnvelopeRecorder()
        coordinator.onEnvelopeLevelUpdated = { mutedRecorder.append($0) }
        coordinator.updateConfiguration(TTSConfiguration(volume: 0.0))
        coordinator.enqueue(sentence: "Muted sentence.")
        let mutedDeadline = Date().addingTimeInterval(1.5)
        while coordinator.isSpeaking && Date() < mutedDeadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(mutedRecorder.snapshot().allSatisfy { $0 == 0.0 })
    }
}
