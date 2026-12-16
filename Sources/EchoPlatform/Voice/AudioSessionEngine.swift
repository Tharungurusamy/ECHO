import AVFoundation
import Foundation

/// Lifecycle states of `AudioSessionEngine` (`PHASE-L L1`).
public enum AudioSessionState: String, Equatable, Sendable {
    case idle
    case listening
    case endedSpeechDetected
    case endedSilenceTimeout
    case cancelled
    case permissionDenied
    case error
}

/// Configuration parameters for VAD, RMS metering, timeouts, and bounded volatile RAM ring storage.
public struct AudioSessionConfiguration: Equatable, Sendable {
    public let targetSampleRate: Double
    public let maxBufferSeconds: TimeInterval
    public let vadRmsThreshold: Float
    public let vadMinSpeechFrames: Int
    public let silenceTimeoutSeconds: TimeInterval
    public let maxSessionSeconds: TimeInterval

    public init(
        targetSampleRate: Double = 16_000.0,
        maxBufferSeconds: TimeInterval = 30.0,
        vadRmsThreshold: Float = 0.02,
        vadMinSpeechFrames: Int = 2,
        silenceTimeoutSeconds: TimeInterval = 1.5,
        maxSessionSeconds: TimeInterval = 30.0
    ) {
        self.targetSampleRate = targetSampleRate.isFinite
            ? min(max(targetSampleRate, 8_000.0), 48_000.0)
            : 16_000.0
        self.maxBufferSeconds = maxBufferSeconds.isFinite
            ? min(max(maxBufferSeconds, 1.0), 120.0)
            : 30.0
        self.vadRmsThreshold = vadRmsThreshold.isFinite
            ? min(max(vadRmsThreshold, 0.001), 0.5)
            : 0.02
        self.vadMinSpeechFrames = max(1, min(vadMinSpeechFrames, 20))
        self.silenceTimeoutSeconds = silenceTimeoutSeconds.isFinite
            ? min(max(silenceTimeoutSeconds, 0.2), 15.0)
            : 1.5
        self.maxSessionSeconds = maxSessionSeconds.isFinite
            ? min(max(maxSessionSeconds, 1.0), 120.0)
            : 30.0
    }

    public var ringBufferCapacity: Int {
        max(1, Int(targetSampleRate * maxBufferSeconds))
    }
}

/// Ephemeral circular float PCM buffer storing audio exclusively in RAM (never written to disk).
public struct AudioRingBuffer: Sendable {
    public let capacity: Int
    private var storage: [Float]
    private var writeIndex: Int = 0
    public private(set) var count: Int = 0
    public private(set) var totalSamplesWritten: Int = 0

    public init(capacity: Int) {
        let safeCapacity = max(1, capacity)
        self.capacity = safeCapacity
        self.storage = Array(repeating: 0.0, count: safeCapacity)
    }

    public mutating func append(contentsOf samples: [Float]) {
        guard !samples.isEmpty else { return }
        for raw in samples {
            let sample = raw.isFinite ? min(max(raw, -1.0), 1.0) : 0.0
            storage[writeIndex] = sample
            writeIndex = (writeIndex + 1) % capacity
            if count < capacity {
                count += 1
            }
            totalSamplesWritten += 1
        }
    }

    /// Returns chronological mono PCM samples currently retained in volatile RAM.
    public func snapshotSamples() -> [Float] {
        guard count > 0 else { return [] }
        if count < capacity {
            return Array(storage[0..<count])
        }
        let tail = Array(storage[writeIndex..<capacity])
        let head = Array(storage[0..<writeIndex])
        return tail + head
    }

    /// Securely zeros and resets all retained audio samples in RAM.
    public mutating func clear() {
        for idx in storage.indices {
            storage[idx] = 0.0
        }
        writeIndex = 0
        count = 0
        totalSamplesWritten = 0
    }
}

/// Per-frame RMS / peak envelope and VAD decision computed by `AudioSessionEngine`.
public struct AudioFrameMetrics: Equatable, Sendable {
    public let rms: Float
    public let peak: Float
    public let isSpeechDetected: Bool
    public let timestamp: Date

