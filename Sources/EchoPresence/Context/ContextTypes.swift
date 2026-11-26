import Foundation

/// High-level semantic category of the user's current foreground desktop context.
public enum DesktopContextCategory: String, Sendable, Equatable, Hashable, CaseIterable {
    case unknown
    case development
    case communication
    case browser
    case creative
    case productivity
    case media
    case other
}

/// Passive, privacy-preserving snapshot of foreground desktop metadata.
/// Contains only application name, bundle identifier, derived category, and coarse fullscreen state.
public struct DesktopContext: Sendable, Equatable {
    public let foregroundApplicationName: String?
    public let foregroundBundleIdentifier: String?
    public let contextCategory: DesktopContextCategory
    public let isFullscreen: Bool
    public let isContextAvailable: Bool

    public static let unavailable = DesktopContext(
        foregroundApplicationName: nil,
        foregroundBundleIdentifier: nil,
        contextCategory: .unknown,
        isFullscreen: false,
        isContextAvailable: false
    )

    public init(
        foregroundApplicationName: String?,
        foregroundBundleIdentifier: String?,
        contextCategory: DesktopContextCategory,
        isFullscreen: Bool = false,
        isContextAvailable: Bool = true
    ) {
        let normalizedName = Self.normalizedOptional(foregroundApplicationName)
        let normalizedBundleID = Self.normalizedOptional(foregroundBundleIdentifier)
        self.foregroundApplicationName = normalizedName
        self.foregroundBundleIdentifier = normalizedBundleID
        self.contextCategory = contextCategory
        self.isFullscreen = isFullscreen
        self.isContextAvailable = isContextAvailable
    }

    private static func normalizedOptional(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }
}

/// Events emitted by `EchoContextMonitor` on meaningful desktop context changes.
public enum ContextEvent: Sendable, Equatable {
    case contextMonitoringStarted
    case contextMonitoringStopped
    case foregroundApplicationChanged(previous: DesktopContext, current: DesktopContext)
    case contextUpdated(DesktopContext)
}

/// Configuration for passive, privacy-first foreground desktop context observation.
public struct ContextConfiguration: Sendable, Equatable {
    public let isMonitoringEnabled: Bool
    public let usesEventDrivenMonitoring: Bool
    public let monitoringInterval: TimeInterval
    public let detectFullscreenState: Bool
    public let customBundleMappings: [String: DesktopContextCategory]
    public let fallbackNameKeywords: [String: DesktopContextCategory]

    public init(
        isMonitoringEnabled: Bool = true,
        usesEventDrivenMonitoring: Bool = true,
        monitoringInterval: TimeInterval = 5.0,
        detectFullscreenState: Bool = true,
        customBundleMappings: [String: DesktopContextCategory] = [:],
        fallbackNameKeywords: [String: DesktopContextCategory] = [:]
    ) {
        self.isMonitoringEnabled = isMonitoringEnabled
        self.usesEventDrivenMonitoring = usesEventDrivenMonitoring
        self.monitoringInterval = min(max(1.0, monitoringInterval), 300.0)
        self.detectFullscreenState = detectFullscreenState

        var normalizedBundles: [String: DesktopContextCategory] = [:]
        for (key, category) in customBundleMappings {
            let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !trimmed.isEmpty {
                normalizedBundles[trimmed] = category
            }
        }
        self.customBundleMappings = normalizedBundles

        var normalizedKeywords: [String: DesktopContextCategory] = [:]
        for (key, category) in fallbackNameKeywords {
            let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !trimmed.isEmpty {
                normalizedKeywords[trimmed] = category
            }
        }
        self.fallbackNameKeywords = normalizedKeywords
    }
}
