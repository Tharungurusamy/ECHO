@preconcurrency import AVFoundation
import Foundation
@preconcurrency import Speech

/// Normalized macOS Speech Recognition TCC authorization state (`PHASE-L L2`).
public enum SpeechRecognitionPermissionStatus: String, Equatable, Codable, Sendable {
    case notDetermined
    case authorized
    case denied
    case restricted
}

/// Testable OS abstraction over `SFSpeechRecognizer` authorization (`EchoPlatform`).
public protocol SpeechRecognitionPermissionProviding: Sendable {
    func currentStatus() -> SpeechRecognitionPermissionStatus
    func requestAccess() async -> SpeechRecognitionPermissionStatus
}

/// Live macOS Speech Recognition TCC provider.
public struct SystemSpeechRecognitionPermissionProvider: SpeechRecognitionPermissionProviding {
    public init() {}

    public func currentStatus() -> SpeechRecognitionPermissionStatus {
        Self.mapStatus(SFSpeechRecognizer.authorizationStatus())
    }

    public func requestAccess() async -> SpeechRecognitionPermissionStatus {
        await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { authStatus in
                continuation.resume(returning: Self.mapStatus(authStatus))
            }
        }
    }

    private static func mapStatus(_ authStatus: SFSpeechRecognizerAuthorizationStatus) -> SpeechRecognitionPermissionStatus {
        switch authStatus {
        case .notDetermined:
            return .notDetermined
        case .authorized:
            return .authorized
        case .denied:
            return .denied
        case .restricted:
            return .restricted
        @unknown default:
            return .denied
        }
    }
}

/// Deterministic fake for Speech Recognition permission testing without OS dialogs.
public final class InMemorySpeechRecognitionPermissionProvider: SpeechRecognitionPermissionProviding, @unchecked Sendable {
    private let lock = NSLock()
    private var status: SpeechRecognitionPermissionStatus
    private var grantOnPrompt: Bool

    public init(status: SpeechRecognitionPermissionStatus = .authorized, grantOnPrompt: Bool = true) {
        self.status = status
        self.grantOnPrompt = grantOnPrompt
    }

    public func setStatus(_ newStatus: SpeechRecognitionPermissionStatus, grantOnPrompt: Bool? = nil) {
        lock.lock()
        defer { lock.unlock() }
        status = newStatus
        if let grantOnPrompt {
            self.grantOnPrompt = grantOnPrompt
        }
    }

    public func currentStatus() -> SpeechRecognitionPermissionStatus {
        lock.lock()
        defer { lock.unlock() }
        return status
    }

    public func requestAccess() async -> SpeechRecognitionPermissionStatus {
        evaluateRequestSync()
    }

    private func evaluateRequestSync() -> SpeechRecognitionPermissionStatus {
        lock.lock()
        defer { lock.unlock() }
        if status == .notDetermined {
            status = grantOnPrompt ? .authorized : .denied
        }
        return status
    }
}

/// Incremental or final speech recognition output yielded by `STTProvider` (`PHASE-L L2`).
public struct TranscriptSegment: Equatable, Sendable {
    public let text: String
    public let isFinal: Bool
    public let confidence: Float
    public let durationSeconds: TimeInterval

    public init(
        text: String,
        isFinal: Bool,
        confidence: Float = 1.0,
        durationSeconds: TimeInterval = 0.0
    ) {
        self.text = text
        self.isFinal = isFinal
        self.confidence = confidence.isFinite ? min(max(confidence, 0.0), 1.0) : 0.0
        self.durationSeconds = durationSeconds.isFinite ? max(0.0, durationSeconds) : 0.0
    }
}

/// Recoverable speech-to-text errors (`EchoPlatform`).
public enum STTProviderError: Error, Equatable, Sendable {
    case permissionDenied(String, URL?)
    case recognizerUnavailable(String)
    case emptyAudio
    case cancelled
    case transcriptionFailed(String)

    public static let speechSettingsURL = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_SpeechRecognition"
    )!
}

/// Guards cognitive submission against empty, silent, or noise-only transcripts (`PHASE-L L2`).
public enum TranscriptNoiseGuard {
    private static let nonSpeechMarkers: Set<String> = [
        "[blank_audio]",
        "[silence]",
        "(silence)",
        "[noise]",
        "(noise)",
        "[music]",
        "(music)",
        "[inaudible]",
        "(inaudible)",
        "[applause]",
        "[laughter]",
        "uh",
        "um",
        "uhh",
        "umm",
        "hmm",
        "hm",
        "er",
    ]

