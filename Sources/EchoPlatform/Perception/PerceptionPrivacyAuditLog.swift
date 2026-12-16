import Foundation

/// Bounded privacy-safe outcomes recorded for on-demand ECHO perception reads (`PHASE-M M4`).
public enum PerceptionAuditOutcome: String, Codable, Equatable, Sendable {
    case captured
    case blockedByUserSetting = "blocked_by_user_setting"
    case blockedByConsent = "blocked_by_consent"
    case blockedByDenylist = "blocked_by_denylist"
    case blockedByTCC = "blocked_by_tcc"
    case unavailable
    case timedOut = "timed_out"
}

/// Strictly non-content perception audit record (`PHASE-M M4`).
/// Never stores window titles, selected text, OCR text, URLs, or image pixel bytes.
public struct PerceptionAuditEntry: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let timestamp: String
    public let tier: String
    public let appName: String?
    public let bundleIdentifier: String?
    public let outcome: PerceptionAuditOutcome
    public let usedMultimodalImage: Bool
    public let redactionCount: Int

    enum CodingKeys: String, CodingKey {
        case id
        case timestamp
        case tier
        case appName = "app_name"
        case bundleIdentifier = "bundle_identifier"
        case outcome
        case usedMultimodalImage = "used_multimodal_image"
        case redactionCount = "redaction_count"
    }

    public init(
        id: String = UUID().uuidString.lowercased(),
        timestamp: Date = Date(),
        tier: PerceptionTier,
        appName: String?,
        bundleIdentifier: String?,
        outcome: PerceptionAuditOutcome,
        usedMultimodalImage: Bool = false,
        redactionCount: Int = 0
    ) {
        self.id = id
        self.timestamp = Self.formatISO8601(timestamp)
        self.tier = Self.tierWireName(tier, multimodal: usedMultimodalImage)
        self.appName = Self.sanitizeAppLabel(appName, maxCharacters: 80)
        self.bundleIdentifier = Self.sanitizeBundleID(bundleIdentifier)
        self.outcome = outcome
        self.usedMultimodalImage = usedMultimodalImage
        self.redactionCount = max(0, redactionCount)
    }

    public init(
        id: String = UUID().uuidString.lowercased(),
        timestampISO8601: String,
        tier: String,
        appName: String?,
        bundleIdentifier: String?,
        outcome: PerceptionAuditOutcome,
        usedMultimodalImage: Bool = false,
        redactionCount: Int = 0
    ) {
        self.id = id
        self.timestamp = timestampISO8601
        self.tier = tier
        self.appName = Self.sanitizeAppLabel(appName, maxCharacters: 80)
        self.bundleIdentifier = Self.sanitizeBundleID(bundleIdentifier)
        self.outcome = outcome
        self.usedMultimodalImage = usedMultimodalImage
        self.redactionCount = max(0, redactionCount)
    }

    public static func tierWireName(_ tier: PerceptionTier, multimodal: Bool = false) -> String {
        switch tier {
        case .tier0AppMetadata:
            return "tier0"
        case .tier1AccessibilityText:
            return "tier1"
        case .tier2ScreenCapture:
            return multimodal ? "tier2_multimodal" : "tier2"
        }
    }

    private static func formatISO8601(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }

    private static func sanitizeAppLabel(_ raw: String?, maxCharacters: Int) -> String? {
        guard let raw else { return nil }
        let collapsed = raw
            .components(separatedBy: .newlines)
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !collapsed.isEmpty else { return nil }
        let redacted = SecretRedactor.redact(collapsed).sanitizedText
        if redacted.count <= maxCharacters {
            return redacted
        }
        return String(redacted.prefix(maxCharacters))
    }

    private static func sanitizeBundleID(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let token = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !token.isEmpty else { return nil }
        return token.count <= 120 ? token : String(token.prefix(120))
    }
}

/// Thread-safe, bounded JSONL privacy audit store (`0700` dir / `0600` file, `maxEntries = 500`) (`PHASE-M M4`).
public final class PerceptionPrivacyAuditLog: @unchecked Sendable {
    public let storageURL: URL?
    public let maxEntries: Int
    private let lock = NSLock()
    private var entries: [PerceptionAuditEntry] = []

    public init(storageURL: URL? = nil, maxEntries: Int = 500) {
        self.storageURL = storageURL
        self.maxEntries = max(10, min(maxEntries, 5000))
        self.entries = Self.loadEntries(from: storageURL, limit: self.maxEntries)
    }

    public static func inMemory(maxEntries: Int = 200) -> PerceptionPrivacyAuditLog {
        PerceptionPrivacyAuditLog(storageURL: nil, maxEntries: maxEntries)
    }

    @discardableResult
    public func record(_ entry: PerceptionAuditEntry) -> PerceptionAuditEntry {
        lock.withLock {
            entries.append(entry)
            if entries.count > maxEntries {
                entries.removeFirst(entries.count - maxEntries)
            }
            persistLocked()
            return entry
        }
    }

    public func recentEntries(limit: Int = 50) -> [PerceptionAuditEntry] {
        let clampedLimit = max(1, min(limit, maxEntries))
        return lock.withLock {
            Array(entries.suffix(clampedLimit).reversed())
        }
    }

    public func allEntriesChronological() -> [PerceptionAuditEntry] {
        lock.withLock { entries }
    }

    public func clear() {
        lock.withLock {
            entries.removeAll()
            if let storageURL {
                try? FileManager.default.removeItem(at: storageURL)
            }
        }
    }

    private func persistLocked() {
        guard let storageURL else { return }
        let fileManager = FileManager.default
        let dirURL = storageURL.deletingLastPathComponent()
        try? fileManager.createDirectory(
            at: dirURL,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: NSNumber(value: 0o700)]
        )
        let encoder = JSONEncoder()
        var lines: [String] = []
        lines.reserveCapacity(entries.count)
        for entry in entries {
            if let data = try? encoder.encode(entry),
               let line = String(data: data, encoding: .utf8) {
                lines.append(line)
            }
        }
        let body = lines.joined(separator: "\n") + (lines.isEmpty ? "" : "\n")
        if let data = body.data(using: .utf8) {
            try? data.write(to: storageURL, options: [.atomic])
            try? fileManager.setAttributes([.posixPermissions: NSNumber(value: 0o600)], ofItemAtPath: storageURL.path)
        }
    }

    private static func loadEntries(from storageURL: URL?, limit: Int) -> [PerceptionAuditEntry] {
        guard let storageURL,
              let raw = try? String(contentsOf: storageURL, encoding: .utf8) else {
            return []
        }
        let decoder = JSONDecoder()
        var loaded: [PerceptionAuditEntry] = []
        for line in raw.split(separator: "\n", omittingEmptySubsequences: true) {
            if let data = String(line).data(using: .utf8),
               let parsed = try? decoder.decode(PerceptionAuditEntry.self, from: data) {
                loaded.append(parsed)
            }
        }
        if loaded.count > limit {
            loaded.removeFirst(loaded.count - limit)
        }
        return loaded
    }
}
