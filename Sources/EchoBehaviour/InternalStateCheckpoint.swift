import Foundation

/// Persisted snapshot of ECHO's 6-variable `InternalState` for relaunch continuity (`PHASE-K K2`).
public struct InternalStateCheckpoint: Equatable, Codable, Sendable {
    public let schemaVersion: Int
    public let state: InternalState
    public let lastBehaviourID: BehaviourID
    public let savedAt: Date

    public init(
        schemaVersion: Int = 1,
        state: InternalState,
        lastBehaviourID: BehaviourID = .idle,
        savedAt: Date = Date()
    ) {
        self.schemaVersion = schemaVersion
        self.state = state
        self.lastBehaviourID = lastBehaviourID
        self.savedAt = savedAt
    }
}

/// Atomic local checkpoint reader/writer (`0700` dir, `0600` file) with elapsed catch-up decay (`K2`).
public final class InternalStateCheckpointStore: Sendable {
    public let fileURL: URL

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    /// Saves `state` atomically using POSIX `0600` permissions when file already resides on disk.
    public func save(state: InternalState, lastBehaviourID: BehaviourID = .idle, at savedAt: Date = Date()) throws {
        let dirURL = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
        _ = try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dirURL.path)

        let checkpoint = InternalStateCheckpoint(
            schemaVersion: 1,
            state: state,
            lastBehaviourID: lastBehaviourID,
            savedAt: savedAt
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(checkpoint)
        try data.write(to: fileURL, options: [.atomic])
        _ = try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }

    /// Loads saved checkpoint (ignoring future/corrupt files cleanly) and returns decayed state for `now`.
    public func loadRestoredState(
        configuration: InternalStateConfiguration,
        now: Date = Date()
    ) -> InternalState? {
        guard FileManager.default.fileExists(atPath: fileURL.path),
              let data = try? Data(contentsOf: fileURL) else {
            return nil
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let checkpoint = try? decoder.decode(InternalStateCheckpoint.self, from: data) else {
            return nil
        }
        var engine = InternalStateEngine(
            configuration: configuration,
            initialState: checkpoint.state,
            initialTime: checkpoint.state.updatedAt
        )
        return engine.applyOfflineCatchUpDecay(to: now)
    }
}