    /// Returns cleaned text if the utterance is meaningful speech, or `nil` for noise/empty input.
    public static func cleanAndValidate(
        _ rawText: String,
        audio: CapturedAudioBuffer? = nil,
        minRMS: Float = 0.008
    ) -> String? {
        if let audio, audio.samples.isEmpty {
            return nil
        }
        return cleanAndValidate(rawText, peakRMS: audio?.peakRMS, minRMS: minRMS)
    }

    public static func cleanAndValidate(
        _ rawText: String,
        peakRMS: Float?,
        minRMS: Float = 0.008
    ) -> String? {
        let collapsed = rawText
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !collapsed.isEmpty else {
            return nil
        }

        let lower = collapsed.lowercased()
        if nonSpeechMarkers.contains(lower) {
            return nil
        }

        let alphanumericCount = collapsed.unicodeScalars.filter {
            CharacterSet.alphanumerics.contains($0)
        }.count
        guard alphanumericCount > 0 else {
            return nil
        }

        if let peakRMS, peakRMS < minRMS, alphanumericCount < 3 {
            return nil
        }
        return collapsed
    }

    public static func isMeaningfulUtterance(
        _ rawText: String,
        audio: CapturedAudioBuffer? = nil,
        minRMS: Float = 0.008
    ) -> Bool {
        cleanAndValidate(rawText, audio: audio, minRMS: minRMS) != nil
    }
}

/// Swappable Speech-to-Text provider contract (`PHASE-L L2`: Apple Speech, local Whisper, or backend STT).
public protocol STTProvider: Sendable {
    var providerName: String { get }
    var isOnDeviceAvailable: Bool { get }
    func transcribeStream(
        audio: CapturedAudioBuffer,
        localeIdentifier: String?
    ) -> AsyncThrowingStream<TranscriptSegment, Error>
}

public extension STTProvider {
    func transcribeStream(audio: CapturedAudioBuffer) -> AsyncThrowingStream<TranscriptSegment, Error> {
        transcribeStream(audio: audio, localeIdentifier: nil)
    }
}

/// On-device-first Apple `Speech` framework `STTProvider` adapter (`PHASE-L L2`).
public final class AppleSpeechSTTProvider: STTProvider, @unchecked Sendable {
    public let providerName: String = "apple_speech"
    private let permissionProvider: any SpeechRecognitionPermissionProviding

    public init(
        permissionProvider: any SpeechRecognitionPermissionProviding = SystemSpeechRecognitionPermissionProvider()
    ) {
        self.permissionProvider = permissionProvider
    }

    public var isOnDeviceAvailable: Bool {
        SFSpeechRecognizer()?.supportsOnDeviceRecognition ?? false
    }

    public func transcribeStream(
        audio: CapturedAudioBuffer,
        localeIdentifier: String? = nil
    ) -> AsyncThrowingStream<TranscriptSegment, Error> {
        AsyncThrowingStream { continuation in
            let stateBox = AppleRecognitionBox()
            let task = Task {
                guard !audio.samples.isEmpty, audio.sampleRate > 0 else {
                    continuation.finish(throwing: STTProviderError.emptyAudio)
                    return
                }

                var status = permissionProvider.currentStatus()
                if status == .notDetermined {
                    status = await permissionProvider.requestAccess()
                }
                guard status == .authorized else {
                    continuation.finish(
                        throwing: STTProviderError.permissionDenied(
                            "Speech recognition access is not authorized. Enable ECHO in System Settings > Privacy & Security > Speech Recognition.",
                            STTProviderError.speechSettingsURL
                        )
                    )
                    return
                }

                let locale = localeIdentifier.flatMap { Locale(identifier: $0) } ?? Locale.current
                guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.isAvailable else {
                    continuation.finish(
                        throwing: STTProviderError.recognizerUnavailable(
                            "On-device Speech recognizer is unavailable for locale '\(locale.identifier)'."
                        )
                    )
                    return
                }

                guard let pcmFormat = AVAudioFormat(
                    commonFormat: .pcmFormatFloat32,
                    sampleRate: audio.sampleRate,
                    channels: 1,
                    interleaved: false
                ),
                let pcmBuffer = AVAudioPCMBuffer(
                    pcmFormat: pcmFormat,
                    frameCapacity: AVAudioFrameCount(audio.samples.count)
                ) else {
                    continuation.finish(
                        throwing: STTProviderError.transcriptionFailed("Could not allocate float32 PCM buffer.")
                    )
                    return
                }

                pcmBuffer.frameLength = AVAudioFrameCount(audio.samples.count)
                if let dst = pcmBuffer.floatChannelData?[0] {
                    audio.samples.withUnsafeBufferPointer { src in
                        if let base = src.baseAddress {
                            dst.update(from: base, count: audio.samples.count)
                        }
                    }
                }

                let request = SFSpeechAudioBufferRecognitionRequest()
                request.shouldReportPartialResults = true
                if recognizer.supportsOnDeviceRecognition {
                    request.requiresOnDeviceRecognition = true
                }
                request.append(pcmBuffer)
                request.endAudio()

                let recognitionTask = recognizer.recognitionTask(with: request) { result, error in
                    if let result {
                        let text = result.bestTranscription.formattedString
                        let confidence = result.bestTranscription.segments.last?.confidence ?? 0.9
                        let segment = TranscriptSegment(
                            text: text,
                            isFinal: result.isFinal,
                            confidence: confidence,
                            durationSeconds: audio.durationSeconds
                        )
                        continuation.yield(segment)
                        if result.isFinal {
                            stateBox.markFinished()
                            continuation.finish()
                            return
                        }
                    }
                    if let error {
                        if stateBox.markFinished() {
                            continuation.finish(
                                throwing: STTProviderError.transcriptionFailed(error.localizedDescription)
                            )
                        }
                    }
                }
                stateBox.attach(recognitionTask)
            }

            continuation.onTermination = { _ in
                task.cancel()
                stateBox.cancelAndFinish()
            }
        }
    }
}

