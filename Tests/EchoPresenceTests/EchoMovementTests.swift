import AppKit
import CoreGraphics
import Testing
@testable import EchoPresence

@Suite("Milestone A6 — Desktop Movement Engine & Navigation Tests")
struct EchoMovementTests {
    private static let primaryScreen = ScreenDescriptor(
        id: "primary",
        frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
        visibleFrame: CGRect(x: 0, y: 70, width: 1440, height: 800),
        backingScaleFactor: 2.0,
        isPrimary: true
    )

    private static let leftSecondaryScreen = ScreenDescriptor(
        id: "left-external",
        frame: CGRect(x: -1920, y: 0, width: 1920, height: 1080),
        visibleFrame: CGRect(x: -1920, y: 0, width: 1920, height: 1055),
        backingScaleFactor: 1.0,
        isPrimary: false
    )

    @Test("MovementConfiguration clamps speeds, acceleration, deceleration, and tolerances")
    func movementConfigurationBounds() {
        let defaults = MovementConfiguration()
        #expect(defaults.baseSpeed == 150.0)
        #expect(defaults.maxSpeed >= defaults.baseSpeed)
        #expect(defaults.clampTargetsToVisibleFrame == true)

        let clamped = MovementConfiguration(
            baseSpeed: 5,
            maxSpeed: 2,
            acceleration: 10,
            deceleration: 10,
            arrivalTolerance: 0.01
        )
        #expect(clamped.baseSpeed == 20.0)
        #expect(clamped.maxSpeed == 20.0)
        #expect(clamped.acceleration == 50.0)
        #expect(clamped.deceleration == 50.0)
        #expect(clamped.arrivalTolerance == 0.5)
    }

    @Test("MovementKinematics accelerates smoothly, decelerates before arrival, and respects direction hysteresis")
    func kinematicsAccelerationDecelerationAndArrival() {
        let config = MovementConfiguration(baseSpeed: 240, maxSpeed: 300, acceleration: 480, deceleration: 600)
        var origin = CGPoint(x: 100, y: 200)
        var velocity = CGVector.zero
        var direction = MovementDirection.neutral
        var speedHistory: [CGFloat] = []
        var sawMoving = false
        var sawDecelerating = false
        var arrived = false

        for _ in 0..<240 {
            let step = MovementKinematics.step(
                currentOrigin: origin,
                currentVelocity: velocity,
                targetOrigin: CGPoint(x: 700, y: 200),
                dt: 1.0 / 60.0,
                speedLimit: 240,
                configuration: config,
                previousDirection: direction
            )
            origin = step.origin
            velocity = step.velocity
            direction = step.direction
            speedHistory.append(hypot(velocity.dx, velocity.dy))
            if step.state == .moving { sawMoving = true }
            if step.state == .decelerating { sawDecelerating = true }
            if step.didArrive {
                arrived = true
                break
            }
        }

        #expect(arrived == true)
        #expect(origin == CGPoint(x: 700, y: 200))
        #expect(velocity == .zero)
        #expect(sawMoving == true)
        #expect(sawDecelerating == true)
        // First step must be gradual acceleration, not an instant jump to 240 pt/s.
        #expect(speedHistory[0] > 0 && speedHistory[0] < 20)
        #expect(speedHistory[5] > speedHistory[0])
        // Peak speed reaches cruise (~240) and tapers down before arrival.
        let peakSpeed = speedHistory.max() ?? 0
        #expect(peakSpeed > 220 && peakSpeed <= 240.01)
        #expect(speedHistory[speedHistory.count - 2] < peakSpeed)

        // Direction hysteresis preserves previous facing when horizontal velocity is tiny.
        #expect(MovementKinematics.resolveDirection(velocityX: 4.0, previous: .left, threshold: 12.0) == .left)
        #expect(MovementKinematics.resolveDirection(velocityX: 25.0, previous: .left, threshold: 12.0) == .right)
    }

