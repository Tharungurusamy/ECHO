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
}
