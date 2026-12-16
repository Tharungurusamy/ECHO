import EchoBridge
import EchoPlatform
import Foundation

/// Optional swappable `STTProvider` delegating RAM-only PCM transcription to `echo_core` `/v1/voice/transcribe` (`PHASE-L L2`).
public final class BackendUDSSTTProvider: STTProvider, @unchecked Sendable {
    public let providerName: String = "echo_core_whisper"
    public let isOnDeviceAvailable: Bool = true
    private let client: UDSClient

    public init(client: UDSClient) {
        self.client = client
    }

    public func transcribeStream(
        audio: CapturedAudioBuffer,
        localeIdentifier: String? = nil
    ) -> AsyncThrowingStream<TranscriptSegment, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                guard !audio.samples.isEmpty, audio.sampleRate > 0 else {
                    continuation.finish(throwing: STTProviderError.emptyAudio)
                    return
                }
                do {
                    let response = try await client.transcribeVoice(
                        BridgeVoiceTranscribeRequest(
                            samples: audio.samples,
                            sampleRate: Int(audio.sampleRate),
                            language: localeIdentifier
                        )
                    )
                    if !response.filteredNoise, !response.text.isEmpty {
                        continuation.yield(
                            TranscriptSegment(
                                text: response.text,
                                isFinal: response.isFinal,
                                confidence: Float(response.confidence),
                                durationSeconds: audio.durationSeconds
                            )
                        )
                    }
                    continuation.finish()
                } catch {
                    if Task.isCancelled {
                        continuation.finish(throwing: STTProviderError.cancelled)
                    } else {
                        continuation.finish(
                            throwing: STTProviderError.transcriptionFailed(error.localizedDescription)
                        )
                    }
                }
            }
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }
}
