import CoreGraphics
import Foundation

/// Reasons a movement request may fail validation or terminate abnormally.
public enum MovementFailureReason: String, Sendable, Equatable {
    case invalidDestination
    case noAvailableScreens
    case windowUnavailable
    case windowHidden
}

/// Lifecycle states of the desktop movement engine.
public enum MovementState: Sendable, Equatable {
    case idle
    case preparing
    case moving
    case decelerating
    case arrived
    case interrupted
    case cancelled
    case failed(MovementFailureReason)
}

/// Coarse horizontal orientation inferred from movement velocity.
public enum MovementDirection: String, Sendable, Equatable {
    case neutral
    case left
    case right
}

/// Terminal outcome passed to movement completion handlers.
public enum MovementOutcome: Sendable, Equatable {
    case arrived(finalOrigin: CGPoint)
    case interrupted(atOrigin: CGPoint)
    case cancelled(atOrigin: CGPoint)
    case failed(MovementFailureReason)
}

/// Controlled internal request to move ECHO's desktop window to a destination origin.
public struct MovementRequest: @unchecked Sendable {
    public let id: UUID
    public let destination: CGPoint
    public let preferredSpeed: CGFloat?
    public let clampToVisibleFrame: Bool?
    public let completion: (@MainActor (MovementOutcome) -> Void)?

    public init(
        id: UUID = UUID(),
        destination: CGPoint,
        preferredSpeed: CGFloat? = nil,
        clampToVisibleFrame: Bool? = nil,
        completion: (@MainActor (MovementOutcome) -> Void)? = nil
    ) {
        self.id = id
        self.destination = destination
        self.preferredSpeed = preferredSpeed
        self.clampToVisibleFrame = clampToVisibleFrame
        self.completion = completion
    }
}

/// Lightweight status events emitted by movement for decoupled consumers (such as animation).
public enum MovementEvent: Sendable, Equatable {
    case started(direction: MovementDirection, speed: CGFloat)
    case updated(velocity: CGVector, direction: MovementDirection)
    case ended(outcome: MovementOutcome)
}
