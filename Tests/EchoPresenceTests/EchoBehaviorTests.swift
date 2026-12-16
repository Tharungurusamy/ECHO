import AppKit
import CoreGraphics
import EchoBehaviour
import Foundation
import SpriteKit
import Testing
@testable import EchoPresence

@MainActor
@Suite("EchoBehaviorTests")
struct EchoBehaviorTests {
    private let primaryScreen = ScreenDescriptor(
        id: "primary",
        frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
        visibleFrame: CGRect(x: 0, y: 25, width: 1440, height: 850),
        isPrimary: true
    )

    private let leftNegativeScreen = ScreenDescriptor(
        id: "left-secondary",
        frame: CGRect(x: -1920, y: 0, width: 1920, height: 1080),
        visibleFrame: CGRect(x: -1920, y: 0, width: 1920, height: 1055),
        isPrimary: false
    )

    @Test("BehaviorConfiguration clamps timing and distance bounds safely")
    func configurationClampsBoundsSafely() {
        let config = BehaviorConfiguration(
            minIdleDuration: -5.0,
            maxIdleDuration: 0.1,
            settlingDuration: 0.0,
            postInteractionCooldown: -3.0,
            minWanderDistance: -10.0,
            maxWanderDistance: 5.0,
            edgePadding: -4.0,
            wanderProbability: 2.5,
            wanderSpeedPointsPerSecond: -20.0
        )

        #expect(config.minIdleDuration >= 0.2)
        #expect(config.maxIdleDuration >= config.minIdleDuration)
        #expect(config.settlingDuration >= 0.05)
        #expect(config.postInteractionCooldown == 0.0)
        #expect(config.minWanderDistance >= 10.0)
        #expect(config.maxWanderDistance >= config.minWanderDistance)
        #expect(config.edgePadding == 0.0)
        #expect(config.wanderProbability == 1.0)
        #expect(config.wanderSpeedPointsPerSecond == 1.0)
    }

    @Test("WanderTargetPlanner respects visibleFrame, edgePadding, and wander distance bounds")
    func wanderTargetPlannerRespectsVisibleFrameEdgePaddingAndDistance() {
        final class RNG: @unchecked Sendable {
            var index = 0
            func next() -> Double {
                index += 1
                return Double((index * 37) % 100) / 100.0
            }
        }
        let rng = RNG()
        let planner = WanderTargetPlanner(randomUnit: { rng.next() })
        let config = BehaviorConfiguration(
            minWanderDistance: 80,
            maxWanderDistance: 240,
            edgePadding: 24
        )
        let windowSize = CGSize(width: 240, height: 240)
        let origins = [
            CGPoint(x: 600, y: 350),
            CGPoint(x: 24, y: 49),
            CGPoint(x: 1176, y: 611)
        ]

        for origin in origins {
            let target = planner.planTarget(
                from: origin,
                windowSize: windowSize,
                screens: [primaryScreen],
                configuration: config
            )
            #expect(target != nil)
            if let target {
                #expect(target.x >= primaryScreen.visibleFrame.minX + 24)
                #expect(target.x <= primaryScreen.visibleFrame.maxX - windowSize.width - 24)
                #expect(target.y >= primaryScreen.visibleFrame.minY + 24)
                #expect(target.y <= primaryScreen.visibleFrame.maxY - windowSize.height - 24)
                let dist = hypot(target.x - origin.x, target.y - origin.y)
                #expect(dist >= 80.0 - 0.001)
                #expect(dist <= 240.0 + 0.001)
            }
        }
    }

