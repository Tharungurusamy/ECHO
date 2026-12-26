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

    @Test("TTSConfiguration calibrates bounded rate & pitch prosody from GoEmotions tone and mood trend")
    func ttsProsodyCalibrationFromEmotionTone() {
        let base = TTSConfiguration(voiceIdentifier: "com.apple.voice.compact.en-US.Samantha", rate: 0.50, pitchMultiplier: 1.0, volume: 0.9)

        let gentle = TTSConfiguration.calibrated(from: base, emotion: "sadness")
        #expect(gentle.rate < base.rate)
        #expect(gentle.pitchMultiplier < base.pitchMultiplier)
        #expect(gentle.voiceIdentifier == base.voiceIdentifier)
        #expect(gentle.volume == base.volume)

        let calmedTension = TTSConfiguration.calibrated(from: base, emotion: "neutral", sessionTrend: "escalating_tension")
        #expect(calmedTension.rate < base.rate)
        #expect(calmedTension.pitchMultiplier < base.pitchMultiplier)

        let upbeat = TTSConfiguration.calibrated(from: base, emotion: "gratitude", sessionTrend: "improving")
        #expect(upbeat.rate > base.rate)
        #expect(upbeat.pitchMultiplier > base.pitchMultiplier)

        let mutedBase = TTSConfiguration(rate: 0.75, pitchMultiplier: 2.0, volume: 0.0)
        let clampedUpbeat = TTSConfiguration.calibrated(from: mutedBase, emotion: "joy")
        #expect(clampedUpbeat.rate == 0.75)
        #expect(clampedUpbeat.pitchMultiplier == 2.0)
        #expect(clampedUpbeat.volume == 0.0)

        let neutral = TTSConfiguration.calibrated(from: base, emotion: "neutral")
        #expect(neutral == base)
    }
}
