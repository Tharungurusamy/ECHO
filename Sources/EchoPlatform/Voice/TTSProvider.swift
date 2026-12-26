import AVFoundation
import Foundation

/// Configuration for speech synthesis rate, pitch, volume, and speaker-echo barge-in floor (`PHASE-L L3`).
public struct TTSConfiguration: Equatable, Sendable {
    public let voiceIdentifier: String?
    public let rate: Float
    public let pitchMultiplier: Float
    public let volume: Float
    public let bargeInRmsFloor: Float

    public init(
        voiceIdentifier: String? = nil,
        rate: Float = 0.50,
        pitchMultiplier: Float = 1.0,
        volume: Float = 1.0,
        bargeInRmsFloor: Float = 0.06
    ) {
        self.voiceIdentifier = voiceIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.rate = rate.isFinite ? min(max(rate, 0.25), 0.75) : 0.50
        self.pitchMultiplier = pitchMultiplier.isFinite ? min(max(pitchMultiplier, 0.5), 2.0) : 1.0
        self.volume = volume.isFinite ? min(max(volume, 0.0), 1.0) : 1.0
        self.bargeInRmsFloor = bargeInRmsFloor.isFinite ? min(max(bargeInRmsFloor, 0.02), 0.5) : 0.06
    }

    /// Returns a subtle, bounded prosody variant calibrated from GoEmotions tone & session mood trend (`PHASE-EQ EQ6`).
    public static func calibrated(
        from base: TTSConfiguration,
        emotion: String?,
        sessionTrend: String? = nil
    ) -> TTSConfiguration {
        let normalizedEmotion = emotion?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        let normalizedTrend = sessionTrend?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""

        let gentleEmotions: Set<String> = [
            "sadness", "grief", "disappointment", "fear", "nervousness", "remorse", "embarrassment",
        ]
        let tensionEmotions: Set<String> = [
            "anger", "annoyance", "disapproval", "disgust",
        ]
        let upbeatEmotions: Set<String> = [
            "joy", "excitement", "gratitude", "admiration", "amusement", "love", "pride", "optimism",
        ]
        let curiousEmotions: Set<String> = [
            "curiosity", "confusion", "realization", "surprise", "desire",
        ]

        var rateDelta: Float = 0.0
        var pitchDelta: Float = 0.0

        if gentleEmotions.contains(normalizedEmotion) || normalizedTrend == "sustained_distressed" {
            rateDelta = -0.04
            pitchDelta = -0.05
        } else if tensionEmotions.contains(normalizedEmotion) || normalizedTrend == "escalating_tension" {
            rateDelta = -0.02
            pitchDelta = -0.02
        } else if upbeatEmotions.contains(normalizedEmotion) || normalizedTrend == "improving" {
            rateDelta = 0.03
            pitchDelta = 0.06
        } else if curiousEmotions.contains(normalizedEmotion) {
            rateDelta = 0.0
            pitchDelta = 0.03
        } else {
            return base
        }

        return TTSConfiguration(
            voiceIdentifier: base.voiceIdentifier,
            rate: base.rate + rateDelta,
            pitchMultiplier: base.pitchMultiplier + pitchDelta,
            volume: base.volume,
            bargeInRmsFloor: base.bargeInRmsFloor
        )
    }
}

/// Errors emitted by `TTSProvider` adapters (`EchoPlatform`).
public enum TTSProviderError: Error, Equatable, Sendable {
    case cancelled
    case unavailable(String)
    case playbackFailed(String)
}

/// Swappable Text-to-Speech synthesis & playback contract (`PHASE-L L3`).
public protocol TTSProvider: AnyObject, Sendable {
    var providerName: String { get }
    var isSpeaking: Bool { get }
    func speak(_ text: String, configuration: TTSConfiguration) async throws
    func stopImmediately()
}

