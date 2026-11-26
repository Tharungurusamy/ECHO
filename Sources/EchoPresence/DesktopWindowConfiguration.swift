import AppKit
import CoreGraphics

/// Supported window level presets for ECHO's desktop presence.
public enum DesktopWindowLevel: String, Sendable, Equatable {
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
    public let size: CGSize
    public let placement: DesktopWindowPlacement
    public let windowLevel: DesktopWindowLevel
    public let ignoresMouseEvents: Bool
    public let joinsAllSpaces: Bool
    public let stationaryInExpose: Bool
    public let excludesFromWindowCycle: Bool

    public init(
        size: CGSize = CGSize(width: 240, height: 240),
        placement: DesktopWindowPlacement = .bottomRight(margin: CGSize(width: 32, height: 32)),
        windowLevel: DesktopWindowLevel = .floating,
        ignoresMouseEvents: Bool = true,
        joinsAllSpaces: Bool = true,
        stationaryInExpose: Bool = true,
        excludesFromWindowCycle: Bool = true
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
