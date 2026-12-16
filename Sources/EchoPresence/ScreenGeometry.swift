import AppKit
import CoreGraphics

/// Value representation of a macOS display for testable coordinate and bounds math.
public struct ScreenDescriptor: Sendable, Equatable {
    public let id: String
    public let frame: CGRect
    public let visibleFrame: CGRect
    public let backingScaleFactor: CGFloat
    public let isPrimary: Bool

    public init(
        id: String,
        frame: CGRect,
        visibleFrame: CGRect,
        backingScaleFactor: CGFloat = 2.0,
        isPrimary: Bool = false
    ) {
        self.id = id
        self.frame = frame
        self.visibleFrame = visibleFrame
        self.backingScaleFactor = max(1.0, backingScaleFactor)
        self.isPrimary = isPrimary
    }

    @MainActor
    public static func from(_ screen: NSScreen, isPrimary: Bool) -> ScreenDescriptor {
        let number = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.stringValue
        return ScreenDescriptor(
            id: number ?? screen.localizedName,
            frame: screen.frame,
            visibleFrame: screen.visibleFrame,
            backingScaleFactor: screen.backingScaleFactor,
            isPrimary: isPrimary
        )
    }

    @MainActor
    public static func currentScreens() -> [ScreenDescriptor] {
        let primaryScreen = NSScreen.screens.first
        return NSScreen.screens.map { screen in
            from(screen, isPrimary: screen === primaryScreen)
        }
    }
}

/// Pure screen-space geometry utilities using Cocoa bottom-left global coordinates.
public enum ScreenGeometry {
    /// Clamps a window origin so its full frame remains inside `visibleFrame` when possible.
    public static func clampOrigin(
        _ origin: CGPoint,
        windowSize: CGSize,
        within visibleFrame: CGRect
    ) -> CGPoint {
        guard !visibleFrame.isEmpty else {
            return origin
        }

        let maxX = max(visibleFrame.minX, visibleFrame.maxX - windowSize.width)
        let maxY = max(visibleFrame.minY, visibleFrame.maxY - windowSize.height)

        let clampedX = min(max(origin.x, visibleFrame.minX), maxX)
        let clampedY = min(max(origin.y, visibleFrame.minY), maxY)
        return CGPoint(x: clampedX, y: clampedY)
    }

    /// Computes a safe initial window origin inside the target screen's visible frame.
    public static func initialOrigin(
        for windowSize: CGSize,
        in screen: ScreenDescriptor,
        placement: DesktopWindowPlacement
    ) -> CGPoint {
        let visible = screen.visibleFrame
        let rawOrigin: CGPoint
        switch placement {
        case .bottomRight(let margin):
            rawOrigin = CGPoint(
                x: visible.maxX - windowSize.width - margin.width,
                y: visible.minY + margin.height
            )
        case .center:
            rawOrigin = CGPoint(
                x: visible.midX - (windowSize.width / 2.0),
                y: visible.midY - (windowSize.height / 2.0)
            )
        case .explicit(let point):
            rawOrigin = point
        }
        return clampOrigin(rawOrigin, windowSize: windowSize, within: visible)
    }

    /// Computes an anchored floating popover origin near `anchorFrame`, preferring above-centered,
    /// falling back to below, left, or right, and always clamping within `visibleFrame`.
    public static func anchoredPopoverOrigin(
        for popoverSize: CGSize,
        anchorFrame: CGRect,
        within visibleFrame: CGRect,
        spacing: CGFloat = 12.0
    ) -> CGPoint {
        let gap = spacing.isFinite ? max(0.0, spacing) : 12.0
        let centeredX = anchorFrame.midX - (popoverSize.width / 2.0)
        let centeredY = anchorFrame.midY - (popoverSize.height / 2.0)

        let candidates: [CGPoint] = [
            CGPoint(x: centeredX, y: anchorFrame.maxY + gap),
            CGPoint(x: centeredX, y: anchorFrame.minY - popoverSize.height - gap),
            CGPoint(x: anchorFrame.minX - popoverSize.width - gap, y: centeredY),
            CGPoint(x: anchorFrame.maxX + gap, y: centeredY),
        ]

        if !visibleFrame.isEmpty {
            for candidate in candidates {
                let candidateRect = CGRect(origin: candidate, size: popoverSize)
                if visibleFrame.contains(candidateRect) {
                    return candidate
                }
            }
            let maxX = max(visibleFrame.minX, visibleFrame.maxX - popoverSize.width)
            let clampedX = min(max(centeredX, visibleFrame.minX), maxX)
            let aboveAdjusted = CGPoint(x: clampedX, y: anchorFrame.maxY + gap)
            if visibleFrame.contains(CGRect(origin: aboveAdjusted, size: popoverSize)) {
                return aboveAdjusted
            }
            let belowAdjusted = CGPoint(x: clampedX, y: anchorFrame.minY - popoverSize.height - gap)
            if visibleFrame.contains(CGRect(origin: belowAdjusted, size: popoverSize)) {
                return belowAdjusted
            }
            let maxY = max(visibleFrame.minY, visibleFrame.maxY - popoverSize.height)
            let clampedY = min(max(centeredY, visibleFrame.minY), maxY)
            let leftAdjusted = CGPoint(x: anchorFrame.minX - popoverSize.width - gap, y: clampedY)
            if visibleFrame.contains(CGRect(origin: leftAdjusted, size: popoverSize)) {
                return leftAdjusted
            }
            let rightAdjusted = CGPoint(x: anchorFrame.maxX + gap, y: clampedY)
            if visibleFrame.contains(CGRect(origin: rightAdjusted, size: popoverSize)) {
                return rightAdjusted
            }
        }

        return clampOrigin(candidates[0], windowSize: popoverSize, within: visibleFrame)
    }

    /// Selects the primary display, falling back to the first available descriptor.
    public static func primaryScreen(from screens: [ScreenDescriptor]) -> ScreenDescriptor? {
        screens.first(where: \.isPrimary) ?? screens.first
    }

    /// Resolves the screen containing the given frame's center, or the nearest valid screen.
    public static func targetScreen(
        for frame: CGRect,
        from screens: [ScreenDescriptor]
    ) -> ScreenDescriptor? {
        guard !screens.isEmpty else {
            return nil
        }

        let center = CGPoint(x: frame.midX, y: frame.midY)
        if let containing = screens.first(where: { $0.frame.contains(center) }) {
            return containing
        }

        if let intersecting = screens.max(by: {
            area($0.frame.intersection(frame)) < area($1.frame.intersection(frame))
        }), !intersecting.frame.intersection(frame).isNull {
            return intersecting
        }

        return screens.min(by: {
            squaredDistance(from: center, to: $0.visibleFrame) < squaredDistance(from: center, to: $1.visibleFrame)
        })
    }

    private static func area(_ rect: CGRect) -> CGFloat {
        guard !rect.isNull && !rect.isEmpty else {
            return 0
        }
        return rect.width * rect.height
    }

    private static func squaredDistance(from point: CGPoint, to rect: CGRect) -> CGFloat {
        let dx = max(rect.minX - point.x, 0, point.x - rect.maxX)
        let dy = max(rect.minY - point.y, 0, point.y - rect.maxY)
        return (dx * dx) + (dy * dy)
    }
}