/// Optional `TTSProvider` capability emitting smoothed real-time audio envelope levels (`[0, 1]`) for talking animation (`PHASE-L L4`).
public protocol EnvelopeEmittingTTSProvider: TTSProvider {
    var onEnvelopeLevelUpdated: (@Sendable (Float) -> Void)? { get set }
}

/// Splits streaming LLM tokens into natural speakable sentence chunks without buffering whole replies (`L3`).
public struct SentenceChunkBuffer: Sendable {
    private var buffer: String = ""
    public let maxClauseCharacters: Int

    public init(maxClauseCharacters: Int = 180) {
        self.maxClauseCharacters = max(40, min(maxClauseCharacters, 500))
    }

    public mutating func reset() {
        buffer.removeAll(keepingCapacity: false)
    }

    /// Appends a streamed token delta and extracts any newly completed sentences ready for TTS.
    public mutating func append(_ delta: String) -> [String] {
        guard !delta.isEmpty else { return [] }
        buffer.append(delta)

        var emitted: [String] = []
        while let splitIndex = findBoundaryIndex(in: buffer) {
            let chunk = String(buffer[..<splitIndex]).trimmingCharacters(in: .whitespacesAndNewlines)
            buffer = String(buffer[splitIndex...])
            if !chunk.isEmpty {
                emitted.append(chunk)
            }
        }
        return emitted
    }

    /// Flushes any remaining partial phrase at end-of-stream.
    public mutating func flushRemaining() -> String? {
        let trimmed = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
        buffer.removeAll(keepingCapacity: false)
        return trimmed.isEmpty ? nil : trimmed
    }

    private func findBoundaryIndex(in text: String) -> String.Index? {
        var idx = text.startIndex
        var count = 0
        while idx < text.endIndex {
            let ch = text[idx]
            let nextIdx = text.index(after: idx)
            count += 1

            if ch == "\n" {
                return nextIdx
            }

            if ch == "!" || ch == "?" {
                if nextIdx == text.endIndex || text[nextIdx].isWhitespace {
                    return nextIdx
                }
            } else if ch == "." {
                let prevIsDigit = idx > text.startIndex && text[text.index(before: idx)].isNumber
                let nextIsWhitespace = nextIdx < text.endIndex && text[nextIdx].isWhitespace
                // Avoid splitting inside numbers ("3.14", "v0.1") or compact tokens; wait for following whitespace after '.'
                if !prevIsDigit && nextIsWhitespace {
                    return text.index(after: nextIdx)
                }
                // Or after sentence-ending '.' followed by more than 1 trailing char of whitespace/newline.
                if prevIsDigit && nextIsWhitespace {
                    return text.index(after: nextIdx)
                }
            }

            if count >= maxClauseCharacters, ch.isWhitespace {
                return nextIdx
            }
            idx = nextIdx
        }
        return nil
    }
}

/// Native macOS `AVSpeechSynthesizer` adapter supporting immediate stop & barge-in (`PHASE-L L3`).
public final class AppleSpeechTTSProvider: NSObject, EnvelopeEmittingTTSProvider, AVSpeechSynthesizerDelegate, @unchecked Sendable {
    public let providerName: String = "apple_avspeech"
    public let envelopeSmoother = AtomicAudioEnvelopeSmoother(attackCoefficient: 0.65, releaseCoefficient: 0.25)

    private let lock = NSLock()
    private let synthesizer = AVSpeechSynthesizer()
    private var activeContinuation: CheckedContinuation<Void, Error>?
    private var _isSpeaking: Bool = false
    private var _onEnvelopeLevelUpdated: (@Sendable (Float) -> Void)?

