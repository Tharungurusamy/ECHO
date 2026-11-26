import AppKit
import CoreGraphics
import Testing
@testable import EchoPresence

@Suite("Milestone A7 — Pointer Interaction, Dragging & Cursor Awareness Tests")
struct EchoInteractionTests {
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

    @Test("InteractionConfiguration clamps threshold, cooldown, and gaze bounds")
    func configurationBounds() {
        let defaults = InteractionConfiguration()
        #expect(defaults.dragThreshold == 4.0)
        #expect(defaults.tapReactionCooldown == 0.45)
        #expect(defaults.gazeMaxNormalizedOffset == 1.0)

        let clamped = InteractionConfiguration(
            dragThreshold: 0.1,
            tapReactionCooldown: 99.0,
            gazeMaxNormalizedOffset: 5.0
        )
        #expect(clamped.dragThreshold == 1.0)
        #expect(clamped.tapReactionCooldown == 5.0)
        #expect(clamped.gazeMaxNormalizedOffset == 1.0)
    }

    @Test("Distinguishes sub-threshold tap from drag and enforces tap reaction cooldown")
    @MainActor
    func tapVsDragAndCooldown() {
        var now: TimeInterval = 10.0
        let config = InteractionConfiguration(dragThreshold: 5.0, tapReactionCooldown: 0.5)
        let interaction = EchoInteractionController(configuration: config, clock: { now })

        var events: [InteractionEvent] = []
        interaction.onInteractionEvent = { events.append($0) }

        // Micro-jitter under dragThreshold (3pt < 5pt) registers as tap, not drag.
        interaction.handle(.hoverEntered)
        interaction.handle(.mouseDown(globalPoint: CGPoint(x: 500, y: 500)))
        interaction.handle(.dragMoved(globalPoint: CGPoint(x: 502, y: 502), delta: CGSize(width: 2, height: 2)))
        interaction.handle(.mouseUp(globalPoint: CGPoint(x: 502, y: 502), wasDragged: false))

        #expect(events.contains(.tapTriggered))
        #expect(!events.contains(.dragStarted))
        #expect(interaction.state == .tapReacting)
        interaction.completeTapReaction()
        #expect(interaction.state == .hovering)

        // Immediate second tap within cooldown (0.2s < 0.5s) is suppressed.
        events.removeAll()
        now += 0.2
        interaction.handle(.mouseDown(globalPoint: CGPoint(x: 500, y: 500)))
        interaction.handle(.mouseUp(globalPoint: CGPoint(x: 500, y: 500), wasDragged: false))
        #expect(!events.contains(.tapTriggered))

        // After cooldown elapses, tap fires again.
        now += 0.4
        interaction.handle(.mouseDown(globalPoint: CGPoint(x: 500, y: 500)))
        interaction.handle(.mouseUp(globalPoint: CGPoint(x: 500, y: 500), wasDragged: false))
        #expect(events.contains(.tapTriggered))
    }

    @Test("MouseDown preempts active movement and dragging clamps across multi-monitor coordinates")
    @MainActor
    func movementPreemptionAndMultiMonitorDragClamping() throws {
        let screens = [Self.primaryScreen, Self.leftSecondaryScreen]
        let windowController = DesktopWindowController(
            configuration: DesktopWindowConfiguration(ignoresMouseEvents: false),
            screenProvider: { screens }
        )
        let movement = EchoMovementController(windowController: windowController, screenProvider: { screens })
        let interaction = EchoInteractionController(windowController: windowController, movementController: movement)

        windowController.show()
        windowController.setPosition(CGPoint(x: 200, y: 200))

        // Start automated movement, then grab ECHO mid-flight.
        #expect(movement.move(to: CGPoint(x: 1000, y: 200), speed: 240) == true)
        movement.step(dt: 1.0 / 60.0)
        #expect(movement.state == .moving)

        var events: [InteractionEvent] = []
        interaction.onInteractionEvent = { events.append($0) }

        interaction.handle(.mouseDown(globalPoint: CGPoint(x: 300, y: 300)))
        #expect(movement.state == .cancelled)
        #expect(movement.currentVelocity == .zero)

        let startOrigin = try #require(windowController.panel?.frame.origin)

        // Drag across into negative-coordinate left secondary monitor.
        interaction.handle(.dragMoved(globalPoint: CGPoint(x: -300, y: 400), delta: .zero))
        #expect(interaction.state == .dragging)
        #expect(events.contains(.dragStarted))

        let movedOrigin = try #require(windowController.panel?.frame.origin)
        #expect(movedOrigin == CGPoint(x: startOrigin.x - 600, y: startOrigin.y + 100))

        // Dragging past left monitor bounds clamps safely inside left visibleFrame.
        interaction.handle(.dragMoved(globalPoint: CGPoint(x: -5000, y: 5000), delta: .zero))
        let clampedOrigin = try #require(windowController.panel?.frame.origin)
        #expect(Self.leftSecondaryScreen.visibleFrame.contains(CGRect(origin: clampedOrigin, size: CGSize(width: 240, height: 240))))

        interaction.handle(.mouseUp(globalPoint: CGPoint(x: -5000, y: 5000), wasDragged: true))
        #expect(events.contains(.dragEnded))
        #expect(!events.contains(.tapTriggered))
        #expect(interaction.state == .idle)

        interaction.shutdown()
        movement.shutdown()
        windowController.close()
    }

