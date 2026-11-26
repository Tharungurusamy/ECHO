import CoreGraphics
import SpriteKit

/// Builds reusable, smoothly eased SpriteKit actions operating on ECHO's modular character rig.
@MainActor
public enum CharacterAnimationActions {
    public enum ActionKey {
        public static let breathingBodyLift = "echo.anim.breathing.body_lift"
        public static let breathingTorso = "echo.anim.breathing.torso"
        public static let breathingCore = "echo.anim.breathing.core"
        public static let breathingLeftArm = "echo.anim.breathing.left_arm"
        public static let breathingRightArm = "echo.anim.breathing.right_arm"
        public static let breathingShadow = "echo.anim.breathing.shadow"

        public static let blinkLeftEye = "echo.anim.blink.left_eye"
        public static let blinkRightEye = "echo.anim.blink.right_eye"
        public static let blinkSchedule = "echo.anim.schedule.blink"

        public static let headMicroMove = "echo.anim.head.micro_move"
        public static let headMicroSchedule = "echo.anim.schedule.head_micro"

        public static let bodyMicroShift = "echo.anim.body.micro_shift"
        public static let bodyMicroSchedule = "echo.anim.schedule.body_shift"

        public static let locomotionLeftLeg = "echo.anim.locomotion.left_leg"
        public static let locomotionRightLeg = "echo.anim.locomotion.right_leg"
        public static let locomotionLeftArm = "echo.anim.locomotion.left_arm"
        public static let locomotionRightArm = "echo.anim.locomotion.right_arm"
        public static let locomotionOrientation = "echo.anim.locomotion.orientation"

        public static let interactionGazeHead = "echo.anim.interaction.gaze_head"
        public static let interactionGazeLeftEye = "echo.anim.interaction.gaze_left_eye"
        public static let interactionGazeRightEye = "echo.anim.interaction.gaze_right_eye"
        public static let interactionPickedUp = "echo.anim.interaction.picked_up"
        public static let interactionTapReact = "echo.anim.interaction.tap_react"

        public static let resetNeutral = "echo.anim.reset_neutral"
    }

    /// Starts coordinated breathing across torso, body lift, subtle shoulder/arm relax, and shadow.
    public static func startBreathing(
        on character: EchoCharacterNode,
        configuration: AnimationConfiguration
    ) {
        let halfCycle = configuration.breathingCycleDuration / 2.0
        let baseBodyY: CGFloat = -12.0

        // Body lift (vertical Y only so bodyMicroShift X/rotation never conflicts)
        let liftUp = SKAction.moveTo(y: baseBodyY + configuration.breathingBodyLift, duration: halfCycle)
        liftUp.timingMode = .easeInEaseOut
        let liftDown = SKAction.moveTo(y: baseBodyY, duration: halfCycle)
        liftDown.timingMode = .easeInEaseOut
        character.bodyRoot.run(.repeatForever(.sequence([liftUp, liftDown])), withKey: ActionKey.breathingBodyLift)

        // Torso subtle expansion (shell only so head & limbs remain undistorted)
        let inhaleScale = SKAction.scaleX(
            to: configuration.breathingTorsoScaleX,
            y: configuration.breathingTorsoScaleY,
            duration: halfCycle
        )
        inhaleScale.timingMode = .easeInEaseOut
        let exhaleScale = SKAction.scaleX(to: 1.0, y: 1.0, duration: halfCycle)
        exhaleScale.timingMode = .easeInEaseOut
        character.torso.shell.run(.repeatForever(.sequence([inhaleScale, exhaleScale])), withKey: ActionKey.breathingTorso)

        // Subtle chest core pulse
        let coreBright = SKAction.fadeAlpha(to: 0.96, duration: halfCycle)
        coreBright.timingMode = .easeInEaseOut
        let coreCalm = SKAction.fadeAlpha(to: 0.72, duration: halfCycle)
        coreCalm.timingMode = .easeInEaseOut
        character.torso.chestCore.run(.repeatForever(.sequence([coreBright, coreCalm])), withKey: ActionKey.breathingCore)

        // Subtle arm relax synced to breath
        let leftOut = SKAction.rotate(toAngle: -configuration.breathingArmSwingRadians, duration: halfCycle, shortestUnitArc: true)
        leftOut.timingMode = .easeInEaseOut
        let leftIn = SKAction.rotate(toAngle: 0, duration: halfCycle, shortestUnitArc: true)
        leftIn.timingMode = .easeInEaseOut
        character.leftArmPivot.run(.repeatForever(.sequence([leftOut, leftIn])), withKey: ActionKey.breathingLeftArm)

        let rightOut = SKAction.rotate(toAngle: configuration.breathingArmSwingRadians, duration: halfCycle, shortestUnitArc: true)
        rightOut.timingMode = .easeInEaseOut
        let rightIn = SKAction.rotate(toAngle: 0, duration: halfCycle, shortestUnitArc: true)
        rightIn.timingMode = .easeInEaseOut
        character.rightArmPivot.run(.repeatForever(.sequence([rightOut, rightIn])), withKey: ActionKey.breathingRightArm)

        // Ground shadow contracts slightly as body rises
        let shadowIn = SKAction.scale(to: configuration.breathingShadowScale, duration: halfCycle)
        shadowIn.timingMode = .easeInEaseOut
        let shadowOut = SKAction.scale(to: 1.0, duration: halfCycle)
        shadowOut.timingMode = .easeInEaseOut
        character.shadow.ellipse.run(.repeatForever(.sequence([shadowIn, shadowOut])), withKey: ActionKey.breathingShadow)
    }

