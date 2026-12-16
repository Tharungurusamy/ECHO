import Foundation

/// Single privacy-safe JSONL decision record emitted by ECHO's behaviour engine (`PHASE-D D3`).
public struct DecisionTelemetryRecord: Equatable, Codable, Sendable {
    public let traceID: UUID
    public let timestamp: Date
    public let contextSnapshot: BehaviourScoreContextSnapshot
    public let candidateScores: [String: Double]
    public let maskedReasons: [String: [String]]
    public let chosenBehaviour: String
    public let priorityTier: Int
    public let hysteresisReason: String
    public let didSwitch: Bool
    public let outcome: String

    public init(
        traceID: UUID,
        timestamp: Date,
        contextSnapshot: BehaviourScoreContextSnapshot,
        candidateScores: [BehaviourID: Double],
        maskedReasons: [BehaviourID: [FeasibilityRejectionReason]],
        chosenBehaviour: BehaviourID,
        priorityTier: BehaviourPriorityTier,
        hysteresisReason: HysteresisDecisionReason,
        didSwitch: Bool,
        outcome: String
    ) {
        self.traceID = traceID
        self.timestamp = timestamp
        self.contextSnapshot = contextSnapshot
        self.candidateScores = Dictionary(uniqueKeysWithValues: candidateScores.map { ($0.key.rawValue, $0.value) })
        self.maskedReasons = Dictionary(uniqueKeysWithValues: maskedReasons.map { ($0.key.rawValue, $0.value.map(\.rawValue)) })
        self.chosenBehaviour = chosenBehaviour.rawValue
        self.priorityTier = priorityTier.rawValue
        self.hysteresisReason = hysteresisReason.rawValue
        self.didSwitch = didSwitch
        self.outcome = outcome
    }
}

/// Configuration for local, opt-in buffered JSONL decision telemetry logging (`PHASE-D D3`).
public struct DecisionTelemetryConfiguration: Equatable, Sendable {
    /// Telemetry persistence is opt-in and strictly local (`false` by default).
    public let isEnabled: Bool
    public let flushThreshold: Int
    public let maxBufferedRecords: Int
    public let maxLogFileBytes: Int

    public init(
        isEnabled: Bool = false,
        flushThreshold: Int = 16,
        maxBufferedRecords: Int = 128,
        maxLogFileBytes: Int = 2_097_152
    ) {
        self.isEnabled = isEnabled
        self.flushThreshold = min(max(1, flushThreshold), 256)
        self.maxBufferedRecords = min(max(16, maxBufferedRecords), 1024)
        self.maxLogFileBytes = max(4_096, maxLogFileBytes)
    }
}

/// Buffered, privacy-safe local JSONL telemetry logger stored under Application Support (`0700`/`0600`).
public final class DecisionTelemetryLogger: @unchecked Sendable {
    public private(set) var configuration: DecisionTelemetryConfiguration
    public let logFileURL: URL?

    private let lock = NSLock()
    private let fileManager: FileManager
    private var buffer: [DecisionTelemetryRecord] = []
    private var totalWrittenCount: Int = 0
    private var latestRecord: DecisionTelemetryRecord?

    public init(
        configuration: DecisionTelemetryConfiguration = DecisionTelemetryConfiguration(),
        logFileURL: URL? = DecisionTelemetryLogger.defaultLogURL(),
        fileManager: FileManager = .default
    ) {
        self.configuration = configuration
        self.logFileURL = logFileURL
        self.fileManager = fileManager
    }

    public static func defaultLogURL(fileManager: FileManager = .default) -> URL {
        let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        return appSupport
            .appendingPathComponent("ECHO", isDirectory: true)
            .appendingPathComponent("telemetry", isDirectory: true)
            .appendingPathComponent("behaviour_decisions.jsonl", isDirectory: false)
    }

    public var pendingCount: Int {
        lock.withLock { buffer.count }
    }

