import AppKit
import CoreGraphics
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
}