    public static func stopBreathing(on character: EchoCharacterNode) {
        character.bodyRoot.removeAction(forKey: ActionKey.breathingBodyLift)
        character.torso.shell.removeAction(forKey: ActionKey.breathingTorso)
        character.torso.chestCore.removeAction(forKey: ActionKey.breathingCore)
        character.leftArmPivot.removeAction(forKey: ActionKey.breathingLeftArm)
        character.rightArmPivot.removeAction(forKey: ActionKey.breathingRightArm)
        character.shadow.ellipse.removeAction(forKey: ActionKey.breathingShadow)
    }

    /// Runs a natural single or double blink on the face eyes channel and invokes completion.
    public static func runBlink(
        on character: EchoCharacterNode,
        configuration: AnimationConfiguration,
        isDoubleBlink: Bool,
        completion: @escaping @MainActor () -> Void
    ) {
        let singleBlink = makeSingleBlinkAction(duration: configuration.blinkDuration)
        let sequence: SKAction
        if isDoubleBlink {
            sequence = .sequence([singleBlink, .wait(forDuration: 0.12), singleBlink])
        } else {
            sequence = singleBlink
        }

        character.face.leftEye.run(sequence, withKey: ActionKey.blinkLeftEye)
        character.face.rightEye.run(
            .sequence([sequence, .run { Task { @MainActor in completion() } }]),
            withKey: ActionKey.blinkRightEye
        )
    }

    private static func makeSingleBlinkAction(duration: TimeInterval) -> SKAction {
        let closeDuration = duration * 0.42
        let holdDuration = duration * 0.12
        let openDuration = duration * 0.46

        let close = SKAction.scaleY(to: 0.08, duration: closeDuration)
        close.timingMode = .easeIn
        let hold = SKAction.wait(forDuration: holdDuration)
        let open = SKAction.scaleY(to: 1.0, duration: openDuration)
        open.timingMode = .easeOut
        return .sequence([close, hold, open])
    }

