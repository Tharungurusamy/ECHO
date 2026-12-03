import AppKit
import SpriteKit
import Testing
@testable import EchoPresence

private struct FixedSequenceRandomSource: AnimationRandomSource {
    private let values: [Double]
    private final class IndexBox: @unchecked Sendable {
        var index = 0
    }
    private let box = IndexBox()

    init(values: [Double]) {
        self.values = values.isEmpty ? [0.5] : values
    }

    func nextUnit() -> Double {
        let value = values[box.index % values.count]
        box.index += 1
        return value
    }
}

@Suite("Milestone A5 — Character Animation Engine & Natural Idle Tests")
struct CharacterAnimationTests {
    @Test("AnimationConfiguration clamps parameters within safe bounds")
    func configurationBounds() {
        let defaults = AnimationConfiguration()
        #expect(defaults.isEnabled == true)
        #expect(defaults.breathingCycleDuration >= 1.5)
        #expect(defaults.blinkMinInterval <= defaults.blinkMaxInterval)

        let clamped = AnimationConfiguration(
            breathingCycleDuration: 0.1,
            breathingTorsoScaleX: 3.0,
            breathingBodyLift: 100.0,
            blinkMinInterval: 0.01,
            blinkMaxInterval: 0.05,
            blinkDuration: 5.0,
            doubleBlinkProbability: 2.0,
            headMaxTiltRadians: 5.0
        )
        #expect(clamped.breathingCycleDuration == 1.5)
        #expect(clamped.breathingTorsoScaleX == 1.08)
        #expect(clamped.breathingBodyLift == 8.0)
        #expect(clamped.blinkMinInterval == 0.8)
        #expect(clamped.blinkMaxInterval == 0.8)
        #expect(clamped.blinkDuration == 0.5)
        #expect(clamped.doubleBlinkProbability == 0.5)
        #expect(clamped.headMaxTiltRadians == 0.25)
    }

    @Test("CharacterAnimationCoordinator starts idle loops cleanly without duplicating actions")
    @MainActor
    func startIdleAndNoDuplicateSchedules() {
        let character = EchoCharacterNode()
        let coordinator = CharacterAnimationCoordinator(
            randomSource: FixedSequenceRandomSource(values: [0.5])
        )
        #expect(coordinator.state == .stopped)
        #expect(coordinator.channelOccupancies.isEmpty)

        coordinator.attach(to: character)
        coordinator.startIdle()

        #expect(coordinator.state == .idle)
        #expect(coordinator.channelOccupancies[.arms]?.identifier == .idleBreathing)
        #expect(coordinator.channelOccupancies[.shadow]?.identifier == .idleBreathing)
        #expect(character.bodyRoot.action(forKey: CharacterAnimationActions.ActionKey.breathingBodyLift) != nil)
        #expect(character.torso.shell.action(forKey: CharacterAnimationActions.ActionKey.breathingTorso) != nil)
        #expect(character.shadow.ellipse.action(forKey: CharacterAnimationActions.ActionKey.breathingShadow) != nil)
        #expect(character.action(forKey: CharacterAnimationActions.ActionKey.blinkSchedule) != nil)
        #expect(character.action(forKey: CharacterAnimationActions.ActionKey.headMicroSchedule) != nil)
        #expect(character.action(forKey: CharacterAnimationActions.ActionKey.bodyMicroSchedule) != nil)

        // Calling startIdle() again replaces cleanly without accumulating duplicate actions.
        coordinator.startIdle()
        #expect(coordinator.state == .idle)
        #expect(character.hasActions())

        coordinator.stop(immediate: true)
        #expect(coordinator.state == .stopped)
        #expect(coordinator.channelOccupancies.isEmpty)
        #expect(character.hasActions() == false)
    }

    @Test("Channel arbitration enforces priority and interruptibility without cross-channel interference")
    @MainActor
    func channelPriorityAndArbitration() {
        let character = EchoCharacterNode()
        let coordinator = CharacterAnimationCoordinator()
        coordinator.attach(to: character)

        let talkID = AnimationIdentifier(rawValue: "future.talk")
        let nonInterruptibleTalk = AnimationRequest(
            identifier: talkID,
            channels: [.face],
            priority: .responsive,
            isInterruptible: false
        )
        #expect(coordinator.acquireChannels(for: nonInterruptibleTalk, actionKey: "talk.key") == true)
        #expect(coordinator.channelOccupancies[.face]?.identifier == talkID)

        // Lower-priority blink on .face must be rejected while talking owns .face.
        let blinkRequest = AnimationRequest(
            identifier: .idleBlink,
            channels: [.face],
            priority: .microBehaviour,
            isInterruptible: true
        )
        #expect(coordinator.acquireChannels(for: blinkRequest, actionKey: "blink.key") == false)
        #expect(coordinator.channelOccupancies[.face]?.identifier == talkID)

        // Non-conflicting .head request still succeeds concurrently.
        let headRequest = AnimationRequest(
            identifier: .idleHeadMicroMove,
            channels: [.head],
            priority: .ambientIdle,
            isInterruptible: true
        )
        #expect(coordinator.acquireChannels(for: headRequest, actionKey: "head.key") == true)
        #expect(coordinator.channelOccupancies[.head]?.identifier == .idleHeadMicroMove)

        // Higher-priority override on .face preempts even non-interruptible lower priority.
        let criticalID = AnimationIdentifier(rawValue: "override.react")
        let criticalRequest = AnimationRequest(
            identifier: criticalID,
            channels: [.face, .head],
            priority: .critical,
            isInterruptible: true
        )
        #expect(coordinator.acquireChannels(for: criticalRequest, actionKey: "critical.key") == true)
        #expect(coordinator.channelOccupancies[.face]?.identifier == criticalID)
        #expect(coordinator.channelOccupancies[.head]?.identifier == criticalID)

        coordinator.cancelAnimation(identifier: criticalID)
        #expect(coordinator.channelOccupancies.isEmpty)
    }