    @Test("Hover cursor gaze updates normalized offset, drives animation rig, and resets on exit")
    @MainActor
    func hoverGazeAndInteractionAnimations() throws {
        let screens = [Self.primaryScreen]
        let windowController = DesktopWindowController(
            configuration: DesktopWindowConfiguration(ignoresMouseEvents: false),
            screenProvider: { screens }
        )
        let renderer = DesktopRenderer()
        let movement = EchoMovementController(windowController: windowController, screenProvider: { screens })
        let interaction = EchoInteractionController(windowController: windowController, movementController: movement)

        windowController.createWindowIfNeeded()
        let contentView = try #require(windowController.contentView)
        renderer.attach(to: contentView)
        windowController.show()

        let scene = try #require(renderer.scene)
        let character = try #require(scene.activeContentNode as? EchoCharacterNode)
        let animator = scene.animationCoordinator

        interaction.onInteractionEvent = { event in
            animator.handleInteractionEvent(event)
        }

        // Hover & move cursor right/up inside scene -> head/eye gaze updates.
        interaction.handle(.hoverEntered)
        interaction.handle(.cursorMoved(inScenePoint: CGPoint(x: 60, y: 40), globalPoint: CGPoint(x: 800, y: 400)))
        #expect(interaction.isHovering == true)
        #expect(interaction.currentGazeOffset.x > 0)
        #expect(interaction.currentGazeOffset.y > 0)
        #expect(animator.channelOccupancies[.head]?.identifier == .interactionGaze)
        #expect(character.headPivot.action(forKey: CharacterAnimationActions.ActionKey.interactionGazeHead) != nil)

        // Exit hover -> gaze resets to zero cleanly.
        interaction.handle(.hoverExited)
        #expect(interaction.isHovering == false)
        #expect(interaction.currentGazeOffset == .zero)
        #expect(animator.channelOccupancies[.head] == nil)

        // Dragging triggers high-priority pickedUp pose and restores idle on release.
        interaction.handle(.mouseDown(globalPoint: CGPoint(x: 500, y: 500)))
        interaction.handle(.dragMoved(globalPoint: CGPoint(x: 520, y: 520), delta: CGSize(width: 20, height: 20)))
        #expect(animator.state == .animating(.interactionPickedUp))
        #expect(animator.channelOccupancies[.arms]?.identifier == .interactionPickedUp)
        #expect(animator.channelOccupancies[.legs]?.identifier == .interactionPickedUp)

        interaction.handle(.mouseUp(globalPoint: CGPoint(x: 520, y: 520), wasDragged: true))
        #expect(animator.state == .idle)

        // Sub-threshold tap triggers responsive tap reaction.
        interaction.handle(.mouseDown(globalPoint: CGPoint(x: 520, y: 520)))
        interaction.handle(.mouseUp(globalPoint: CGPoint(x: 521, y: 520), wasDragged: false))
        #expect(animator.state == .animating(.interactionTapReact))
        #expect(animator.channelOccupancies[.body]?.identifier == .interactionTapReact)

        interaction.shutdown()
        movement.shutdown()
        renderer.shutdown()
        windowController.close()
    }

    @Test("Render view hitTest captures character body center and passes transparent corners through")
    @MainActor
    func transparentCornerClickThroughHitTesting() throws {
        let hostView = DesktopContentView(frame: NSRect(x: 0, y: 0, width: 240, height: 240))
        let renderer = DesktopRenderer()
        renderer.attach(to: hostView)

        let renderView = try #require(renderer.renderView)
        #expect(renderView.acceptsFirstMouse(for: nil) == true)

        // Center point hits character surface.
        #expect(hostView.hitTest(NSPoint(x: 120, y: 120)) === renderView)
        // Outer transparent corner returns nil so clicks pass through to underlying apps.
        #expect(hostView.hitTest(NSPoint(x: 5, y: 5)) == nil)
        #expect(hostView.hitTest(NSPoint(x: 235, y: 235)) == nil)

        renderer.shutdown()
    }
}