    public var onEnvelopeLevelUpdated: (@Sendable (Float) -> Void)? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _onEnvelopeLevelUpdated
        }
        set {
            lock.lock()
            _onEnvelopeLevelUpdated = newValue
            lock.unlock()
        }
    }

    public override init() {
        super.init()
        synthesizer.delegate = self
    }

    deinit {
        stopImmediately()
    }

    public var isSpeaking: Bool {
        lock.lock()
        defer { lock.unlock() }
        return _isSpeaking || synthesizer.isSpeaking
    }

    public func speak(_ text: String, configuration: TTSConfiguration = TTSConfiguration()) async throws {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        stopImmediately()

        let utterance = AVSpeechUtterance(string: trimmed)
        if let voiceID = configuration.voiceIdentifier, !voiceID.isEmpty,
           let voice = AVSpeechSynthesisVoice(identifier: voiceID) {
            utterance.voice = voice
        } else {
            utterance.voice = AVSpeechSynthesisVoice(language: Locale.current.identifier)
        }
        // Convert normalized [0.25, 0.75] config rate cleanly around AVSpeechUtteranceDefaultSpeechRate.
        utterance.rate = configuration.rate
        utterance.pitchMultiplier = configuration.pitchMultiplier
        utterance.volume = configuration.volume

        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                registerContinuationAndSpeak(continuation, utterance: utterance)
            }
        } onCancel: {
            stopImmediately()
        }
    }

    private func registerContinuationAndSpeak(
        _ continuation: CheckedContinuation<Void, Error>,
        utterance: AVSpeechUtterance
    ) {
        lock.lock()
        let previous = activeContinuation
        activeContinuation = continuation
        _isSpeaking = true
        lock.unlock()

        previous?.resume(throwing: TTSProviderError.cancelled)
        synthesizer.speak(utterance)
    }

    public func stopImmediately() {
        envelopeSmoother.reset()
        lock.lock()
        let cont = activeContinuation
        activeContinuation = nil
        _isSpeaking = false
        let envCb = _onEnvelopeLevelUpdated
        lock.unlock()

        if synthesizer.isSpeaking {
            _ = synthesizer.stopSpeaking(at: .immediate)
        }
        envCb?(0.0)
        cont?.resume(throwing: TTSProviderError.cancelled)
    }

    public func speechSynthesizer(
        _ synthesizer: AVSpeechSynthesizer,
        willSpeakRangeOfSpeechString characterRange: NSRange,
        utterance: AVSpeechUtterance
    ) {
        let level: Float
        if utterance.volume <= 0.001 {
            envelopeSmoother.reset()
            level = 0.0
        } else {
            let wordLengthWeight = min(Float(max(characterRange.length, 1)) / 8.0, 1.0)
            let pulseRMS = utterance.volume * (0.06 + 0.12 * wordLengthWeight)
            level = envelopeSmoother.ingest(rms: pulseRMS)
        }
        lock.lock()
        let envCb = _onEnvelopeLevelUpdated
        lock.unlock()
        envCb?(level)
    }

    public func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        envelopeSmoother.reset()
        lock.lock()
        let cont = activeContinuation
        activeContinuation = nil
        _isSpeaking = false
        let envCb = _onEnvelopeLevelUpdated
        lock.unlock()
        envCb?(0.0)
        cont?.resume(returning: ())
    }

    public func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        envelopeSmoother.reset()
        lock.lock()
        let cont = activeContinuation
        activeContinuation = nil
        _isSpeaking = false
        let envCb = _onEnvelopeLevelUpdated
        lock.unlock()
        envCb?(0.0)
        cont?.resume(throwing: TTSProviderError.cancelled)
    }
}

/// Deterministic mock `TTSProvider` for measuring sentence queuing & `<150 ms` barge-in latency (`L3`).
public final class MockTTSProvider: EnvelopeEmittingTTSProvider, @unchecked Sendable {
    public let providerName: String = "mock_tts"
    public let envelopeSmoother = AtomicAudioEnvelopeSmoother(attackCoefficient: 0.65, releaseCoefficient: 0.25)