    @Test("WanderTargetPlanner handles negative multi-monitor coordinates and cross-display flag")
    func wanderTargetPlannerHandlesNegativeMultiMonitorAndCrossDisplayFlag() {
        let screens = [primaryScreen, leftNegativeScreen]
        let windowSize = CGSize(width: 240, height: 240)
        let originOnLeft = CGPoint(x: -900, y: 400)

        let sameDisplayConfig = BehaviorConfiguration(
            minWanderDistance: 80,
            maxWanderDistance: 200,
            edgePadding: 20,
            allowsCrossDisplayWander: false
        )
        let sameDisplayPlanner = WanderTargetPlanner(randomUnit: { 0.05 })
        let sameTarget = sameDisplayPlanner.planTarget(
            from: originOnLeft,
            windowSize: windowSize,
            screens: screens,
            configuration: sameDisplayConfig
        )
        #expect(sameTarget != nil)
        if let sameTarget {
            #expect(sameTarget.x >= leftNegativeScreen.visibleFrame.minX + 20)
            #expect(sameTarget.x <= leftNegativeScreen.visibleFrame.maxX - windowSize.width - 20)
        }

        let crossDisplayConfig = BehaviorConfiguration(
            minWanderDistance: 80,
            maxWanderDistance: 200,
            edgePadding: 20,
            allowsCrossDisplayWander: true
        )
        let crossTarget = sameDisplayPlanner.planTarget(
            from: originOnLeft,
            windowSize: windowSize,
            screens: screens,
            configuration: crossDisplayConfig
        )
        #expect(crossTarget != nil)
        if let crossTarget {
            #expect(crossTarget.x >= primaryScreen.visibleFrame.minX + 20)
            #expect(crossTarget.x <= primaryScreen.visibleFrame.maxX - windowSize.width - 20)
        }

        let crampedScreen = ScreenDescriptor(
            id: "tiny",
            frame: CGRect(x: 0, y: 0, width: 250, height: 250),
            visibleFrame: CGRect(x: 0, y: 0, width: 250, height: 250),
            isPrimary: true
        )
        #expect(sameDisplayPlanner.planTarget(
            from: .zero,
            windowSize: windowSize,
            screens: [crampedScreen],
            configuration: sameDisplayConfig
        ) == nil)
    }

    @Test("EchoBehaviorController runs deterministic resting -> wandering -> settling -> resting cycle")
    func behaviorControllerDeterministicCycle() {
        final class Clock: @unchecked Sendable {
            var now = Date(timeIntervalSince1970: 1_000)
        }
        let clock = Clock()
        var issuedTargets: [CGPoint] = []
        var events: [BehaviorEvent] = []

        let config = BehaviorConfiguration(
            minIdleDuration: 5.0,
            maxIdleDuration: 5.0,
            settlingDuration: 1.5,
            postInteractionCooldown: 3.0,
            wanderProbability: 1.0
        )

        let controller = EchoBehaviorController(
            configuration: config,
            screenProvider: { [primaryScreen] },
            originProvider: { CGPoint(x: 500, y: 300) },
            wanderExecutor: { target in
                issuedTargets.append(target)
                return true
            },
            nowProvider: { clock.now },
            randomUnit: { 0.2 }
        )
        controller.onBehaviorEvent = { events.append($0) }

        controller.start()
        #expect(controller.mode == .resting)
        #expect(controller.hasScheduledDecisionTimer == true)

        controller.evaluateNextBehaviorStep()
        #expect(controller.mode == .wandering)
        #expect(issuedTargets.count == 1)
        #expect(controller.hasScheduledDecisionTimer == false)

        controller.handleMovementEvent(.ended(outcome: .arrived(finalOrigin: issuedTargets[0])))
        #expect(controller.mode == .settling)
        #expect(controller.hasScheduledDecisionTimer == true)

        clock.now = clock.now.addingTimeInterval(2.0)
        controller.evaluateNextBehaviorStep()
        #expect(controller.mode == .resting)
        #expect(controller.hasScheduledDecisionTimer == true)
        #expect(events.contains(.wanderRequested(target: issuedTargets[0])))

        controller.shutdown()
        #expect(controller.mode == .paused)
        #expect(controller.hasScheduledDecisionTimer == false)
    }

    @Test("Interaction preempts active wandering and enforces postInteractionCooldown")
    func interactionPreemptionAndCooldown() {
        final class Clock: @unchecked Sendable {
            var now = Date(timeIntervalSince1970: 2_000)
        }
        let clock = Clock()
        let windowController = DesktopWindowController(screenProvider: { [primaryScreen] })
        windowController.show()
        let movementController = EchoMovementController(
            windowController: windowController,
            screenProvider: { [primaryScreen] }
        )
        let interactionController = EchoInteractionController(
            windowController: windowController,
            movementController: movementController
        )

        var wanderCount = 0
        var events: [BehaviorEvent] = []
        let config = BehaviorConfiguration(
            minIdleDuration: 2.0,
            maxIdleDuration: 2.0,
            settlingDuration: 1.0,
            postInteractionCooldown: 5.0,
            wanderProbability: 1.0
        )

        let behavior = EchoBehaviorController(
            configuration: config,
            windowController: windowController,
            movementController: movementController,
            interactionController: interactionController,
            screenProvider: { [primaryScreen] },
            originProvider: { CGPoint(x: 600, y: 350) },
            wanderExecutor: { _ in
                wanderCount += 1
                return true
            },
            nowProvider: { clock.now },
            randomUnit: { 0.1 }
        )
        behavior.onBehaviorEvent = { events.append($0) }

        behavior.start()
        behavior.evaluateNextBehaviorStep()
        #expect(behavior.mode == .wandering)
        #expect(wanderCount == 1)

        // Hover preempts autonomous wandering and moves into .observing.
        interactionController.handle(.hoverEntered)
        behavior.handleInteractionEvent(.hoverChanged(isHovering: true))
        #expect(behavior.mode == .observing)
        #expect(behavior.hasScheduledDecisionTimer == false)

        // Drag begins and ends, then hover exits -> enters .settling with postInteractionCooldown.
        interactionController.handle(.mouseDown(globalPoint: CGPoint(x: 650, y: 400)))
        interactionController.handle(.dragMoved(globalPoint: CGPoint(x: 670, y: 420), delta: CGSize(width: 20, height: 20)))
        behavior.handleInteractionEvent(.dragStarted)
        interactionController.handle(.mouseUp(globalPoint: CGPoint(x: 670, y: 420), wasDragged: true))
        behavior.handleInteractionEvent(.dragEnded)
        interactionController.handle(.hoverExited)
        behavior.handleInteractionEvent(.hoverChanged(isHovering: false))

        #expect(behavior.mode == .settling)
        #expect(behavior.cooldownUntil != nil)

        // Advancing 1.5s settles back to .resting, still inside 5s cooldown -> must NOT wander yet.
        clock.now = clock.now.addingTimeInterval(1.5)
        behavior.evaluateNextBehaviorStep()
        #expect(behavior.mode == .resting)
        #expect(wanderCount == 1)

        // Calling step while still inside cooldown defers wandering.
        clock.now = clock.now.addingTimeInterval(2.0)
        behavior.evaluateNextBehaviorStep()
        #expect(wanderCount == 1)

        // Advancing past full 5s cooldown permits wandering again.
        clock.now = clock.now.addingTimeInterval(2.5)
        behavior.evaluateNextBehaviorStep()
        #expect(behavior.mode == .wandering)
        #expect(wanderCount == 2)

        // Tap reaction completion when not hovering returns smoothly to .settling.
        interactionController.handle(.mouseDown(globalPoint: CGPoint(x: 670, y: 420)))
        interactionController.handle(.mouseUp(globalPoint: CGPoint(x: 670, y: 420), wasDragged: false))
        behavior.handleInteractionEvent(.tapTriggered)
        #expect(behavior.mode == .observing)
        interactionController.completeTapReaction()
        behavior.handleTapReactionCompleted()
        #expect(behavior.mode == .settling)

        behavior.shutdown()
        movementController.shutdown()
        windowController.close()
    }

    @Test("Visibility pause, autonomous disable toggle, and shutdown release timers cleanly")
    func visibilityPauseAndAutonomousDisable() {
        var events: [BehaviorEvent] = []
        let config = BehaviorConfiguration(
            minIdleDuration: 3.0,
            maxIdleDuration: 3.0,
            wanderProbability: 1.0
        )
        let behavior = EchoBehaviorController(
            configuration: config,
            screenProvider: { [primaryScreen] },
            originProvider: { CGPoint(x: 600, y: 350) },
            wanderExecutor: { _ in true },
            randomUnit: { 0.1 }
        )
        behavior.onBehaviorEvent = { events.append($0) }

        behavior.start()
        behavior.evaluateNextBehaviorStep()
        #expect(behavior.mode == .wandering)

        // Disabling autonomous movement cancels active wander without blocking resting ambient cues.
        behavior.setAutonomousEnabled(false)
        #expect(behavior.mode == .resting)

        events.removeAll()
        behavior.evaluateNextBehaviorStep()
        #expect(behavior.mode == .resting)
        #expect(events.contains(where: {
            if case .ambientCueTriggered = $0 { return true }
            return false
        }))
        #expect(!events.contains(where: {
            if case .wanderRequested = $0 { return true }
            return false
        }))

        // Hiding pauses and cancels scheduled timer; showing resumes .resting.
        behavior.handleVisibilityChanged(false)
        #expect(behavior.mode == .paused)
        #expect(behavior.hasScheduledDecisionTimer == false)

        behavior.handleVisibilityChanged(true)
        #expect(behavior.mode == .resting)
        #expect(behavior.hasScheduledDecisionTimer == true)

        behavior.shutdown()
        #expect(behavior.mode == .paused)
        #expect(behavior.hasScheduledDecisionTimer == false)
    }

    @Test("Ambient behavior animation cues run at microBehaviour priority without interrupting active actions")
    func ambientCuePriorityYieldsToActiveAnimations() {
        let scene = EchoRenderScene(size: CGSize(width: 240, height: 240))
        scene.didMove(to: SKView(frame: CGRect(x: 0, y: 0, width: 240, height: 240)))
        let coordinator = scene.animationCoordinator
        coordinator.startIdle()

        // Permitted while idle when no gaze is active.
        #expect(coordinator.handleBehaviorEvent(.ambientCueTriggered(.curiousLook)) == true)
        #expect(coordinator.channelOccupancies[.head]?.identifier == .behaviorAmbientCue)

        // Does not interrupt active cursor gaze.
        coordinator.handleInteractionEvent(.cursorGazeUpdated(normalizedOffset: CGPoint(x: 0.5, y: 0.2)))
        #expect(coordinator.channelOccupancies[.head]?.identifier == .interactionGaze)
        #expect(coordinator.handleBehaviorEvent(.ambientCueTriggered(.subtlePerk)) == false)
        #expect(coordinator.channelOccupancies[.head]?.identifier == .interactionGaze)

        // Does not interrupt active locomotion walk.
        coordinator.handleMovementEvent(.started(direction: .right, speed: 90))
        #expect(coordinator.state == .animating(.locomotionWalk))
        #expect(coordinator.handleBehaviorEvent(.ambientCueTriggered(.curiousLook)) == false)
        coordinator.handleMovementEvent(.ended(outcome: .arrived(finalOrigin: .zero)))

        // Does not interrupt dragged picked-up state.
        coordinator.handleInteractionEvent(.dragStarted)
        #expect(coordinator.state == .animating(.interactionPickedUp))
        #expect(coordinator.handleBehaviorEvent(.ambientCueTriggered(.subtlePerk)) == false)
        coordinator.handleInteractionEvent(.dragEnded)

        // Does not interrupt tap reaction.
        coordinator.handleInteractionEvent(.tapTriggered)
        #expect(coordinator.state == .animating(.interactionTapReact))
        #expect(coordinator.handleBehaviorEvent(.ambientCueTriggered(.curiousLook)) == false)

        coordinator.stop(immediate: true)
    }

    @Test("Autonomous sitting enforces dwell, deduplication, wandering/neutral exit, and interaction cooldown")
    func autonomousSittingDwellDeduplicationAndPreemption() {
        final class Clock: @unchecked Sendable {
            var now = Date(timeIntervalSince1970: 20_000)
        }
        let clock = Clock()
        var events: [BehaviorEvent] = []
        // Sequence: roll >= 0.70 selects sit (wanderProbability == 0 avoids wander override).
        let behavior = EchoBehaviorController(
            configuration: BehaviorConfiguration(
                minIdleDuration: 4.0,
                maxIdleDuration: 4.0,
                settlingDuration: 1.0,
                postInteractionCooldown: 5.0,
                wanderProbability: 0.0,
                sitProbability: 0.30,
                postureDwellDuration: 18.0
            ),
            personalityCoordinator: PersonalityCoordinator(
                configuration: PersonalityConfiguration(isEnabled: false)
            ),
            screenProvider: { [primaryScreen] },
            originProvider: { CGPoint(x: 600, y: 350) },
            wanderExecutor: { _ in true },
            nowProvider: { clock.now },
            randomUnit: { 0.85 }
        )
        behavior.onBehaviorEvent = { events.append($0) }
        behavior.start()

        // High roll (0.85 >= 0.70) enters sitting cleanly.
        behavior.evaluateNextBehaviorStep()
        #expect(behavior.activePostureIntent == .sitting)
        #expect(events.filter { $0 == .postureRequested(.sitting) }.count == 1)

        // Calling step inside dwell duration (18s) deduplicates sit requests.
        clock.now = clock.now.addingTimeInterval(6.0)
        behavior.evaluateNextBehaviorStep()
        #expect(behavior.activePostureIntent == .sitting)
        #expect(events.filter { $0 == .postureRequested(.sitting) }.count == 1)
        #expect(behavior.requestPosture(.sitting) == false)

        // After dwell duration elapses cleanly, behavior exits sitting to neutral.
        clock.now = clock.now.addingTimeInterval(15.0)
        behavior.evaluateNextBehaviorStep()
        #expect(behavior.activePostureIntent == .neutral)
        #expect(events.contains(.postureRequested(.neutral)))

        // Preemption by drag clears sit intent cleanly and enters observing.
        #expect(behavior.requestPosture(.sitting) == true)
        #expect(behavior.activePostureIntent == .sitting)
        behavior.handleInteractionEvent(.dragStarted)
        #expect(behavior.activePostureIntent == .neutral)
        #expect(behavior.mode == .observing)
        behavior.handleInteractionEvent(.dragEnded)
        #expect(behavior.mode == .settling)
        #expect(behavior.cooldownUntil != nil)

        behavior.shutdown()
    }

    @Test("Autonomous visible sleep respects away dwell, distinguishes lock/OS-sleep, and wakes cleanly on active return")
    func autonomousAwaySleepingPolicyDistinctionsAndWake() {
        final class Clock: @unchecked Sendable {
            var now = Date(timeIntervalSince1970: 30_000)
        }
        let clock = Clock()
        var events: [BehaviorEvent] = []

        let behavior = EchoBehaviorController(
            configuration: BehaviorConfiguration(
                minIdleDuration: 5.0,
                maxIdleDuration: 5.0,
                awaySleepDelay: 30.0,
                allowsAutonomousSleeping: true,
                greetCooldown: 240.0
            ),
            personalityCoordinator: PersonalityCoordinator(
                configuration: PersonalityConfiguration(isEnabled: false)
            ),
            screenProvider: { [primaryScreen] },
            originProvider: { CGPoint(x: 500, y: 350) },
            wanderExecutor: { _ in true },
            nowProvider: { clock.now },
            randomUnit: { 0.2 }
        )
        behavior.onBehaviorEvent = { events.append($0) }
        behavior.start()

        // Stepping into `.away` does not sleep immediately before `awaySleepDelay`.
        behavior.handleActivityEvent(.stateChanged(from: .active, to: .away))
        clock.now = clock.now.addingTimeInterval(10.0)
        behavior.evaluateNextBehaviorStep()
        #expect(behavior.activePostureIntent == .neutral)

        // After `awaySleepDelay` elapses while still visible & `.away`, emits `.sleeping` once.
        clock.now = clock.now.addingTimeInterval(25.0)
        behavior.evaluateNextBehaviorStep()
        #expect(behavior.activePostureIntent == .sleeping)
        #expect(events.filter { $0 == .postureRequested(.sleeping) }.count == 1)
        behavior.evaluateNextBehaviorStep()
        #expect(events.filter { $0 == .postureRequested(.sleeping) }.count == 1)

        // Returning `.away -> .active` after return absence wakes cleanly and triggers return greeting once.
        events.removeAll()
        clock.now = clock.now.addingTimeInterval(160.0)
        behavior.handleActivityEvent(.stateChanged(from: .away, to: .active))
        #expect(behavior.activePostureIntent == .neutral)
        #expect(events.contains(.greetingRequested(reason: .workstationWakeOrUnlock)))

        // Completing greet then entering OS `.sleeping` / `.locked` clears posture & blocks requests.
        behavior.handleGreetCompleted()
        behavior.handleActivityEvent(.stateChanged(from: .active, to: .locked))
        #expect(behavior.mode == .paused)
        #expect(behavior.activePostureIntent == .neutral)
        #expect(behavior.requestPosture(.sleeping) == false)

        behavior.handleActivityEvent(.stateChanged(from: .locked, to: .idle))
        behavior.handleVisibilityChanged(false)
        #expect(behavior.requestPosture(.sleeping) == false)
        #expect(behavior.mode == .paused)

        behavior.shutdown()
    }

    @Test("Greeting enforces cooldown, deduplicates clustered wake/visibility events, respects focus/interaction/rejection, and dispatches cleanly")
    func greetingLifecycleCooldownDeduplicationSuppressionAndReconciliation() {
        final class Clock: @unchecked Sendable {
            var now = Date(timeIntervalSince1970: 40_000)
        }
        let clock = Clock()
        var events: [BehaviorEvent] = []

        let behavior = EchoBehaviorController(
            configuration: BehaviorConfiguration(
                greetCooldown: 240.0,
                greetReturnAbsenceDuration: 180.0
            ),
            screenProvider: { [primaryScreen] },
            originProvider: { CGPoint(x: 500, y: 350) },
            wanderExecutor: { _ in true },
            nowProvider: { clock.now },
            randomUnit: { 0.2 }
        )
        behavior.onBehaviorEvent = { events.append($0) }
        behavior.start()

        // Quick hide/show (< 180s) does not spam a return greeting.
        behavior.handleVisibilityChanged(false)
        clock.now = clock.now.addingTimeInterval(30.0)
        behavior.handleVisibilityChanged(true)
        #expect(behavior.isGreetingActive == false)
        #expect(!events.contains(where: { if case .greetingRequested = $0 { return true }; return false }))

        // Real OS sleep -> wake after prolonged absence triggers greeting once; brief sleep blip (<180s) stays silent.
        behavior.handleActivityEvent(.stateChanged(from: .unknown, to: .active))
        behavior.handleActivityEvent(.stateChanged(from: .active, to: .sleeping))
        clock.now = clock.now.addingTimeInterval(200.0)
        behavior.handleActivityEvent(.stateChanged(from: .sleeping, to: .active))
        #expect(behavior.isGreetingActive == true)
        #expect(events.filter { $0 == .greetingRequested(reason: .workstationWakeOrUnlock) }.count == 1)

        // Completion reconciles state cleanly; duplicate completion callback is a safe no-op.
        behavior.handleGreetCompleted()
        #expect(behavior.isGreetingActive == false)
        behavior.handleGreetCompleted()
        #expect(behavior.isGreetingActive == false)

        // Second wake inside 240s cooldown is suppressed cleanly.
        behavior.handleActivityEvent(.stateChanged(from: .active, to: .locked))
        clock.now = clock.now.addingTimeInterval(60.0)
        behavior.handleActivityEvent(.stateChanged(from: .locked, to: .active))
        #expect(behavior.isGreetingActive == false)

        // Communication or Fullscreen context suppresses unsolicited wake/visibility greetings.
        clock.now = clock.now.addingTimeInterval(300.0)
        behavior.handleContextEvent(.contextUpdated(DesktopContext(
            foregroundApplicationName: "Slack",
            foregroundBundleIdentifier: "com.tinyspeck.slackmacgap",
            contextCategory: .communication
        )))
        behavior.handleVisibilityChanged(false)
        clock.now = clock.now.addingTimeInterval(200.0)
        behavior.handleVisibilityChanged(true)
        #expect(behavior.isGreetingActive == false)

        // Coordinator rejection reverts `isGreetingActive` & `lastGreetTimestamp`.
        let prevGreetTime = behavior.lastGreetTimestamp
        #expect(behavior.requestGreeting(reason: .explicitRequest) == true)
        #expect(behavior.isGreetingActive == true)
        behavior.reconcileEventDispatch(.greetingRequested(reason: .explicitRequest), accepted: false)
        #expect(behavior.isGreetingActive == false)
        #expect(behavior.lastGreetTimestamp == prevGreetTime)

        // Verify coordinator dispatches `.postureRequested` / `.greetingRequested`, respects non-interruptible talk, and keeps ambient cues `.idle`-only.
        let coordinator = CharacterAnimationCoordinator()
        let character = EchoCharacterNode()
        coordinator.attach(to: character)
        coordinator.startIdle()

        #expect(coordinator.handleBehaviorEvent(.postureRequested(.sitting)) == true)
        #expect(coordinator.posture == .sitting)
        #expect(coordinator.handleBehaviorEvent(.ambientCueTriggered(.curiousLook)) == false)
        #expect(coordinator.handleBehaviorEvent(.greetingRequested(reason: .explicitRequest)) == true)
        #expect(coordinator.state == .animating(.expressiveGreet))

        // Non-interruptible talking blocks behavior posture & unsolicited greet.
        #expect(coordinator.startTalking(intensity: 0.6) == true)
        #expect(coordinator.handleBehaviorEvent(.greetingRequested(reason: .workstationWakeOrUnlock)) == false)
        #expect(coordinator.handleBehaviorEvent(.postureRequested(.sitting)) == false)
        #expect(coordinator.state == .animating(.expressiveTalk))

        coordinator.stop(immediate: true)
        behavior.shutdown()
    }

    @Test("Stage B5.3B: Listening and thinking sessions enforce policy, timeouts, rollback, and seated posture preservation")
    func listeningAndThinkingSessionsTimeoutSafetyAndCoordinatorDispatch() {
        final class Clock: @unchecked Sendable {
            var now = Date(timeIntervalSince1970: 50_000)
        }
        let clock = Clock()
        var events: [BehaviorEvent] = []
        var wanderCancelCount = 0

        let windowController = DesktopWindowController(screenProvider: { [primaryScreen] })
        windowController.show()
        let movementController = EchoMovementController(
            windowController: windowController,
            screenProvider: { [primaryScreen] }
        )

        let coordinator = CharacterAnimationCoordinator()
        let character = EchoCharacterNode()
        coordinator.attach(to: character)
        coordinator.startIdle()

        let behavior = EchoBehaviorController(
            configuration: BehaviorConfiguration(
                minIdleDuration: 5.0,
                maxIdleDuration: 5.0,
                wanderProbability: 1.0,
                maxListeningDuration: 12.0,
                maxThinkingDuration: 15.0
            ),
            windowController: windowController,
            movementController: movementController,
            screenProvider: { [primaryScreen] },
            originProvider: { CGPoint(x: 400, y: 300) },
            nowProvider: { clock.now },
            randomUnit: { 0.1 }
        )
        movementController.onMovementEvent = { [weak behavior] event in
            if case .ended(let outcome) = event, case .cancelled = outcome {
                wanderCancelCount += 1
            }
            behavior?.handleMovementEvent(event)
        }
        behavior.onBehaviorEvent = { [weak behavior] event in
            events.append(event)
            let accepted = coordinator.handleBehaviorEvent(event)
            behavior?.reconcileEventDispatch(event, accepted: accepted)
        }

        // Rejected before start.
        #expect(behavior.beginListening() == false)
        #expect(behavior.beginThinking() == false)

        behavior.start()

        // Starting listening from sitting preserves sitting posture across listen -> think -> end.
        #expect(behavior.requestPosture(.sitting) == true)
        #expect(behavior.activePostureIntent == .sitting)
        #expect(coordinator.posture == .sitting)

        #expect(behavior.beginListening() == true)
        #expect(behavior.activeExpressionSession == .listening)
        #expect(coordinator.state == .transitioning(to: .expressiveListen))
        // Re-entrant beginListening is idempotent without duplicate events.
        let listenCountBefore = events.filter { $0 == .listeningStarted }.count
        #expect(behavior.beginListening() == true)
        #expect(events.filter { $0 == .listeningStarted }.count == listenCountBefore)

        // Decision step before timeout keeps listening active without starting wander.
        clock.now = clock.now.addingTimeInterval(5.0)
        behavior.evaluateNextBehaviorStep()
        #expect(behavior.activeExpressionSession == .listening)

        // Timeout past maxListeningDuration ends session and restores seated posture.
        clock.now = clock.now.addingTimeInterval(10.0)
        behavior.evaluateNextBehaviorStep()
        #expect(behavior.activeExpressionSession == .none)
        #expect(events.contains(.expressiveSessionEnded(immediate: false)))
        #expect(behavior.activePostureIntent == .sitting)

        // Switching listen -> think -> immediate end restores sitting cleanly.
        #expect(behavior.beginListening() == true)
        #expect(behavior.beginThinking() == true)
        #expect(behavior.activeExpressionSession == .thinking)
        #expect(coordinator.state == .transitioning(to: .expressiveThink))
        #expect(behavior.endExpressiveSession(immediate: true) == true)
        #expect(behavior.activeExpressionSession == .none)
        #expect(behavior.activePostureIntent == .sitting)
        #expect(coordinator.posture == .sitting)

        // Starting thinking cancels an active autonomous wander.
        _ = behavior.requestPosture(.neutral)
        behavior.evaluateNextBehaviorStep()
        #expect(behavior.mode == .wandering)
        #expect(behavior.beginThinking() == true)
        #expect(wanderCancelCount >= 1)
        #expect(behavior.mode == .resting)
        #expect(behavior.activeExpressionSession == .thinking)

        // Coordinator rejection rolls back session intent cleanly.
        coordinator.stop(immediate: true)
        #expect(behavior.beginListening() == false)
        #expect(behavior.activeExpressionSession == .thinking)

        // Interaction drag preemption and pause clear active expressive session.
        behavior.handleInteractionEvent(.dragStarted)
        #expect(behavior.activeExpressionSession == .none)
        #expect(behavior.beginThinking() == false)

        behavior.handleInteractionEvent(.dragEnded)
        coordinator.startIdle()
        #expect(behavior.beginListening() == true)
        behavior.handleActivityEvent(.stateChanged(from: .active, to: .locked))
        #expect(behavior.mode == .paused)
        #expect(behavior.activeExpressionSession == .none)
        #expect(events.contains(.expressiveSessionEnded(immediate: true)))

        behavior.shutdown()
        windowController.close()
    }

    @Test("Stage B5.3B: Talking session clamps intensity, resists tap preemption, yields to drag, and preserves seated compatibility")
    func talkingSessionClampingPolicyGateTapResistanceAndDragPreemption() {
        final class Clock: @unchecked Sendable {
            var now = Date(timeIntervalSince1970: 60_000)
        }
        let clock = Clock()
        var events: [BehaviorEvent] = []

        let coordinator = CharacterAnimationCoordinator()
        let character = EchoCharacterNode()
        coordinator.attach(to: character)
        coordinator.startIdle()

        let behavior = EchoBehaviorController(
            configuration: BehaviorConfiguration(maxTalkingDuration: 20.0),
            screenProvider: { [primaryScreen] },
            originProvider: { CGPoint(x: 400, y: 300) },
            wanderExecutor: { _ in true },
            nowProvider: { clock.now },
            randomUnit: { 0.2 }
        )
        behavior.onBehaviorEvent = { [weak behavior] event in
            events.append(event)
            let accepted = coordinator.handleBehaviorEvent(event)
            behavior?.reconcileEventDispatch(event, accepted: accepted)
        }
        behavior.start()

        #expect(behavior.requestPosture(.sitting) == true)
        #expect(behavior.startTalking(intensity: 1.75) == true)
        #expect(behavior.activeExpressionSession == .talking)
        #expect(events.contains(.talkingStarted(intensity: 1.0)))
        #expect(coordinator.state == .animating(.expressiveTalk))
        #expect(coordinator.currentTalkIntensity == 1.0)

        // Re-entrant startTalking and out-of-range/NaN updates clamp cleanly without re-emitting talkingStarted.
        #expect(behavior.startTalking(intensity: 0.4) == true)
        #expect(events.filter { if case .talkingStarted = $0 { return true }; return false }.count == 1)
        #expect(events.contains(.talkingIntensityUpdated(intensity: 0.4)))
        #expect(behavior.updateTalkingIntensity(.nan) == true)
        #expect(events.contains(.talkingIntensityUpdated(intensity: 0.0)))

        // Talking blocks posture changes and unsolicited wake greetings, and resists tap preemption.
        #expect(behavior.requestPosture(.neutral) == false)
        #expect(behavior.requestGreeting(reason: .explicitRequest) == false)
        behavior.handleInteractionEvent(.tapTriggered)
        #expect(behavior.activeExpressionSession == .talking)
        #expect(coordinator.state == .animating(.expressiveTalk))

        // stopTalking ends speech cleanly and restores seated posture.
        #expect(behavior.stopTalking(immediate: true) == true)
        #expect(behavior.activeExpressionSession == .none)
        #expect(behavior.stopTalking() == false)
        #expect(coordinator.posture == .sitting)
        #expect(coordinator.state == .animating(.postureSit))

        // Drag preempts active talking and clears session intent.
        #expect(behavior.startTalking(intensity: 0.55) == true)
        #expect(behavior.activeExpressionSession == .talking)
        coordinator.handleInteractionEvent(.dragStarted)
        behavior.handleInteractionEvent(.dragStarted)
        #expect(behavior.activeExpressionSession == .none)
        #expect(coordinator.state == .animating(.interactionPickedUp))

        coordinator.stop(immediate: true)
        behavior.shutdown()
    }

    @Test("Stage B5.4: Animation preview presets switch all states cleanly, bypass greet cooldown only on explicit preview, and obey safety gates")
    func animationPreviewPresetsPolicyGatesAndStateTransitions() {
        final class Clock: @unchecked Sendable {
            var now = Date(timeIntervalSince1970: 70_000)
        }
        let clock = Clock()

        let coordinator = CharacterAnimationCoordinator()
        let character = EchoCharacterNode()
        coordinator.attach(to: character)
        coordinator.startIdle()

        let behavior = EchoBehaviorController(
            configuration: BehaviorConfiguration(greetCooldown: 240.0),
            screenProvider: { [primaryScreen] },
            originProvider: { CGPoint(x: 400, y: 300) },
            wanderExecutor: { _ in true },
            nowProvider: { clock.now },
            randomUnit: { 0.2 }
        )
        behavior.onBehaviorEvent = { [weak behavior] event in
            let accepted = coordinator.handleBehaviorEvent(event)
            behavior?.reconcileEventDispatch(event, accepted: accepted)
        }
        behavior.start()

        #expect(behavior.triggerAnimationPreview(.sit) == true)
        #expect(behavior.activePostureIntent == .sitting)
        #expect(coordinator.posture == .sitting)

        #expect(behavior.triggerAnimationPreview(.sleep) == true)
        #expect(behavior.activePostureIntent == .sleeping)
        #expect(coordinator.posture == .sleeping)

        #expect(behavior.triggerAnimationPreview(.greet) == true)
        #expect(behavior.isGreetingActive == true)
        #expect(coordinator.state == .animating(.expressiveGreet))

        // Standard requestGreeting still respects cooldown even after preview greet.
        behavior.handleGreetCompleted()
        coordinator.stop(immediate: true)
        coordinator.startIdle()
        #expect(behavior.requestGreeting(reason: .explicitRequest) == false)

        // Explicit preview greet bypasses cooldown cleanly while respecting safety/policy gates.
        #expect(behavior.triggerAnimationPreview(.greet) == true)
        #expect(behavior.isGreetingActive == true)
        #expect(coordinator.state == .animating(.expressiveGreet))

        #expect(behavior.triggerAnimationPreview(.listen) == true)
        #expect(behavior.activeExpressionSession == .listening)
        #expect(coordinator.state == .transitioning(to: .expressiveListen))

        #expect(behavior.triggerAnimationPreview(.think) == true)
        #expect(behavior.activeExpressionSession == .thinking)
        #expect(coordinator.state == .transitioning(to: .expressiveThink))

        #expect(behavior.triggerAnimationPreview(.talkCalm) == true)
        #expect(behavior.activeExpressionSession == .talking)
        #expect(coordinator.state == .animating(.expressiveTalk))
        #expect(coordinator.currentTalkIntensity == 0.35)

        #expect(behavior.triggerAnimationPreview(.talkEnergetic) == true)
        #expect(coordinator.currentTalkIntensity == 0.85)

        // Switching preview from non-interruptible talk directly to sit/idle exits talk cleanly.
        #expect(behavior.triggerAnimationPreview(.sit) == true)
        #expect(behavior.activeExpressionSession == .none)
        #expect(behavior.activePostureIntent == .sitting)
        #expect(coordinator.posture == .sitting)

        #expect(behavior.triggerAnimationPreview(.idle) == true)
        #expect(behavior.activePostureIntent == .neutral)
        #expect(behavior.activeExpressionSession == .none)

        // Safety gates: drag or lock pauses block animation previews completely.
        behavior.handleInteractionEvent(.dragStarted)
        #expect(behavior.triggerAnimationPreview(.greet) == false)
        behavior.handleInteractionEvent(.dragEnded)

        behavior.handleActivityEvent(.stateChanged(from: .active, to: .locked))
        #expect(behavior.triggerAnimationPreview(.listen) == false)

        coordinator.stop(immediate: true)
        behavior.shutdown()
    }

    @Test("Stage D1: Active typing recency and Quiet Mode suppress autonomous wander/cues and emit safetyOverride directives")
    func typingRecencyAndQuietModeSafetyGates() {
        var events: [BehaviorEvent] = []
        var wanderRequests: [CGPoint] = []
        let behavior = EchoBehaviorController(
            configuration: BehaviorConfiguration(
                minIdleDuration: 1.0,
                maxIdleDuration: 1.0,
                settlingDuration: 0.2,
                postInteractionCooldown: 0.0,
                wanderProbability: 1.0,
                sitProbability: 0.0
            ),
            safetyGateConfiguration: SafetyGateConfiguration(typingSuppressionWindow: 3.0),
            screenProvider: { [primaryScreen] },
            originProvider: { CGPoint(x: 400, y: 300) },
            wanderExecutor: { target in
                wanderRequests.append(target)
                return true
            },
            randomUnit: { 0.05 }
        )
        behavior.onBehaviorEvent = { events.append($0) }
        behavior.start()

        // 1. Typing within suppression window blocks autonomous wander and ambient cues.
        behavior.handleTypingInactivityUpdated(0.5)
        behavior.evaluateNextBehaviorStep()
        #expect(wanderRequests.isEmpty)
        #expect(behavior.currentSafetyGateDecision.isActivelyTyping == true)
        #expect(behavior.lastDirective?.behaviourID == .workFocus)
        #expect(behavior.lastDirective?.priority == .safetyOverride)

        // 2. Expiring typing inactivity allows autonomous wander to proceed normally.
        behavior.handleTypingInactivityUpdated(4.0)
        behavior.evaluateNextBehaviorStep()
        #expect(wanderRequests.count == 1)
        #expect(behavior.mode == .wandering)
        #expect(behavior.lastDirective?.behaviourID == .wander)

        // 3. Entering Quiet Mode cancels active wander and holds workFocus override until disabled.
        behavior.setQuietModeEnabled(true)
        #expect(behavior.mode == .resting)
        #expect(behavior.lastDirective?.behaviourID == .workFocus)
        #expect(behavior.lastDirective?.priority == .safetyOverride)

        events.removeAll()
        behavior.evaluateNextBehaviorStep()
        #expect(wanderRequests.count == 1)
        #expect(!events.contains { if case .ambientCueTriggered = $0 { return true }; return false })

        behavior.setQuietModeEnabled(false)
        behavior.evaluateNextBehaviorStep()
        #expect(wanderRequests.count == 2)

        behavior.shutdown()
    }

    @Test("Stage D2: Interruption stack resumes timely sitting, decays expired sitting past maxAge, and exposes 2–5 Hz cadence & feasibility")
    func interruptionStackExpiryDwellAndArbitratorCadenceIntegration() {
        final class Clock: @unchecked Sendable {
            var now = Date(timeIntervalSince1970: 80_000)
        }
        let clock = Clock()
        var events: [BehaviorEvent] = []

        let coordinator = CharacterAnimationCoordinator()
        let character = EchoCharacterNode()
        coordinator.attach(to: character)
        coordinator.startIdle()

        let arbitratorConfig = BehaviourArbitratorConfiguration(
            decisionCadenceHz: 4.0,
            feasibility: FeasibilityMaskConfiguration(
                minDwellDurations: [.idle: 0.0, .sit: 18.0],
                cooldownDurations: [.greet: 240.0]
            ),
            hysteresis: HysteresisConfiguration(
                switchThreshold: 0.15,
                interruptionResumeMaxAge: 45.0,
                maxStackDepth: 4
            )
        )
        let behavior = EchoBehaviorController(
            configuration: BehaviorConfiguration(
                minIdleDuration: 5.0,
                maxIdleDuration: 5.0,
                postureDwellDuration: 18.0,
                maxListeningDuration: 120.0,
                decisionCadenceHz: 4.0
            ),
            arbitratorConfiguration: arbitratorConfig,
            screenProvider: { [primaryScreen] },
            originProvider: { CGPoint(x: 400, y: 300) },
            wanderExecutor: { _ in true },
            nowProvider: { clock.now },
            randomUnit: { 0.1 }
        )
        behavior.onBehaviorEvent = { [weak behavior] event in
            events.append(event)
            let accepted = coordinator.handleBehaviorEvent(event)
            behavior?.reconcileEventDispatch(event, accepted: accepted)
        }
        behavior.start()
        #expect(behavior.effectiveDecisionCadenceHz == 4.0)

        // 1. Sit for 8s, interrupt with listening for 10s (< 45s maxAge) -> pushes stack and resumes sitting cleanly with remaining ~10s dwell.
        #expect(behavior.requestPosture(.sitting) == true)
        #expect(behavior.currentBehaviourID == .sit)
        clock.now = clock.now.addingTimeInterval(8.0)

        #expect(behavior.beginListening() == true)
        #expect(behavior.interruptionStackDepth == 1)
        #expect(behavior.currentBehaviourID == .listen)

        clock.now = clock.now.addingTimeInterval(10.0)
        #expect(behavior.endExpressiveSession(immediate: true) == true)
        #expect(behavior.interruptionStackDepth == 0)
        #expect(behavior.activePostureIntent == .sitting)
        #expect(behavior.currentBehaviourID == .sit)
        #expect(coordinator.posture == .sitting)

        // Evaluate step inside remaining dwell (only 5s more -> total 13s < 18s) -> FeasibilityMask reports minDwellActive for wander/lookAround.
        clock.now = clock.now.addingTimeInterval(5.0)
        behavior.evaluateNextBehaviorStep()
        #expect(behavior.activePostureIntent == .sitting)
        #expect(behavior.lastFeasibilityResult?.maskedReasons[.wander]?.contains(.minDwellActive) == true)

        // 2. Prolonged interruption past `interruptionResumeMaxAge` (60s > 45s) decays stale sitting cleanly to neutral on end.
        #expect(behavior.beginListening() == true)
        #expect(behavior.interruptionStackDepth == 1)
        clock.now = clock.now.addingTimeInterval(60.0)
        #expect(behavior.endExpressiveSession(immediate: true) == true)
        #expect(behavior.interruptionStackDepth == 0)
        #expect(behavior.activePostureIntent == .neutral)
        #expect(events.contains(.postureRequested(.neutral)))

        coordinator.stop(immediate: true)
        behavior.shutdown()
    }

    @Test("Stage D3: EchoBehaviorController updates InternalState, scores Stage 3 utilities, and persists opt-in JSONL telemetry")
    func internalStateUtilityScorerAndTelemetryIntegration() throws {
        final class Clock: @unchecked Sendable {
            var now = Date(timeIntervalSince1970: 90_000)
        }
        let clock = Clock()
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("echo_d3_behavior_telemetry_\(UUID().uuidString)", isDirectory: true)
        let logURL = tempDir.appendingPathComponent("behaviour_decisions.jsonl", isDirectory: false)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let telemetryLogger = DecisionTelemetryLogger(
            configuration: DecisionTelemetryConfiguration(isEnabled: true, flushThreshold: 8),
            logFileURL: logURL
        )
        let behavior = EchoBehaviorController(
            configuration: BehaviorConfiguration(
                minIdleDuration: 5.0,
                maxIdleDuration: 5.0,
                wanderProbability: 0.0,
                sitProbability: 0.0
            ),
            telemetryLogger: telemetryLogger,
            screenProvider: { [primaryScreen] },
            originProvider: { CGPoint(x: 400, y: 300) },
            wanderExecutor: { _ in true },
            nowProvider: { clock.now },
            randomUnit: { 0.2 }
        )
        behavior.start()
        let initialEngagement = behavior.internalState.engagement

        // Interaction boosts internal engagement cleanly within [0, 1].
        clock.now = clock.now.addingTimeInterval(5.0)
        behavior.handleInteractionEvent(.tapTriggered)
        #expect(behavior.internalState.engagement > initialEngagement)
        behavior.handleTapReactionCompleted()

        // Advance past settling/cooldown: first step exits settling -> resting, second step scores Stage 3 utilities & logs telemetry.
        clock.now = clock.now.addingTimeInterval(10.0)
        behavior.evaluateNextBehaviorStep()
        #expect(behavior.mode == .resting)
        behavior.evaluateNextBehaviorStep()
        #expect(behavior.lastUtilityBreakdown != nil)
        #expect(behavior.lastTelemetryRecord?.contextSnapshot.contextCategoryName == "unknown")
        #expect(telemetryLogger.pendingCount >= 1)

        // shutdown() flushes buffered JSONL telemetry to disk cleanly.
        behavior.shutdown()
        #expect(telemetryLogger.pendingCount == 0)
        #expect(telemetryLogger.writtenRecordCount >= 1)
        let contents = try String(contentsOf: logURL, encoding: .utf8)
        #expect(!contents.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    @Test("EchoBehaviorController allows conversation listen/think/talk during hover while blocking during drag and pause (G4)")
    @MainActor
    func expressiveConversationSessionsAllowHoverAndRespectDragAndPause() {
        let controller = EchoBehaviorController(
            configuration: BehaviorConfiguration(
                minIdleDuration: 5.0,
                maxIdleDuration: 5.0,
                wanderProbability: 0.0,
                sitProbability: 0.0
            ),
            screenProvider: { [primaryScreen] },
            originProvider: { CGPoint(x: 400, y: 300) },
            wanderExecutor: { _ in true }
        )
        var events: [BehaviorEvent] = []
        controller.onBehaviorEvent = { event in
            events.append(event)
            controller.reconcileEventDispatch(event, accepted: true)
        }
        controller.start()

        // Hovering blocks autonomous/unflagged sessions by default, but allows explicit chat sessions.
        controller.handleInteractionEvent(.hoverChanged(isHovering: true))
        #expect(controller.beginListening() == false)
        #expect(controller.beginListening(allowDuringHover: true) == true)
        #expect(controller.activeExpressionSession == .listening)

        #expect(controller.beginThinking(allowDuringHover: true) == true)
        #expect(controller.activeExpressionSession == .thinking)

        #expect(controller.startTalking(intensity: 0.64, allowDuringHover: true) == true)
        #expect(controller.activeExpressionSession == .talking)

        #expect(controller.endExpressiveSession() == true)
        #expect(controller.activeExpressionSession == .none)

        // Active dragging blocks conversation sessions safely.
        controller.handleInteractionEvent(.dragStarted)
        #expect(controller.beginListening(allowDuringHover: true) == false)
        controller.handleInteractionEvent(.dragEnded)

        // Listening resumes after drag completes, then clears if activity pauses (sleep/lock).
        #expect(controller.beginListening(allowDuringHover: true) == true)
        controller.handleActivityEvent(.stateChanged(from: .idle, to: .locked))
        #expect(controller.activeExpressionSession == .none)
        #expect(controller.beginListening(allowDuringHover: true) == false)

        #expect(events.contains(.listeningStarted))
        #expect(events.contains(.thinkingStarted))
        #expect(events.contains(.talkingStarted(intensity: 0.64)))
        #expect(events.contains(.expressiveSessionEnded(immediate: false)))
    }

    @Test("Hover exit through wired EchoInteractionController resets state before notifying EchoBehaviorController")
    @MainActor
    func hoverExitResumesAutonomousWanderingViaWiredInteractionCallback() {
        final class Clock: @unchecked Sendable {
            var now = Date(timeIntervalSince1970: 10_000)
        }
        let clock = Clock()
        let windowController = DesktopWindowController(screenProvider: { [primaryScreen] })
        windowController.show()
        let movementController = EchoMovementController(
            windowController: windowController,
            screenProvider: { [primaryScreen] }
        )
        let interactionController = EchoInteractionController(
            windowController: windowController,
            movementController: movementController
        )
        var wanderCount = 0
        let behavior = EchoBehaviorController(
            configuration: BehaviorConfiguration(
                minIdleDuration: 2.0,
                maxIdleDuration: 2.0,
                settlingDuration: 1.0,
                postInteractionCooldown: 3.0,
                wanderProbability: 1.0
            ),
            windowController: windowController,
            movementController: movementController,
            interactionController: interactionController,
            screenProvider: { [primaryScreen] },
            originProvider: { CGPoint(x: 600, y: 350) },
            wanderExecutor: { _ in
                wanderCount += 1
                return true
            },
            nowProvider: { clock.now },
            randomUnit: { 0.1 }
        )
        interactionController.onInteractionEvent = { event in
            behavior.handleInteractionEvent(event)
        }

        behavior.start()
        behavior.setPersonalityPreset(.playful)

        // Hover enter -> observes and suspends autonomous timer.
        interactionController.handle(.hoverEntered)
        #expect(interactionController.state == .hovering)
        #expect(behavior.mode == .observing)
        #expect(behavior.activePresencePolicy.allowsAutonomousBehavior == false)
        #expect(behavior.hasScheduledDecisionTimer == false)

        // Hover exit via callback alone (without drag/tap) must exit .observing -> .settling.
        interactionController.handle(.hoverExited)
        #expect(interactionController.state == .idle)
        #expect(interactionController.isHovering == false)
        #expect(behavior.activePresencePolicy.allowsAutonomousBehavior == true)
        #expect(behavior.activePresencePolicy.allowsWandering == true)
        #expect(behavior.mode == .settling)
        #expect(behavior.hasScheduledDecisionTimer == true)

        // Advancing past settling + cooldown resumes autonomous wandering cleanly.
        clock.now = clock.now.addingTimeInterval(1.5)
        behavior.evaluateNextBehaviorStep()
        #expect(behavior.mode == .resting)

        clock.now = clock.now.addingTimeInterval(2.5)
        behavior.evaluateNextBehaviorStep()
        #expect(behavior.mode == .wandering)
        #expect(wanderCount == 1)

        behavior.shutdown()
        interactionController.shutdown()
        movementController.shutdown()
        windowController.close()
    }

    @Test("EchoBehaviorController captures implicit drag dismissal and proactive prompt cancel signals (J1)")
    @MainActor
    func capturesImplicitDesktopFeedbackSignals() {
        final class Clock: @unchecked Sendable {
            var now = Date(timeIntervalSince1970: 1_765_100_000)
        }

        let clock = Clock()
        let windowController = DesktopWindowController(screenProvider: { [primaryScreen] })
        windowController.show()
        let movementController = EchoMovementController(
            windowController: windowController,
            screenProvider: { [primaryScreen] }
        )
        let interaction = EchoInteractionController(
            windowController: windowController,
            movementController: movementController
        )
        let behavior = EchoBehaviorController(
            configuration: BehaviorConfiguration(
                minIdleDuration: 0.5,
                maxIdleDuration: 0.5,
                settlingDuration: 0.5,
                postInteractionCooldown: 0.5,
                wanderProbability: 1.0
            ),
            windowController: windowController,
            movementController: movementController,
            interactionController: interaction,
            screenProvider: { [primaryScreen] },
            originProvider: { CGPoint(x: 400, y: 300) },
            wanderExecutor: { _ in true },
            nowProvider: { clock.now },
            randomUnit: { 0.0 }
        )

        var captured: [ImplicitDesktopFeedbackSignal] = []
        behavior.onFeedbackSignalCaptured = { captured.append($0) }

        behavior.start()
        behavior.handleVisibilityChanged(true)
        behavior.evaluateNextBehaviorStep()
        if behavior.mode != .wandering {
            clock.now = clock.now.addingTimeInterval(2.0)
            behavior.evaluateNextBehaviorStep()
        }

        // Dragging ECHO within 1.0s of autonomous action captures implicit dismissal.
        clock.now = clock.now.addingTimeInterval(0.7)
        behavior.handleInteractionEvent(.dragStarted)
        behavior.handleInteractionEvent(.dragEnded)

        #expect(captured.count >= 1)
        #expect(captured.first?.feedbackType == .implicitDismissal)
        #expect(captured.first?.cueKind == .draggedShortlyAfterAutonomousAction)

        let cancelSignal = behavior.recordProactivePromptDismissal(
            relatedBehaviour: .greet,
            elapsedSeconds: 0.5
        )
        #expect(cancelSignal.cueKind == .cancelledProactivePrompt)
        #expect(behavior.recentFeedbackSignals.count >= 2)

        behavior.shutdown()
        interaction.shutdown()
        movementController.shutdown()
        windowController.close()
    }
}
