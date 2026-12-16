import AVFoundation
import EchoBridge
import EchoPlatform
import Foundation

/// Optional swappable `TTSProvider` playing volatile RAM WAV bytes from `echo_core` `/v1/voice/synthesize` over `AVAudioEngine` (`L3`).
public final class BackendUDSTTSProvider: EnvelopeEmittingTTSProvider, @unchecked Sendable {
    public let providerName: String = "echo_core_tts"
    private let client: UDSClient
    private let envelopeSmoother = AtomicAudioEnvelopeSmoother()
    private let lock = NSLock()
    private var engine: AVAudioEngine?
    private var playerNode: AVAudioPlayerNode?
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

    public init(client: UDSClient) {
        self.client = client
    }

    deinit {
        stopImmediately()
    }

    public var isSpeaking: Bool {
        lock.lock()
        defer { lock.unlock() }
        return _isSpeaking || (playerNode?.isPlaying ?? false)
    }

    public func speak(_ text: String, configuration: TTSConfiguration = TTSConfiguration()) async throws {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        stopImmediately()
        markSpeaking(true)

        let response = try await client.synthesizeVoice(
            BridgeVoiceSynthesizeRequest(
                text: trimmed,
                voice: configuration.voiceIdentifier,
                speed: Double(configuration.rate * 2.0)
            )
        )
        guard let wavData = Data(base64Encoded: response.audioBase64), !wavData.isEmpty else {
            markSpeaking(false)
            throw TTSProviderError.playbackFailed("Invalid base64 audio payload from backend.")
        }

        let pcmBuffer = try Self.decodeWavPCMBuffer(from: wavData)

        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                playBufferOnAudioEngine(pcmBuffer, volume: configuration.volume, continuation: continuation)
            }
        } onCancel: {
            stopImmediately()
        }
    }

    public func stopImmediately() {
        envelopeSmoother.reset()
        lock.lock()
        let cont = activeContinuation
        activeContinuation = nil
        _isSpeaking = false
        let node = playerNode
        let eng = engine
        playerNode = nil
        engine = nil
        let envCb = _onEnvelopeLevelUpdated
        lock.unlock()

        eng?.mainMixerNode.removeTap(onBus: 0)
        node?.stop()
        eng?.stop()
        envCb?(0.0)
        cont?.resume(throwing: TTSProviderError.cancelled)
    }

    private func markSpeaking(_ speaking: Bool) {
        lock.lock()
        _isSpeaking = speaking
        lock.unlock()
    }

    private func playBufferOnAudioEngine(
        _ buffer: AVAudioPCMBuffer,
        volume: Float,
        continuation: CheckedContinuation<Void, Error>
    ) {
        let audioEngine = AVAudioEngine()
        let node = AVAudioPlayerNode()
        audioEngine.attach(node)
        audioEngine.connect(node, to: audioEngine.mainMixerNode, format: buffer.format)
        node.volume = volume

        lock.lock()
        let prior = activeContinuation
        activeContinuation = continuation
        engine = audioEngine
        playerNode = node
        _isSpeaking = true
        lock.unlock()

        prior?.resume(throwing: TTSProviderError.cancelled)

        let smoother = envelopeSmoother
        let mixerFormat = audioEngine.mainMixerNode.outputFormat(forBus: 0)
        if mixerFormat.sampleRate > 0 && mixerFormat.channelCount > 0 {
            audioEngine.mainMixerNode.installTap(onBus: 0, bufferSize: 1024, format: mixerFormat) { [weak self] tapBuffer, _ in
                guard let channelData = tapBuffer.floatChannelData else { return }
                let count = Int(tapBuffer.frameLength)
                guard count > 0 else { return }
                let samples = Array(UnsafeBufferPointer(start: channelData[0], count: count))
                let (rms, _) = AudioSessionEngine.computeRMSAndPeak(samples)
                let level = smoother.ingest(rms: rms * volume)
                self?.emitEnvelope(level)
            }
        }

        do {
            try audioEngine.start()
            node.scheduleBuffer(buffer, at: nil, options: []) { [weak self] in
                self?.completePlayback()
            }
            node.play()
        } catch {
            stopWithError(TTSProviderError.playbackFailed(error.localizedDescription))
        }
    }

    private func emitEnvelope(_ level: Float) {
        lock.lock()
        let envCb = _onEnvelopeLevelUpdated
        lock.unlock()
        envCb?(level)
    }

    private func completePlayback() {
        envelopeSmoother.reset()
        lock.lock()
        let cont = activeContinuation
        activeContinuation = nil
        _isSpeaking = false
        let node = playerNode
        let eng = engine
        playerNode = nil
        engine = nil
        let envCb = _onEnvelopeLevelUpdated
        lock.unlock()

        eng?.mainMixerNode.removeTap(onBus: 0)
        node?.stop()
        eng?.stop()
        envCb?(0.0)
        cont?.resume(returning: ())
    }

    private func stopWithError(_ error: Error) {
        envelopeSmoother.reset()
        lock.lock()
        let cont = activeContinuation
        activeContinuation = nil
        _isSpeaking = false
        let node = playerNode
        let eng = engine
        playerNode = nil
        engine = nil
        let envCb = _onEnvelopeLevelUpdated
        lock.unlock()

        eng?.mainMixerNode.removeTap(onBus: 0)
        node?.stop()
        eng?.stop()
        envCb?(0.0)
        cont?.resume(throwing: error)
    }

    private static func decodeWavPCMBuffer(from wavData: Data) throws -> AVAudioPCMBuffer {
        // Parse standard 16-bit PCM RIFF WAV cleanly in memory without writing temporary files.
        guard wavData.count >= 44,
              String(data: wavData.subdata(in: 0..<4), encoding: .ascii) == "RIFF",
              String(data: wavData.subdata(in: 8..<12), encoding: .ascii) == "WAVE" else {
            throw TTSProviderError.playbackFailed("Unsupported WAV container.")
        }

        let channels = Int(wavData.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 22, as: UInt16.self).littleEndian })
        let sampleRate = Double(wavData.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 24, as: UInt32.self).littleEndian })
        let bitsPerSample = Int(wavData.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 34, as: UInt16.self).littleEndian })
        guard channels >= 1, sampleRate > 0, bitsPerSample == 16 else {
            throw TTSProviderError.playbackFailed("Expected 16-bit PCM WAV stream.")
        }

        var offset = 12
        var dataRange: Range<Int>?
        while offset + 8 <= wavData.count {
            let chunkID = String(data: wavData.subdata(in: offset..<(offset + 4)), encoding: .ascii) ?? ""
            let chunkSize = Int(wavData.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset + 4, as: UInt32.self).littleEndian })
            let payloadStart = offset + 8
            let payloadEnd = min(wavData.count, payloadStart + chunkSize)
            if chunkID == "data" {
                dataRange = payloadStart..<payloadEnd
                break
            }
            offset = payloadEnd + (chunkSize % 2)
        }

        guard let range = dataRange, range.count >= 2 else {
            throw TTSProviderError.playbackFailed("WAV data chunk missing.")
        }

        let sampleCount = range.count / 2
        let frameCount = AVAudioFrameCount(sampleCount / channels)
        guard let format = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: sampleRate,
            channels: AVAudioChannelCount(channels),
            interleaved: false
        ),
        let pcmBuffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount) else {
            throw TTSProviderError.playbackFailed("Could not create AVAudioPCMBuffer.")
        }

        pcmBuffer.frameLength = frameCount
        wavData.subdata(in: range).withUnsafeBytes { rawBytes in
            let int16Samples = rawBytes.bindMemory(to: Int16.self)
            for ch in 0..<channels {
                guard let dst = pcmBuffer.floatChannelData?[ch] else { continue }
                for frame in 0..<Int(frameCount) {
                    let s = Int16(littleEndian: int16Samples[(frame * channels) + ch])
                    dst[frame] = Float(s) / 32768.0
                }
            }
        }
        return pcmBuffer
    }
}
