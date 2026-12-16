import Foundation
import Testing
@testable import EchoPlatform

@Suite("Milestone L3 — EchoPlatform SentenceChunkBuffer, TTSProvider & <150ms Interrupt Tests")
struct AudioVoiceL3Tests {
    @Test("SentenceChunkBuffer chunks streaming LLM deltas accurately without splitting decimals")
    func sentenceChunkBufferStreaming() {
        var chunker = SentenceChunkBuffer()
        #expect(chunker.append("ECHO ") == [])
        #expect(chunker.append("version 3.14 works. ") == ["ECHO version 3.14 works."])
        #expect(chunker.append("Next sentence! Final") == ["Next sentence!"])
        #expect(chunker.flushRemaining() == "Final")
        #expect(chunker.flushRemaining() == nil)
    }

    @Test("SpeechPlaybackCoordinator drains queued sentences sequentially and interrupts under 150ms")
    func speechPlaybackCoordinatorQueueAndInstantInterrupt() async throws {
        let mockTTS = MockTTSProvider(simulatedDurationPerSentenceNs: 250_000_000)
        let coordinator = SpeechPlaybackCoordinator(provider: mockTTS)

        coordinator.enqueue(sentence: "Sentence one.")
        coordinator.enqueue(sentence: "Sentence two.")
        coordinator.enqueue(sentence: "Sentence three.")

        let startDeadline = Date().addingTimeInterval(2.0)
        while !mockTTS.isSpeaking && Date() < startDeadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(coordinator.isSpeaking == true)
        #expect(mockTTS.spokenSentences == ["Sentence one."])

        let clock = ContinuousClock()
        let interruptDuration = clock.measure {
            coordinator.interruptImmediately()
        }
        let comps = interruptDuration.components
        let interruptMs = (Double(comps.seconds) + Double(comps.attoseconds) / 1e18) * 1000.0
        #expect(interruptMs < 150.0)
        #expect(coordinator.isSpeaking == false)
        #expect(mockTTS.stopCallCount >= 1)

        // Allow brief yield to prove queued sentences ("Sentence two.", "Sentence three.") never play.
        try await Task.sleep(for: .milliseconds(40))
        #expect(mockTTS.spokenSentences == ["Sentence one."])
    }
}