    @Test("Deterministic triggers run blink, head micro-movement, and body micro-shift on correct rig nodes")
    @MainActor
    func deterministicIdleTriggers() {
        let character = EchoCharacterNode()
        // 0.05 < doubleBlinkProbability (0.16) triggers double blink cleanly; subsequent values drive tilt/shift.
        let coordinator = CharacterAnimationCoordinator(
            randomSource: FixedSequenceRandomSource(values: [0.5, 0.5, 0.5, 0.05, 0.8, 0.25, 0.75, 0.9, 0.1])
        )
        coordinator.attach(to: character)
        coordinator.startIdle()

        #expect(coordinator.triggerBlinkIfPermitted() == true)
        #expect(coordinator.channelOccupancies[.face]?.identifier == .idleBlink)
        #expect(character.face.leftEye.action(forKey: CharacterAnimationActions.ActionKey.blinkLeftEye) != nil)
        #expect(character.face.rightEye.action(forKey: CharacterAnimationActions.ActionKey.blinkRightEye) != nil)

        #expect(coordinator.triggerHeadMicroMoveIfPermitted() == true)
        #expect(coordinator.channelOccupancies[.head]?.identifier == .idleHeadMicroMove)
        #expect(character.headPivot.action(forKey: CharacterAnimationActions.ActionKey.headMicroMove) != nil)

        #expect(coordinator.triggerBodyMicroShiftIfPermitted() == true)
        #expect(coordinator.channelOccupancies[.body]?.identifier == .idleBodyMicroShift)
        #expect(character.bodyRoot.action(forKey: CharacterAnimationActions.ActionKey.bodyMicroShift) != nil)

        // Breathing Y-axis and bodyShift X-axis coexist cleanly without wiping each other out.
        #expect(character.bodyRoot.action(forKey: CharacterAnimationActions.ActionKey.breathingBodyLift) != nil)

        coordinator.stop(immediate: true)
    }

    @Test("Pause and resume suspend idle schedules cleanly when hidden and restore without stacking")
    @MainActor
    func visibilityPauseResumeAndCleanup() throws {
        let hostView = DesktopContentView(frame: NSRect(x: 0, y: 0, width: 240, height: 240))
        let renderer = DesktopRenderer()
        renderer.attach(to: hostView)

        let scene = try #require(renderer.scene)
        let character = try #require(scene.activeContentNode as? EchoCharacterNode)
        let coordinator = scene.animationCoordinator

        #expect(coordinator.state == .idle)
        #expect(character.action(forKey: CharacterAnimationActions.ActionKey.blinkSchedule) != nil)

        // Hide window -> animation coordinator & SpriteKit pause, schedules removed, rig resets neutral.
        renderer.setVisible(false)
        #expect(coordinator.state == .paused)
        #expect(renderer.isPaused == true)
        #expect(character.action(forKey: CharacterAnimationActions.ActionKey.blinkSchedule) == nil)
        #expect(character.action(forKey: CharacterAnimationActions.ActionKey.headMicroSchedule) == nil)
        #expect(character.torso.shell.action(forKey: CharacterAnimationActions.ActionKey.breathingTorso) == nil)
        #expect(coordinator.triggerBlinkIfPermitted() == false)
        #expect(coordinator.triggerHeadMicroMoveIfPermitted() == false)

        // Re-show window -> resumes cleanly with fresh schedules.
        renderer.setVisible(true)
        #expect(coordinator.state == .idle)
        #expect(renderer.isPaused == false)
        #expect(character.action(forKey: CharacterAnimationActions.ActionKey.blinkSchedule) != nil)
        #expect(character.torso.shell.action(forKey: CharacterAnimationActions.ActionKey.breathingTorso) != nil)

        renderer.shutdown()
        #expect(coordinator.state == .stopped)
        #expect(coordinator.channelOccupancies.isEmpty)
        #expect(character.hasActions() == false)
        #expect(character.bodyRoot.hasActions() == false)
        #expect(character.headPivot.hasActions() == false)
    }

    @Test("Sit posture lowers body, keeps head/face free for gaze and blinks, and restores neutral on exit")
    @MainActor
    func postureSitEntryExitAndGazeBlinkCompatibility() {
        let character = EchoCharacterNode()
        let coordinator = CharacterAnimationCoordinator(
            randomSource: FixedSequenceRandomSource(values: [0.5, 0.5, 0.5, 0.8])
        )
        coordinator.attach(to: character)
        coordinator.startIdle()

        // Smooth transition enters responsive `.transitioning(to: .postureSit)` without locking head or face.
        #expect(coordinator.enterSit() == true)
        #expect(coordinator.state == .transitioning(to: .postureSit))
        #expect(coordinator.posture == .sitting)
        #expect(coordinator.channelOccupancies[.body]?.identifier == .postureSit)
        #expect(coordinator.channelOccupancies[.legs]?.identifier == .postureSit)
        #expect(coordinator.channelOccupancies[.arms]?.identifier == .postureSit)
        #expect(coordinator.channelOccupancies[.shadow]?.identifier == .postureSit)
        #expect(coordinator.channelOccupancies[.head] == nil)
        #expect(coordinator.channelOccupancies[.face] == nil)

        // Hover cursor gaze works concurrently without evicting sit posture.
        coordinator.handleInteractionEvent(.cursorGazeUpdated(normalizedOffset: CGPoint(x: 0.6, y: 0.2)))
        #expect(coordinator.channelOccupancies[.head]?.identifier == .interactionGaze)
        #expect(coordinator.channelOccupancies[.body]?.identifier == .postureSit)

        // Return to neutral, then enter sit immediately to verify settled geometry, posture breathing, and blink support.
        #expect(coordinator.exitPostureToIdle(immediate: true) == true)
        #expect(coordinator.enterSit(immediate: true) == true)
        #expect(coordinator.state == .animating(.postureSit))
        #expect(coordinator.posture == .sitting)
        #expect(abs(character.bodyRoot.position.y - CharacterAnimationActions.sitBodyY) < 0.001)
        #expect(abs(character.leftLegPivot.zRotation - (-CharacterAnimationActions.sitLegAngleRadians)) < 0.001)
        #expect(abs(character.rightLegPivot.zRotation - CharacterAnimationActions.sitLegAngleRadians) < 0.001)
        #expect(abs(character.leftArmPivot.zRotation - (-CharacterAnimationActions.sitArmAngleRadians)) < 0.001)
        #expect(abs(character.rightArmPivot.zRotation - CharacterAnimationActions.sitArmAngleRadians) < 0.001)
        #expect(abs(character.shadow.ellipse.xScale - CharacterAnimationActions.sitShadowXScale) < 0.001)
        #expect(character.bodyRoot.action(forKey: CharacterAnimationActions.ActionKey.breathingBodyLift) != nil)
        #expect(character.torso.shell.action(forKey: CharacterAnimationActions.ActionKey.breathingTorso) != nil)
        #expect(coordinator.triggerBlinkIfPermitted() == true)
        #expect(coordinator.channelOccupancies[.face]?.identifier == .idleBlink)

        // Exiting posture restores neutral baseline cleanly.
        #expect(coordinator.exitPostureToIdle(immediate: true) == true)
        #expect(coordinator.state == .idle)
        #expect(coordinator.posture == .neutral)
        #expect(abs(character.bodyRoot.position.y - (-12.0)) < 0.001)
        #expect(abs(character.leftLegPivot.zRotation) < 0.001)
        #expect(abs(character.rightLegPivot.zRotation) < 0.001)
        #expect(abs(character.shadow.ellipse.xScale - 1.0) < 0.001)

        coordinator.stop(immediate: true)
    }