    /// Runs a subtle head tilt + micro-offset around the neck pivot and smoothly returns to neutral.
    public static func runHeadMicroMove(
        on character: EchoCharacterNode,
        configuration: AnimationConfiguration,
        tiltRadians: CGFloat,
        offset: CGPoint,
        completion: @escaping @MainActor () -> Void
    ) {
        let neutralPos = CGPoint(x: 0, y: character.configuration.neckOffsetY)
        let targetPos = CGPoint(x: neutralPos.x + offset.x, y: neutralPos.y + offset.y)

        let moveOut = SKAction.group([
            .rotate(toAngle: tiltRadians, duration: configuration.headMoveDuration, shortestUnitArc: true),
            .move(to: targetPos, duration: configuration.headMoveDuration)
        ])
        moveOut.timingMode = .easeInEaseOut

        let hold = SKAction.wait(forDuration: configuration.headHoldDuration)

        let moveBack = SKAction.group([
            .rotate(toAngle: 0, duration: configuration.headMoveDuration, shortestUnitArc: true),
            .move(to: neutralPos, duration: configuration.headMoveDuration)
        ])
        moveBack.timingMode = .easeInEaseOut

        let sequence = SKAction.sequence([
            moveOut,
            hold,
            moveBack,
            .run { Task { @MainActor in completion() } }
        ])
        character.headPivot.run(sequence, withKey: ActionKey.headMicroMove)
    }

    /// Runs a gentle horizontal weight shift + subtle body sway without touching breathing's vertical Y axis.
    public static func runBodyMicroShift(
        on character: EchoCharacterNode,
        configuration: AnimationConfiguration,
        shiftX: CGFloat,
        swayRadians: CGFloat,
        completion: @escaping @MainActor () -> Void
    ) {
        let shiftOut = SKAction.group([
            .moveTo(x: shiftX, duration: configuration.bodyShiftDuration),
            .rotate(toAngle: swayRadians, duration: configuration.bodyShiftDuration, shortestUnitArc: true)
        ])
        shiftOut.timingMode = .easeInEaseOut

        let hold = SKAction.wait(forDuration: configuration.bodyShiftHoldDuration)

        let shiftBack = SKAction.group([
            .moveTo(x: 0, duration: configuration.bodyShiftDuration),
            .rotate(toAngle: 0, duration: configuration.bodyShiftDuration, shortestUnitArc: true)
        ])
        shiftBack.timingMode = .easeInEaseOut

        let sequence = SKAction.sequence([
            shiftOut,
            hold,
            shiftBack,
            .run { Task { @MainActor in completion() } }
        ])
        character.bodyRoot.run(sequence, withKey: ActionKey.bodyMicroShift)
    }

    /// Runs a restrained rhythmic locomotion swing on legs & arms while preserving breathing/blinking.
    public static func startLocomotion(on character: EchoCharacterNode, speed: CGFloat) {
        let cadence = max(0.20, min(0.38, 52.0 / max(80.0, speed)))
        let legAngle: CGFloat = 0.24
        let armAngle: CGFloat = 0.18

        let leftLegForward = SKAction.rotate(toAngle: legAngle, duration: cadence, shortestUnitArc: true)
        leftLegForward.timingMode = .easeInEaseOut
        let leftLegBack = SKAction.rotate(toAngle: -legAngle, duration: cadence, shortestUnitArc: true)
        leftLegBack.timingMode = .easeInEaseOut
        character.leftLegPivot.run(.repeatForever(.sequence([leftLegForward, leftLegBack])), withKey: ActionKey.locomotionLeftLeg)

        let rightLegBack = SKAction.rotate(toAngle: -legAngle, duration: cadence, shortestUnitArc: true)
        rightLegBack.timingMode = .easeInEaseOut
        let rightLegForward = SKAction.rotate(toAngle: legAngle, duration: cadence, shortestUnitArc: true)
        rightLegForward.timingMode = .easeInEaseOut
        character.rightLegPivot.run(.repeatForever(.sequence([rightLegBack, rightLegForward])), withKey: ActionKey.locomotionRightLeg)

        let leftArmBack = SKAction.rotate(toAngle: -armAngle, duration: cadence, shortestUnitArc: true)
        leftArmBack.timingMode = .easeInEaseOut
        let leftArmForward = SKAction.rotate(toAngle: armAngle, duration: cadence, shortestUnitArc: true)
        leftArmForward.timingMode = .easeInEaseOut
        character.leftArmPivot.run(.repeatForever(.sequence([leftArmBack, leftArmForward])), withKey: ActionKey.locomotionLeftArm)

        let rightArmForward = SKAction.rotate(toAngle: armAngle, duration: cadence, shortestUnitArc: true)
        rightArmForward.timingMode = .easeInEaseOut
        let rightArmBack = SKAction.rotate(toAngle: -armAngle, duration: cadence, shortestUnitArc: true)
        rightArmBack.timingMode = .easeInEaseOut
        character.rightArmPivot.run(.repeatForever(.sequence([rightArmForward, rightArmBack])), withKey: ActionKey.locomotionRightArm)
    }