    private let lock = NSLock()
    private var _isSpeaking: Bool = false
    private var activeContinuation: CheckedContinuation<Void, Error>?
    private var sleepTask: Task<Void, Never>?
    private var _onEnvelopeLevelUpdated: (@Sendable (Float) -> Void)?
    public private(set) var spokenSentences: [String] = []
    public private(set) var stopCallCount: Int = 0
    public var simulatedDurationPerSentenceNs: UInt64
    public var simulatedEnvelopeRMS: Float

    public var onEnvelopeLevelUpdated: (@Sendable (Float) -> Void)? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _onEnvelopeLevelUpdated
        }
        set {
            lock.lock()
            _onEnvelopeLevelUpdated = newValue
            lock.unlock()
        }
    }

    public init(simulatedDurationPerSentenceNs: UInt64 = 120_000_000, simulatedEnvelopeRMS: Float = 0.0) {
        self.simulatedDurationPerSentenceNs = simulatedDurationPerSentenceNs
        self.simulatedEnvelopeRMS = simulatedEnvelopeRMS
    }

    public var isSpeaking: Bool {
        lock.lock()
        defer { lock.unlock() }
        return _isSpeaking
    }

    public func speak(_ text: String, configuration: TTSConfiguration = TTSConfiguration()) async throws {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        stopImmediately()

        let durationNs = recordSpeakStartAndGetDuration(trimmed, volume: configuration.volume)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                attachContinuation(continuation, durationNs: durationNs)
            }
        } onCancel: {
            stopImmediately()
        }
    }

    private func recordSpeakStartAndGetDuration(_ text: String, volume: Float) -> UInt64 {
        lock.lock()
        spokenSentences.append(text)
        _isSpeaking = true
        let simRMS = simulatedEnvelopeRMS
        let envCb = _onEnvelopeLevelUpdated
        lock.unlock()

        if simRMS > 0.0, volume > 0.001 {
            let level = envelopeSmoother.ingest(rms: simRMS * volume)
            envCb?(level)
        }
        return simulatedDurationPerSentenceNs
    }

    private func attachContinuation(
        _ continuation: CheckedContinuation<Void, Error>,
        durationNs: UInt64
    ) {
        lock.lock()
        activeContinuation = continuation
        let t = Task { [weak self] in
            if durationNs > 0 {
                try? await Task.sleep(nanoseconds: durationNs)
            }
            self?.finishNormally()
        }
        sleepTask = t
        lock.unlock()
    }

    private func finishNormally() {
        envelopeSmoother.reset()
        lock.lock()
        let cont = activeContinuation
        activeContinuation = nil
        sleepTask = nil
        _isSpeaking = false
        let envCb = _onEnvelopeLevelUpdated
        lock.unlock()
        envCb?(0.0)
        cont?.resume(returning: ())
    }

    public func stopImmediately() {
        envelopeSmoother.reset()
        lock.lock()
        stopCallCount += 1
        let cont = activeContinuation
        let t = sleepTask
        activeContinuation = nil
        sleepTask = nil
        _isSpeaking = false
        let envCb = _onEnvelopeLevelUpdated
        lock.unlock()

        t?.cancel()
        envCb?(0.0)
        cont?.resume(throwing: TTSProviderError.cancelled)
    }
}

/// Manages queued sentence playback cleanly across streamed LLM chunks and instant barge-in (`PHASE-L L3`).
public final class SpeechPlaybackCoordinator: @unchecked Sendable {
    public let envelopeSmoother = AtomicAudioEnvelopeSmoother(attackCoefficient: 0.55, releaseCoefficient: 0.22)
    private let lock = NSLock()
    private let provider: any TTSProvider
    private var configuration: TTSConfiguration
    private var queue: [String] = []
    private var workerTask: Task<Void, Never>?
    private var generationID: UInt64 = 0
    private var _isActive: Bool = false

    public var onPlaybackStateChanged: (@Sendable (Bool) -> Void)?
    public var onEnvelopeLevelUpdated: (@Sendable (Float) -> Void)?