private final class AppleRecognitionBox: @unchecked Sendable {
    private let lock = NSLock()
    private var finished = false
    private var recognitionTask: SFSpeechRecognitionTask?

    func attach(_ task: SFSpeechRecognitionTask) {
        lock.lock()
        let alreadyFinished = finished
        if !alreadyFinished {
            recognitionTask = task
        }
        lock.unlock()
        if alreadyFinished {
            task.cancel()
        }
    }

    @discardableResult
    func markFinished() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !finished else { return false }
        finished = true
        recognitionTask = nil
        return true
    }

    func cancelAndFinish() {
        lock.lock()
        let activeTask = recognitionTask
        recognitionTask = nil
        finished = true
        lock.unlock()
        activeTask?.cancel()
    }
}

/// Deterministic mock `STTProvider` for automated streaming partial/final & noise tests (`L2`).
public final class MockSTTProvider: STTProvider, @unchecked Sendable {
    public let providerName: String = "mock_stt"
    public let isOnDeviceAvailable: Bool = true

    private let lock = NSLock()
    public private(set) var invocationCount: Int = 0
    public private(set) var lastAudioReceived: CapturedAudioBuffer?
    public var scriptedSegments: [TranscriptSegment]
    public var simulatedError: Error?
    public var stepDelayNanoseconds: UInt64

    public init(
        scriptedSegments: [TranscriptSegment] = [
            TranscriptSegment(text: "Hello", isFinal: false, confidence: 0.72),
            TranscriptSegment(text: "Hello ECHO summarize my tasks", isFinal: true, confidence: 0.96),
        ],
        simulatedError: Error? = nil,
        stepDelayNanoseconds: UInt64 = 5_000_000
    ) {
        self.scriptedSegments = scriptedSegments
        self.simulatedError = simulatedError
        self.stepDelayNanoseconds = stepDelayNanoseconds
    }

    public func transcribeStream(
        audio: CapturedAudioBuffer,
        localeIdentifier: String? = nil
    ) -> AsyncThrowingStream<TranscriptSegment, Error> {
        let (segments, err, delayNs) = beginInvocation(audio: audio)
        return AsyncThrowingStream { continuation in
            let task = Task {
                guard !audio.samples.isEmpty else {
                    continuation.finish(throwing: STTProviderError.emptyAudio)
                    return
                }
                if let err {
                    continuation.finish(throwing: err)
                    return
                }
                for segment in segments {
                    if Task.isCancelled {
                        continuation.finish(throwing: STTProviderError.cancelled)
                        return
                    }
                    if delayNs > 0 {
                        try? await Task.sleep(nanoseconds: delayNs)
                    }
                    if Task.isCancelled {
                        continuation.finish(throwing: STTProviderError.cancelled)
                        return
                    }
                    continuation.yield(segment)
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    private func beginInvocation(audio: CapturedAudioBuffer) -> ([TranscriptSegment], Error?, UInt64) {
        lock.lock()
        defer { lock.unlock() }
        invocationCount += 1
        lastAudioReceived = audio
        return (scriptedSegments, simulatedError, stepDelayNanoseconds)
    }
}