    /// Stops locomotion limb swings and eases legs/arms smoothly back to neutral.
    public static func stopLocomotion(on character: EchoCharacterNode, transitionDuration: TimeInterval = 0.18) {
        character.leftLegPivot.removeAction(forKey: ActionKey.locomotionLeftLeg)
        character.rightLegPivot.removeAction(forKey: ActionKey.locomotionRightLeg)
        character.leftArmPivot.removeAction(forKey: ActionKey.locomotionLeftArm)
        character.rightArmPivot.removeAction(forKey: ActionKey.locomotionRightArm)

        let reset = SKAction.rotate(toAngle: 0, duration: transitionDuration, shortestUnitArc: true)
        reset.timingMode = .easeOut
        character.leftLegPivot.run(reset, withKey: ActionKey.locomotionLeftLeg)
        character.rightLegPivot.run(reset, withKey: ActionKey.locomotionRightLeg)
        character.leftArmPivot.run(reset, withKey: ActionKey.locomotionLeftArm)
        character.rightArmPivot.run(reset, withKey: ActionKey.locomotionRightArm)
    }

    /// Smoothly orients the character horizontally for left/right movement without altering root fit scale.
    public static func setFacingDirection(_ direction: MovementDirection, on character: EchoCharacterNode) {
        let targetXScale: CGFloat = (direction == .left) ? -1.0 : 1.0
        let action = SKAction.scaleX(to: targetXScale, duration: 0.14)
        action.timingMode = .easeInEaseOut
        character.bodyRoot.run(action, withKey: ActionKey.locomotionOrientation)
    }

    /// Subtle head tilt and eye tracking toward a normalized `[-1, +1]` cursor offset.
    public static func applyCursorGaze(
        normalizedOffset: CGPoint,
        on character: EchoCharacterNode,
        duration: TimeInterval = 0.14
    ) {
        let clampedX = min(max(normalizedOffset.x, -1.0), 1.0)
        let clampedY = min(max(normalizedOffset.y, -1.0), 1.0)

        let targetTilt = -clampedX * 0.13
        let headAction = SKAction.rotate(toAngle: targetTilt, duration: duration, shortestUnitArc: true)
        headAction.timingMode = .easeOut
        character.headPivot.run(headAction, withKey: ActionKey.interactionGazeHead)

        let eyeOffsetX = clampedX * 3.2
        let eyeOffsetY = clampedY * 2.2
        let halfSpacing = character.configuration.eyeSpacing / 2.0
        let baseEyeY = character.configuration.eyeVerticalOffset

        let leftMove = SKAction.move(
            to: CGPoint(x: -halfSpacing + eyeOffsetX, y: baseEyeY + eyeOffsetY),
            duration: duration
        )
        leftMove.timingMode = .easeOut
        character.face.leftEye.run(leftMove, withKey: ActionKey.interactionGazeLeftEye)

        let rightMove = SKAction.move(
            to: CGPoint(x: halfSpacing + eyeOffsetX, y: baseEyeY + eyeOffsetY),
            duration: duration
        )
        rightMove.timingMode = .easeOut
        character.face.rightEye.run(rightMove, withKey: ActionKey.interactionGazeRightEye)
    }