    @Test("EchoMovementController validates invalid destinations, hidden windows, and clamps targets")
    @MainActor
    func requestValidationAndClamping() {
        var screens = [Self.primaryScreen]
        let windowController = DesktopWindowController(screenProvider: { screens })
        let movement = EchoMovementController(windowController: windowController, screenProvider: { screens })

        // Unavailable window before createWindowIfNeeded.
        var lastOutcome: MovementOutcome?
        #expect(movement.move(to: CGPoint(x: 300, y: 300)) { lastOutcome = $0 } == false)
        #expect(lastOutcome == .failed(.windowUnavailable))

        // Invalid NaN / Infinite destination.
        windowController.show()
        #expect(movement.move(to: CGPoint(x: CGFloat.nan, y: 200)) { lastOutcome = $0 } == false)
        #expect(lastOutcome == .failed(.invalidDestination))

        // Hidden window rejects movement.
        windowController.hide()
        #expect(movement.move(to: CGPoint(x: 300, y: 300)) { lastOutcome = $0 } == false)
        #expect(lastOutcome == .failed(.windowHidden))

        // Empty screens fails cleanly.
        windowController.show()
        screens = []
        #expect(movement.move(to: CGPoint(x: 300, y: 300)) { lastOutcome = $0 } == false)
        #expect(lastOutcome == .failed(.noAvailableScreens))

        // Out-of-bounds destination clamps inside primary visibleFrame.
        screens = [Self.primaryScreen]
        #expect(movement.move(to: CGPoint(x: 9999, y: 9999)) == true)
        #expect(movement.validatedTarget == CGPoint(x: 1200, y: 630))
        movement.shutdown()
        windowController.close()
    }

    @Test("EchoMovementController navigates multi-monitor negative coordinates and handles screen disconnect")
    @MainActor
    func multiMonitorNavigationAndDisconnect() throws {
        var screens = [Self.primaryScreen, Self.leftSecondaryScreen]
        let windowController = DesktopWindowController(screenProvider: { screens })
        let movement = EchoMovementController(windowController: windowController, screenProvider: { screens })
        windowController.show()
        windowController.setPosition(CGPoint(x: 100, y: 200))

        var outcome: MovementOutcome?
        #expect(movement.move(to: CGPoint(x: -500, y: 200), speed: 300) { outcome = $0 } == true)
        #expect(movement.validatedTarget == CGPoint(x: -500, y: 200))
        #expect(movement.currentDirection == .left)

        // Step partway across into negative coordinate space on left secondary display.
        for _ in 0..<40 {
            movement.step(dt: 1.0 / 60.0)
        }
        let midOrigin = try #require(windowController.panel?.frame.origin)
        #expect(midOrigin.x < 100)
        #expect(movement.state == .moving || movement.state == .decelerating)

        // Disconnect left display mid-movement -> position and target recover safely onto primary screen.
        screens = [Self.primaryScreen]
        movement.handleScreenConfigurationChanged()

        let recoveredFrame = try #require(windowController.panel?.frame)
        #expect(Self.primaryScreen.visibleFrame.contains(recoveredFrame))
        if let updatedTarget = movement.validatedTarget {
            let targetRect = CGRect(origin: updatedTarget, size: recoveredFrame.size)
            #expect(Self.primaryScreen.visibleFrame.contains(targetRect))
        }

        // Complete movement safely onto primary screen.
        for _ in 0..<200 {
            movement.step(dt: 1.0 / 60.0)
            if movement.state == .arrived { break }
        }
        #expect(movement.state == .arrived)
        if case .arrived(let finalOrigin) = outcome {
            #expect(Self.primaryScreen.visibleFrame.contains(CGRect(origin: finalOrigin, size: recoveredFrame.size)))
        } else {
            Issue.record("Expected arrived outcome, got \(String(describing: outcome))")
        }

        movement.shutdown()
        windowController.close()
    }