    @Test("Sleep posture dims eyes/core, claims all channels at postureSustained, and suppresses idle blinks and micro-moves")
    @MainActor
    func postureSleepEntryWakeAndArbitrationSuppression() {
        let character = EchoCharacterNode()
        let coordinator = CharacterAnimationCoordinator(
            randomSource: FixedSequenceRandomSource(values: [0.5])
        )
        coordinator.attach(to: character)
        coordinator.startIdle()

        #expect(coordinator.enterSleep() == true)
        #expect(coordinator.state == .transitioning(to: .postureSleep))
        #expect(coordinator.posture == .sleeping)
        for channel in AnimationChannel.allCases {
            #expect(coordinator.channelOccupancies[channel]?.identifier == .postureSleep)
            #expect(coordinator.channelOccupancies[channel]?.priority == .postureSustained)
        }

        // Blinks, head micro-moves, body shifts, and lower-priority face requests are suppressed during sleep.
        #expect(coordinator.triggerBlinkIfPermitted() == false)
        #expect(coordinator.triggerHeadMicroMoveIfPermitted() == false)
        #expect(coordinator.triggerBodyMicroShiftIfPermitted() == false)
        let contestedBlink = AnimationRequest(
            identifier: .idleBlink,
            channels: [.face],
            priority: .microBehaviour,
            isInterruptible: true
        )
        #expect(coordinator.acquireChannels(for: contestedBlink, actionKey: "test.blink") == false)

        // Verify immediate settled sleep pose geometry & visual dimming, then full neutral restoration on exit.
        #expect(coordinator.exitPostureToIdle(immediate: true) == true)
        #expect(coordinator.enterSleep(immediate: true) == true)
        #expect(coordinator.state == .animating(.postureSleep))
        #expect(abs(character.bodyRoot.position.y - CharacterAnimationActions.sleepBodyY) < 0.001)
        #expect(abs(character.bodyRoot.zRotation - CharacterAnimationActions.sleepDroopRadians) < 0.001)
        #expect(abs(character.face.leftEye.yScale - CharacterAnimationActions.sleepEyeYScale) < 0.001)
        #expect(abs(character.face.leftEye.alpha - CharacterAnimationActions.sleepEyeAlpha) < 0.001)
        #expect(abs(character.face.rightEye.yScale - CharacterAnimationActions.sleepEyeYScale) < 0.001)
        #expect(abs(character.face.mouth.alpha - CharacterAnimationActions.sleepMouthAlpha) < 0.001)
        #expect(abs(character.torso.chestCore.alpha - CharacterAnimationActions.sleepCoreAlpha) < 0.001)
        #expect(abs(character.shadow.ellipse.xScale - CharacterAnimationActions.sleepShadowXScale) < 0.001)

        #expect(coordinator.exitPostureToIdle(immediate: true) == true)
        #expect(coordinator.state == .idle)
        #expect(coordinator.posture == .neutral)
        #expect(abs(character.face.leftEye.yScale - 1.0) < 0.001)
        #expect(abs(character.face.leftEye.alpha - 1.0) < 0.001)
        #expect(abs(character.face.mouth.alpha - 1.0) < 0.001)
        #expect(abs(character.torso.chestCore.alpha - 1.0) < 0.001)

        coordinator.stop(immediate: true)
    }

    @Test("Movement, drag, and tap immediately preempt sustained postures cleanly without orphaned visual artifacts")
    @MainActor
    func posturePreemptionAndResetHardening() {
        let character = EchoCharacterNode()
        let coordinator = CharacterAnimationCoordinator(
            randomSource: FixedSequenceRandomSource(values: [0.5])
        )
        coordinator.attach(to: character)
        coordinator.startIdle()

        // 1. Walk preempts sit cleanly.
        #expect(coordinator.enterSit(immediate: true) == true)
        coordinator.handleMovementEvent(.started(direction: .right, speed: 120))
        #expect(coordinator.state == .animating(.locomotionWalk))
        #expect(coordinator.posture == .neutral)
        #expect(abs(character.shadow.ellipse.xScale - 1.0) < 0.001)
        coordinator.handleMovementEvent(.ended(outcome: .arrived(finalOrigin: CGPoint(x: 100, y: 100))))
        #expect(coordinator.state == .idle)

        // 2. Drag preempts sleep and immediately wakes eyes/core visuals.
        #expect(coordinator.enterSleep(immediate: true) == true)
        coordinator.handleInteractionEvent(.dragStarted)
        #expect(coordinator.state == .animating(.interactionPickedUp))
        #expect(coordinator.posture == .neutral)
        #expect(abs(character.face.leftEye.yScale - 1.0) < 0.001)
        #expect(abs(character.face.leftEye.alpha - 1.0) < 0.001)
        #expect(abs(character.torso.chestCore.alpha - 1.0) < 0.001)
        coordinator.handleInteractionEvent(.dragEnded)
        #expect(coordinator.state == .idle)

        // 3. Tap preempts sleep cleanly.
        #expect(coordinator.enterSleep(immediate: true) == true)
        coordinator.handleInteractionEvent(.tapTriggered)
        #expect(coordinator.state == .animating(.interactionTapReact))
        #expect(coordinator.posture == .neutral)
        coordinator.stop(immediate: true)

        // 4. Hardened resetToNeutral restores all disturbed eye, mouth, core, head, limb, and shadow fields.
        character.face.leftEye.position = CGPoint(x: 99, y: -99)
        character.face.leftEye.xScale = 0.5
        character.face.leftEye.yScale = 0.2
        character.face.leftEye.alpha = 0.25
        character.face.mouth.alpha = 0.3
        character.face.mouth.xScale = 0.7
        character.torso.chestCore.alpha = 0.2
        character.shadow.ellipse.xScale = 1.4
        CharacterAnimationActions.resetToNeutral(on: character, duration: 0)
        #expect(abs(character.face.leftEye.position.x - (-character.configuration.eyeSpacing / 2.0)) < 0.001)
        #expect(abs(character.face.leftEye.xScale - 1.0) < 0.001)
        #expect(abs(character.face.leftEye.yScale - 1.0) < 0.001)
        #expect(abs(character.face.leftEye.alpha - 1.0) < 0.001)
        #expect(abs(character.face.mouth.alpha - 1.0) < 0.001)
        #expect(abs(character.face.mouth.xScale - 1.0) < 0.001)
        #expect(abs(character.torso.chestCore.alpha - 1.0) < 0.001)
        #expect(abs(character.shadow.ellipse.xScale - 1.0) < 0.001)
    }