    /// Expressive picked-up pose while ECHO is being manually dragged across the desktop.
    public static func startPickedUp(on character: EchoCharacterNode) {
        let lift = SKAction.group([
            .moveTo(y: -7.0, duration: 0.14),
            .rotate(toAngle: 0, duration: 0.14, shortestUnitArc: true)
        ])
        lift.timingMode = .easeOut
        character.bodyRoot.run(lift, withKey: ActionKey.interactionPickedUp)

        let leftArmUp = SKAction.rotate(toAngle: -0.45, duration: 0.14, shortestUnitArc: true)
        leftArmUp.timingMode = .easeOut
        character.leftArmPivot.run(leftArmUp, withKey: ActionKey.interactionPickedUp)

        let rightArmUp = SKAction.rotate(toAngle: 0.45, duration: 0.14, shortestUnitArc: true)
        rightArmUp.timingMode = .easeOut
        character.rightArmPivot.run(rightArmUp, withKey: ActionKey.interactionPickedUp)

        let leftLegDangle = SKAction.rotate(toAngle: 0.16, duration: 0.18, shortestUnitArc: true)
        leftLegDangle.timingMode = .easeOut
        character.leftLegPivot.run(leftLegDangle, withKey: ActionKey.interactionPickedUp)

        let rightLegDangle = SKAction.rotate(toAngle: -0.16, duration: 0.18, shortestUnitArc: true)
        rightLegDangle.timingMode = .easeOut
        character.rightLegPivot.run(rightLegDangle, withKey: ActionKey.interactionPickedUp)

        let shadowShrink = SKAction.scale(to: 0.78, duration: 0.14)
        shadowShrink.timingMode = .easeOut
        character.shadow.ellipse.run(shadowShrink, withKey: ActionKey.interactionPickedUp)
    }

    public static func stopPickedUp(on character: EchoCharacterNode, duration: TimeInterval = 0.18) {
        character.bodyRoot.removeAction(forKey: ActionKey.interactionPickedUp)
        character.leftArmPivot.removeAction(forKey: ActionKey.interactionPickedUp)
        character.rightArmPivot.removeAction(forKey: ActionKey.interactionPickedUp)
        character.leftLegPivot.removeAction(forKey: ActionKey.interactionPickedUp)
        character.rightLegPivot.removeAction(forKey: ActionKey.interactionPickedUp)
        character.shadow.ellipse.removeAction(forKey: ActionKey.interactionPickedUp)

        resetToNeutral(on: character, duration: duration)
    }

    /// Brief cheerful hop and arm wave triggered on user click/tap with bounded reaction intensity.
    public static func runTapReaction(
        on character: EchoCharacterNode,
        intensity: CGFloat = 1.0,
        completion: @escaping @MainActor () -> Void
    ) {
        let clampedIntensity = min(max(intensity.isFinite ? intensity : 1.0, 0.70), 1.30)
        let baseBodyY: CGFloat = -12.0
        let hopUp = SKAction.moveTo(y: baseBodyY + 8.0 * clampedIntensity, duration: 0.13)
        hopUp.timingMode = .easeOut
        let hopDown = SKAction.moveTo(y: baseBodyY, duration: 0.18)
        hopDown.timingMode = .easeInEaseOut

        character.bodyRoot.run(
            .sequence([hopUp, hopDown, .run { Task { @MainActor in completion() } }]),
            withKey: ActionKey.interactionTapReact
        )

        let waveUp = SKAction.rotate(toAngle: 0.42 * clampedIntensity, duration: 0.12, shortestUnitArc: true)
        waveUp.timingMode = .easeOut
        let waveDown = SKAction.rotate(toAngle: 0, duration: 0.18, shortestUnitArc: true)
        waveDown.timingMode = .easeInEaseOut
        character.rightArmPivot.run(.sequence([waveUp, waveDown]), withKey: ActionKey.interactionTapReact)

        let leftWave = SKAction.rotate(toAngle: -0.22 * clampedIntensity, duration: 0.12, shortestUnitArc: true)
        leftWave.timingMode = .easeOut
        character.leftArmPivot.run(.sequence([leftWave, waveDown]), withKey: ActionKey.interactionTapReact)

        let eyeSquish = SKAction.scaleY(to: max(0.45, 0.55 - (clampedIntensity - 1.0) * 0.15), duration: 0.08)
        let eyeRestore = SKAction.scaleY(to: 1.0, duration: 0.14)
        character.face.leftEye.run(.sequence([eyeSquish, eyeRestore]), withKey: ActionKey.interactionTapReact)
        character.face.rightEye.run(.sequence([eyeSquish, eyeRestore]), withKey: ActionKey.interactionTapReact)
    }