    @Test("Movement supports interruption by new request, cancellation, and visibility hide")
    @MainActor
    func interruptionCancellationAndVisibility() {
        let screens = [Self.primaryScreen]
        let windowController = DesktopWindowController(screenProvider: { screens })
        let movement = EchoMovementController(windowController: windowController, screenProvider: { screens })
        windowController.show()
        windowController.setPosition(CGPoint(x: 200, y: 200))

        var firstOutcome: MovementOutcome?
        var secondOutcome: MovementOutcome?
        #expect(movement.move(to: CGPoint(x: 900, y: 200)) { firstOutcome = $0 } == true)
        for _ in 0..<15 {
            movement.step(dt: 1.0 / 60.0)
        }

        // Interrupt first move with new destination.
        #expect(movement.move(to: CGPoint(x: 300, y: 400)) { secondOutcome = $0 } == true)
        if case .interrupted = firstOutcome {
            // Expected
        } else {
            Issue.record("Expected first move to be interrupted, got \(String(describing: firstOutcome))")
        }

        // Cancel active second move.
        movement.cancel()
        #expect(movement.state == .cancelled)
        #expect(movement.currentVelocity == .zero)
        if case .cancelled = secondOutcome {
            // Expected
        } else {
            Issue.record("Expected second move to be cancelled, got \(String(describing: secondOutcome))")
        }

        // Hiding window mid-move interrupts cleanly.
        var thirdOutcome: MovementOutcome?
        #expect(movement.move(to: CGPoint(x: 800, y: 200)) { thirdOutcome = $0 } == true)
        movement.handleVisibilityChanged(false)
        #expect(movement.state == .interrupted)
        if case .interrupted = thirdOutcome {
            // Expected
        } else {
            Issue.record("Expected move to interrupt on hide, got \(String(describing: thirdOutcome))")
        }

        movement.shutdown()
        windowController.close()
    }

    @Test("Movement events drive character locomotion animation and restore idle cleanly on arrival")
    @MainActor
    func movementAnimationIntegration() throws {
        let screens = [Self.primaryScreen]
        let windowController = DesktopWindowController(screenProvider: { screens })
        let renderer = DesktopRenderer()
        let movement = EchoMovementController(windowController: windowController, screenProvider: { screens })

        windowController.createWindowIfNeeded()
        let contentView = try #require(windowController.contentView)
        renderer.attach(to: contentView)
        windowController.show()
        windowController.setPosition(CGPoint(x: 700, y: 200))

        let scene = try #require(renderer.scene)
        let character = try #require(scene.activeContentNode as? EchoCharacterNode)
        let animator = scene.animationCoordinator

        movement.onMovementEvent = { event in
            animator.handleMovementEvent(event)
        }

        #expect(animator.state == .idle)

        // Start leftward walk.
        #expect(movement.move(to: CGPoint(x: 400, y: 200), speed: 240) == true)
        #expect(animator.state == .animating(.locomotionWalk))
        #expect(animator.channelOccupancies[.legs]?.identifier == .locomotionWalk)
        #expect(animator.channelOccupancies[.arms]?.identifier == .locomotionWalk)
        #expect(character.leftLegPivot.action(forKey: CharacterAnimationActions.ActionKey.locomotionLeftLeg) != nil)
        #expect(character.bodyRoot.action(forKey: CharacterAnimationActions.ActionKey.locomotionOrientation) != nil)

        // Complete movement -> locomotion ends, idle resumes cleanly.
        for _ in 0..<240 {
            movement.step(dt: 1.0 / 60.0)
            if movement.state == .arrived { break }
        }
        #expect(movement.state == .arrived)
        #expect(animator.state == .idle)
        #expect(animator.channelOccupancies[.legs] == nil)

        movement.shutdown()
        renderer.shutdown()
        windowController.close()
    }

    @Test("CADisplayLink drives live window movement to completion on main RunLoop")
    @MainActor
    func displayLinkLiveRunLoopArrival() throws {
        let screens = ScreenDescriptor.currentScreens()
        let activeScreens = screens.isEmpty ? [Self.primaryScreen] : screens
        let windowController = DesktopWindowController(screenProvider: { activeScreens })
        let movement = EchoMovementController(windowController: windowController, screenProvider: { activeScreens })

        windowController.show()
        let startOrigin = try #require(windowController.panel?.frame.origin)
        let targetOrigin = CGPoint(x: startOrigin.x - 40, y: startOrigin.y)

        var arrivedOrigin: CGPoint?
        #expect(movement.move(to: targetOrigin, speed: 240) { outcome in
            if case .arrived(let finalOrigin) = outcome {
                arrivedOrigin = finalOrigin
            }
        } == true)

        let deadline = Date().addingTimeInterval(2.0)
        while movement.state != .arrived && Date() < deadline {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.02))
        }

        #expect(movement.state == .arrived)
        #expect(arrivedOrigin == targetOrigin)
        #expect(windowController.panel?.frame.origin == targetOrigin)

        movement.shutdown()
        windowController.close()
    }
}