    @Test("Pause/resume cleans all managed targets and 100 rapid posture switches leave zero orphaned SKActions")
    @MainActor
    func posturePauseResumeAndRapidTransitionStress() {
        let character = EchoCharacterNode()
        let coordinator = CharacterAnimationCoordinator(
            randomSource: FixedSequenceRandomSource(values: [0.5])
        )
        coordinator.attach(to: character)
        coordinator.startIdle()

        // Pause while sitting -> zero actions anywhere, then resume restores sit smoothly.
        #expect(coordinator.enterSit(immediate: true) == true)
        coordinator.pause()
        #expect(coordinator.state == .paused)
        #expect(coordinator.posture == .neutral)
        #expect(coordinator.channelOccupancies.isEmpty)
        for target in CharacterAnimationActions.allAnimationTargets(on: character) {
            #expect(target.hasActions() == false)
        }

        coordinator.resume()
        #expect(coordinator.posture == .sitting)
        #expect(coordinator.state == .transitioning(to: .postureSit))

        // 100 rapid alternating posture transitions + immediate stop -> zero leaked actions.
        for iteration in 0..<100 {
            switch iteration % 3 {
            case 0:
                _ = coordinator.enterSit()
            case 1:
                _ = coordinator.enterSleep()
            default:
                _ = coordinator.exitPostureToIdle()
            }
        }
        #expect(coordinator.enterSleep() == true)
        #expect(coordinator.posture == .sleeping)

        coordinator.stop(immediate: true)
        #expect(coordinator.state == .stopped)
        #expect(coordinator.posture == .neutral)
        #expect(coordinator.channelOccupancies.isEmpty)
        for target in CharacterAnimationActions.allAnimationTargets(on: character) {
            #expect(target.hasActions() == false)
        }
    }

    @Test("Greet runs at responsive priority across all channels, enforces bounds, updates state before callback, and guards stale completions")
    @MainActor
    func expressiveGreetBehaviorBoundsCompletionAndPreemption() {
        let character = EchoCharacterNode()
        let coordinator = CharacterAnimationCoordinator(
            randomSource: FixedSequenceRandomSource(values: [0.5])
        )
        coordinator.attach(to: character)
        coordinator.startIdle()

        var callbackCount = 0
        var observedStateAtCallback: AnimationLifecycleState?
        var observedPostureAtCallback: ExpressivePostureState?
        coordinator.onGreetCompleted = {
            callbackCount += 1
            observedStateAtCallback = coordinator.state
            observedPostureAtCallback = coordinator.posture
        }

        // Animated entry claims all 6 channels at `.responsive`, interruptible, and blocks cursor gaze.
        #expect(coordinator.greet() == true)
        #expect(coordinator.state == .animating(.expressiveGreet))
        for channel in AnimationChannel.allCases {
            #expect(coordinator.channelOccupancies[channel]?.identifier == .expressiveGreet)
            #expect(coordinator.channelOccupancies[channel]?.priority == .responsive)
            #expect(coordinator.channelOccupancies[channel]?.isInterruptible == true)
        }
        coordinator.handleInteractionEvent(.cursorGazeUpdated(normalizedOffset: CGPoint(x: 0.8, y: 0.2)))
        #expect(coordinator.channelOccupancies[.head]?.identifier == .expressiveGreet)

        // Preemption by drag cancels greet immediately and prevents callback invocation.
        coordinator.handleInteractionEvent(.dragStarted)
        #expect(coordinator.state == .animating(.interactionPickedUp))
        #expect(coordinator.suspendedPosture == .neutral)
        #expect(callbackCount == 0)
        #expect(character.action(forKey: CharacterAnimationActions.ActionKey.expressiveGreet) == nil)
        coordinator.handleInteractionEvent(.dragEnded)
        #expect(coordinator.state == .idle)

        // Check bounded reactionIntensity clamping and geometry bounds directly on immediate greet pose.
        coordinator.updateReactionIntensity(2.5)
        #expect(coordinator.reactionIntensity == 1.30)
        CharacterAnimationActions.runGreet(
            on: character,
            configuration: coordinator.configuration,
            intensity: coordinator.reactionIntensity,
            immediate: true
        )
        #expect(character.rightArmPivot.zRotation >= 1.65 && character.rightArmPivot.zRotation <= 2.10)
        #expect(character.bodyRoot.position.y > -12.0 && character.bodyRoot.position.y <= -7.44)
        #expect(character.face.mouth.xScale <= 1.25 && character.face.mouth.yScale <= 1.25)

        // Completion ordering: state becomes `.idle` before `onGreetCompleted` fires.
        coordinator.startIdle()
        #expect(coordinator.greet(immediate: true) == true)
        #expect(callbackCount == 1)
        #expect(observedStateAtCallback == .idle)
        #expect(observedPostureAtCallback == .neutral)

        // Wake from sleep: greeting wakes ECHO to neutral rather than returning to sleep.
        #expect(coordinator.enterSleep(immediate: true) == true)
        #expect(coordinator.greet(immediate: true) == true)
        #expect(callbackCount == 2)
        #expect(coordinator.state == .idle)
        #expect(coordinator.posture == .neutral)

        coordinator.stop(immediate: true)
    }

