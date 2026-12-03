import CoreGraphics
import Foundation

/// Centralized, bounded parameters for ECHO's idle, breathing, blinking, and micro-movement animations.
public struct AnimationConfiguration: Sendable, Equatable {
    public let isEnabled: Bool

    // Breathing
    public let breathingCycleDuration: TimeInterval
    public let breathingTorsoScaleX: CGFloat
    public let breathingTorsoScaleY: CGFloat
    public let breathingBodyLift: CGFloat
    public let breathingArmSwingRadians: CGFloat
    public let breathingShadowScale: CGFloat

    // Natural blinking
    public let blinkMinInterval: TimeInterval
    public let blinkMaxInterval: TimeInterval
    public let blinkDuration: TimeInterval
    public let doubleBlinkProbability: Double

    // Head micro-movement
    public let headMicroMinInterval: TimeInterval
    public let headMicroMaxInterval: TimeInterval
    public let headMaxTiltRadians: CGFloat
    public let headMaxOffset: CGPoint
    public let headMoveDuration: TimeInterval
    public let headHoldDuration: TimeInterval

    // Body micro-shift
    public let bodyShiftMinInterval: TimeInterval
    public let bodyShiftMaxInterval: TimeInterval
    public let bodyMaxSwayRadians: CGFloat
    public let bodyMaxShiftX: CGFloat
    public let bodyShiftDuration: TimeInterval
    public let bodyShiftHoldDuration: TimeInterval

    // Transitions & Reactive Expressions
    public let transitionToNeutralDuration: TimeInterval
    public let greetDuration: TimeInterval
    public let listenTransitionDuration: TimeInterval
    public let thinkTransitionDuration: TimeInterval
    public let talkIntensityDeadband: CGFloat
    public let talkMinUpdateInterval: TimeInterval
    public let talkTweenDuration: TimeInterval

    public init(
        isEnabled: Bool = true,
        breathingCycleDuration: TimeInterval = 3.8,
        breathingTorsoScaleX: CGFloat = 1.018,
        breathingTorsoScaleY: CGFloat = 1.028,
        breathingBodyLift: CGFloat = 2.2,
        breathingArmSwingRadians: CGFloat = 0.022,
        breathingShadowScale: CGFloat = 0.96,
        blinkMinInterval: TimeInterval = 2.8,
        blinkMaxInterval: TimeInterval = 6.2,
        blinkDuration: TimeInterval = 0.16,
        doubleBlinkProbability: Double = 0.16,
        headMicroMinInterval: TimeInterval = 4.2,
        headMicroMaxInterval: TimeInterval = 9.5,
        headMaxTiltRadians: CGFloat = 0.075,
        headMaxOffset: CGPoint = CGPoint(x: 1.5, y: 1.0),
        headMoveDuration: TimeInterval = 0.85,
        headHoldDuration: TimeInterval = 1.15,
        bodyShiftMinInterval: TimeInterval = 6.5,
        bodyShiftMaxInterval: TimeInterval = 14.0,
        bodyMaxSwayRadians: CGFloat = 0.025,
        bodyMaxShiftX: CGFloat = 2.0,
        bodyShiftDuration: TimeInterval = 1.1,
        bodyShiftHoldDuration: TimeInterval = 1.4,
        transitionToNeutralDuration: TimeInterval = 0.35,
        greetDuration: TimeInterval = 1.04,
        listenTransitionDuration: TimeInterval = 0.26,
        thinkTransitionDuration: TimeInterval = 0.30,
        talkIntensityDeadband: CGFloat = 0.04,
        talkMinUpdateInterval: TimeInterval = 0.055,
        talkTweenDuration: TimeInterval = 0.065
    ) {
        self.isEnabled = isEnabled
        self.breathingCycleDuration = min(max(1.5, breathingCycleDuration), 10.0)
        self.breathingTorsoScaleX = min(max(1.0, breathingTorsoScaleX), 1.08)
        self.breathingTorsoScaleY = min(max(1.0, breathingTorsoScaleY), 1.08)
        self.breathingBodyLift = min(max(0.0, breathingBodyLift), 8.0)
        self.breathingArmSwingRadians = min(max(0.0, breathingArmSwingRadians), 0.10)
        self.breathingShadowScale = min(max(0.80, breathingShadowScale), 1.0)

        let clampedBlinkMin = min(max(0.8, blinkMinInterval), 15.0)
        self.blinkMinInterval = clampedBlinkMin
        self.blinkMaxInterval = max(clampedBlinkMin, min(blinkMaxInterval, 20.0))
        self.blinkDuration = min(max(0.08, blinkDuration), 0.5)
        self.doubleBlinkProbability = min(max(0.0, doubleBlinkProbability), 0.5)

        let clampedHeadMin = min(max(1.5, headMicroMinInterval), 20.0)
        self.headMicroMinInterval = clampedHeadMin
        self.headMicroMaxInterval = max(clampedHeadMin, min(headMicroMaxInterval, 30.0))
        self.headMaxTiltRadians = min(max(0.0, headMaxTiltRadians), 0.25)
        self.headMaxOffset = CGPoint(
            x: min(max(0.0, headMaxOffset.x), 6.0),
            y: min(max(0.0, headMaxOffset.y), 6.0)
        )
        self.headMoveDuration = min(max(0.25, headMoveDuration), 3.0)
        self.headHoldDuration = min(max(0.2, headHoldDuration), 4.0)

        let clampedShiftMin = min(max(2.0, bodyShiftMinInterval), 30.0)
        self.bodyShiftMinInterval = clampedShiftMin
        self.bodyShiftMaxInterval = max(clampedShiftMin, min(bodyShiftMaxInterval, 45.0))
        self.bodyMaxSwayRadians = min(max(0.0, bodyMaxSwayRadians), 0.12)
        self.bodyMaxShiftX = min(max(0.0, bodyMaxShiftX), 8.0)
        self.bodyShiftDuration = min(max(0.3, bodyShiftDuration), 3.5)
        self.bodyShiftHoldDuration = min(max(0.2, bodyShiftHoldDuration), 5.0)

        self.transitionToNeutralDuration = min(max(0.05, transitionToNeutralDuration), 2.0)
        self.greetDuration = min(max(0.85, greetDuration), 1.35)
        self.listenTransitionDuration = min(max(0.10, listenTransitionDuration), 0.80)
        self.thinkTransitionDuration = min(max(0.10, thinkTransitionDuration), 0.80)
        self.talkIntensityDeadband = min(max(0.005, talkIntensityDeadband.isFinite ? talkIntensityDeadband : 0.04), 0.25)
        self.talkMinUpdateInterval = min(max(0.01, talkMinUpdateInterval.isFinite ? talkMinUpdateInterval : 0.055), 0.25)
        self.talkTweenDuration = min(max(0.02, talkTweenDuration.isFinite ? talkTweenDuration : 0.065), 0.25)
    }
}