    public init(
        provider: any TTSProvider = AppleSpeechTTSProvider(),
        configuration: TTSConfiguration = TTSConfiguration()
    ) {
        self.provider = provider
        self.configuration = configuration
        if let envelopeProvider = provider as? any EnvelopeEmittingTTSProvider {
            envelopeProvider.onEnvelopeLevelUpdated = { [weak self] level in
                self?.emitEnvelopeLevel(level)
            }
        }
    }

    deinit {
        interruptImmediately()
    }

    public var isSpeaking: Bool {
        lock.lock()
        let localActive = _isActive
        lock.unlock()
        return localActive || provider.isSpeaking
    }

    public var currentConfiguration: TTSConfiguration {
        lock.lock()
        let config = configuration
        lock.unlock()
        return config
    }

    public func updateConfiguration(_ newConfiguration: TTSConfiguration) {
        lock.lock()
        configuration = newConfiguration
        lock.unlock()
    }

    /// Enqueues a completed sentence for ordered non-overlapping playback.
    public func enqueue(sentence: String) {
        let trimmed = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        var shouldNotifyStart = false
        lock.lock()
        queue.append(trimmed)
        let activeGen = generationID
        if workerTask == nil {
            _isActive = true
            shouldNotifyStart = true
            workerTask = Task(priority: .userInitiated) { [weak self] in
                await self?.drainQueue(forGeneration: activeGen)
            }
        }
        let cb = onPlaybackStateChanged
        lock.unlock()

        if shouldNotifyStart {
            cb?(true)
        }
    }

    /// Stops current TTS playback synchronously, clears all queued sentences, and discards in-flight turns (`<150 ms`).
    public func interruptImmediately() {
        envelopeSmoother.reset()
        lock.lock()
        generationID &+= 1
        queue.removeAll(keepingCapacity: false)
        let activeTask = workerTask
        workerTask = nil
        let wasActive = _isActive
        _isActive = false
        let cb = onPlaybackStateChanged
        let envCb = onEnvelopeLevelUpdated
        lock.unlock()

        activeTask?.cancel()
        provider.stopImmediately()
        envCb?(0.0)
        if wasActive {
            cb?(false)
        }
    }

    private func emitEnvelopeLevel(_ rawLevel: Float) {
        let clamped = rawLevel.isFinite ? min(max(rawLevel, 0.0), 1.0) : 0.0
        lock.lock()
        let active = _isActive || provider.isSpeaking
        let configVolume = configuration.volume
        let envCb = onEnvelopeLevelUpdated
        lock.unlock()
        let level: Float = (active && configVolume > 0.001) ? clamped : 0.0
        envCb?(level)
    }

    private func drainQueue(forGeneration expectedGen: UInt64) async {
        while true {
            guard let (sentence, config) = dequeueNextIfCurrent(expectedGen) else {
                finishWorkerIfCurrent(expectedGen)
                return
            }
            do {
                try await provider.speak(sentence, configuration: config)
            } catch {
                // Cancelled by barge-in or transient playback error: stop draining stale sentences.
                finishWorkerIfCurrent(expectedGen)
                return
            }
        }
    }

    private func dequeueNextIfCurrent(_ expectedGen: UInt64) -> (String, TTSConfiguration)? {
        lock.lock()
        defer { lock.unlock() }
        guard expectedGen == generationID, !queue.isEmpty else {
            return nil
        }
        return (queue.removeFirst(), configuration)
    }

    private func finishWorkerIfCurrent(_ expectedGen: UInt64) {
        envelopeSmoother.reset()
        lock.lock()
        guard expectedGen == generationID else {
            lock.unlock()
            return
        }
        workerTask = nil
        let wasActive = _isActive
        _isActive = false
        let cb = onPlaybackStateChanged
        let envCb = onEnvelopeLevelUpdated
        lock.unlock()

        envCb?(0.0)
        if wasActive {
            cb?(false)
        }
    }
}