    @Test("Listen settles calmly, protects attentive head pose from gaze, permits natural blinking, and supports direct transitions")
    @MainActor
    func expressiveListenBehaviorBlinksGazeAndTransitions() {
        let character = EchoCharacterNode()
        let coordinator = CharacterAnimationCoordinator(
            randomSource: FixedSequenceRandomSource(values: [0.5, 0.8])
        )
        coordinator.attach(to: character)
        coordinator.startIdle()

        // Smooth entry enters `.transitioning(to: .expressiveListen)` without claiming `.face`.
        #expect(coordinator.enterListen() == true)
        #expect(coordinator.state == .transitioning(to: .expressiveListen))
        #expect(coordinator.channelOccupancies[.head]?.identifier == .expressiveListen)
        #expect(coordinator.channelOccupancies[.body]?.identifier == .expressiveListen)
        #expect(coordinator.channelOccupancies[.face] == nil)

        // Cursor gaze is suppressed because `.head` is held at `.responsive` > `.microBehaviour`.
        coordinator.handleInteractionEvent(.cursorGazeUpdated(normalizedOffset: CGPoint(x: 0.9, y: -0.4)))
        #expect(coordinator.channelOccupancies[.head]?.identifier == .expressiveListen)

        // Immediate settle checks target pose, restrained intensity invariance, core pulse loop, and natural blink permission.
        #expect(coordinator.exitExpressiveToIdle(immediate: true) == true)
        coordinator.updateReactionIntensity(1.30)
        #expect(coordinator.enterListen(immediate: true) == true)
        #expect(coordinator.state == .animating(.expressiveListen))
        #expect(abs(character.bodyRoot.position.y - CharacterAnimationActions.listenBodyY) < 0.001)
        #expect(character.headPivot.zRotation >= 0.070 && character.headPivot.zRotation <= 0.090)
        #expect(abs(character.leftArmPivot.zRotation - (-CharacterAnimationActions.listenArmAngleRadians)) < 0.001)
        #expect(abs(character.rightArmPivot.zRotation - CharacterAnimationActions.listenArmAngleRadians) < 0.001)
        #expect(character.torso.chestCore.action(forKey: CharacterAnimationActions.ActionKey.expressiveListenCore) != nil)
        #expect(coordinator.triggerBlinkIfPermitted() == true)
        #expect(coordinator.channelOccupancies[.face]?.identifier == .idleBlink)

        // Direct transitions into think and back into listen work seamlessly.
        #expect(coordinator.enterThink(immediate: true) == true)
        #expect(coordinator.state == .animating(.expressiveThink))
        #expect(coordinator.enterListen(immediate: true) == true)
        #expect(coordinator.state == .animating(.expressiveListen))
        // Face restored open and unshifted after exiting think.
        #expect(abs(character.face.leftEye.yScale - 1.0) < 0.001)
        #expect(abs(character.face.mouth.xScale - 1.0) < 0.001)

        // Preemption by walk cleans expressive state.
        coordinator.handleMovementEvent(.started(direction: .left, speed: 110))
        #expect(coordinator.state == .animating(.locomotionWalk))
        #expect(coordinator.suspendedPosture == .neutral)

        coordinator.stop(immediate: true)
    }

    @Test("Think positions outward arm and upward eyes safely inside visor, locks head/face, and restores visuals on exit")
    @MainActor
    func expressiveThinkBehaviorPoseChannelLockAndTransitions() {
        let character = EchoCharacterNode()
        let coordinator = CharacterAnimationCoordinator(
            randomSource: FixedSequenceRandomSource(values: [0.5])
        )
        coordinator.attach(to: character)
        coordinator.startIdle()

        #expect(coordinator.enterThink() == true)
        #expect(coordinator.state == .transitioning(to: .expressiveThink))
        for channel in AnimationChannel.allCases {
            #expect(coordinator.channelOccupancies[channel]?.identifier == .expressiveThink)
            #expect(coordinator.channelOccupancies[channel]?.priority == .responsive)
        }
        #expect(coordinator.triggerBlinkIfPermitted() == false)
        coordinator.handleInteractionEvent(.cursorGazeUpdated(normalizedOffset: CGPoint(x: -1.0, y: 0.0)))
        #expect(coordinator.channelOccupancies[.head]?.identifier == .expressiveThink)

        // Settle and verify rig geometry & visor containment.
        #expect(coordinator.exitExpressiveToIdle(immediate: true) == true)
        #expect(coordinator.enterThink(immediate: true) == true)
        #expect(coordinator.state == .animating(.expressiveThink))
        #expect(abs(character.bodyRoot.position.y - CharacterAnimationActions.thinkBodyY) < 0.001)
        #expect(abs(character.bodyRoot.zRotation - CharacterAnimationActions.thinkBodyLeanRadians) < 0.001)
        #expect(character.headPivot.zRotation < 0)
        // Right arm swings outward (`> 0`) clear of torso silhouette; left arm stays outward (`< 0`).
        #expect(character.rightArmPivot.zRotation > 0.35 && character.rightArmPivot.zRotation < 0.70)
        #expect(character.leftArmPivot.zRotation < 0)
        // Eyes remain safely inside 52x32 visor bounds.
        let visorHalfW = character.configuration.visorSize.width / 2.0
        let visorHalfH = character.configuration.visorSize.height / 2.0
        #expect(abs(character.face.leftEye.position.x) < visorHalfW)
        #expect(abs(character.face.rightEye.position.x) < visorHalfW)
        #expect(abs(character.face.leftEye.position.y) < visorHalfH)
        #expect(abs(character.face.mouth.xScale - CharacterAnimationActions.thinkMouthScaleX) < 0.001)
        #expect(abs(character.face.mouth.yScale - CharacterAnimationActions.thinkMouthScaleY) < 0.001)
        #expect(character.torso.chestCore.action(forKey: CharacterAnimationActions.ActionKey.expressiveThinkLoop) != nil)
        #expect(character.headPivot.action(forKey: CharacterAnimationActions.ActionKey.expressiveThinkLoop) != nil)
        #expect(coordinator.triggerBlinkIfPermitted() == false)

        // Think -> greet completes cleanly back to neutral.
        #expect(coordinator.greet(immediate: true) == true)
        #expect(coordinator.state == .idle)
        #expect(abs(character.face.leftEye.position.x - (-character.configuration.eyeSpacing / 2.0)) < 0.001)
        #expect(abs(character.face.mouth.xScale - 1.0) < 0.001)

        coordinator.stop(immediate: true)
    }