    public var writtenRecordCount: Int {
        lock.withLock { totalWrittenCount }
    }

    public var lastRecord: DecisionTelemetryRecord? {
        lock.withLock { latestRecord }
    }

    public func setEnabled(_ enabled: Bool) {
        lock.withLock {
            configuration = DecisionTelemetryConfiguration(
                isEnabled: enabled,
                flushThreshold: configuration.flushThreshold,
                maxBufferedRecords: configuration.maxBufferedRecords,
                maxLogFileBytes: configuration.maxLogFileBytes
            )
            if !enabled {
                buffer.removeAll()
            }
        }
    }

    /// Captures the latest telemetry record in RAM, and buffers/flushes to local JSONL only when opted in.
    public func record(_ record: DecisionTelemetryRecord) {
        var recordsToFlush: [DecisionTelemetryRecord]?
        var targetURL: URL?
        var maxBytes = 0

        lock.withLock {
            latestRecord = record
            guard configuration.isEnabled else { return }
            buffer.append(record)
            if buffer.count > configuration.maxBufferedRecords {
                buffer.removeFirst(buffer.count - configuration.maxBufferedRecords)
            }
            if buffer.count >= configuration.flushThreshold {
                recordsToFlush = buffer
                buffer.removeAll()
                targetURL = logFileURL
                maxBytes = configuration.maxLogFileBytes
            }
        }

        if let recordsToFlush, let targetURL {
            writeJSONLLines(recordsToFlush, to: targetURL, maxBytes: maxBytes)
        }
    }

    /// Flushes any buffered records immediately to the local JSONL log file.
    @discardableResult
    public func flush() -> Int {
        var recordsToFlush: [DecisionTelemetryRecord] = []
        var targetURL: URL?
        var maxBytes = 0

        lock.withLock {
            guard configuration.isEnabled, !buffer.isEmpty else { return }
            recordsToFlush = buffer
            buffer.removeAll()
            targetURL = logFileURL
            maxBytes = configuration.maxLogFileBytes
        }

        guard !recordsToFlush.isEmpty, let targetURL else { return 0 }
        return writeJSONLLines(recordsToFlush, to: targetURL, maxBytes: maxBytes)
    }

    @discardableResult
    private func writeJSONLLines(
        _ records: [DecisionTelemetryRecord],
        to fileURL: URL,
        maxBytes: Int
    ) -> Int {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601

        var payload = Data()
        var encodedCount = 0
        for item in records {
            if let line = try? encoder.encode(item) {
                payload.append(line)
                payload.append(0x0A) // '\n'
                encodedCount += 1
            }
        }
        guard !payload.isEmpty else { return 0 }

        do {
            let parentDir = fileURL.deletingLastPathComponent()
            try fileManager.createDirectory(
                at: parentDir,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            try? fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: parentDir.path)

            if fileManager.fileExists(atPath: fileURL.path) {
                let attrs = try? fileManager.attributesOfItem(atPath: fileURL.path)
                let currentSize = (attrs?[.size] as? NSNumber)?.intValue ?? 0
                if currentSize + payload.count > maxBytes {
                    let rotatedURL = fileURL.deletingPathExtension().appendingPathExtension("prev.jsonl")
                    try? fileManager.removeItem(at: rotatedURL)
                    try? fileManager.moveItem(at: fileURL, to: rotatedURL)
                }
            }

            if !fileManager.fileExists(atPath: fileURL.path) {
                fileManager.createFile(
                    atPath: fileURL.path,
                    contents: payload,
                    attributes: [.posixPermissions: 0o600]
                )
            } else {
                let handle = try FileHandle(forWritingTo: fileURL)
                defer { try? handle.close() }
                try handle.seekToEnd()
                try handle.write(contentsOf: payload)
            }
            try? fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)

            lock.withLock {
                totalWrittenCount += encodedCount
            }
            return encodedCount
        } catch {
            return 0
        }
    }
}
