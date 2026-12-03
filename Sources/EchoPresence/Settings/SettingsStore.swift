import Foundation

/// Persists validated `EchoSettings` in `UserDefaults` with resilient fallback on corrupt payloads.
@MainActor
public final class SettingsStore {
    public static let defaultStorageKey = "com.echo.desktop.settings.v1"

    public private(set) var settings: EchoSettings
    public private(set) var didRecoverFromCorruptData: Bool = false
    public var onSettingsChanged: ((EchoSettings) -> Void)?

    private let userDefaults: UserDefaults
    private let storageKey: String
    private let defaultSettings: EchoSettings

    public init(
        userDefaults: UserDefaults = .standard,
        storageKey: String = SettingsStore.defaultStorageKey,
        defaultSettings: EchoSettings = .default
    ) {
        self.userDefaults = userDefaults
        self.storageKey = storageKey
        self.defaultSettings = defaultSettings.sanitized()
        self.settings = self.defaultSettings
        loadInitialSettings()
    }

    /// Replaces active settings with bounded validation and persists changes when modified.
    @discardableResult
    public func apply(_ newSettings: EchoSettings) -> Bool {
        let sanitized = newSettings.sanitized()
        guard sanitized != settings else {
            return false
        }
        settings = sanitized
        persist(sanitized)
        onSettingsChanged?(sanitized)
        return true
    }

    /// Mutates a copy of current settings, sanitizing and persisting only if values changed.
    @discardableResult
    public func update(_ transform: (inout EchoSettings) -> Void) -> Bool {
        var draft = settings
        transform(&draft)
        return apply(draft)
    }

    /// Restores default settings and updates persisted storage cleanly.
    public func resetToDefaults() {
        let previous = settings
        settings = defaultSettings
        persist(defaultSettings)
        didRecoverFromCorruptData = false
        if previous != defaultSettings {
            onSettingsChanged?(defaultSettings)
        }
    }

    private func loadInitialSettings() {
        guard let data = userDefaults.data(forKey: storageKey) else {
            settings = defaultSettings
            didRecoverFromCorruptData = false
            return
        }
        do {
            let decoded = try JSONDecoder().decode(EchoSettings.self, from: data)
            settings = decoded.sanitized()
            didRecoverFromCorruptData = false
        } catch {
            settings = defaultSettings
            didRecoverFromCorruptData = true
        }
    }

    private func persist(_ value: EchoSettings) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let encoded = try? encoder.encode(value) else {
            return
        }
        userDefaults.set(encoded, forKey: storageKey)
    }
}