    @Test("Posture suspension restores sit/neutral across all reactive combinations and clears safely on interruption/pause/stress")
    @MainActor
    func postureRestorationFullMatrixAndRapidTransitionStress() {
        let character = EchoCharacterNode()
        let coordinator = CharacterAnimationCoordinator(
            randomSource: FixedSequenceRandomSource(values: [0.5])
        )
        coordinator.attach(to: character)
        coordinator.startIdle()

        // 1. sit -> greet -> sit
        #expect(coordinator.enterSit(immediate: true) == true)
        #expect(coordinator.greet(immediate: true) == true)
        #expect(coordinator.posture == .sitting)
        #expect(coordinator.state == .animating(.postureSit))
        #expect(coordinator.suspendedPosture == .neutral)

        // 2. sit -> listen -> sit
        #expect(coordinator.enterListen(immediate: true) == true)
        #expect(coordinator.suspendedPosture == .sitting)
        #expect(coordinator.exitExpressiveToIdle(immediate: true) == true)
        #expect(coordinator.posture == .sitting)
        #expect(coordinator.state == .animating(.postureSit))

        // 3. sit -> think -> sit
        #expect(coordinator.enterThink(immediate: true) == true)
        #expect(coordinator.suspendedPosture == .sitting)
        #expect(coordinator.exitExpressiveToIdle(immediate: true) == true)
        #expect(coordinator.posture == .sitting)
        #expect(coordinator.state == .animating(.postureSit))

        // 4. Chained reactive transitions preserve original `.sitting` target:
        //    sit -> listen -> think -> sit
        #expect(coordinator.enterListen(immediate: true) == true)
        #expect(coordinator.enterThink(immediate: true) == true)
        #expect(coordinator.suspendedPosture == .sitting)
        #expect(coordinator.exitExpressiveToIdle(immediate: true) == true)
        #expect(coordinator.posture == .sitting)

        //    sit -> think -> listen -> sit
        #expect(coordinator.enterThink(immediate: true) == true)
        #expect(coordinator.enterListen(immediate: true) == true)
        #expect(coordinator.suspendedPosture == .sitting)
        #expect(coordinator.exitExpressiveToIdle(immediate: true) == true)
        #expect(coordinator.posture == .sitting)

        // 5. neutral -> {greet, listen, think} -> neutral
        #expect(coordinator.exitPostureToIdle(immediate: true) == true)
        #expect(coordinator.greet(immediate: true) == true)
        #expect(coordinator.posture == .neutral && coordinator.state == .idle)
        #expect(coordinator.enterListen(immediate: true) == true)
        #expect(coordinator.exitExpressiveToIdle(immediate: true) == true)
        #expect(coordinator.posture == .neutral && coordinator.state == .idle)
        #expect(coordinator.enterThink(immediate: true) == true)
        #expect(coordinator.exitExpressiveToIdle(immediate: true) == true)
        #expect(coordinator.posture == .neutral && coordinator.state == .idle)

        // 6. sleep -> {listen, think} -> neutral (wakes instead of restoring sleep)
        #expect(coordinator.enterSleep(immediate: true) == true)
        #expect(coordinator.enterListen(immediate: true) == true)
        #expect(coordinator.suspendedPosture == .neutral)
        #expect(coordinator.exitExpressiveToIdle(immediate: true) == true)
        #expect(coordinator.posture == .neutral && coordinator.state == .idle)

        #expect(coordinator.enterSleep(immediate: true) == true)
        #expect(coordinator.enterThink(immediate: true) == true)
        #expect(coordinator.suspendedPosture == .neutral)
        #expect(coordinator.exitExpressiveToIdle(immediate: true) == true)
        #expect(coordinator.posture == .neutral && coordinator.state == .idle)

        // 7. Drag or Pause invalidates suspended posture cleanly (no stale sitting restoration).
        #expect(coordinator.enterSit(immediate: true) == true)
        #expect(coordinator.enterListen(immediate: true) == true)
        #expect(coordinator.suspendedPosture == .sitting)
        coordinator.handleInteractionEvent(.dragStarted)
        #expect(coordinator.suspendedPosture == .neutral)
        coordinator.handleInteractionEvent(.dragEnded)
        #expect(coordinator.posture == .neutral && coordinator.state == .idle)

        #expect(coordinator.enterSit(immediate: true) == true)
        #expect(coordinator.enterThink(immediate: true) == true)
        coordinator.pause()
        #expect(coordinator.state == .paused)
        #expect(coordinator.suspendedPosture == .neutral)
        for target in CharacterAnimationActions.allAnimationTargets(on: character) {
            #expect(target.hasActions() == false)
        }
        coordinator.resume()
        #expect(coordinator.state == .idle)
        #expect(coordinator.posture == .neutral)

        // 8. 120-step rapid transition stress mix followed by stop leaves zero leaked actions.
        for step in 0..<120 {
            switch step % 6 {
            case 0: _ = coordinator.enterSit()
            case 1: _ = coordinator.enterListen()
            case 2: _ = coordinator.enterThink()
            case 3: _ = coordinator.greet()
            case 4: _ = coordinator.enterSleep()
            default: _ = coordinator.exitExpressiveToIdle()
            }
        }
        coordinator.stop(immediate: true)
        #expect(coordinator.state == .stopped)
        #expect(coordinator.posture == .neutral)
        #expect(coordinator.suspendedPosture == .neutral)
        #expect(coordinator.channelOccupancies.isEmpty)
        for target in CharacterAnimationActions.allAnimationTargets(on: character) {
            #expect(target.hasActions() == false)
        }
    }

