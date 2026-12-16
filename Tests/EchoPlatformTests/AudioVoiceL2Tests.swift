import Foundation
import Testing
@testable import EchoPlatform

@Suite("Milestone L2 — EchoPlatform STTProvider, Noise Guard & Streaming Tests")
struct AudioVoiceL2Tests {
    @Test("TranscriptNoiseGuard blocks empty, blank markers, punctuation, and low-RMS noise while preserving real speech")
    func transcriptNoiseGuardFiltering() {
        #expect(TranscriptNoiseGuard.cleanAndValidate("") == nil)
        #expect(TranscriptNoiseGuard.cleanAndValidate("   \n\t ") == nil)
        #expect(TranscriptNoiseGuard.cleanAndValidate("[BLANK_AUDIO]") == nil)
        #expect(TranscriptNoiseGuard.cleanAndValidate("[silence]") == nil)
        #expect(TranscriptNoiseGuard.cleanAndValidate("(noise)") == nil)
        #expect(TranscriptNoiseGuard.cleanAndValidate("uh") == nil)
        #expect(TranscriptNoiseGuard.cleanAndValidate("...") == nil)

        let silentBuffer = CapturedAudioBuffer(
            samples: Array(repeating: Float(0.001), count: 160),
            sampleRate: 16_000.0,
            peakRMS: 0.001
        )
        #expect(TranscriptNoiseGuard.cleanAndValidate("hi", audio: silentBuffer) == nil)
        #expect(
            TranscriptNoiseGuard.cleanAndValidate(
                "What's on my schedule today?",
                audio: CapturedAudioBuffer(samples: Array(repeating: Float(0.2), count: 160), sampleRate: 16_000.0, peakRMS: 0.2)
            ) == "What's on my schedule today?"
        )
    }

    @Test("MockSTTProvider streams partial then final TranscriptSegments incrementally")
    func mockSTTStreamingPartialAndFinal() async throws {
        let provider = MockSTTProvider(
            scriptedSegments: [
                TranscriptSegment(text: "Open", isFinal: false, confidence: 0.65),
                TranscriptSegment(text: "Open ECHO settings", isFinal: true, confidence: 0.96),
            ],
            stepDelayNanoseconds: 2_000_000
        )
        let audio = CapturedAudioBuffer(
            samples: Array(repeating: Float(0.18), count: 512),
            sampleRate: 16_000.0,
            peakRMS: 0.18
        )

        var received: [TranscriptSegment] = []
        for try await segment in provider.transcribeStream(audio: audio) {
            received.append(segment)
        }
        #expect(received.count == 2)
        #expect(received[0].isFinal == false)
        #expect(received[0].text == "Open")
        #expect(received[1].isFinal == true)
        #expect(received[1].text == "Open ECHO settings")
    }

    @Test("AppleSpeechSTTProvider surfaces non-crashing permissionDenied and emptyAudio errors safely")
    func appleSpeechPermissionAndEmptyAudioHandling() async {
        let permProvider = InMemorySpeechRecognitionPermissionProvider(status: .denied)
        let provider = AppleSpeechSTTProvider(permissionProvider: permProvider)
        let audio = CapturedAudioBuffer(
            samples: Array(repeating: Float(0.15), count: 256),
            sampleRate: 16_000.0,
            peakRMS: 0.15
        )

        var capturedError: STTProviderError?
        do {
            for try await _ in provider.transcribeStream(audio: audio) {}
        } catch let err as STTProviderError {
            capturedError = err
        } catch {}
        #expect(
            capturedError == .permissionDenied(
                "Speech recognition access is not authorized. Enable ECHO in System Settings > Privacy & Security > Speech Recognition.",
                STTProviderError.speechSettingsURL
            )
        )

        var emptyError: STTProviderError?
        let authorizedProvider = AppleSpeechSTTProvider(
            permissionProvider: InMemorySpeechRecognitionPermissionProvider(status: .authorized)
        )
        do {
            for try await _ in authorizedProvider.transcribeStream(
                audio: CapturedAudioBuffer(samples: [], sampleRate: 16_000.0, peakRMS: 0.0)
            ) {}
        } catch let err as STTProviderError {
            emptyError = err
        } catch {}
        #expect(emptyError == .emptyAudio)
    }
}
