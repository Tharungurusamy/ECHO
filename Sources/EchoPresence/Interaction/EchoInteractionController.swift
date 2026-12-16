import AppKit
import CoreGraphics
import Foundation

/// Coordinates direct pointer interaction, manual dragging, tap reactions, and hover cursor gaze
/// cleanly with `DesktopWindowController` and `EchoMovementController`.
@MainActor
public final class EchoInteractionController {
    public let configuration: InteractionConfiguration
    public private(set) var state: InteractionState = .idle
    public private(set) var isHovering: Bool = false
    public private(set) var currentGazeOffset: CGPoint = .zero

    public var onInteractionEvent: ((InteractionEvent) -> Void)?

    private weak var windowController: DesktopWindowController?
    private weak var movementController: EchoMovementController?
    private let clock: () -> TimeInterval

    private var pressStartGlobal: CGPoint = .zero
    private var pressStartWindowOrigin: CGPoint = .zero
    private var accumulatedDelta: CGSize = .zero
    private var hasExceededDragThreshold: Bool = false
    private var lastTapTimestamp: TimeInterval?

    public init(
        windowController: DesktopWindowController? = nil,
        movementController: EchoMovementController? = nil,
        configuration: InteractionConfiguration = InteractionConfiguration(),
        clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    ) {
        self.windowController = windowController
        self.movementController = movementController
        self.configuration = configuration
        self.clock = clock
    }

    public func attach(
        windowController: DesktopWindowController,
        movementController: EchoMovementController?
    ) {
        self.windowController = windowController
        self.movementController = movementController
    }

    /// Processes a pointer event from the rendering surface and updates window/movement/animation signals.
    public func handle(_ event: PointerEvent) {
        switch event {
        case .hoverEntered:
            guard !isHovering else {
                return
            }
            isHovering = true
            if state == .idle {
                state = .hovering
            }
            onInteractionEvent?(.hoverChanged(isHovering: true))

        case .hoverExited:
            resetGazeIfNeeded()
            if state == .hovering || state == .tapReacting {
                state = .idle
            }
            if isHovering {
                isHovering = false
                onInteractionEvent?(.hoverChanged(isHovering: false))
            }

        case .cursorMoved(let inScenePoint, _):
            if !isHovering {
                isHovering = true
                onInteractionEvent?(.hoverChanged(isHovering: true))
            }
            if state == .idle {
                state = .hovering
            }
            guard configuration.isHoverGazeEnabled,
                  state != .dragging,
                  state != .pressed else {
                return
            }
            let normalized = normalizeSceneOffset(inScenePoint)
            currentGazeOffset = normalized
            onInteractionEvent?(.cursorGazeUpdated(normalizedOffset: normalized))

        case .mouseDown(let globalPoint):
            // Preempt any automated movement immediately so dragging never fights CADisplayLink.
            movementController?.cancel()
            pressStartGlobal = globalPoint
            pressStartWindowOrigin = windowController?.panel?.frame.origin ?? .zero
            accumulatedDelta = .zero
            hasExceededDragThreshold = false
            state = .pressed

        case .dragMoved(let globalPoint, let delta):
            guard configuration.isDraggingEnabled,
                  state == .pressed || state == .dragging else {
                return
            }
            movementController?.cancel()

            let dx: CGFloat
            let dy: CGFloat
            if globalPoint.x.isFinite && globalPoint.y.isFinite {
                dx = globalPoint.x - pressStartGlobal.x
                dy = globalPoint.y - pressStartGlobal.y
            } else {
                accumulatedDelta = CGSize(
                    width: accumulatedDelta.width + delta.width,
                    height: accumulatedDelta.height + delta.height
                )
                dx = accumulatedDelta.width
                dy = accumulatedDelta.height
            }

            if !hasExceededDragThreshold {
                let distance = hypot(dx, dy)
                guard distance >= configuration.dragThreshold else {
                    return
                }
                hasExceededDragThreshold = true
                state = .dragging
                resetGazeIfNeeded()
                onInteractionEvent?(.dragStarted)
            }

            let targetOrigin = CGPoint(
                x: pressStartWindowOrigin.x + dx,
                y: pressStartWindowOrigin.y + dy
            )
            windowController?.setPosition(targetOrigin, clampToVisibleFrame: true)

        case .mouseUp(_, let wasDragged):
            let didDrag = hasExceededDragThreshold || wasDragged || state == .dragging
            hasExceededDragThreshold = false
            accumulatedDelta = .zero

            if didDrag {
                state = isHovering ? .hovering : .idle
                onInteractionEvent?(.dragEnded)
                return
            }

            guard state == .pressed else {
                state = isHovering ? .hovering : .idle
                return
            }

            let now = clock()
            let cooldownElapsed = lastTapTimestamp.map { (now - $0) >= configuration.tapReactionCooldown } ?? true
            if configuration.isTapReactionEnabled && cooldownElapsed {
                lastTapTimestamp = now
                state = .tapReacting
                onInteractionEvent?(.tapTriggered)
            } else {
                state = isHovering ? .hovering : .idle
            }
        }
    }

    /// Transitions cleanly back from tap reaction once the expressive animation finishes.
    public func completeTapReaction() {
        guard state == .tapReacting else {
            return
        }
        state = isHovering ? .hovering : .idle
    }

    /// Resets transient interaction state when the window hides.
    public func handleVisibilityChanged(_ isVisible: Bool) {
        guard !isVisible else {
            return
        }
        resetInteractionState()
    }

    /// Cleans up interaction state on shutdown.
    public func shutdown() {
        resetInteractionState()
    }

    // MARK: - Private Helpers

    private func resetInteractionState() {
        let wasDragging = (state == .dragging)
        let wasHovering = isHovering
        hasExceededDragThreshold = false
        accumulatedDelta = .zero
        isHovering = false
        resetGazeIfNeeded()
        state = .idle
        if wasHovering {
            onInteractionEvent?(.hoverChanged(isHovering: false))
        }
        if wasDragging {
            onInteractionEvent?(.dragEnded)
        }
    }

    private func resetGazeIfNeeded() {
        guard currentGazeOffset != .zero else {
            return
        }
        currentGazeOffset = .zero
        onInteractionEvent?(.cursorGazeUpdated(normalizedOffset: .zero))
    }

    private func normalizeSceneOffset(_ inScenePoint: CGPoint) -> CGPoint {
        let halfSpan = max(40.0, (windowController?.configuration.size.width ?? 240.0) * 0.45)
        let cap = configuration.gazeMaxNormalizedOffset
        let nx = min(max(inScenePoint.x / halfSpan, -cap), cap)
        let ny = min(max(inScenePoint.y / halfSpan, -cap), cap)
        return CGPoint(x: nx, y: ny)
    }
}
