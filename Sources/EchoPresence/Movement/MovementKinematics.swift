import CoreGraphics
import Foundation

/// Pure, time-based velocity-profile kinematics solver operating in Cocoa screen coordinates.
public enum MovementKinematics {
    public struct StepResult: Sendable, Equatable {
        public let origin: CGPoint
        public let velocity: CGVector
        public let state: MovementState
        public let direction: MovementDirection
        public let didArrive: Bool

        public init(
            origin: CGPoint,
            velocity: CGVector,
            state: MovementState,
            direction: MovementDirection,
            didArrive: Bool
        ) {
            self.origin = origin
            self.velocity = velocity
            self.state = state
            self.direction = direction
            self.didArrive = didArrive
        }
    }

    /// Advances position and velocity across `dt` seconds with smooth acceleration and deceleration.
    public static func step(
        currentOrigin: CGPoint,
        currentVelocity: CGVector,
        targetOrigin: CGPoint,
        dt: TimeInterval,
        speedLimit: CGFloat,
        configuration: MovementConfiguration,
        previousDirection: MovementDirection
    ) -> StepResult {
        let clampedDT = min(max(0.0, CGFloat(dt)), 0.1)
        let dx = targetOrigin.x - currentOrigin.x
        let dy = targetOrigin.y - currentOrigin.y
        let distance = hypot(dx, dy)

        if distance <= configuration.arrivalTolerance {
            return StepResult(
                origin: targetOrigin,
                velocity: .zero,
                state: .arrived,
                direction: previousDirection,
                didArrive: true
            )
        }

        guard clampedDT > 0 else {
            return StepResult(
                origin: currentOrigin,
                velocity: currentVelocity,
                state: .moving,
                direction: previousDirection,
                didArrive: false
            )
        }

        let unitX = dx / distance
        let unitY = dy / distance

        // Project current velocity onto path direction so redirects carry momentum smoothly.
        let currentForwardSpeed = max(0.0, (currentVelocity.dx * unitX) + (currentVelocity.dy * unitY))

        // Braking envelope: maximum speed from which we can decelerate cleanly within remaining distance.
        let maxBrakingSpeed = sqrt(2.0 * configuration.deceleration * distance)
        let desiredCruiseSpeed = min(speedLimit, maxBrakingSpeed)

        let nextSpeed: CGFloat
        let nextState: MovementState
        let minApproachSpeed = max(configuration.stopSpeedTolerance * 2.0, 12.0)
        if currentForwardSpeed > maxBrakingSpeed {
            let decelerated = currentForwardSpeed - (configuration.deceleration * clampedDT)
            nextSpeed = max(min(minApproachSpeed, distance / clampedDT), decelerated)
            nextState = .decelerating
        } else if desiredCruiseSpeed < speedLimit && distance <= (speedLimit * speedLimit) / (2.0 * configuration.deceleration) {
            // Inside deceleration envelope: smoothly taper toward stop without stalling short of tolerance.
            let candidate = min(desiredCruiseSpeed, currentForwardSpeed + (configuration.acceleration * clampedDT))
            nextSpeed = max(min(minApproachSpeed, distance / clampedDT), candidate)
            nextState = .decelerating
        } else {
            nextSpeed = min(desiredCruiseSpeed, currentForwardSpeed + (configuration.acceleration * clampedDT))
            nextState = .moving
        }

        let stepDistance = nextSpeed * clampedDT
        if stepDistance >= distance {
            return StepResult(
                origin: targetOrigin,
                velocity: .zero,
                state: .arrived,
                direction: resolveDirection(
                    velocityX: unitX * nextSpeed,
                    previous: previousDirection,
                    threshold: configuration.horizontalFacingThreshold
                ),
                didArrive: true
            )
        }

        let nextVelocity = CGVector(dx: unitX * nextSpeed, dy: unitY * nextSpeed)
        let nextOrigin = CGPoint(
            x: currentOrigin.x + (unitX * stepDistance),
            y: currentOrigin.y + (unitY * stepDistance)
        )
        let nextDirection = resolveDirection(
            velocityX: nextVelocity.dx,
            previous: previousDirection,
            threshold: configuration.horizontalFacingThreshold
        )

        return StepResult(
            origin: nextOrigin,
            velocity: nextVelocity,
            state: nextState,
            direction: nextDirection,
            didArrive: false
        )
    }

    public static func resolveDirection(
        velocityX: CGFloat,
        previous: MovementDirection,
        threshold: CGFloat
    ) -> MovementDirection {
        if velocityX <= -threshold {
            return .left
        }
        if velocityX >= threshold {
            return .right
        }
        return previous
    }
}
