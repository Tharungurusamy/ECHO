import AppKit
import CoreGraphics

/// Supported window level presets for ECHO's desktop presence.
public enum DesktopWindowLevel: String, Codable, Sendable, Equatable, CaseIterable {
    /// Floats above standard document windows without stealing focus.
    case floating
    /// Participates at normal application window ordering.
    case normal
    /// Sits just above the desktop wallpaper/icon layer when below-apps presence is preferred.
    case desktop

    public var nsWindowLevel: NSWindow.Level {
        switch self {
        case .floating:
            return .floating
        case .normal:
            return .normal
        case .desktop:
            return NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        }
    }
}

/// Initial placement strategy inside a display's visible frame.
public enum DesktopWindowPlacement: Sendable, Equatable {
    case bottomRight(margin: CGSize)
    case center
    case explicit(CGPoint)
}

/// Immutable configuration for creating and positioning ECHO's transparent desktop window.
public struct DesktopWindowConfiguration: Sendable, Equatable {
    public static let minOpacity: Double = 0.35
    public static let maxOpacity: Double = 1.0
    public static let minCharacterScale: Double = 0.65
    public static let maxCharacterScale: Double = 1.50

    public static func clampOpacity(_ value: Double) -> Double {
        guard value.isFinite else { return 1.0 }
        return min(max(value, minOpacity), maxOpacity)
    }

    public static func clampCharacterScale(_ value: Double) -> Double {
        guard value.isFinite else { return 1.0 }
        return min(max(value, minCharacterScale), maxCharacterScale)
    }

    public let size: CGSize
    public let placement: DesktopWindowPlacement
    public let windowLevel: DesktopWindowLevel
    public let ignoresMouseEvents: Bool
    public let joinsAllSpaces: Bool
    public let stationaryInExpose: Bool
    public let excludesFromWindowCycle: Bool
    public let windowOpacity: Double
    public let characterScale: Double

    /// Effective scaled desktop window dimensions in points.
    public var effectiveWindowSize: CGSize {
        CGSize(
            width: max(64, (size.width * characterScale).rounded()),
            height: max(64, (size.height * characterScale).rounded())
        )
    }

    public init(
        size: CGSize = CGSize(width: 240, height: 240),
        placement: DesktopWindowPlacement = .bottomRight(margin: CGSize(width: 32, height: 32)),
        windowLevel: DesktopWindowLevel = .floating,
        ignoresMouseEvents: Bool = true,
        joinsAllSpaces: Bool = true,
        stationaryInExpose: Bool = true,
        excludesFromWindowCycle: Bool = true,
        windowOpacity: Double = 1.0,
        characterScale: Double = 1.0
    ) {
        self.size = CGSize(
            width: max(64, size.width),
            height: max(64, size.height)
        )
        self.placement = placement
        self.windowLevel = windowLevel
        self.ignoresMouseEvents = ignoresMouseEvents
        self.joinsAllSpaces = joinsAllSpaces
        self.stationaryInExpose = stationaryInExpose
        self.excludesFromWindowCycle = excludesFromWindowCycle
        self.windowOpacity = Self.clampOpacity(windowOpacity)
        self.characterScale = Self.clampCharacterScale(characterScale)
    }

    public func with(
        windowLevel: DesktopWindowLevel? = nil,
        ignoresMouseEvents: Bool? = nil,
        windowOpacity: Double? = nil,
        characterScale: Double? = nil
    ) -> DesktopWindowConfiguration {
        DesktopWindowConfiguration(
            size: size,
            placement: placement,
            windowLevel: windowLevel ?? self.windowLevel,
            ignoresMouseEvents: ignoresMouseEvents ?? self.ignoresMouseEvents,
            joinsAllSpaces: joinsAllSpaces,
            stationaryInExpose: stationaryInExpose,
            excludesFromWindowCycle: excludesFromWindowCycle,
            windowOpacity: windowOpacity ?? self.windowOpacity,
            characterScale: characterScale ?? self.characterScale
        )
    }

    public var collectionBehavior: NSWindow.CollectionBehavior {
        var behavior: NSWindow.CollectionBehavior = []
        if joinsAllSpaces {
            behavior.insert(.canJoinAllSpaces)
        }
        if stationaryInExpose {
            behavior.insert(.stationary)
        }
        if excludesFromWindowCycle {
            behavior.insert(.ignoresCycle)
        }
        return behavior
    }
}