    public init(
        rms: Float = 0.0,
        peak: Float = 0.0,
        isSpeechDetected: Bool = false,
        timestamp: Date = Date()
    ) {
        self.rms = rms
        self.peak = peak
        self.isSpeechDetected = isSpeechDetected
        self.timestamp = timestamp
    }
}

/// Volatile in-memory audio payload produced upon stopping a capture session for downstream STT (`L2`).
public struct CapturedAudioBuffer: Equatable, Sendable {
    public let samples: [Float]
    public let sampleRate: Double
    public let peakRMS: Float
    public let durationSeconds: TimeInterval

    public init(
        samples: [Float],
        sampleRate: Double,
        peakRMS: Float
    ) {
        self.samples = samples
        self.sampleRate = sampleRate
        self.peakRMS = peakRMS
        self.durationSeconds = sampleRate > 0 ? Double(samples.count) / sampleRate : 0.0
    }
}

public enum AudioSessionError: Error, Equatable, Sendable {
    case hardwareUnavailable(String)
}

/// Abstraction over hardware PCM audio capture (`AVAudioEngine` in production; deterministic mock in tests).
public protocol AudioInputCaptureProviding: AnyObject, Sendable {
    func startCapture(onAudioSamples: @escaping @Sendable ([Float], Double, Date) -> Void) throws
    func stopCapture()
}

/// Live macOS `AVAudioEngine` microphone tap capture keeping buffers strictly in RAM (`PHASE-L L1`).
public final class AVAudioEngineInputCapture: AudioInputCaptureProviding, @unchecked Sendable {
    private let lock = NSLock()
    private var engine: AVAudioEngine?
    private var isTapInstalled = false

    public init() {}

    deinit {
        stopCapture()
    }

    public func startCapture(onAudioSamples: @escaping @Sendable ([Float], Double, Date) -> Void) throws {
        lock.lock()
        defer { lock.unlock() }
        stopCaptureLocked()

        let audioEngine = AVAudioEngine()
        let inputNode = audioEngine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        guard format.channelCount > 0, format.sampleRate > 0 else {
            throw AudioSessionError.hardwareUnavailable("No active microphone input format available.")
        }

        let sampleRate = format.sampleRate
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            guard let channelData = buffer.floatChannelData else { return }
            let frameCount = Int(buffer.frameLength)
            guard frameCount > 0 else { return }
            let pointer = channelData[0]
            let samples = Array(UnsafeBufferPointer(start: pointer, count: frameCount))
            onAudioSamples(samples, sampleRate, Date())
        }
        isTapInstalled = true

        do {
            try audioEngine.start()
            engine = audioEngine
        } catch {
            inputNode.removeTap(onBus: 0)
            isTapInstalled = false
            throw AudioSessionError.hardwareUnavailable(error.localizedDescription)
        }
    }

    public func stopCapture() {
        lock.lock()
        defer { lock.unlock() }
        stopCaptureLocked()
    }

    private func stopCaptureLocked() {
        if let engine {
            if isTapInstalled {
                engine.inputNode.removeTap(onBus: 0)
                isTapInstalled = false
            }
            engine.stop()
            self.engine = nil
        }
    }
}

/// Deterministic capture test double allowing automated verification of VAD, ring buffer, and cancellation.
public final class MockAudioInputCapture: AudioInputCaptureProviding, @unchecked Sendable {
    private let lock = NSLock()
    public private(set) var isCapturing: Bool = false
    public private(set) var startCount: Int = 0
    public private(set) var stopCount: Int = 0
    public var simulatedStartError: Error?
    private var callback: (@Sendable ([Float], Double, Date) -> Void)?

    public init() {}

    public func startCapture(onAudioSamples: @escaping @Sendable ([Float], Double, Date) -> Void) throws {
        lock.lock()
        defer { lock.unlock() }
        if let simulatedStartError {
            throw simulatedStartError
        }
        callback = onAudioSamples
        isCapturing = true
        startCount += 1
    }