    @Test("Talk intensity clamping handles normal, negative, overflowing, NaN, and infinity inputs within audited visor bounds")
    @MainActor
    func talkingClampingAndEnvelopeGeometryBounds() {
        #expect(CharacterAnimationActions.clampTalkIntensity(0.0) == 0.0)
        #expect(CharacterAnimationActions.clampTalkIntensity(0.5) == 0.5)
        #expect(CharacterAnimationActions.clampTalkIntensity(1.0) == 1.0)
        #expect(CharacterAnimationActions.clampTalkIntensity(-0.5) == 0.0)
        #expect(CharacterAnimationActions.clampTalkIntensity(2.5) == 1.0)
        #expect(CharacterAnimationActions.clampTalkIntensity(.nan) == 0.0)
        #expect(CharacterAnimationActions.clampTalkIntensity(.infinity) == 1.0)
        #expect(CharacterAnimationActions.clampTalkIntensity(-.infinity) == 0.0)

        let config = AnimationConfiguration(
            talkIntensityDeadband: 0.0001,
            talkMinUpdateInterval: 5.0,
            talkTweenDuration: 2.0
        )
        #expect(config.talkIntensityDeadband == 0.005)
        #expect(config.talkMinUpdateInterval == 0.25)
        #expect(config.talkTweenDuration == 0.25)

        let character = EchoCharacterNode()
        for personalityIntensity in [CGFloat(0.70), 1.0, 1.30] {
            for raw in [CGFloat(0.0), 0.5, 1.0, -1.0, 4.0, .nan, .infinity, -.infinity] {
                let clamped = CharacterAnimationActions.clampTalkIntensity(raw)
                CharacterAnimationActions.applyTalkingEnvelope(
                    on: character,
                    clampedIntensity: clamped,
                    personalityIntensity: personalityIntensity,
                    duration: 0
                )
                #expect(character.face.mouth.yScale.isFinite && character.face.mouth.xScale.isFinite)
                #expect(character.face.mouth.yScale >= 0.9999 && character.face.mouth.yScale <= CharacterAnimationActions.talkMaxMouthScaleY + 0.0001)
                #expect(character.face.mouth.xScale >= CharacterAnimationActions.talkMinMouthScaleX - 0.0001 && character.face.mouth.xScale <= 1.0001)
                #expect(abs(character.face.mouth.alpha - 1.0) < 0.0001)
                #expect(character.torso.chestCore.alpha >= CharacterAnimationActions.talkCoreMinAlpha - 0.0001)
                #expect(character.torso.chestCore.alpha <= CharacterAnimationActions.talkCoreMaxAlpha + 0.0001)
            }
        }
    }

    @Test("Talk owns face/head/arms non-interruptibly at responsive priority, preserves A5 contract, and handles arbitration and transitions")
    @MainActor
    func talkingStateArbitrationAndTransitions() {
        let character = EchoCharacterNode()
        let coordinator = CharacterAnimationCoordinator(
            randomSource: FixedSequenceRandomSource(values: [0.5])
        )
        coordinator.attach(to: character)
        coordinator.startIdle()

        #expect(coordinator.startTalking(intensity: 0.65) == true)
        #expect(coordinator.state == .animating(.expressiveTalk))
        #expect(coordinator.currentTalkIntensity == 0.65)
        #expect(coordinator.channelOccupancies[.face]?.identifier == .expressiveTalk)
        #expect(coordinator.channelOccupancies[.head]?.identifier == .expressiveTalk)
        #expect(coordinator.channelOccupancies[.arms]?.identifier == .expressiveTalk)
        #expect(coordinator.channelOccupancies[.face]?.priority == .responsive)
        #expect(coordinator.channelOccupancies[.face]?.isInterruptible == false)

        // Lower and equal-priority competitors are cleanly rejected atomically with zero partial ownership.
        #expect(coordinator.triggerBlinkIfPermitted() == false)
        coordinator.handleInteractionEvent(.cursorGazeUpdated(normalizedOffset: CGPoint(x: 0.8, y: 0.3)))
        #expect(coordinator.channelOccupancies[.head]?.identifier == .expressiveTalk)

        coordinator.handleMovementEvent(.started(direction: .right, speed: 120))
        #expect(coordinator.state == .animating(.expressiveTalk))
        #expect(coordinator.channelOccupancies[.legs] == nil)
        #expect(coordinator.channelOccupancies[.arms]?.identifier == .expressiveTalk)

        // High-priority drag preempts talking immediately.
        coordinator.handleInteractionEvent(.dragStarted)
        #expect(coordinator.state == .animating(.interactionPickedUp))
        #expect(coordinator.suspendedPosture == .neutral)
        #expect(coordinator.currentTalkIntensity == 0.0)
        coordinator.handleInteractionEvent(.dragEnded)
        #expect(coordinator.state == .idle)

        // Explicit transitions: sleep -> talk -> wake idle, listen -> talk -> think -> talk -> greet -> talk -> sit -> sleep.
        #expect(coordinator.enterSleep(immediate: true) == true)
        #expect(coordinator.startTalking(intensity: 0.4) == true)
        #expect(coordinator.suspendedPosture == .neutral)
        #expect(coordinator.stopTalking(immediate: true) == true)
        #expect(coordinator.state == .idle && coordinator.posture == .neutral)

        #expect(coordinator.enterListen(immediate: true) == true)
        #expect(coordinator.startTalking(intensity: 0.8) == true)
        #expect(coordinator.state == .animating(.expressiveTalk))
        #expect(coordinator.enterThink(immediate: true) == true)
        #expect(coordinator.state == .animating(.expressiveThink))
        #expect(coordinator.startTalking(intensity: 0.5) == true)
        #expect(coordinator.greet(immediate: true) == true)
        #expect(coordinator.state == .idle)
        #expect(coordinator.startTalking(intensity: 0.5) == true)
        #expect(coordinator.enterSleep(immediate: true) == true)
        #expect(coordinator.state == .animating(.postureSleep))
        #expect(coordinator.startTalking(intensity: 0.5) == true)
        #expect(coordinator.enterSit(immediate: true) == true)
        #expect(coordinator.state == .animating(.postureSit))

        coordinator.stop(immediate: true)
    }

