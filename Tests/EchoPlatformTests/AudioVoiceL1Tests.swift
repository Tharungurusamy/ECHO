import Foundation
import Testing
@testable import EchoPlatform

@Suite("Milestone L1 — EchoPlatform Microphone TCC Permissions, VAD & RAM Ring Buffer Tests")
struct AudioVoiceL1Tests {
    @Test("AudioPermissionManager handles notDetermined -> grant, denied, and restricted states without crashing and provides System Settings URL")
    func microphonePermissionStatesAndRecoveryURL() async {
        let provider = InMemoryMicrophonePermissionProvider(status: .notDetermined, grantOnPrompt: true)
        let manager = AudioPermissionManager(provider: provider)

        let granted = await manager.ensurePermission()
        #expect(granted.isGranted == true)
        #expect(granted.status == .authorized)
        #expect(granted.recoveryMessage == nil)
        #expect(provider.requestCount == 1)

        // Denied surfaces actionable recovery message & Privacy_Microphone Settings URL.
        provider.setStatus(.denied)
        let denied = await manager.ensurePermission()
        #expect(denied.isGranted == false)
        #expect(denied.status == .denied)
        #expect(denied.recoveryMessage?.contains("Microphone") == true)
        #expect(denied.systemSettingsURL == MicrophonePermissionOutcome.microphoneSettingsURL)

        // Restricted surfaces distinct recovery message & Privacy_Microphone Settings URL.
        provider.setStatus(.restricted)
        let restricted = await manager.ensurePermission()
        #expect(restricted.isGranted == false)
        #expect(restricted.status == .restricted)
        #expect(restricted.recoveryMessage?.contains("restricted") == true)
        #expect(restricted.systemSettingsURL == MicrophonePermissionOutcome.microphoneSettingsURL)
    }

    @Test("AudioSessionEngine tracks RMS/VAD, caps RAM ring buffer, stops on silence timeout, and wipes samples on cancel")
    func audioSessionEngineVADSilenceTimeoutAndRAMBuffer() async {
        let permProvider = InMemoryMicrophonePermissionProvider(status: .authorized)
        let capture = MockAudioInputCapture()
        let config = AudioSessionConfiguration(
            targetSampleRate: 8_000.0,
            maxBufferSeconds: 1.0,
            vadRmsThreshold: 0.05,
            vadMinSpeechFrames: 2,
            silenceTimeoutSeconds: 0.5,
            maxSessionSeconds: 10.0
        )
        let engine = AudioSessionEngine(
            configuration: config,
            permissionManager: AudioPermissionManager(provider: permProvider),
            captureProvider: capture
        )

        let t0 = Date(timeIntervalSince1970: 1_765_000_000)
        let startOutcome = await engine.startSession(at: t0)
        #expect(startOutcome.isGranted == true)
        #expect(engine.state == .listening)
        #expect(capture.isCapturing == true)

        // Two speech frames trigger VAD speech detection.
        let speechFrame = Array(repeating: Float(0.25), count: 512)
        let silentFrame = Array(repeating: Float(0.001), count: 512)
        #expect(engine.processAudioSamples(speechFrame, sampleRate: 8_000.0, at: t0.addingTimeInterval(0.05)) == .listening)
        #expect(engine.processAudioSamples(speechFrame, sampleRate: 8_000.0, at: t0.addingTimeInterval(0.10)) == .listening)
        #expect(engine.lastMetrics.isSpeechDetected == true)
        #expect(engine.lastMetrics.rms >= 0.24)

        // Silence within timeout keeps listening; crossing timeout ends capture automatically.
        #expect(engine.processAudioSamples(silentFrame, sampleRate: 8_000.0, at: t0.addingTimeInterval(0.35)) == .listening)
        #expect(engine.processAudioSamples(silentFrame, sampleRate: 8_000.0, at: t0.addingTimeInterval(0.65)) == .endedSpeechDetected)
        #expect(capture.isCapturing == false)
        #expect(capture.stopCount == 1)

        let snapshot = engine.snapshotCapturedAudio()
        #expect(snapshot.samples.count == 2_048)
        #expect(snapshot.sampleRate == 8_000.0)
        #expect(snapshot.peakRMS >= 0.24)

        // Verify pure silence session times out cleanly to .endedSilenceTimeout and cancel zeroes RAM.
        let t1 = t0.addingTimeInterval(5.0)
        _ = await engine.startSession(at: t1)
        #expect(engine.processAudioSamples(silentFrame, sampleRate: 8_000.0, at: t1.addingTimeInterval(0.5)) == .listening)
        #expect(engine.processAudioSamples(silentFrame, sampleRate: 8_000.0, at: t1.addingTimeInterval(1.6)) == .endedSilenceTimeout)

        // Verify ring buffer overflow caps at capacity (8_000 samples) & cancelSession clears RAM to 0.
        _ = await engine.startSession(at: t1.addingTimeInterval(10.0))
        let largeFrame = Array(repeating: Float(0.1), count: 10_000)
        _ = engine.processAudioSamples(largeFrame, sampleRate: 8_000.0, at: t1.addingTimeInterval(10.1))
        #expect(engine.bufferedSampleCount == config.ringBufferCapacity)

        engine.cancelSession()
        #expect(engine.state == .cancelled)
        #expect(engine.bufferedSampleCount == 0)
        #expect(engine.snapshotCapturedAudio().samples.isEmpty)
    }

    @Test("AudioSessionEngine refuses denied permission before starting hardware capture and handles hardware errors gracefully")
    func audioSessionEngineRefusesDeniedAndHardwareFailure() async {
        let capture = MockAudioInputCapture()
        let deniedEngine = AudioSessionEngine(
            permissionManager: AudioPermissionManager(provider: InMemoryMicrophonePermissionProvider(status: .denied)),
            captureProvider: capture
        )
        let deniedOutcome = await deniedEngine.startSession()
        #expect(deniedOutcome.isGranted == false)
        #expect(deniedEngine.state == .permissionDenied)
        #expect(capture.startCount == 0)

        struct DummyAudioHWError: Error {}
        capture.simulatedStartError = DummyAudioHWError()
        let errEngine = AudioSessionEngine(
            permissionManager: AudioPermissionManager(provider: InMemoryMicrophonePermissionProvider(status: .authorized)),
            captureProvider: capture
        )
        let hwOutcome = await errEngine.startSession()
        #expect(hwOutcome.isGranted == false)
        #expect(errEngine.state == .error)
        #expect(errEngine.bufferedSampleCount == 0)
    }

    @Test("AudioRingBuffer sanitizes non-finite samples and wraps chronologically")
    func audioRingBufferSanitizationAndWrap() {
        var buffer = AudioRingBuffer(capacity: 4)
        buffer.append(contentsOf: [Float.nan, 2.5, -2.5, 0.25, -0.5])
        #expect(buffer.count == 4)
        #expect(buffer.totalSamplesWritten == 5)
        #expect(buffer.snapshotSamples() == [1.0, -1.0, 0.25, -0.5])
        buffer.clear()
        #expect(buffer.count == 0)
        #expect(buffer.snapshotSamples().isEmpty)
    }
}
