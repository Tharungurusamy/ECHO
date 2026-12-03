import CoreGraphics
import Foundation

extension PersonalityPreset: Codable {}

/// Validated, finite desktop coordinate persisted cleanly across application launches.
public struct CodableWindowOrigin: Codable, Sendable, Equatable {
    public let x: Double
    public let y: Double

    public var cgPoint: CGPoint {
        CGPoint(x: x, y: y)
    }

    public init?(x: Double, y: Double) {
        guard x.isFinite, y.isFinite else {
            return nil
        }
        self.x = x
        self.y = y
    }

    public init?(point: CGPoint) {
        self.init(x: Double(point.x), y: Double(point.y))
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let x = try container.decode(Double.self, forKey: .x)
        let y = try container.decode(Double.self, forKey: .y)
        guard x.isFinite, y.isFinite else {
            throw DecodingError.dataCorruptedError(
                forKey: .x,
                in: container,
                debugDescription: "Window origin coordinates must be finite."
            )
        }
        self.x = x
        self.y = y
    }

    private enum CodingKeys: String, CodingKey {
        case x
        case y
    }
}

/// Bounded, persistent user preferences governing ECHO's desktop presence, pacing, and subsystem toggles.
/// Defaults preserve exact `A1`–`A13` clean-launch behavior.
public struct EchoSettings: Codable, Sendable, Equatable {
    public static let `default` = EchoSettings()

    public var isDesktopPresenceVisible: Bool
    public var isAutonomousBehaviorEnabled: Bool
    public var windowLevel: DesktopWindowLevel
    public var windowOpacity: Double
    public var characterScale: Double
    public var menuBarOnlyMode: Bool
    public var adaptiveIdleFPS: Bool
    public var isActivityMonitoringEnabled: Bool
    public var allowsAutomaticMemoryProcessing: Bool
    public var personalityPreset: PersonalityPreset
    public var savedWindowOrigin: CodableWindowOrigin?

    public init(
        isDesktopPresenceVisible: Bool = true,
        isAutonomousBehaviorEnabled: Bool = true,
        windowLevel: DesktopWindowLevel = .floating,
        windowOpacity: Double = 1.0,
        characterScale: Double = 1.0,
        menuBarOnlyMode: Bool = false,
        adaptiveIdleFPS: Bool = true,
        isActivityMonitoringEnabled: Bool = true,
        allowsAutomaticMemoryProcessing: Bool = true,
        personalityPreset: PersonalityPreset = .balanced,
        savedWindowOrigin: CodableWindowOrigin? = nil
    ) {
        self.isDesktopPresenceVisible = isDesktopPresenceVisible
        self.isAutonomousBehaviorEnabled = isAutonomousBehaviorEnabled
        self.windowLevel = windowLevel
        self.windowOpacity = DesktopWindowConfiguration.clampOpacity(windowOpacity)
        self.characterScale = DesktopWindowConfiguration.clampCharacterScale(characterScale)
        self.menuBarOnlyMode = menuBarOnlyMode
        self.adaptiveIdleFPS = adaptiveIdleFPS
        self.isActivityMonitoringEnabled = isActivityMonitoringEnabled
        self.allowsAutomaticMemoryProcessing = allowsAutomaticMemoryProcessing
        self.personalityPreset = personalityPreset
        self.savedWindowOrigin = savedWindowOrigin
    }

    /// Returns a copy with all numeric bounds sanitized after external mutation.
    public func sanitized() -> EchoSettings {
        EchoSettings(
            isDesktopPresenceVisible: isDesktopPresenceVisible,
            isAutonomousBehaviorEnabled: isAutonomousBehaviorEnabled,
            windowLevel: windowLevel,
            windowOpacity: windowOpacity,
            characterScale: characterScale,
            menuBarOnlyMode: menuBarOnlyMode,
            adaptiveIdleFPS: adaptiveIdleFPS,
            isActivityMonitoringEnabled: isActivityMonitoringEnabled,
            allowsAutomaticMemoryProcessing: allowsAutomaticMemoryProcessing,
            personalityPreset: personalityPreset,
            savedWindowOrigin: savedWindowOrigin
        )
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = Self.default
        self.init(
            isDesktopPresenceVisible: try container.decodeIfPresent(Bool.self, forKey: .isDesktopPresenceVisible)
                ?? defaults.isDesktopPresenceVisible,
            isAutonomousBehaviorEnabled: try container.decodeIfPresent(Bool.self, forKey: .isAutonomousBehaviorEnabled)
                ?? defaults.isAutonomousBehaviorEnabled,
            windowLevel: try container.decodeIfPresent(DesktopWindowLevel.self, forKey: .windowLevel)
                ?? defaults.windowLevel,
            windowOpacity: try container.decodeIfPresent(Double.self, forKey: .windowOpacity)
                ?? defaults.windowOpacity,
            characterScale: try container.decodeIfPresent(Double.self, forKey: .characterScale)
                ?? defaults.characterScale,
            menuBarOnlyMode: try container.decodeIfPresent(Bool.self, forKey: .menuBarOnlyMode)
                ?? defaults.menuBarOnlyMode,
            adaptiveIdleFPS: try container.decodeIfPresent(Bool.self, forKey: .adaptiveIdleFPS)
                ?? defaults.adaptiveIdleFPS,
            isActivityMonitoringEnabled: try container.decodeIfPresent(Bool.self, forKey: .isActivityMonitoringEnabled)
                ?? defaults.isActivityMonitoringEnabled,
            allowsAutomaticMemoryProcessing: try container.decodeIfPresent(Bool.self, forKey: .allowsAutomaticMemoryProcessing)
                ?? defaults.allowsAutomaticMemoryProcessing,
            personalityPreset: try container.decodeIfPresent(PersonalityPreset.self, forKey: .personalityPreset)
                ?? defaults.personalityPreset,
            savedWindowOrigin: try container.decodeIfPresent(CodableWindowOrigin.self, forKey: .savedWindowOrigin)
        )
    }

    private enum CodingKeys: String, CodingKey {
        case isDesktopPresenceVisible
        case isAutonomousBehaviorEnabled
        case windowLevel
        case windowOpacity
        case characterScale
        case menuBarOnlyMode
        case adaptiveIdleFPS
        case isActivityMonitoringEnabled
        case allowsAutomaticMemoryProcessing
        case personalityPreset
        case savedWindowOrigin
    }
}