    @Test("Talking works cleanly while sitting without losing seated body/legs/shadow and restores sitting cleanly")
    @MainActor
    func talkingWhileSittingCompatibilityAndSuspendedPosture() {
        let character = EchoCharacterNode()
        let coordinator = CharacterAnimationCoordinator(
            randomSource: FixedSequenceRandomSource(values: [0.5])
        )
        coordinator.attach(to: character)
        coordinator.startIdle()

        // 1. Direct sit -> startTalking keeps seated body, legs, and shadow intact.
        #expect(coordinator.enterSit(immediate: true) == true)
        #expect(coordinator.startTalking(intensity: 0.7) == true)
        #expect(coordinator.state == .animating(.expressiveTalk))
        #expect(coordinator.posture == .sitting)
        #expect(coordinator.suspendedPosture == .sitting)
        #expect(coordinator.channelOccupancies[.body]?.identifier == .postureSit)
        #expect(coordinator.channelOccupancies[.legs]?.identifier == .postureSit)
        #expect(coordinator.channelOccupancies[.shadow]?.identifier == .postureSit)
        #expect(coordinator.channelOccupancies[.face]?.identifier == .expressiveTalk)
        #expect(coordinator.channelOccupancies[.head]?.identifier == .expressiveTalk)
        #expect(coordinator.channelOccupancies[.arms]?.identifier == .expressiveTalk)
        #expect(abs(character.bodyRoot.position.y - CharacterAnimationActions.sitBodyY) < 0.001)
        #expect(abs(character.leftLegPivot.zRotation - (-CharacterAnimationActions.sitLegAngleRadians)) < 0.001)
        #expect(abs(character.shadow.ellipse.xScale - CharacterAnimationActions.sitShadowXScale) < 0.001)

        // stopTalking restores full seated posture smoothly (or immediately).
        #expect(coordinator.stopTalking(immediate: true) == true)
        #expect(coordinator.state == .animating(.postureSit))
        #expect(coordinator.posture == .sitting)
        #expect(coordinator.suspendedPosture == .neutral)
        #expect(coordinator.channelOccupancies[.arms]?.identifier == .postureSit)
        #expect(abs(character.leftArmPivot.zRotation - (-CharacterAnimationActions.sitArmAngleRadians)) < 0.001)

        // 2. Chained sit -> listen -> talk -> enterThink -> exit preserves original `.sitting`.
        #expect(coordinator.enterListen(immediate: true) == true)
        #expect(coordinator.startTalking(intensity: 0.6) == true)
        #expect(coordinator.suspendedPosture == .sitting)
        #expect(coordinator.enterThink(immediate: true) == true)
        #expect(coordinator.suspendedPosture == .sitting)
        #expect(coordinator.exitExpressiveToIdle(immediate: true) == true)
        #expect(coordinator.state == .animating(.postureSit))
        #expect(coordinator.posture == .sitting)

        // 3. Pause while talking clears talking state and actions cleanly.
        #expect(coordinator.startTalking(intensity: 0.9) == true)
        coordinator.pause()
        #expect(coordinator.state == .paused)
        #expect(coordinator.suspendedPosture == .neutral)
        #expect(coordinator.currentTalkIntensity == 0.0)
        for target in CharacterAnimationActions.allAnimationTargets(on: character) {
            #expect(target.hasActions() == false)
        }
        coordinator.resume()
        #expect(coordinator.state == .idle)
        #expect(coordinator.posture == .neutral)

        coordinator.stop(immediate: true)
    }

    @Test("Talk update coalescing enforces deadband, clock throttling, immediate silence boundaries, and 500-update stress stability")
    @MainActor
    func talkingUpdateEfficiencyDeadbandThrottleAndStress() {
        final class TestClock: @unchecked Sendable {
            var now: TimeInterval = 10.0
        }
        let clock = TestClock()
        let character = EchoCharacterNode()
        let coordinator = CharacterAnimationCoordinator(
            randomSource: FixedSequenceRandomSource(values: [0.5]),
            clock: { clock.now }
        )
        coordinator.attach(to: character)
        coordinator.startIdle()

        #expect(coordinator.startTalking(intensity: 0.50) == true)
        #expect(coordinator.talkVisualUpdateCount == 1)
        #expect(coordinator.lastAppliedTalkIntensity == 0.50)
        #expect(coordinator.lastAppliedTalkBand == .energetic)
        #expect(coordinator.talkBandChangeCount == 1)

        // Sub-deadband jitter (< 0.04) is filtered even when time advances.
        clock.now += 1.0
        #expect(coordinator.updateTalkingIntensity(0.52) == false)
        #expect(coordinator.updateTalkingIntensity(0.47) == false)
        #expect(coordinator.talkVisualUpdateCount == 1)

        // Commit a fresh update after elapsed >= minUpdateInterval (`1.0s >= 0.055s`), resetting the throttle window.
        #expect(coordinator.updateTalkingIntensity(0.80) == true)
        #expect(coordinator.talkVisualUpdateCount == 2)
        #expect(coordinator.lastAppliedTalkIntensity == 0.80)

        // Burst within minUpdateInterval (0.055s) throttles and retains only latest sample cleanly.
        clock.now += 0.01
        #expect(coordinator.updateTalkingIntensity(0.60) == true)
        clock.now += 0.01
        #expect(coordinator.updateTalkingIntensity(0.92) == true)
        clock.now += 0.01
        #expect(coordinator.updateTalkingIntensity(0.32) == true)
        #expect(coordinator.talkVisualUpdateCount == 2)
        #expect(coordinator.pendingTalkIntensity == 0.32)
        #expect(character.action(forKey: CharacterAnimationActions.ActionKey.expressiveTalkCoalesce) != nil)

        // Once interval passes, update commits cleanly and transitions energetic -> calm band.
        clock.now += 0.06
        #expect(coordinator.updateTalkingIntensity(0.30) == true)
        #expect(coordinator.talkVisualUpdateCount == 3)
        #expect(coordinator.lastAppliedTalkIntensity == 0.30)
        #expect(coordinator.lastAppliedTalkBand == .calm)
        #expect(coordinator.talkBandChangeCount == 2)
        #expect(coordinator.pendingTalkIntensity == nil)

        // Silence boundary (0.0) and resume from silence bypass throttle immediately.
        clock.now += 0.005
        #expect(coordinator.updateTalkingIntensity(0.0) == true)
        #expect(coordinator.talkVisualUpdateCount == 4)
        #expect(coordinator.lastAppliedTalkIntensity == 0.0)
        #expect(coordinator.lastAppliedTalkBand == .silent)

        clock.now += 0.005
        #expect(coordinator.updateTalkingIntensity(0.28) == true)
        #expect(coordinator.talkVisualUpdateCount == 5)
        #expect(coordinator.lastAppliedTalkIntensity == 0.28)
        #expect(coordinator.lastAppliedTalkBand == .calm)

        // 500-update rapid burst stress over 0.50s (1ms per call) keeps visual action updates strictly bounded.
        let baselineUpdates = coordinator.talkVisualUpdateCount
        for step in 1...500 {
            clock.now += 0.001
            let sample = CGFloat(0.20 + 0.70 * abs(sin(Double(step) * 0.23)))
            _ = coordinator.updateTalkingIntensity(sample)
        }
        let burstUpdates = coordinator.talkVisualUpdateCount - baselineUpdates
        #expect(burstUpdates > 0 && burstUpdates <= 12)
        #expect(coordinator.lastAppliedTalkIntensity >= 0.0 && coordinator.lastAppliedTalkIntensity <= 1.0)
        #expect(coordinator.talkBandChangeCount <= 16)

        coordinator.stop(immediate: true)
        #expect(coordinator.state == .stopped)
        #expect(coordinator.channelOccupancies.isEmpty)
        for target in CharacterAnimationActions.allAnimationTargets(on: character) {
            #expect(target.hasActions() == false)
        }
    }
}