    /// Smoothly eases or immediately resets all rig pivots and scales back to neutral rest values.
    public static func resetToNeutral(
        on character: EchoCharacterNode,
        duration: TimeInterval
    ) {
        let neutralNeck = CGPoint(x: 0, y: character.configuration.neckOffsetY)
        let neutralBody = CGPoint(x: 0, y: -12.0)

        if duration <= 0 {
            character.bodyRoot.position = neutralBody
            character.bodyRoot.zRotation = 0
            character.torso.shell.setScale(1.0)
            character.torso.chestCore.alpha = 1.0
            character.headPivot.position = neutralNeck
            character.headPivot.zRotation = 0
            character.leftArmPivot.zRotation = 0
            character.rightArmPivot.zRotation = 0
            character.leftLegPivot.zRotation = 0
            character.rightLegPivot.zRotation = 0
            character.face.leftEye.yScale = 1.0
            character.face.rightEye.yScale = 1.0
            character.shadow.ellipse.setScale(1.0)
            return
        }

        let bodyReset = SKAction.group([
            .move(to: neutralBody, duration: duration),
            .rotate(toAngle: 0, duration: duration, shortestUnitArc: true)
        ])
        bodyReset.timingMode = .easeOut
        character.bodyRoot.run(bodyReset, withKey: ActionKey.resetNeutral)

        let torsoReset = SKAction.scaleX(to: 1.0, y: 1.0, duration: duration)
        torsoReset.timingMode = .easeOut
        character.torso.shell.run(torsoReset, withKey: ActionKey.resetNeutral)
        character.torso.chestCore.run(.fadeAlpha(to: 1.0, duration: duration), withKey: ActionKey.resetNeutral)

        let headReset = SKAction.group([
            .move(to: neutralNeck, duration: duration),
            .rotate(toAngle: 0, duration: duration, shortestUnitArc: true)
        ])
        headReset.timingMode = .easeOut
        character.headPivot.run(headReset, withKey: ActionKey.resetNeutral)

        let zeroRotate = SKAction.rotate(toAngle: 0, duration: duration, shortestUnitArc: true)
        zeroRotate.timingMode = .easeOut
        character.leftArmPivot.run(zeroRotate, withKey: ActionKey.resetNeutral)
        character.rightArmPivot.run(zeroRotate, withKey: ActionKey.resetNeutral)
        character.leftLegPivot.run(zeroRotate, withKey: ActionKey.resetNeutral)
        character.rightLegPivot.run(zeroRotate, withKey: ActionKey.resetNeutral)

        let eyeOpen = SKAction.scaleY(to: 1.0, duration: duration * 0.5)
        eyeOpen.timingMode = .easeOut
        character.face.leftEye.run(eyeOpen, withKey: ActionKey.resetNeutral)
        character.face.rightEye.run(eyeOpen, withKey: ActionKey.resetNeutral)

        let shadowReset = SKAction.scale(to: 1.0, duration: duration)
        shadowReset.timingMode = .easeOut
        character.shadow.ellipse.run(shadowReset, withKey: ActionKey.resetNeutral)
    }
}
