import CoreGraphics
import Foundation

/// Centralized, bounded configuration for ECHO's desktop movement engine.
public struct MovementConfiguration: Sendable, Equatable {
    public let baseSpeed: CGFloat
    public let maxSpeed: CGFloat
    public let acceleration: CGFloat
    public let deceleration: CGFloat
    public let arrivalTolerance: CGFloat
    public let stopSpeedTolerance: CGFloat
    public let horizontalFacingThreshold: CGFloat
    public let clampTargetsToVisibleFrame: Bool
    public let orientationResetsToNeutralOnStop: Bool

    public init(
        baseSpeed: CGFloat = 150.0,
        maxSpeed: CGFloat = 320.0,
        acceleration: CGFloat = 480.0,
        deceleration: CGFloat = 640.0,
        arrivalTolerance: CGFloat = 1.5,
        stopSpeedTolerance: CGFloat = 4.0,
        horizontalFacingThreshold: CGFloat = 12.0,
        clampTargetsToVisibleFrame: Bool = true,
        orientationResetsToNeutralOnStop: Bool = true
    ) {
        let clampedBase = min(max(20.0, baseSpeed), 800.0)
        self.baseSpeed = clampedBase
        self.maxSpeed = min(max(clampedBase, maxSpeed), 1200.0)
        self.acceleration = min(max(50.0, acceleration), 3000.0)
        self.deceleration = min(max(50.0, deceleration), 4000.0)
        self.arrivalTolerance = min(max(0.5, arrivalTolerance), 10.0)
        self.stopSpeedTolerance = min(max(0.5, stopSpeedTolerance), 30.0)
        self.horizontalFacingThreshold = min(max(1.0, horizontalFacingThreshold), 80.0)
        self.clampTargetsToVisibleFrame = clampTargetsToVisibleFrame
        self.orientationResetsToNeutralOnStop = orientationResetsToNeutralOnStop
    }
}