    public func stopCapture() {
        lock.lock()
        defer { lock.unlock() }
        if isCapturing {
            isCapturing = false
            stopCount += 1
        }
        callback = nil
    }

    public func emit(samples: [Float], sampleRate: Double = 16_000.0, at timestamp: Date = Date()) {
        lock.lock()
        let cb = callback
        lock.unlock()
        cb?(samples, sampleRate, timestamp)
    }
}

/// Manages microphone capture, RMS energy, VAD silence timeout, and ephemeral RAM ring buffers (`PHASE-L L1`).
public final class AudioSessionEngine: @unchecked Sendable {
    public let configuration: AudioSessionConfiguration
    public let permissionManager: AudioPermissionManager
    public let envelopeSmoother: AtomicAudioEnvelopeSmoother
    private let captureProvider: any AudioInputCaptureProviding
    private let routeMonitor: (any AudioRouteObserving)?

    private let lock = NSLock()
    private var ringBuffer: AudioRingBuffer
    private var _state: AudioSessionState = .idle
    private var _lastMetrics: AudioFrameMetrics = AudioFrameMetrics()
    private var _lastErrorDescription: String?
    private var activeSampleRate: Double
    private var sessionStartedAt: Date?
    private var lastSpeechAt: Date?
    private var consecutiveSpeechFrames: Int = 0
    private var hasDetectedSpeech: Bool = false
    private var peakRMS: Float = 0.0

    public var onMetricsUpdated: (@Sendable (AudioFrameMetrics) -> Void)?
    public var onEnvelopeLevelUpdated: (@Sendable (Float) -> Void)?
    public var onSessionEnded: (@Sendable (AudioSessionState, CapturedAudioBuffer) -> Void)?
    public var onRouteRecovered: (@Sendable (AudioRouteChangeReason, Bool) -> Void)?

    public init(
        configuration: AudioSessionConfiguration = AudioSessionConfiguration(),
        permissionManager: AudioPermissionManager = AudioPermissionManager(),
        captureProvider: any AudioInputCaptureProviding = AVAudioEngineInputCapture(),
        routeMonitor: (any AudioRouteObserving)? = nil,
        envelopeSmoother: AtomicAudioEnvelopeSmoother = AtomicAudioEnvelopeSmoother()
    ) {
        self.configuration = configuration
        self.permissionManager = permissionManager
        self.captureProvider = captureProvider
        self.routeMonitor = routeMonitor
        self.envelopeSmoother = envelopeSmoother
        self.ringBuffer = AudioRingBuffer(capacity: configuration.ringBufferCapacity)
        self.activeSampleRate = configuration.targetSampleRate

        routeMonitor?.onRouteChanged = { [weak self] reason in
            self?.handleAudioRouteChange(reason)
        }
        _ = routeMonitor?.startMonitoring()
    }

    deinit {
        routeMonitor?.stopMonitoring()
        captureProvider.stopCapture()
    }

    public var state: AudioSessionState {
        lock.lock()
        defer { lock.unlock() }
        return _state
    }

    public var lastMetrics: AudioFrameMetrics {
        lock.lock()
        defer { lock.unlock() }
        return _lastMetrics
    }

    public var lastErrorDescription: String? {
        lock.lock()
        defer { lock.unlock() }
        return _lastErrorDescription
    }

