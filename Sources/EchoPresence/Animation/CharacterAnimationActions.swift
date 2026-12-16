import CoreGraphics
import EchoBehaviour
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

        public static let postureSit = "echo.anim.posture.sit"
        public static let postureSleep = "echo.anim.posture.sleep"
        public static let postureTransition = "echo.anim.posture.transition"

        public static let expressiveGreet = "echo.anim.expressive.greet"
        public static let expressiveListen = "echo.anim.expressive.listen"
        public static let expressiveListenCore = "echo.anim.expressive.listen_core"
        public static let expressiveThink = "echo.anim.expressive.think"
        public static let expressiveThinkLoop = "echo.anim.expressive.think_loop"
        public static let expressiveTalkMouth = "echo.anim.expressive.talk_mouth"
        public static let expressiveTalkCore = "echo.anim.expressive.talk_core"
        public static let expressiveTalkHeadLoop = "echo.anim.expressive.talk_head_loop"
        public static let expressiveTalkArmLoop = "echo.anim.expressive.talk_arm_loop"
        public static let expressiveTalkCoalesce = "echo.anim.expressive.talk_coalesce"
        public static let expressiveTransition = "echo.anim.expressive.transition"

        public static let resetNeutral = "echo.anim.reset_neutral"

        public static let perceptionBadgePulse = "echo.anim.perception.badge_pulse"

        /// Complete set of action keys managed across the rig for deterministic teardown and pause safety.
        public static let allKeys: [String] = [
            breathingBodyLift,
            breathingTorso,
            breathingCore,
            breathingLeftArm,
            breathingRightArm,
            breathingShadow,
            blinkLeftEye,
            blinkRightEye,
            blinkSchedule,
            headMicroMove,
            headMicroSchedule,
            bodyMicroShift,
            bodyMicroSchedule,
            locomotionLeftLeg,
            locomotionRightLeg,
            locomotionLeftArm,
            locomotionRightArm,
            locomotionOrientation,
            interactionGazeHead,
            interactionGazeLeftEye,
            interactionGazeRightEye,
            interactionPickedUp,
            interactionTapReact,
            postureSit,
            postureSleep,
            postureTransition,
            expressiveGreet,
            expressiveListen,
            expressiveListenCore,
            expressiveThink,
            expressiveThinkLoop,
            expressiveTalkMouth,
            expressiveTalkCore,
            expressiveTalkHeadLoop,
            expressiveTalkArmLoop,
            expressiveTalkCoalesce,
            expressiveTransition,
            resetNeutral,
            perceptionBadgePulse
        ]
    }

    public static let sitBodyY: CGFloat = -19.0
    public static let sitLegAngleRadians: CGFloat = 0.42
    public static let sitArmAngleRadians: CGFloat = 0.14
    public static let sitShadowXScale: CGFloat = 1.08
    public static let sitEnterDuration: TimeInterval = 0.40
    public static let sitExitDuration: TimeInterval = 0.32

    public static let sleepBodyY: CGFloat = -21.0
    public static let sleepDroopRadians: CGFloat = -0.05
    public static let sleepHeadDroopRadians: CGFloat = -0.04
    public static let sleepEyeYScale: CGFloat = 0.12
    public static let sleepEyeAlpha: CGFloat = 0.55
    public static let sleepMouthScaleX: CGFloat = 0.90
    public static let sleepMouthAlpha: CGFloat = 0.55
    public static let sleepCoreAlpha: CGFloat = 0.35
    public static let sleepArmAngleRadians: CGFloat = 0.10
    public static let sleepLegAngleRadians: CGFloat = 0.28
    public static let sleepShadowXScale: CGFloat = 1.12
    public static let sleepEnterDuration: TimeInterval = 0.55
    public static let sleepWakeDuration: TimeInterval = 0.35

    public static let greetBodyY: CGFloat = -8.5
    public static let greetHeadTiltRadians: CGFloat = 0.10
    public static let greetWaveBaseAngleRadians: CGFloat = 1.85
    public static let greetWavePeakAngleRadians: CGFloat = 2.08
    public static let greetWaveReturnAngleRadians: CGFloat = 1.68
    public static let greetEyeSquishYScale: CGFloat = 0.72
    public static let greetMouthScaleX: CGFloat = 1.12
    public static let greetMouthScaleY: CGFloat = 1.15

    public static let listenBodyY: CGFloat = -10.5
    public static let listenHeadTiltRadians: CGFloat = 0.08
    public static let listenArmAngleRadians: CGFloat = 0.08
    public static let listenCoreAlphaRange: ClosedRange<CGFloat> = 0.78...0.98
    public static let listenCoreCycleDuration: TimeInterval = 2.4
    public static let listenEnterDuration: TimeInterval = 0.26

    public static let thinkBodyY: CGFloat = -11.5
    public static let thinkBodyLeanRadians: CGFloat = -0.025
    public static let thinkHeadTiltRadians: CGFloat = -0.10
    public static let thinkHeadDriftRadians: CGFloat = 0.02
    public static let thinkRightArmAngleRadians: CGFloat = 0.48
    public static let thinkLeftArmAngleRadians: CGFloat = -0.08
    public static let thinkEyeOffset: CGPoint = CGPoint(x: 2.2, y: 1.8)
    public static let thinkMouthScaleX: CGFloat = 0.80
    public static let thinkMouthScaleY: CGFloat = 0.72
    public static let thinkMouthAlpha: CGFloat = 0.85
    public static let thinkCoreAlphaRange: ClosedRange<CGFloat> = 0.55...0.92
    public static let thinkCoreCycleDuration: TimeInterval = 1.8
    public static let thinkEnterDuration: TimeInterval = 0.30

    public static let talkMaxMouthScaleY: CGFloat = 2.05
    public static let talkMinMouthScaleX: CGFloat = 0.90
    public static let talkMaxHeadNodRadians: CGFloat = 0.055
    public static let talkMaxArmGestureRadians: CGFloat = 0.16
    public static let talkCoreMinAlpha: CGFloat = 0.78
    public static let talkCoreMaxAlpha: CGFloat = 1.00

    /// Sanitizes externally provided talking intensity into deterministic `[0.0, 1.0]` bounds.
    public static func clampTalkIntensity(_ raw: CGFloat) -> CGFloat {
        BehaviourValueNormalizer.clampTalkIntensity(raw)
    }

    /// Quantizes continuous talking intensity into coarse persistent gesture bands.
    public static func talkActivityBand(for clampedIntensity: CGFloat) -> TalkActivityBand {
        if clampedIntensity <= 0.0 {
            return .silent
        }
        if clampedIntensity < 0.45 {
            return .calm
        }
        return .energetic
    }

    /// Every rig node capable of holding keyed animation actions.
    public static func allAnimationTargets(on character: EchoCharacterNode) -> [SKNode] {
        [
            character,
            character.bodyRoot,
            character.torso.shell,
            character.torso.chestCore,
            character.headPivot,
            character.leftArmPivot,
            character.rightArmPivot,
            character.leftLegPivot,
            character.rightLegPivot,
            character.face,
            character.face.leftEye,
            character.face.rightEye,
            character.face.mouth,
            character.shadow.ellipse
        ]
    }

    /// Clears a single action key from all rig targets.
    public static func removeActions(forKey key: String, on character: EchoCharacterNode) {
        for node in allAnimationTargets(on: character) {
            node.removeAction(forKey: key)
        }
    }

    /// Clears every managed action key from all rig targets to prevent orphaned actions.
    public static func removeAllManagedActions(on character: EchoCharacterNode) {
        let targets = allAnimationTargets(on: character)
        for key in ActionKey.allKeys {
            for node in targets {
                node.removeAction(forKey: key)
            }
        }
    }

    /// Starts coordinated breathing across torso, body lift, optional arm relax, and shadow.
    /// Defaults preserve A5 idle breathing; postures override baseline height, cadence, amplitude, and core range.
    public static func startBreathing(
        on character: EchoCharacterNode,
        configuration: AnimationConfiguration,
        baseBodyY: CGFloat = -12.0,
        cycleDurationMultiplier: Double = 1.0,
        amplitudeScale: CGFloat = 1.0,
        coreAlphaRange: ClosedRange<CGFloat> = 0.72...0.96,
        includeArms: Bool = true,
        baseShadowXScale: CGFloat = 1.0,
        baseShadowYScale: CGFloat = 1.0
    ) {
        let safeScale = min(max(amplitudeScale.isFinite ? amplitudeScale : 1.0, 0.0), 1.5)
        let safeMultiplier = max(0.5, cycleDurationMultiplier.isFinite ? cycleDurationMultiplier : 1.0)
        let halfCycle = max(0.35, (configuration.breathingCycleDuration * safeMultiplier) / 2.0)

        let liftAmount = configuration.breathingBodyLift * safeScale
        let liftUp = SKAction.moveTo(y: baseBodyY + liftAmount, duration: halfCycle)
        liftUp.timingMode = .easeInEaseOut
        let liftDown = SKAction.moveTo(y: baseBodyY, duration: halfCycle)
        liftDown.timingMode = .easeInEaseOut
        character.bodyRoot.run(.repeatForever(.sequence([liftUp, liftDown])), withKey: ActionKey.breathingBodyLift)

        // Torso subtle expansion (shell only so head & limbs remain undistorted)
        let torsoX = 1.0 + (configuration.breathingTorsoScaleX - 1.0) * safeScale
        let torsoY = 1.0 + (configuration.breathingTorsoScaleY - 1.0) * safeScale
        let inhaleScale = SKAction.scaleX(to: torsoX, y: torsoY, duration: halfCycle)
        inhaleScale.timingMode = .easeInEaseOut
        let exhaleScale = SKAction.scaleX(to: 1.0, y: 1.0, duration: halfCycle)
        exhaleScale.timingMode = .easeInEaseOut
        character.torso.shell.run(.repeatForever(.sequence([inhaleScale, exhaleScale])), withKey: ActionKey.breathingTorso)

        // Subtle chest core pulse
        let coreBright = SKAction.fadeAlpha(to: coreAlphaRange.upperBound, duration: halfCycle)
        coreBright.timingMode = .easeInEaseOut
        let coreCalm = SKAction.fadeAlpha(to: coreAlphaRange.lowerBound, duration: halfCycle)
        coreCalm.timingMode = .easeInEaseOut
        character.torso.chestCore.run(.repeatForever(.sequence([coreBright, coreCalm])), withKey: ActionKey.breathingCore)

        if includeArms {
            let armSwing = configuration.breathingArmSwingRadians * safeScale
            let leftOut = SKAction.rotate(toAngle: -armSwing, duration: halfCycle, shortestUnitArc: true)
            leftOut.timingMode = .easeInEaseOut
            let leftIn = SKAction.rotate(toAngle: 0, duration: halfCycle, shortestUnitArc: true)
            leftIn.timingMode = .easeInEaseOut
            character.leftArmPivot.run(.repeatForever(.sequence([leftOut, leftIn])), withKey: ActionKey.breathingLeftArm)

            let rightOut = SKAction.rotate(toAngle: armSwing, duration: halfCycle, shortestUnitArc: true)
            rightOut.timingMode = .easeInEaseOut
            let rightIn = SKAction.rotate(toAngle: 0, duration: halfCycle, shortestUnitArc: true)
            rightIn.timingMode = .easeInEaseOut
            character.rightArmPivot.run(.repeatForever(.sequence([rightOut, rightIn])), withKey: ActionKey.breathingRightArm)
        }

        // Ground shadow contracts slightly as body rises
        let shadowFactor = 1.0 - (1.0 - configuration.breathingShadowScale) * safeScale
        let shadowIn = SKAction.scaleX(
            to: baseShadowXScale * shadowFactor,
            y: baseShadowYScale * shadowFactor,
            duration: halfCycle
        )
        shadowIn.timingMode = .easeInEaseOut
        let shadowOut = SKAction.scaleX(to: baseShadowXScale, y: baseShadowYScale, duration: halfCycle)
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

    /// Smoothly transitions into the relaxed seated posture while preserving `.head` and `.face` channels.
    public static func runEnterSitTransition(
        on character: EchoCharacterNode,
        duration: TimeInterval = sitEnterDuration,
        completion: (@MainActor () -> Void)? = nil
    ) {
        if duration <= 0 {
            character.bodyRoot.position = CGPoint(x: 0, y: sitBodyY)
            character.bodyRoot.zRotation = 0
            character.bodyRoot.xScale = 1.0
            character.bodyRoot.yScale = 1.0
            character.torso.shell.setScale(1.0)
            character.torso.chestCore.setScale(1.0)
            character.torso.chestCore.alpha = 0.76
            character.leftLegPivot.zRotation = -sitLegAngleRadians
            character.rightLegPivot.zRotation = sitLegAngleRadians
            character.leftArmPivot.zRotation = -sitArmAngleRadians
            character.rightArmPivot.zRotation = sitArmAngleRadians
            character.shadow.ellipse.xScale = sitShadowXScale
            character.shadow.ellipse.yScale = 1.0
            completion?()
            return
        }

        let clampedDuration = duration
        let bodySettle = SKAction.group([
            .move(to: CGPoint(x: 0, y: sitBodyY), duration: clampedDuration),
            .rotate(toAngle: 0, duration: clampedDuration, shortestUnitArc: true),
            .scaleX(to: 1.0, y: 1.0, duration: clampedDuration)
        ])
        bodySettle.timingMode = .easeInEaseOut
        character.bodyRoot.run(bodySettle, withKey: ActionKey.postureTransition)

        let torsoSettle = SKAction.scaleX(to: 1.0, y: 1.0, duration: clampedDuration)
        torsoSettle.timingMode = .easeInEaseOut
        character.torso.shell.run(torsoSettle, withKey: ActionKey.postureTransition)
        character.torso.chestCore.run(.fadeAlpha(to: 0.76, duration: clampedDuration), withKey: ActionKey.postureTransition)

        let leftLegSettle = SKAction.rotate(toAngle: -sitLegAngleRadians, duration: clampedDuration, shortestUnitArc: true)
        leftLegSettle.timingMode = .easeInEaseOut
        let rightLegSettle = SKAction.rotate(toAngle: sitLegAngleRadians, duration: clampedDuration, shortestUnitArc: true)
        rightLegSettle.timingMode = .easeInEaseOut
        character.leftLegPivot.run(leftLegSettle, withKey: ActionKey.postureTransition)
        character.rightLegPivot.run(rightLegSettle, withKey: ActionKey.postureTransition)

        let leftArmSettle = SKAction.rotate(toAngle: -sitArmAngleRadians, duration: clampedDuration, shortestUnitArc: true)
        leftArmSettle.timingMode = .easeInEaseOut
        let rightArmSettle = SKAction.rotate(toAngle: sitArmAngleRadians, duration: clampedDuration, shortestUnitArc: true)
        rightArmSettle.timingMode = .easeInEaseOut
        character.leftArmPivot.run(leftArmSettle, withKey: ActionKey.postureTransition)
        character.rightArmPivot.run(rightArmSettle, withKey: ActionKey.postureTransition)

        let shadowSettle = SKAction.scaleX(to: sitShadowXScale, y: 1.0, duration: clampedDuration)
        shadowSettle.timingMode = .easeInEaseOut
        character.shadow.ellipse.run(shadowSettle, withKey: ActionKey.postureTransition)

        if let completion {
            character.run(
                .sequence([
                    .wait(forDuration: clampedDuration),
                    .run { Task { @MainActor in completion() } }
                ]),
                withKey: ActionKey.postureTransition
            )
        }
    }

    /// Starts slow seated breathing once settled into the sit posture.
    public static func startSitPostureLoops(
        on character: EchoCharacterNode,
        configuration: AnimationConfiguration
    ) {
        startBreathing(
            on: character,
            configuration: configuration,
            baseBodyY: sitBodyY,
            cycleDurationMultiplier: 1.25,
            amplitudeScale: 0.72,
            coreAlphaRange: 0.64...0.86,
            includeArms: false,
            baseShadowXScale: sitShadowXScale,
            baseShadowYScale: 1.0
        )
    }

    /// Smoothly transitions into the peaceful sleeping posture across body, head, face, limbs, and shadow.
    public static func runEnterSleepTransition(
        on character: EchoCharacterNode,
        duration: TimeInterval = sleepEnterDuration,
        completion: (@MainActor () -> Void)? = nil
    ) {
        let halfSpacing = character.configuration.eyeSpacing / 2.0
        let baseEyeY = character.configuration.eyeVerticalOffset
        let settledHead = CGPoint(x: 0, y: character.configuration.neckOffsetY - 1.5)

        if duration <= 0 {
            character.bodyRoot.position = CGPoint(x: 0, y: sleepBodyY)
            character.bodyRoot.zRotation = sleepDroopRadians
            character.bodyRoot.xScale = 1.0
            character.bodyRoot.yScale = 1.0
            character.headPivot.position = settledHead
            character.headPivot.zRotation = sleepHeadDroopRadians
            character.leftLegPivot.zRotation = -sleepLegAngleRadians
            character.rightLegPivot.zRotation = sleepLegAngleRadians
            character.leftArmPivot.zRotation = -sleepArmAngleRadians
            character.rightArmPivot.zRotation = sleepArmAngleRadians
            character.face.leftEye.position = CGPoint(x: -halfSpacing, y: baseEyeY)
            character.face.leftEye.xScale = 1.0
            character.face.leftEye.yScale = sleepEyeYScale
            character.face.leftEye.alpha = sleepEyeAlpha
            character.face.rightEye.position = CGPoint(x: halfSpacing, y: baseEyeY)
            character.face.rightEye.xScale = 1.0
            character.face.rightEye.yScale = sleepEyeYScale
            character.face.rightEye.alpha = sleepEyeAlpha
            character.face.mouth.position = CGPoint(x: 0, y: character.configuration.mouthVerticalOffset)
            character.face.mouth.xScale = sleepMouthScaleX
            character.face.mouth.yScale = 0.85
            character.face.mouth.alpha = sleepMouthAlpha
            character.torso.shell.setScale(1.0)
            character.torso.chestCore.setScale(1.0)
            character.torso.chestCore.alpha = sleepCoreAlpha
            character.shadow.ellipse.xScale = sleepShadowXScale
            character.shadow.ellipse.yScale = 1.0
            completion?()
            return
        }

        let clampedDuration = duration

        let bodySettle = SKAction.group([
            .move(to: CGPoint(x: 0, y: sleepBodyY), duration: clampedDuration),
            .rotate(toAngle: sleepDroopRadians, duration: clampedDuration, shortestUnitArc: true),
            .scaleX(to: 1.0, y: 1.0, duration: clampedDuration)
        ])
        bodySettle.timingMode = .easeInEaseOut
        character.bodyRoot.run(bodySettle, withKey: ActionKey.postureTransition)

        let headSettle = SKAction.group([
            .move(to: settledHead, duration: clampedDuration),
            .rotate(toAngle: sleepHeadDroopRadians, duration: clampedDuration, shortestUnitArc: true)
        ])
        headSettle.timingMode = .easeInEaseOut
        character.headPivot.run(headSettle, withKey: ActionKey.postureTransition)

        let leftLegSettle = SKAction.rotate(toAngle: -sleepLegAngleRadians, duration: clampedDuration, shortestUnitArc: true)
        leftLegSettle.timingMode = .easeInEaseOut
        let rightLegSettle = SKAction.rotate(toAngle: sleepLegAngleRadians, duration: clampedDuration, shortestUnitArc: true)
        rightLegSettle.timingMode = .easeInEaseOut
        character.leftLegPivot.run(leftLegSettle, withKey: ActionKey.postureTransition)
        character.rightLegPivot.run(rightLegSettle, withKey: ActionKey.postureTransition)

        let leftArmSettle = SKAction.rotate(toAngle: -sleepArmAngleRadians, duration: clampedDuration, shortestUnitArc: true)
        leftArmSettle.timingMode = .easeInEaseOut
        let rightArmSettle = SKAction.rotate(toAngle: sleepArmAngleRadians, duration: clampedDuration, shortestUnitArc: true)
        rightArmSettle.timingMode = .easeInEaseOut
        character.leftArmPivot.run(leftArmSettle, withKey: ActionKey.postureTransition)
        character.rightArmPivot.run(rightArmSettle, withKey: ActionKey.postureTransition)

        let leftEyeClose = SKAction.group([
            .move(to: CGPoint(x: -halfSpacing, y: baseEyeY), duration: clampedDuration * 0.7),
            .scaleX(to: 1.0, y: sleepEyeYScale, duration: clampedDuration * 0.7),
            .fadeAlpha(to: sleepEyeAlpha, duration: clampedDuration * 0.7)
        ])
        leftEyeClose.timingMode = .easeInEaseOut
        let rightEyeClose = SKAction.group([
            .move(to: CGPoint(x: halfSpacing, y: baseEyeY), duration: clampedDuration * 0.7),
            .scaleX(to: 1.0, y: sleepEyeYScale, duration: clampedDuration * 0.7),
            .fadeAlpha(to: sleepEyeAlpha, duration: clampedDuration * 0.7)
        ])
        rightEyeClose.timingMode = .easeInEaseOut
        character.face.leftEye.run(leftEyeClose, withKey: ActionKey.postureTransition)
        character.face.rightEye.run(rightEyeClose, withKey: ActionKey.postureTransition)

        let mouthQuiet = SKAction.group([
            .move(to: CGPoint(x: 0, y: character.configuration.mouthVerticalOffset), duration: clampedDuration * 0.7),
            .scaleX(to: sleepMouthScaleX, y: 0.85, duration: clampedDuration * 0.7),
            .fadeAlpha(to: sleepMouthAlpha, duration: clampedDuration * 0.7)
        ])
        mouthQuiet.timingMode = .easeInEaseOut
        character.face.mouth.run(mouthQuiet, withKey: ActionKey.postureTransition)

        let torsoSettle = SKAction.scaleX(to: 1.0, y: 1.0, duration: clampedDuration)
        torsoSettle.timingMode = .easeInEaseOut
        character.torso.shell.run(torsoSettle, withKey: ActionKey.postureTransition)
        character.torso.chestCore.run(.fadeAlpha(to: sleepCoreAlpha, duration: clampedDuration), withKey: ActionKey.postureTransition)

        let shadowSettle = SKAction.scaleX(to: sleepShadowXScale, y: 1.0, duration: clampedDuration)
        shadowSettle.timingMode = .easeInEaseOut
        character.shadow.ellipse.run(shadowSettle, withKey: ActionKey.postureTransition)

        if let completion {
            character.run(
                .sequence([
                    .wait(forDuration: clampedDuration),
                    .run { Task { @MainActor in completion() } }
                ]),
                withKey: ActionKey.postureTransition
            )
        }
    }

    /// Starts slow deep sleeping breathing once settled into the sleep posture.
    public static func startSleepPostureLoops(
        on character: EchoCharacterNode,
        configuration: AnimationConfiguration
    ) {
        startBreathing(
            on: character,
            configuration: configuration,
            baseBodyY: sleepBodyY,
            cycleDurationMultiplier: 1.45,
            amplitudeScale: 0.60,
            coreAlphaRange: 0.28...0.42,
            includeArms: false,
            baseShadowXScale: sleepShadowXScale,
            baseShadowYScale: 1.0
        )
    }

    /// Restores head posture, open eyes, mouth styling, and chest core brightness when waking into another action.
    public static func restoreWakeVisuals(
        on character: EchoCharacterNode,
        duration: TimeInterval = 0.18,
        includeShadow: Bool = true
    ) {
        let halfSpacing = character.configuration.eyeSpacing / 2.0
        let baseEyeY = character.configuration.eyeVerticalOffset
        let neutralNeck = CGPoint(x: 0, y: character.configuration.neckOffsetY)
        let neutralMouth = CGPoint(x: 0, y: character.configuration.mouthVerticalOffset)

        if duration <= 0 {
            character.headPivot.position = neutralNeck
            character.headPivot.zRotation = 0
            character.face.leftEye.position = CGPoint(x: -halfSpacing, y: baseEyeY)
            character.face.leftEye.xScale = 1.0
            character.face.leftEye.yScale = 1.0
            character.face.leftEye.alpha = 1.0
            character.face.rightEye.position = CGPoint(x: halfSpacing, y: baseEyeY)
            character.face.rightEye.xScale = 1.0
            character.face.rightEye.yScale = 1.0
            character.face.rightEye.alpha = 1.0
            character.face.mouth.position = neutralMouth
            character.face.mouth.xScale = 1.0
            character.face.mouth.yScale = 1.0
            character.face.mouth.alpha = 1.0
            character.torso.chestCore.alpha = 1.0
            if includeShadow {
                character.shadow.ellipse.xScale = 1.0
                character.shadow.ellipse.yScale = 1.0
            }
            return
        }

        let headRestore = SKAction.group([
            .move(to: neutralNeck, duration: duration),
            .rotate(toAngle: 0, duration: duration, shortestUnitArc: true)
        ])
        headRestore.timingMode = .easeOut
        character.headPivot.run(headRestore, withKey: ActionKey.postureTransition)

        let leftEyeRestore = SKAction.group([
            .move(to: CGPoint(x: -halfSpacing, y: baseEyeY), duration: duration),
            .scaleX(to: 1.0, y: 1.0, duration: duration),
            .fadeAlpha(to: 1.0, duration: duration)
        ])
        leftEyeRestore.timingMode = .easeOut
        let rightEyeRestore = SKAction.group([
            .move(to: CGPoint(x: halfSpacing, y: baseEyeY), duration: duration),
            .scaleX(to: 1.0, y: 1.0, duration: duration),
            .fadeAlpha(to: 1.0, duration: duration)
        ])
        rightEyeRestore.timingMode = .easeOut
        character.face.leftEye.run(leftEyeRestore, withKey: ActionKey.postureTransition)
        character.face.rightEye.run(rightEyeRestore, withKey: ActionKey.postureTransition)

        let mouthRestore = SKAction.group([
            .move(to: neutralMouth, duration: duration),
            .scaleX(to: 1.0, y: 1.0, duration: duration),
            .fadeAlpha(to: 1.0, duration: duration)
        ])
        mouthRestore.timingMode = .easeOut
        character.face.mouth.run(mouthRestore, withKey: ActionKey.postureTransition)
        character.torso.chestCore.run(.fadeAlpha(to: 1.0, duration: duration), withKey: ActionKey.postureTransition)

        if includeShadow {
            let shadowRestore = SKAction.scaleX(to: 1.0, y: 1.0, duration: duration)
            shadowRestore.timingMode = .easeOut
            character.shadow.ellipse.run(shadowRestore, withKey: ActionKey.postureTransition)
        }
    }

    /// Runs a warm ~1.04s one-shot greeting with upright perk, outward right-arm wave, joyful eyes/mouth, and core pulse.
    public static func runGreet(
        on character: EchoCharacterNode,
        configuration: AnimationConfiguration,
        intensity: CGFloat = 1.0,
        immediate: Bool = false,
        completion: (@MainActor () -> Void)? = nil
    ) {
        let clampedIntensity = min(max(intensity.isFinite ? intensity : 1.0, 0.70), 1.30)
        let clampedHeadScale = min(max(clampedIntensity, 0.85), 1.15)
        let targetBodyY = min(-7.45, max(-9.60, -12.0 + 3.5 * clampedIntensity))
        let targetHeadTilt = greetHeadTiltRadians * clampedHeadScale
        let wavePeak = min(2.10, max(1.65, greetWaveBaseAngleRadians + 0.22 * clampedIntensity))
        let waveLow = min(2.00, max(1.65, greetWaveBaseAngleRadians - 0.17 * clampedIntensity))

        let halfSpacing = character.configuration.eyeSpacing / 2.0
        let baseEyeY = character.configuration.eyeVerticalOffset
        let neutralNeck = CGPoint(x: 0, y: character.configuration.neckOffsetY)
        let neutralMouth = CGPoint(x: 0, y: character.configuration.mouthVerticalOffset)

        if immediate {
            character.bodyRoot.position = CGPoint(x: 0, y: targetBodyY)
            character.bodyRoot.zRotation = 0
            character.headPivot.position = neutralNeck
            character.headPivot.zRotation = targetHeadTilt
            character.rightArmPivot.zRotation = wavePeak
            character.leftArmPivot.zRotation = -0.14 * clampedIntensity
            character.leftLegPivot.zRotation = 0
            character.rightLegPivot.zRotation = 0
            character.face.leftEye.position = CGPoint(x: -halfSpacing, y: baseEyeY)
            character.face.leftEye.xScale = 1.0
            character.face.leftEye.yScale = greetEyeSquishYScale
            character.face.leftEye.alpha = 1.0
            character.face.rightEye.position = CGPoint(x: halfSpacing, y: baseEyeY)
            character.face.rightEye.xScale = 1.0
            character.face.rightEye.yScale = greetEyeSquishYScale
            character.face.rightEye.alpha = 1.0
            character.face.mouth.position = neutralMouth
            character.face.mouth.xScale = greetMouthScaleX
            character.face.mouth.yScale = greetMouthScaleY
            character.face.mouth.alpha = 1.0
            character.torso.chestCore.alpha = 1.0
            character.shadow.ellipse.xScale = 0.94
            character.shadow.ellipse.yScale = 0.94
            completion?()
            return
        }

        let totalDuration = configuration.greetDuration
        let raiseDuration = totalDuration * 0.18
        let waveDuration = totalDuration * 0.60
        let waveStep = waveDuration / 4.0
        let lowerDuration = max(0.05, totalDuration - raiseDuration - waveDuration)

        let bodyUp = SKAction.group([
            .move(to: CGPoint(x: 0, y: targetBodyY), duration: raiseDuration),
            .rotate(toAngle: 0, duration: raiseDuration, shortestUnitArc: true),
            .scaleX(to: 1.0, y: 1.0, duration: raiseDuration)
        ])
        bodyUp.timingMode = .easeOut
        let bodyDown = SKAction.move(to: CGPoint(x: 0, y: -12.0), duration: lowerDuration)
        bodyDown.timingMode = .easeInEaseOut
        character.bodyRoot.run(
            .sequence([bodyUp, .wait(forDuration: waveDuration), bodyDown]),
            withKey: ActionKey.expressiveGreet
        )

        let headPerk = SKAction.group([
            .move(to: neutralNeck, duration: raiseDuration),
            .rotate(toAngle: targetHeadTilt, duration: raiseDuration, shortestUnitArc: true)
        ])
        headPerk.timingMode = .easeOut
        let headReturn = SKAction.rotate(toAngle: 0, duration: lowerDuration, shortestUnitArc: true)
        headReturn.timingMode = .easeInEaseOut
        character.headPivot.run(
            .sequence([headPerk, .wait(forDuration: waveDuration), headReturn]),
            withKey: ActionKey.expressiveGreet
        )

        // Two clean outward-right overhead wave cycles cleared away from torso and head.
        let armRaise = SKAction.rotate(toAngle: greetWaveBaseAngleRadians, duration: raiseDuration, shortestUnitArc: true)
        armRaise.timingMode = .easeOut
        let waveOut1 = SKAction.rotate(toAngle: wavePeak, duration: waveStep, shortestUnitArc: true)
        waveOut1.timingMode = .easeInEaseOut
        let waveIn1 = SKAction.rotate(toAngle: waveLow, duration: waveStep, shortestUnitArc: true)
        waveIn1.timingMode = .easeInEaseOut
        let waveOut2 = SKAction.rotate(toAngle: wavePeak, duration: waveStep, shortestUnitArc: true)
        waveOut2.timingMode = .easeInEaseOut
        let waveIn2 = SKAction.rotate(toAngle: waveLow, duration: waveStep, shortestUnitArc: true)
        waveIn2.timingMode = .easeInEaseOut
        let armLower = SKAction.rotate(toAngle: 0, duration: lowerDuration, shortestUnitArc: true)
        armLower.timingMode = .easeInEaseOut
        character.rightArmPivot.run(
            .sequence([armRaise, waveOut1, waveIn1, waveOut2, waveIn2, armLower]),
            withKey: ActionKey.expressiveGreet
        )

        let leftBalance = SKAction.rotate(toAngle: -0.14 * clampedIntensity, duration: raiseDuration, shortestUnitArc: true)
        leftBalance.timingMode = .easeOut
        let leftReturn = SKAction.rotate(toAngle: 0, duration: lowerDuration, shortestUnitArc: true)
        leftReturn.timingMode = .easeInEaseOut
        character.leftArmPivot.run(
            .sequence([leftBalance, .wait(forDuration: waveDuration), leftReturn]),
            withKey: ActionKey.expressiveGreet
        )

        let legNeutral = SKAction.rotate(toAngle: 0, duration: raiseDuration, shortestUnitArc: true)
        legNeutral.timingMode = .easeOut
        character.leftLegPivot.run(legNeutral, withKey: ActionKey.expressiveGreet)
        character.rightLegPivot.run(legNeutral, withKey: ActionKey.expressiveGreet)

        let leftEyeSquish = SKAction.group([
            .move(to: CGPoint(x: -halfSpacing, y: baseEyeY), duration: raiseDuration),
            .scaleX(to: 1.0, y: greetEyeSquishYScale, duration: raiseDuration),
            .fadeAlpha(to: 1.0, duration: raiseDuration)
        ])
        let rightEyeSquish = SKAction.group([
            .move(to: CGPoint(x: halfSpacing, y: baseEyeY), duration: raiseDuration),
            .scaleX(to: 1.0, y: greetEyeSquishYScale, duration: raiseDuration),
            .fadeAlpha(to: 1.0, duration: raiseDuration)
        ])
        let eyeOpen = SKAction.scaleY(to: 1.0, duration: lowerDuration)
        eyeOpen.timingMode = .easeOut
        character.face.leftEye.run(
            .sequence([leftEyeSquish, .wait(forDuration: waveDuration), eyeOpen]),
            withKey: ActionKey.expressiveGreet
        )
        character.face.rightEye.run(
            .sequence([rightEyeSquish, .wait(forDuration: waveDuration), eyeOpen]),
            withKey: ActionKey.expressiveGreet
        )

        let smileUp = SKAction.group([
            .move(to: neutralMouth, duration: raiseDuration),
            .scaleX(to: greetMouthScaleX, y: greetMouthScaleY, duration: raiseDuration),
            .fadeAlpha(to: 1.0, duration: raiseDuration)
        ])
        let smileDown = SKAction.scaleX(to: 1.0, y: 1.0, duration: lowerDuration)
        smileDown.timingMode = .easeOut
        character.face.mouth.run(
            .sequence([smileUp, .wait(forDuration: waveDuration), smileDown]),
            withKey: ActionKey.expressiveGreet
        )

        character.torso.chestCore.run(
            .sequence([
                .fadeAlpha(to: 1.0, duration: raiseDuration),
                .wait(forDuration: waveDuration),
                .fadeAlpha(to: 0.86, duration: lowerDuration)
            ]),
            withKey: ActionKey.expressiveGreet
        )

        let shadowIn = SKAction.scaleX(to: 0.94, y: 0.94, duration: raiseDuration)
        shadowIn.timingMode = .easeOut
        let shadowOut = SKAction.scaleX(to: 1.0, y: 1.0, duration: lowerDuration)
        shadowOut.timingMode = .easeInEaseOut
        character.shadow.ellipse.run(
            .sequence([shadowIn, .wait(forDuration: waveDuration), shadowOut]),
            withKey: ActionKey.expressiveGreet
        )

        if let completion {
            character.run(
                .sequence([
                    .wait(forDuration: totalDuration),
                    .run { Task { @MainActor in completion() } }
                ]),
                withKey: ActionKey.expressiveGreet
            )
        }
    }

    /// Smoothly enters the calm attentive listening pose while leaving `.face` unclaimed for blinking.
    public static func runEnterListenTransition(
        on character: EchoCharacterNode,
        duration: TimeInterval = listenEnterDuration,
        intensity: CGFloat = 1.0,
        completion: (@MainActor () -> Void)? = nil
    ) {
        let clampedIntensity = min(max(intensity.isFinite ? intensity : 1.0, 0.70), 1.30)
        // Listening remains nearly invariant across personality presets.
        let tiltScale: CGFloat = 0.94 + ((clampedIntensity - 0.70) / 0.60) * 0.10
        let targetHeadTilt = listenHeadTiltRadians * tiltScale
        let neutralNeck = CGPoint(x: 0, y: character.configuration.neckOffsetY)

        if duration <= 0 {
            character.bodyRoot.position = CGPoint(x: 0, y: listenBodyY)
            character.bodyRoot.zRotation = 0
            character.bodyRoot.xScale = 1.0
            character.bodyRoot.yScale = 1.0
            character.headPivot.position = CGPoint(x: 0.8, y: neutralNeck.y + 0.5)
            character.headPivot.zRotation = targetHeadTilt
            character.leftArmPivot.zRotation = -listenArmAngleRadians
            character.rightArmPivot.zRotation = listenArmAngleRadians
            character.leftLegPivot.zRotation = 0
            character.rightLegPivot.zRotation = 0
            character.torso.shell.setScale(1.0)
            character.torso.chestCore.setScale(1.0)
            character.torso.chestCore.alpha = 0.88
            character.shadow.ellipse.xScale = 0.98
            character.shadow.ellipse.yScale = 1.0
            completion?()
            return
        }

        let bodyPose = SKAction.group([
            .move(to: CGPoint(x: 0, y: listenBodyY), duration: duration),
            .rotate(toAngle: 0, duration: duration, shortestUnitArc: true),
            .scaleX(to: 1.0, y: 1.0, duration: duration)
        ])
        bodyPose.timingMode = .easeInEaseOut
        character.bodyRoot.run(bodyPose, withKey: ActionKey.expressiveTransition)

        let headPose = SKAction.group([
            .move(to: CGPoint(x: 0.8, y: neutralNeck.y + 0.5), duration: duration),
            .rotate(toAngle: targetHeadTilt, duration: duration, shortestUnitArc: true)
        ])
        headPose.timingMode = .easeInEaseOut
        character.headPivot.run(headPose, withKey: ActionKey.expressiveTransition)

        let leftArmPose = SKAction.rotate(toAngle: -listenArmAngleRadians, duration: duration, shortestUnitArc: true)
        leftArmPose.timingMode = .easeInEaseOut
        let rightArmPose = SKAction.rotate(toAngle: listenArmAngleRadians, duration: duration, shortestUnitArc: true)
        rightArmPose.timingMode = .easeInEaseOut
        character.leftArmPivot.run(leftArmPose, withKey: ActionKey.expressiveTransition)
        character.rightArmPivot.run(rightArmPose, withKey: ActionKey.expressiveTransition)

        let legReset = SKAction.rotate(toAngle: 0, duration: duration, shortestUnitArc: true)
        legReset.timingMode = .easeInEaseOut
        character.leftLegPivot.run(legReset, withKey: ActionKey.expressiveTransition)
        character.rightLegPivot.run(legReset, withKey: ActionKey.expressiveTransition)

        character.torso.shell.run(.scaleX(to: 1.0, y: 1.0, duration: duration), withKey: ActionKey.expressiveTransition)
        character.torso.chestCore.run(.fadeAlpha(to: 0.88, duration: duration), withKey: ActionKey.expressiveTransition)
        character.shadow.ellipse.run(.scaleX(to: 0.98, y: 1.0, duration: duration), withKey: ActionKey.expressiveTransition)

        if let completion {
            character.run(
                .sequence([
                    .wait(forDuration: duration),
                    .run { Task { @MainActor in completion() } }
                ]),
                withKey: ActionKey.expressiveTransition
            )
        }
    }

    /// Starts calm chest-core illumination modulation once settled into listening.
    public static func startListenLoops(on character: EchoCharacterNode) {
        let halfCycle = listenCoreCycleDuration / 2.0
        let brighten = SKAction.fadeAlpha(to: listenCoreAlphaRange.upperBound, duration: halfCycle)
        brighten.timingMode = .easeInEaseOut
        let soften = SKAction.fadeAlpha(to: listenCoreAlphaRange.lowerBound, duration: halfCycle)
        soften.timingMode = .easeInEaseOut
        character.torso.chestCore.run(.repeatForever(.sequence([brighten, soften])), withKey: ActionKey.expressiveListenCore)
    }

    /// Modulates chest-core scale/alpha and subtle attentive head lean from live smoothed mic RMS (`[0, 1]`) without touching `.face` blinking (`PHASE-L L4`).
    public static func applyListeningEnvelope(
        on character: EchoCharacterNode,
        clampedIntensity: CGFloat,
        personalityIntensity: CGFloat = 1.0,
        duration: TimeInterval
    ) {
        let safeIntensity = clampTalkIntensity(clampedIntensity)
        let clampedPersonality = min(max(personalityIntensity.isFinite ? personalityIntensity : 1.0, 0.70), 1.30)
        let modScale = 0.85 + ((clampedPersonality - 0.70) / 0.60) * 0.30
        let effective = min(1.0, safeIntensity * modScale)

        let targetCoreScale = 1.0 + 0.14 * effective
        let targetCoreAlpha = min(1.0, 0.78 + 0.22 * effective)
        let targetHeadTilt = (listenHeadTiltRadians + 0.045 * effective) * modScale

        character.torso.chestCore.removeAction(forKey: ActionKey.expressiveListenCore)
        character.headPivot.removeAction(forKey: ActionKey.expressiveListen)

        if duration <= 0 {
            character.torso.chestCore.setScale(targetCoreScale)
            character.torso.chestCore.alpha = targetCoreAlpha
            character.headPivot.zRotation = targetHeadTilt
            return
        }

        let coreAction = SKAction.group([
            .scale(to: targetCoreScale, duration: duration),
            .fadeAlpha(to: targetCoreAlpha, duration: duration)
        ])
        coreAction.timingMode = .easeInEaseOut
        character.torso.chestCore.run(coreAction, withKey: ActionKey.expressiveListenCore)

        let headAction = SKAction.rotate(toAngle: targetHeadTilt, duration: duration, shortestUnitArc: true)
        headAction.timingMode = .easeInEaseOut
        character.headPivot.run(headAction, withKey: ActionKey.expressiveListen)
    }

    /// Smoothly enters the contemplative thinking pose with outward-cleared arms, upward gaze, and muted mouth.
    public static func runEnterThinkTransition(
        on character: EchoCharacterNode,
        duration: TimeInterval = thinkEnterDuration,
        intensity: CGFloat = 1.0,
        completion: (@MainActor () -> Void)? = nil
    ) {
        let clampedIntensity = min(max(intensity.isFinite ? intensity : 1.0, 0.70), 1.30)
        let modScale: CGFloat = 0.85 + ((clampedIntensity - 0.70) / 0.60) * 0.30
        let targetHeadTilt = thinkHeadTiltRadians * modScale
        let targetRightArm = thinkRightArmAngleRadians * modScale

        let halfSpacing = character.configuration.eyeSpacing / 2.0
        let baseEyeY = character.configuration.eyeVerticalOffset
        let neutralNeck = CGPoint(x: 0, y: character.configuration.neckOffsetY)
        let leftEyeTarget = CGPoint(x: -halfSpacing + thinkEyeOffset.x, y: baseEyeY + thinkEyeOffset.y)
        let rightEyeTarget = CGPoint(x: halfSpacing + thinkEyeOffset.x, y: baseEyeY + thinkEyeOffset.y)
        let mouthTarget = CGPoint(x: 0, y: character.configuration.mouthVerticalOffset)

        if duration <= 0 {
            character.bodyRoot.position = CGPoint(x: 0, y: thinkBodyY)
            character.bodyRoot.zRotation = thinkBodyLeanRadians
            character.bodyRoot.xScale = 1.0
            character.bodyRoot.yScale = 1.0
            character.headPivot.position = neutralNeck
            character.headPivot.zRotation = targetHeadTilt
            character.rightArmPivot.zRotation = targetRightArm
            character.leftArmPivot.zRotation = thinkLeftArmAngleRadians
            character.leftLegPivot.zRotation = 0
            character.rightLegPivot.zRotation = 0
            character.face.leftEye.position = leftEyeTarget
            character.face.leftEye.xScale = 1.0
            character.face.leftEye.yScale = 0.94
            character.face.leftEye.alpha = 1.0
            character.face.rightEye.position = rightEyeTarget
            character.face.rightEye.xScale = 1.0
            character.face.rightEye.yScale = 1.0
            character.face.rightEye.alpha = 1.0
            character.face.mouth.position = mouthTarget
            character.face.mouth.xScale = thinkMouthScaleX
            character.face.mouth.yScale = thinkMouthScaleY
            character.face.mouth.alpha = thinkMouthAlpha
            character.torso.shell.setScale(1.0)
            character.torso.chestCore.setScale(1.0)
            character.torso.chestCore.alpha = 0.74
            character.shadow.ellipse.xScale = 1.0
            character.shadow.ellipse.yScale = 1.0
            completion?()
            return
        }

        let bodyPose = SKAction.group([
            .move(to: CGPoint(x: 0, y: thinkBodyY), duration: duration),
            .rotate(toAngle: thinkBodyLeanRadians, duration: duration, shortestUnitArc: true),
            .scaleX(to: 1.0, y: 1.0, duration: duration)
        ])
        bodyPose.timingMode = .easeInEaseOut
        character.bodyRoot.run(bodyPose, withKey: ActionKey.expressiveTransition)

        let headPose = SKAction.group([
            .move(to: neutralNeck, duration: duration),
            .rotate(toAngle: targetHeadTilt, duration: duration, shortestUnitArc: true)
        ])
        headPose.timingMode = .easeInEaseOut
        character.headPivot.run(headPose, withKey: ActionKey.expressiveTransition)

        let rightArmPose = SKAction.rotate(toAngle: targetRightArm, duration: duration, shortestUnitArc: true)
        rightArmPose.timingMode = .easeInEaseOut
        let leftArmPose = SKAction.rotate(toAngle: thinkLeftArmAngleRadians, duration: duration, shortestUnitArc: true)
        leftArmPose.timingMode = .easeInEaseOut
        character.rightArmPivot.run(rightArmPose, withKey: ActionKey.expressiveTransition)
        character.leftArmPivot.run(leftArmPose, withKey: ActionKey.expressiveTransition)

        let legReset = SKAction.rotate(toAngle: 0, duration: duration, shortestUnitArc: true)
        legReset.timingMode = .easeInEaseOut
        character.leftLegPivot.run(legReset, withKey: ActionKey.expressiveTransition)
        character.rightLegPivot.run(legReset, withKey: ActionKey.expressiveTransition)

        let leftEyeShift = SKAction.group([
            .move(to: leftEyeTarget, duration: duration),
            .scaleX(to: 1.0, y: 0.94, duration: duration),
            .fadeAlpha(to: 1.0, duration: duration)
        ])
        leftEyeShift.timingMode = .easeInEaseOut
        let rightEyeShift = SKAction.group([
            .move(to: rightEyeTarget, duration: duration),
            .scaleX(to: 1.0, y: 1.0, duration: duration),
            .fadeAlpha(to: 1.0, duration: duration)
        ])
        rightEyeShift.timingMode = .easeInEaseOut
        character.face.leftEye.run(leftEyeShift, withKey: ActionKey.expressiveTransition)
        character.face.rightEye.run(rightEyeShift, withKey: ActionKey.expressiveTransition)

        let mouthPensive = SKAction.group([
            .move(to: mouthTarget, duration: duration),
            .scaleX(to: thinkMouthScaleX, y: thinkMouthScaleY, duration: duration),
            .fadeAlpha(to: thinkMouthAlpha, duration: duration)
        ])
        mouthPensive.timingMode = .easeInEaseOut
        character.face.mouth.run(mouthPensive, withKey: ActionKey.expressiveTransition)

        character.torso.shell.run(.scaleX(to: 1.0, y: 1.0, duration: duration), withKey: ActionKey.expressiveTransition)
        character.torso.chestCore.run(.fadeAlpha(to: 0.74, duration: duration), withKey: ActionKey.expressiveTransition)
        character.shadow.ellipse.run(.scaleX(to: 1.0, y: 1.0, duration: duration), withKey: ActionKey.expressiveTransition)

        if let completion {
            character.run(
                .sequence([
                    .wait(forDuration: duration),
                    .run { Task { @MainActor in completion() } }
                ]),
                withKey: ActionKey.expressiveTransition
            )
        }
    }

    /// Starts slow deliberate chest-core pulse and minimal bounded head drift while thinking.
    public static func startThinkLoops(
        on character: EchoCharacterNode,
        intensity: CGFloat = 1.0
    ) {
        let halfCoreCycle = thinkCoreCycleDuration / 2.0
        let coreUp = SKAction.fadeAlpha(to: thinkCoreAlphaRange.upperBound, duration: halfCoreCycle)
        coreUp.timingMode = .easeInEaseOut
        let coreDown = SKAction.fadeAlpha(to: thinkCoreAlphaRange.lowerBound, duration: halfCoreCycle)
        coreDown.timingMode = .easeInEaseOut
        character.torso.chestCore.run(.repeatForever(.sequence([coreUp, coreDown])), withKey: ActionKey.expressiveThinkLoop)

        let clampedIntensity = min(max(intensity.isFinite ? intensity : 1.0, 0.70), 1.30)
        let modScale: CGFloat = 0.85 + ((clampedIntensity - 0.70) / 0.60) * 0.30
        let baseTilt = thinkHeadTiltRadians * modScale
        let driftA = SKAction.rotate(toAngle: baseTilt - thinkHeadDriftRadians, duration: 1.3, shortestUnitArc: true)
        driftA.timingMode = .easeInEaseOut
        let driftB = SKAction.rotate(toAngle: baseTilt + thinkHeadDriftRadians, duration: 1.3, shortestUnitArc: true)
        driftB.timingMode = .easeInEaseOut
        character.headPivot.run(.repeatForever(.sequence([driftA, driftB])), withKey: ActionKey.expressiveThinkLoop)
    }

    /// Initializes centered neutral eyes/mouth and core brightness safely before starting talking envelopes.
    public static func prepareTalkingBaseline(on character: EchoCharacterNode) {
        let halfSpacing = character.configuration.eyeSpacing / 2.0
        let baseEyeY = character.configuration.eyeVerticalOffset
        let neutralNeck = CGPoint(x: 0, y: character.configuration.neckOffsetY)
        let neutralMouth = CGPoint(x: 0, y: character.configuration.mouthVerticalOffset)

        character.headPivot.position = neutralNeck
        character.face.leftEye.position = CGPoint(x: -halfSpacing, y: baseEyeY)
        character.face.leftEye.xScale = 1.0
        character.face.leftEye.yScale = 1.0
        character.face.leftEye.alpha = 1.0
        character.face.rightEye.position = CGPoint(x: halfSpacing, y: baseEyeY)
        character.face.rightEye.xScale = 1.0
        character.face.rightEye.yScale = 1.0
        character.face.rightEye.alpha = 1.0
        character.face.mouth.position = neutralMouth
        character.face.mouth.alpha = 1.0
    }

    /// Applies short eased mouth and chest-core envelope targets without interrupting persistent head/arm loops.
    public static func applyTalkingEnvelope(
        on character: EchoCharacterNode,
        clampedIntensity: CGFloat,
        personalityIntensity: CGFloat = 1.0,
        duration: TimeInterval
    ) {
        let safeIntensity = clampTalkIntensity(clampedIntensity)
        let clampedPersonality = min(max(personalityIntensity.isFinite ? personalityIntensity : 1.0, 0.70), 1.30)
        let modScale = 0.90 + ((clampedPersonality - 0.70) / 0.60) * 0.10
        let effective = min(1.0, safeIntensity * modScale)

        let targetMouthY = min(talkMaxMouthScaleY, 1.0 + effective * 1.05)
        let targetMouthX = max(talkMinMouthScaleX, 1.0 - effective * 0.10)
        let targetCoreAlpha = min(talkCoreMaxAlpha, max(talkCoreMinAlpha, talkCoreMinAlpha + effective * 0.22))

        if duration <= 0 {
            character.face.mouth.xScale = targetMouthX
            character.face.mouth.yScale = targetMouthY
            character.face.mouth.alpha = 1.0
            character.torso.chestCore.alpha = targetCoreAlpha
            return
        }

        let mouthAction = SKAction.group([
            .scaleX(to: targetMouthX, y: targetMouthY, duration: duration),
            .fadeAlpha(to: 1.0, duration: duration)
        ])
        mouthAction.timingMode = .easeInEaseOut
        character.face.mouth.run(mouthAction, withKey: ActionKey.expressiveTalkMouth)

        let coreAction = SKAction.fadeAlpha(to: targetCoreAlpha, duration: duration)
        coreAction.timingMode = .easeInEaseOut
        character.torso.chestCore.run(coreAction, withKey: ActionKey.expressiveTalkCore)
    }

    /// Runs or stops persistent low-frequency head nod & outward arm gestures when talk activity band changes.
    public static func applyTalkingGestureBand(
        _ band: TalkActivityBand,
        on character: EchoCharacterNode,
        personalityIntensity: CGFloat = 1.0,
        isSeated: Bool = false
    ) {
        character.headPivot.removeAction(forKey: ActionKey.expressiveTalkHeadLoop)
        character.leftArmPivot.removeAction(forKey: ActionKey.expressiveTalkArmLoop)
        character.rightArmPivot.removeAction(forKey: ActionKey.expressiveTalkArmLoop)

        let clampedPersonality = min(max(personalityIntensity.isFinite ? personalityIntensity : 1.0, 0.70), 1.30)
        let modScale: CGFloat = 0.85 + ((clampedPersonality - 0.70) / 0.60) * 0.30
        let baseArmRest = isSeated ? sitArmAngleRadians : 0.0

        switch band {
        case .silent:
            let headReset = SKAction.rotate(toAngle: 0, duration: 0.14, shortestUnitArc: true)
            headReset.timingMode = .easeOut
            character.headPivot.run(headReset, withKey: ActionKey.expressiveTalkHeadLoop)

            let leftReset = SKAction.rotate(toAngle: -baseArmRest, duration: 0.16, shortestUnitArc: true)
            leftReset.timingMode = .easeOut
            let rightReset = SKAction.rotate(toAngle: baseArmRest, duration: 0.16, shortestUnitArc: true)
            rightReset.timingMode = .easeOut
            character.leftArmPivot.run(leftReset, withKey: ActionKey.expressiveTalkArmLoop)
            character.rightArmPivot.run(rightReset, withKey: ActionKey.expressiveTalkArmLoop)

        case .calm, .energetic:
            let headAmplitude = min(talkMaxHeadNodRadians, (band == .calm ? 0.024 : 0.046) * modScale)
            let headHalfCycle: TimeInterval = (band == .calm) ? 0.24 : 0.18
            let nodDown = SKAction.rotate(toAngle: -headAmplitude, duration: headHalfCycle, shortestUnitArc: true)
            nodDown.timingMode = .easeInEaseOut
            let nodUp = SKAction.rotate(toAngle: headAmplitude * 0.75, duration: headHalfCycle, shortestUnitArc: true)
            nodUp.timingMode = .easeInEaseOut
            character.headPivot.run(.repeatForever(.sequence([nodDown, nodUp])), withKey: ActionKey.expressiveTalkHeadLoop)

            // Outward-only (`left <= 0`, `right >= 0`) gestures bounded within `±0.16 rad` clear of torso silhouette.
            let maxArmSwing = min(talkMaxArmGestureRadians, (band == .calm ? 0.09 : 0.14) * modScale)
            let minArmSwing = max(baseArmRest, band == .calm ? 0.04 : 0.06)
            let armHalfCycle: TimeInterval = (band == .calm) ? 0.32 : 0.24

            let leftOut = SKAction.rotate(toAngle: -maxArmSwing, duration: armHalfCycle, shortestUnitArc: true)
            leftOut.timingMode = .easeInEaseOut
            let leftIn = SKAction.rotate(toAngle: -minArmSwing, duration: armHalfCycle, shortestUnitArc: true)
            leftIn.timingMode = .easeInEaseOut
            character.leftArmPivot.run(.repeatForever(.sequence([leftOut, leftIn])), withKey: ActionKey.expressiveTalkArmLoop)

            let rightIn = SKAction.rotate(toAngle: minArmSwing, duration: armHalfCycle, shortestUnitArc: true)
            rightIn.timingMode = .easeInEaseOut
            let rightOut = SKAction.rotate(toAngle: maxArmSwing, duration: armHalfCycle, shortestUnitArc: true)
            rightOut.timingMode = .easeInEaseOut
            character.rightArmPivot.run(.repeatForever(.sequence([rightIn, rightOut])), withKey: ActionKey.expressiveTalkArmLoop)
        }
    }

    /// Removes active talking actions cleanly without disturbing body/legs/shadow when seated.
    public static func stopTalkingActions(on character: EchoCharacterNode) {
        removeActions(forKey: ActionKey.expressiveTalkMouth, on: character)
        removeActions(forKey: ActionKey.expressiveTalkCore, on: character)
        removeActions(forKey: ActionKey.expressiveTalkHeadLoop, on: character)
        removeActions(forKey: ActionKey.expressiveTalkArmLoop, on: character)
        removeActions(forKey: ActionKey.expressiveTalkCoalesce, on: character)
    }

    /// Eases talk-owned face/head/arms back to seated rest or immediately resets them.
    public static func restoreTalkingToSeatedRest(
        on character: EchoCharacterNode,
        duration: TimeInterval
    ) {
        let neutralNeck = CGPoint(x: 0, y: character.configuration.neckOffsetY)
        let neutralMouth = CGPoint(x: 0, y: character.configuration.mouthVerticalOffset)
        if duration <= 0 {
            character.headPivot.position = neutralNeck
            character.headPivot.zRotation = 0
            character.leftArmPivot.zRotation = -sitArmAngleRadians
            character.rightArmPivot.zRotation = sitArmAngleRadians
            character.face.mouth.position = neutralMouth
            character.face.mouth.xScale = 1.0
            character.face.mouth.yScale = 1.0
            character.face.mouth.alpha = 1.0
            character.torso.chestCore.alpha = 0.76
            return
        }

        let headReset = SKAction.group([
            .move(to: neutralNeck, duration: duration),
            .rotate(toAngle: 0, duration: duration, shortestUnitArc: true)
        ])
        headReset.timingMode = .easeOut
        character.headPivot.run(headReset, withKey: ActionKey.postureTransition)

        let leftArmReset = SKAction.rotate(toAngle: -sitArmAngleRadians, duration: duration, shortestUnitArc: true)
        leftArmReset.timingMode = .easeOut
        let rightArmReset = SKAction.rotate(toAngle: sitArmAngleRadians, duration: duration, shortestUnitArc: true)
        rightArmReset.timingMode = .easeOut
        character.leftArmPivot.run(leftArmReset, withKey: ActionKey.postureTransition)
        character.rightArmPivot.run(rightArmReset, withKey: ActionKey.postureTransition)

        let mouthReset = SKAction.group([
            .move(to: neutralMouth, duration: duration),
            .scaleX(to: 1.0, y: 1.0, duration: duration),
            .fadeAlpha(to: 1.0, duration: duration)
        ])
        mouthReset.timingMode = .easeOut
        character.face.mouth.run(mouthReset, withKey: ActionKey.postureTransition)
        character.torso.chestCore.run(.fadeAlpha(to: 0.76, duration: duration), withKey: ActionKey.postureTransition)
    }

    /// Smoothly eases or immediately resets all rig pivots, positions, scales, and opacities back to neutral rest values.
    public static func resetToNeutral(
        on character: EchoCharacterNode,
        duration: TimeInterval,
        completion: (@MainActor () -> Void)? = nil
    ) {
        let neutralNeck = CGPoint(x: 0, y: character.configuration.neckOffsetY)
        let neutralBody = CGPoint(x: 0, y: -12.0)
        let halfSpacing = character.configuration.eyeSpacing / 2.0
        let baseEyeY = character.configuration.eyeVerticalOffset
        let neutralLeftEye = CGPoint(x: -halfSpacing, y: baseEyeY)
        let neutralRightEye = CGPoint(x: halfSpacing, y: baseEyeY)
        let neutralMouth = CGPoint(x: 0, y: character.configuration.mouthVerticalOffset)

        if duration <= 0 {
            character.bodyRoot.position = neutralBody
            character.bodyRoot.zRotation = 0
            character.bodyRoot.xScale = 1.0
            character.bodyRoot.yScale = 1.0
            character.torso.shell.setScale(1.0)
            character.torso.chestCore.setScale(1.0)
            character.torso.chestCore.alpha = 1.0
            character.headPivot.position = neutralNeck
            character.headPivot.zRotation = 0
            character.leftArmPivot.zRotation = 0
            character.rightArmPivot.zRotation = 0
            character.leftLegPivot.zRotation = 0
            character.rightLegPivot.zRotation = 0
            character.face.leftEye.position = neutralLeftEye
            character.face.leftEye.xScale = 1.0
            character.face.leftEye.yScale = 1.0
            character.face.leftEye.alpha = 1.0
            character.face.rightEye.position = neutralRightEye
            character.face.rightEye.xScale = 1.0
            character.face.rightEye.yScale = 1.0
            character.face.rightEye.alpha = 1.0
            character.face.mouth.position = neutralMouth
            character.face.mouth.xScale = 1.0
            character.face.mouth.yScale = 1.0
            character.face.mouth.alpha = 1.0
            character.shadow.ellipse.xScale = 1.0
            character.shadow.ellipse.yScale = 1.0
            completion?()
            return
        }

        let bodyReset = SKAction.group([
            .move(to: neutralBody, duration: duration),
            .rotate(toAngle: 0, duration: duration, shortestUnitArc: true),
            .scaleX(to: 1.0, y: 1.0, duration: duration)
        ])
        bodyReset.timingMode = .easeOut
        character.bodyRoot.run(bodyReset, withKey: ActionKey.resetNeutral)

        let torsoReset = SKAction.scaleX(to: 1.0, y: 1.0, duration: duration)
        torsoReset.timingMode = .easeOut
        character.torso.shell.run(torsoReset, withKey: ActionKey.resetNeutral)
        character.torso.chestCore.run(
            .group([
                .fadeAlpha(to: 1.0, duration: duration),
                .scaleX(to: 1.0, y: 1.0, duration: duration)
            ]),
            withKey: ActionKey.resetNeutral
        )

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

        let eyeDuration = duration * 0.55
        let leftEyeReset = SKAction.group([
            .move(to: neutralLeftEye, duration: eyeDuration),
            .scaleX(to: 1.0, y: 1.0, duration: eyeDuration),
            .fadeAlpha(to: 1.0, duration: eyeDuration)
        ])
        leftEyeReset.timingMode = .easeOut
        let rightEyeReset = SKAction.group([
            .move(to: neutralRightEye, duration: eyeDuration),
            .scaleX(to: 1.0, y: 1.0, duration: eyeDuration),
            .fadeAlpha(to: 1.0, duration: eyeDuration)
        ])
        rightEyeReset.timingMode = .easeOut
        character.face.leftEye.run(leftEyeReset, withKey: ActionKey.resetNeutral)
        character.face.rightEye.run(rightEyeReset, withKey: ActionKey.resetNeutral)

        let mouthReset = SKAction.group([
            .move(to: neutralMouth, duration: eyeDuration),
            .scaleX(to: 1.0, y: 1.0, duration: eyeDuration),
            .fadeAlpha(to: 1.0, duration: eyeDuration)
        ])
        mouthReset.timingMode = .easeOut
        character.face.mouth.run(mouthReset, withKey: ActionKey.resetNeutral)

        let shadowReset = SKAction.scaleX(to: 1.0, y: 1.0, duration: duration)
        shadowReset.timingMode = .easeOut
        character.shadow.ellipse.run(shadowReset, withKey: ActionKey.resetNeutral)

        if let completion {
            character.run(
                .sequence([
                    .wait(forDuration: duration),
                    .run { Task { @MainActor in completion() } }
                ]),
                withKey: ActionKey.resetNeutral
            )
        }
    }

    /// Shows or hides the visor perception indicator lens without interfering with posture or reactive channels.
    public static func setPerceivingBadgeActive(_ active: Bool, on character: EchoCharacterNode) {
        let badge = character.head.perceptionBadge
        badge.removeAction(forKey: ActionKey.perceptionBadgePulse)
        if active {
            badge.isHidden = false
            badge.alpha = 1.0
            badge.setScale(1.0)
            let pulseUp = SKAction.group([
                .fadeAlpha(to: 1.0, duration: 0.45),
                .scale(to: 1.18, duration: 0.45)
            ])
            pulseUp.timingMode = .easeInEaseOut
            let pulseDown = SKAction.group([
                .fadeAlpha(to: 0.62, duration: 0.45),
                .scale(to: 0.94, duration: 0.45)
            ])
            pulseDown.timingMode = .easeInEaseOut
            badge.run(
                .repeatForever(.sequence([pulseUp, pulseDown])),
                withKey: ActionKey.perceptionBadgePulse
            )
        } else {
            badge.alpha = 0.0
            badge.setScale(1.0)
            badge.isHidden = true
        }
    }
}
