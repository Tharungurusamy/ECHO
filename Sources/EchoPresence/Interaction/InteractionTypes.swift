import CoreGraphics
import Foundation

/// Bounded configuration for direct pointer interaction, dragging, and cursor gaze.
public struct InteractionConfiguration: Sendable, Equatable {
    public let dragThreshold: CGFloat
    public let tapReactionCooldown: TimeInterval
    public let gazeMaxNormalizedOffset: CGFloat
    public let isHoverGazeEnabled: Bool
    public let isDraggingEnabled: Bool
    public let isTapReactionEnabled: Bool

    public init(
        dragThreshold: CGFloat = 4.0,
        tapReactionCooldown: TimeInterval = 0.45,
        gazeMaxNormalizedOffset: CGFloat = 1.0,
        isHoverGazeEnabled: Bool = true,
        isDraggingEnabled: Bool = true,
        isTapReactionEnabled: Bool = true
    ) {
        self.dragThreshold = min(max(1.0, dragThreshold), 20.0)
        self.tapReactionCooldown = min(max(0.0, tapReactionCooldown), 5.0)
        self.gazeMaxNormalizedOffset = min(max(0.1, gazeMaxNormalizedOffset), 1.0)
        self.isHoverGazeEnabled = isHoverGazeEnabled
        self.isDraggingEnabled = isDraggingEnabled
        self.isTapReactionEnabled = isTapReactionEnabled
    }
}

/// Discrete interaction states for ECHO's pointer state machine.
public enum InteractionState: String, Sendable, Equatable {
    case idle
    case hovering
    case pressed
    case dragging
    case tapReacting
}

/// Normalized pointer input events delivered by `SpriteKitRenderView`.
public enum PointerEvent: Sendable, Equatable {
    case hoverEntered
    case hoverExited
    case cursorMoved(inScenePoint: CGPoint, globalPoint: CGPoint)
    case mouseDown(globalPoint: CGPoint)
    case dragMoved(globalPoint: CGPoint, delta: CGSize)
    case mouseUp(globalPoint: CGPoint, wasDragged: Bool)
}

/// Decoupled interaction signals emitted for animation or observation consumers.
public enum InteractionEvent: Sendable, Equatable {
    case hoverChanged(isHovering: Bool)
    case cursorGazeUpdated(normalizedOffset: CGPoint)
    case dragStarted
    case dragEnded
    case tapTriggered
}