    public var bufferedSampleCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return ringBuffer.count
    }

    /// Requests mic TCC access if needed and starts volatile RAM audio capture when authorized.
    public func startSession(at now: Date = Date()) async -> MicrophonePermissionOutcome {
        let permission = await permissionManager.ensurePermission()
        guard permission.isGranted else {
            recordPermissionDeniedSync(message: permission.recoveryMessage)
            return permission
        }

        prepareListeningSessionSync(at: now)

        do {
            try captureProvider.startCapture { [weak self] samples, sampleRate, timestamp in
                _ = self?.processAudioSamples(samples, sampleRate: sampleRate, at: timestamp)
            }
            return permission
        } catch {
            recordStartFailureSync(message: error.localizedDescription)
            return MicrophonePermissionOutcome(
                status: permission.status,
                isGranted: false,
                recoveryMessage: "Could not start microphone capture: \(error.localizedDescription)",
                systemSettingsURL: nil
            )
        }
    }

    private func recordPermissionDeniedSync(message: String?) {
        lock.lock()
        defer { lock.unlock() }
        ringBuffer.clear()
        _state = .permissionDenied
        _lastErrorDescription = message
    }

    private func prepareListeningSessionSync(at now: Date) {
        envelopeSmoother.reset()
        lock.lock()
        defer { lock.unlock() }
        ringBuffer.clear()
        _state = .listening
        _lastMetrics = AudioFrameMetrics(timestamp: now)
        _lastErrorDescription = nil
        activeSampleRate = configuration.targetSampleRate
        sessionStartedAt = now
        lastSpeechAt = nil
        consecutiveSpeechFrames = 0
        hasDetectedSpeech = false
        peakRMS = 0.0
    }

    private func recordStartFailureSync(message: String) {
        lock.lock()
        defer { lock.unlock() }
        ringBuffer.clear()
        _state = .error
        _lastErrorDescription = message
    }

    /// Feeds PCM samples (either from `AVAudioEngine` tap or deterministic unit tests), updates VAD & silence timeout.
    @discardableResult
    public func processAudioSamples(
        _ samples: [Float],
        sampleRate: Double,
        at timestamp: Date = Date()
    ) -> AudioSessionState {
        var endedPayload: (AudioSessionState, CapturedAudioBuffer)?
        var metricsToPublish: AudioFrameMetrics?
        var metricsCallback: (@Sendable (AudioFrameMetrics) -> Void)?
        var envelopeCallback: (@Sendable (Float) -> Void)?
        var endedCallback: (@Sendable (AudioSessionState, CapturedAudioBuffer) -> Void)?
        var smoothedEnvelope: Float = 0.0

        lock.lock()
        guard _state == .listening else {
            let current = _state
            lock.unlock()
            return current
        }

        if sampleRate.isFinite && sampleRate > 0 {
            activeSampleRate = sampleRate
        }
        ringBuffer.append(contentsOf: samples)

        let (rms, peak) = Self.computeRMSAndPeak(samples)
        smoothedEnvelope = envelopeSmoother.ingest(rms: rms)
        envelopeCallback = onEnvelopeLevelUpdated
        if rms > peakRMS {
            peakRMS = rms
        }

        let isAboveThreshold = rms >= configuration.vadRmsThreshold
        if isAboveThreshold {
            consecutiveSpeechFrames += 1
            if consecutiveSpeechFrames >= configuration.vadMinSpeechFrames {
                hasDetectedSpeech = true
            }
            lastSpeechAt = timestamp
        } else {
            consecutiveSpeechFrames = 0
        }

        let metrics = AudioFrameMetrics(
            rms: rms,
            peak: peak,
            isSpeechDetected: isAboveThreshold && hasDetectedSpeech,
            timestamp: timestamp
        )
        _lastMetrics = metrics
        metricsToPublish = metrics
        metricsCallback = onMetricsUpdated

        let referenceStart = sessionStartedAt ?? timestamp
        let exceededMaxDuration = timestamp.timeIntervalSince(referenceStart) >= configuration.maxSessionSeconds
        let exceededPostSpeechSilence: Bool
        if hasDetectedSpeech, let lastSpeechAt {
            exceededPostSpeechSilence = timestamp.timeIntervalSince(lastSpeechAt) >= configuration.silenceTimeoutSeconds
        } else {
            exceededPostSpeechSilence = !hasDetectedSpeech
                && timestamp.timeIntervalSince(referenceStart) >= configuration.silenceTimeoutSeconds * 3.0
        }

        if exceededMaxDuration || exceededPostSpeechSilence {
            let finalState: AudioSessionState = hasDetectedSpeech ? .endedSpeechDetected : .endedSilenceTimeout
            _state = finalState
            let captured = CapturedAudioBuffer(
                samples: ringBuffer.snapshotSamples(),
                sampleRate: activeSampleRate,
                peakRMS: peakRMS
            )
            endedPayload = (finalState, captured)
            endedCallback = onSessionEnded
        }
        let resultingState = _state
        lock.unlock()

        if let metricsToPublish {
            metricsCallback?(metricsToPublish)
        }
        if let endedPayload {
            captureProvider.stopCapture()
            envelopeSmoother.reset()
            envelopeCallback?(0.0)
            endedCallback?(endedPayload.0, endedPayload.1)
        } else {
            envelopeCallback?(smoothedEnvelope)
        }
        return resultingState
    }

    /// Recovers active microphone capture across audio hardware hot-swaps (e.g. AirPods connect/disconnect) without losing prior buffered speech (`PHASE-L L4`).
    @discardableResult
    public func handleAudioRouteChange(_ reason: AudioRouteChangeReason) -> Bool {
        lock.lock()
        let isListening = _state == .listening
        lock.unlock()
        guard isListening else { return false }

        captureProvider.stopCapture()

        do {
            try captureProvider.startCapture { [weak self] samples, sampleRate, timestamp in
                _ = self?.processAudioSamples(samples, sampleRate: sampleRate, at: timestamp)
            }
            lock.lock()
            let recoveredCb = onRouteRecovered
            lock.unlock()
            recoveredCb?(reason, true)
            return true
        } catch {
            envelopeSmoother.reset()
            lock.lock()
            _state = .error
            _lastErrorDescription = "Audio device changed and microphone capture failed to restart: \(error.localizedDescription)"
            let envCb = onEnvelopeLevelUpdated
            let recoveredCb = onRouteRecovered
            lock.unlock()
            envCb?(0.0)
            recoveredCb?(reason, false)
            return false
        }
    }

    /// Stops capture cleanly and returns the captured volatile RAM buffer without deleting anything prematurely.
    public func stopSession() -> CapturedAudioBuffer {
        captureProvider.stopCapture()
        envelopeSmoother.reset()

        lock.lock()
        let captured = CapturedAudioBuffer(
            samples: ringBuffer.snapshotSamples(),
            sampleRate: activeSampleRate,
            peakRMS: peakRMS
        )
        let finalState: AudioSessionState = _state == .listening
            ? (hasDetectedSpeech ? .endedSpeechDetected : .endedSilenceTimeout)
            : _state
        _state = finalState
        let envCb = onEnvelopeLevelUpdated
        let cb = onSessionEnded
        lock.unlock()

        envCb?(0.0)
        cb?(finalState, captured)
        return captured
    }

    /// Stops capture and wipes the volatile RAM ring buffer cleanly.
    public func cancelSession() {
        captureProvider.stopCapture()
        envelopeSmoother.reset()

        lock.lock()
        ringBuffer.clear()
        _state = .cancelled
        _lastMetrics = AudioFrameMetrics()
        consecutiveSpeechFrames = 0
        hasDetectedSpeech = false
        peakRMS = 0.0
        let envCb = onEnvelopeLevelUpdated
        lock.unlock()

        envCb?(0.0)
    }

    public func snapshotCapturedAudio() -> CapturedAudioBuffer {
        lock.lock()
        defer { lock.unlock() }
        return CapturedAudioBuffer(
            samples: ringBuffer.snapshotSamples(),
            sampleRate: activeSampleRate,
            peakRMS: peakRMS
        )
    }

    public static func computeRMSAndPeak(_ samples: [Float]) -> (rms: Float, peak: Float) {
        guard !samples.isEmpty else { return (0.0, 0.0) }
        var sumSquares: Double = 0.0
        var peak: Float = 0.0
        for raw in samples {
            let v = raw.isFinite ? min(max(raw, -1.0), 1.0) : 0.0
            let absV = abs(v)
            if absV > peak {
                peak = absV
            }
            let dv = Double(v)
            sumSquares += dv * dv
        }
        let rms = Float(sqrt(sumSquares / Double(samples.count)))
        return (rms.isFinite ? rms : 0.0, peak.isFinite ? peak : 0.0)
    }
}
