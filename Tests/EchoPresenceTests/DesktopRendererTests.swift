import AppKit
import CoreGraphics
import SpriteKit
import Testing
@testable import EchoPresence

@Suite("Milestone A3 — SpriteKit Rendering Foundation Tests")
struct DesktopRendererTests {
    @Test("RenderingConfiguration clamps FPS and enforces sensible defaults")
    func renderingConfigurationDefaultsAndClamping() {
        let defaults = RenderingConfiguration()
        #expect(defaults.preferredFramesPerSecond == 60)
        #expect(defaults.ignoresSiblingOrder == true)
        #expect(defaults.showsDebugStatistics == false)
        #expect(defaults.pausesWhenHidden == true)
        #expect(defaults.sceneScaleMode == .resizeFill)

        let clampedLow = RenderingConfiguration(preferredFramesPerSecond: 0)
        #expect(clampedLow.preferredFramesPerSecond == 1)

        let clampedHigh = RenderingConfiguration(preferredFramesPerSecond: 999)
        #expect(clampedHigh.preferredFramesPerSecond == 120)
    }

    @Test("SpriteKitRenderView configures transparent non-opaque rendering surface")
    @MainActor
    func transparentSpriteKitViewProperties() {
        let config = RenderingConfiguration(preferredFramesPerSecond: 30)
        let view = SpriteKitRenderView(frame: NSRect(x: 0, y: 0, width: 240, height: 240), configuration: config)

        #expect(view.allowsTransparency == true)
        #expect(view.isOpaque == false)
        #expect(view.wantsLayer == true)
        #expect(view.layer?.isOpaque == false)
        #expect(view.preferredFramesPerSecond == 30)
        #expect(view.ignoresSiblingOrder == true)
    }

    @Test("EchoRenderScene centers EchoCharacterNode and scales uniformly on resize")
    @MainActor
    func sceneInitializationAndResize() throws {
        let hostView = DesktopContentView(frame: NSRect(x: 0, y: 0, width: 240, height: 240))
        let renderer = DesktopRenderer()
        renderer.attach(to: hostView)

        let renderView = try #require(renderer.renderView)
        let scene = try #require(renderer.scene)

        #expect(renderView.superview === hostView)
        #expect(renderView.scene === scene)
        #expect(scene.backgroundColor.alphaComponent == 0)
        #expect(scene.anchorPoint == CGPoint(x: 0.5, y: 0.5))
        #expect(scene.scaleMode == .resizeFill)

        let character = try #require(scene.activeContentNode as? EchoCharacterNode)
        #expect(character.position == .zero)
        #expect(character.children.count == 2) // shadow + bodyRoot
        let initialScaleX = character.xScale
        let initialScaleY = character.yScale
        #expect(abs(initialScaleX - initialScaleY) < 0.0001)

        // Resize to non-square bounds and confirm uniform non-distorted scaling.
        renderer.updateSize(CGSize(width: 480, height: 320))
        #expect(renderView.frame.size == CGSize(width: 480, height: 320))
        #expect(scene.size == CGSize(width: 480, height: 320))
        #expect(abs(character.xScale - character.yScale) < 0.0001)
        #expect(character.xScale > initialScaleX)
        #expect(character.position == .zero)

        // Replaceable content node hook works cleanly for future milestones.
        let replacement = SKNode()
        replacement.name = "replacement"
        scene.setContentNode(replacement)
        #expect(scene.activeContentNode === replacement)
        #expect(character.parent == nil)
    }

    @Test("DesktopRenderer pauses when hidden, resumes when visible, and detaches on shutdown")
    @MainActor
    func rendererLifecycleAndVisibility() throws {
        let hostView = DesktopContentView(frame: NSRect(x: 0, y: 0, width: 240, height: 240))
        let renderer = DesktopRenderer(configuration: RenderingConfiguration(pausesWhenHidden: true))

        renderer.attach(to: hostView)
        #expect(renderer.isAttached == true)
        #expect(renderer.isPaused == false)
        #expect(renderer.renderView?.isPaused == false)

        renderer.setVisible(false)
        #expect(renderer.isPaused == true)
        #expect(renderer.renderView?.isPaused == true)
        #expect(renderer.scene?.isPaused == true)

        renderer.setVisible(true)
        #expect(renderer.isPaused == false)
        #expect(renderer.renderView?.isPaused == false)
        #expect(renderer.scene?.isPaused == false)

        renderer.shutdown()
        #expect(renderer.isAttached == false)
        #expect(renderer.isPaused == true)
        #expect(renderer.renderView == nil)
        #expect(renderer.scene == nil)
        #expect(hostView.subviews.isEmpty)
    }

    @Test("DesktopContentView forwards size updates to attached DesktopRenderer")
    @MainActor
    func windowContentSizePropagatesToRenderer() throws {
        let screen = ScreenDescriptor(
            id: "test",
            frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
            visibleFrame: CGRect(x: 0, y: 40, width: 1440, height: 830),
            isPrimary: true
        )
        let windowController = DesktopWindowController(screenProvider: { [screen] })
        let renderer = DesktopRenderer()

        windowController.createWindowIfNeeded()
        let contentView = try #require(windowController.contentView)
        contentView.onBoundsSizeChanged = { [weak renderer] size in
            renderer?.updateSize(size)
        }
        renderer.attach(to: contentView)

        contentView.setFrameSize(NSSize(width: 300, height: 300))
        #expect(renderer.scene?.size == CGSize(width: 300, height: 300))
        #expect(renderer.renderView?.frame.size == CGSize(width: 300, height: 300))

        renderer.shutdown()
        windowController.close()
    }

    @Test("Rendered SpriteKit scene has transparent corners and opaque visible test object at center")
    @MainActor
    func renderedScenePixelTransparencyAndVisibility() throws {
        let hostView = DesktopContentView(frame: NSRect(x: 0, y: 0, width: 240, height: 240))
        let renderer = DesktopRenderer()
        renderer.attach(to: hostView)

        let renderView = try #require(renderer.renderView)
        let scene = try #require(renderer.scene)
        let texture = try #require(renderView.texture(from: scene))
        let cgImage = texture.cgImage()

        let width = cgImage.width
        let height = cgImage.height
        #expect(width > 0 && height > 0)

        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
        let context = try #require(CGContext(
            data: &rgba,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ))
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

        let cornerOffset = (2 * width + 2) * 4
        let centerOffset = ((height / 2) * width + (width / 2)) * 4
        let cornerAlpha = rgba[cornerOffset + 3]
        let centerAlpha = rgba[centerOffset + 3]

        #expect(cornerAlpha == 0)
        #expect(centerAlpha > 200)

        renderer.setPreferredFramesPerSecond(15)
        #expect(renderView.preferredFramesPerSecond == 15)

        renderer.shutdown()
    }

    @Test("RenderingConfiguration clamps idle FPS bounds and preserves adaptive pacing defaults")
    func idleRenderingConfigurationBounds() {
        let defaults = RenderingConfiguration()
        #expect(defaults.idlePreferredFramesPerSecond == 15)
        #expect(defaults.adaptiveIdlePacingEnabled == true)

        let clampedLow = RenderingConfiguration(idlePreferredFramesPerSecond: 1)
        #expect(clampedLow.idlePreferredFramesPerSecond == 5)

        let clampedHigh = RenderingConfiguration(idlePreferredFramesPerSecond: 60)
        #expect(clampedHigh.idlePreferredFramesPerSecond == 30)
    }

    @Test("RenderPacingPolicy enforces pause, instantaneous responsive ramp-up, and 15 FPS stationary idle")
    @MainActor
    func renderPacingPolicyAndDesktopRendererIntegration() throws {
        let config = RenderingConfiguration(preferredFramesPerSecond: 60, idlePreferredFramesPerSecond: 15)

        // 1. Hidden or sleeping always pauses regardless of interaction flags.
        let hiddenDecision = RenderPacingPolicy.resolve(
            inputs: RenderPacingInputs(isWindowVisible: false, isHovering: true, isMoving: true),
            configuration: config
        )
        #expect(hiddenDecision.mode == .paused)
        #expect(hiddenDecision.isPaused == true)

        let sleepDecision = RenderPacingPolicy.resolve(
            inputs: RenderPacingInputs(isWindowVisible: true, isSystemSleeping: true, isUserInteracting: true),
            configuration: config
        )
        #expect(sleepDecision.mode == .paused)
        #expect(sleepDecision.isPaused == true)

        // 2. Stationary visible idle -> 15 FPS low-power mode.
        let idleInputs = RenderPacingInputs(
            isWindowVisible: true,
            isSystemSleeping: false,
            isAdaptivePacingEnabled: true,
            isUserInteracting: false,
            isHovering: false,
            isMoving: false,
            behaviorMode: .resting,
            animationState: .idle
        )
        let idleDecision = RenderPacingPolicy.resolve(inputs: idleInputs, configuration: config)
        #expect(idleDecision == RenderPacingDecision(mode: .lowPowerIdle, isPaused: false, targetFramesPerSecond: 15))

        // 3. Hover, interaction, movement, wandering, or transient animation ramp to 60 FPS immediately.
        #expect(RenderPacingPolicy.resolve(
            inputs: RenderPacingInputs(isHovering: true),
            configuration: config
        ).mode == .responsive)
        #expect(RenderPacingPolicy.resolve(
            inputs: RenderPacingInputs(isMoving: true),
            configuration: config
        ).targetFramesPerSecond == 60)
        #expect(RenderPacingPolicy.resolve(
            inputs: RenderPacingInputs(behaviorMode: .wandering),
            configuration: config
        ).mode == .responsive)
        #expect(RenderPacingPolicy.resolve(
            inputs: RenderPacingInputs(animationState: .animating(.interactionTapReact)),
            configuration: config
        ).mode == .responsive)

        // 4. Adaptive disabled stays at responsive 60 FPS.
        let disabledDecision = RenderPacingPolicy.resolve(
            inputs: RenderPacingInputs(isAdaptivePacingEnabled: false),
            configuration: config
        )
        #expect(disabledDecision == RenderPacingDecision(mode: .responsive, isPaused: false, targetFramesPerSecond: 60))

        // 5. DesktopRenderer applies pacing transitions cleanly onto live SKView.
        let hostView = DesktopContentView(frame: NSRect(x: 0, y: 0, width: 240, height: 240))
        let renderer = DesktopRenderer(configuration: config)
        renderer.attach(to: hostView)
        let renderView = try #require(renderer.renderView)

        _ = renderer.updatePacing(for: idleInputs)
        #expect(renderer.currentPacingMode == .lowPowerIdle)
        #expect(renderer.isPaused == false)
        #expect(renderView.preferredFramesPerSecond == 15)

        _ = renderer.updatePacing(for: RenderPacingInputs(isHovering: true))
        #expect(renderer.currentPacingMode == .responsive)
        #expect(renderView.preferredFramesPerSecond == 60)

        _ = renderer.updatePacing(for: RenderPacingInputs(isSystemSleeping: true))
        #expect(renderer.currentPacingMode == .paused)
        #expect(renderer.isPaused == true)

        renderer.shutdown()
    }

    @Test("RenderPacingPolicy runs posture transitions at 60 FPS and settles sustained sit/sleep at 15 FPS")
    @MainActor
    func renderPacingSustainedPosturesAndTransitions() throws {
        let config = RenderingConfiguration(
            preferredFramesPerSecond: 60,
            idlePreferredFramesPerSecond: 15,
            adaptiveIdlePacingEnabled: true
        )

        // Entry/exit transitions require smooth 60 FPS responsive pacing.
        let sitEntry = RenderPacingPolicy.resolve(
            inputs: RenderPacingInputs(animationState: .transitioning(to: .postureSit)),
            configuration: config
        )
        #expect(sitEntry == RenderPacingDecision(mode: .responsive, isPaused: false, targetFramesPerSecond: 60))

        let sleepEntry = RenderPacingPolicy.resolve(
            inputs: RenderPacingInputs(animationState: .transitioning(to: .postureSleep)),
            configuration: config
        )
        #expect(sleepEntry == RenderPacingDecision(mode: .responsive, isPaused: false, targetFramesPerSecond: 60))

        let wakeExit = RenderPacingPolicy.resolve(
            inputs: RenderPacingInputs(animationState: .transitioning(to: .resetToNeutral)),
            configuration: config
        )
        #expect(wakeExit == RenderPacingDecision(mode: .responsive, isPaused: false, targetFramesPerSecond: 60))

        // Settled sit & sleep return cleanly to 15 FPS low-power idle cadence.
        let settledSit = RenderPacingPolicy.resolve(
            inputs: RenderPacingInputs(animationState: .animating(.postureSit)),
            configuration: config
        )
        #expect(settledSit == RenderPacingDecision(mode: .lowPowerIdle, isPaused: false, targetFramesPerSecond: 15))

        let settledSleep = RenderPacingPolicy.resolve(
            inputs: RenderPacingInputs(animationState: .animating(.postureSleep)),
            configuration: config
        )
        #expect(settledSleep == RenderPacingDecision(mode: .lowPowerIdle, isPaused: false, targetFramesPerSecond: 15))

        // Hover or direct interaction during settled postures preempts immediately to 60 FPS.
        let hoverWhileSitting = RenderPacingPolicy.resolve(
            inputs: RenderPacingInputs(isHovering: true, animationState: .animating(.postureSit)),
            configuration: config
        )
        #expect(hoverWhileSitting == RenderPacingDecision(mode: .responsive, isPaused: false, targetFramesPerSecond: 60))

        // System sleep or hidden window pauses cleanly regardless of posture.
        let hiddenWhileSleeping = RenderPacingPolicy.resolve(
            inputs: RenderPacingInputs(isWindowVisible: false, animationState: .animating(.postureSleep)),
            configuration: config
        )
        #expect(hiddenWhileSleeping == RenderPacingDecision(mode: .paused, isPaused: true, targetFramesPerSecond: 60))

        // Verify live DesktopRenderer cadence stepping across posture lifecycle.
        let hostView = DesktopContentView(frame: NSRect(x: 0, y: 0, width: 240, height: 240))
        let renderer = DesktopRenderer(configuration: config)
        renderer.attach(to: hostView)
        let renderView = try #require(renderer.renderView)

        _ = renderer.updatePacing(for: RenderPacingInputs(animationState: .transitioning(to: .postureSit)))
        #expect(renderView.preferredFramesPerSecond == 60)

        _ = renderer.updatePacing(for: RenderPacingInputs(animationState: .animating(.postureSit)))
        #expect(renderer.currentPacingMode == .lowPowerIdle)
        #expect(renderView.preferredFramesPerSecond == 15)

        _ = renderer.updatePacing(for: RenderPacingInputs(isUserInteracting: true, animationState: .animating(.postureSit)))
        #expect(renderer.currentPacingMode == .responsive)
        #expect(renderView.preferredFramesPerSecond == 60)

        _ = renderer.updatePacing(for: RenderPacingInputs(animationState: .animating(.postureSleep)))
        #expect(renderer.currentPacingMode == .lowPowerIdle)
        #expect(renderView.preferredFramesPerSecond == 15)

        renderer.shutdown()
    }

    @Test("RenderPacingPolicy paces greet and listen/think transitions at 60 FPS and settles listen/think at 15 FPS")
    @MainActor
    func renderPacingReactiveExpressionsGreetListenAndThink() throws {
        let config = RenderingConfiguration(
            preferredFramesPerSecond: 60,
            idlePreferredFramesPerSecond: 15,
            adaptiveIdlePacingEnabled: true
        )

        // Greet runs at 60 FPS responsive pacing.
        #expect(RenderPacingPolicy.resolve(
            inputs: RenderPacingInputs(animationState: .animating(.expressiveGreet)),
            configuration: config
        ) == RenderPacingDecision(mode: .responsive, isPaused: false, targetFramesPerSecond: 60))

        // Listen & Think entry transitions run at 60 FPS.
        #expect(RenderPacingPolicy.resolve(
            inputs: RenderPacingInputs(animationState: .transitioning(to: .expressiveListen)),
            configuration: config
        ) == RenderPacingDecision(mode: .responsive, isPaused: false, targetFramesPerSecond: 60))

        #expect(RenderPacingPolicy.resolve(
            inputs: RenderPacingInputs(animationState: .transitioning(to: .expressiveThink)),
            configuration: config
        ) == RenderPacingDecision(mode: .responsive, isPaused: false, targetFramesPerSecond: 60))

        // Settled Listen & Think step down cleanly to 15 FPS lowPowerIdle.
        #expect(RenderPacingPolicy.resolve(
            inputs: RenderPacingInputs(animationState: .animating(.expressiveListen)),
            configuration: config
        ) == RenderPacingDecision(mode: .lowPowerIdle, isPaused: false, targetFramesPerSecond: 15))

        #expect(RenderPacingPolicy.resolve(
            inputs: RenderPacingInputs(animationState: .animating(.expressiveThink)),
            configuration: config
        ) == RenderPacingDecision(mode: .lowPowerIdle, isPaused: false, targetFramesPerSecond: 15))

        // Direct hover/interaction during settled listen/think escalates instantaneously to 60 FPS.
        #expect(RenderPacingPolicy.resolve(
            inputs: RenderPacingInputs(isHovering: true, animationState: .animating(.expressiveThink)),
            configuration: config
        ) == RenderPacingDecision(mode: .responsive, isPaused: false, targetFramesPerSecond: 60))

        // Live DesktopRenderer integration verifies 15 -> 60 -> 15 -> paused transitions.
        let hostView = DesktopContentView(frame: NSRect(x: 0, y: 0, width: 240, height: 240))
        let renderer = DesktopRenderer(configuration: config)
        renderer.attach(to: hostView)
        let renderView = try #require(renderer.renderView)

        _ = renderer.updatePacing(for: RenderPacingInputs(animationState: .transitioning(to: .expressiveListen)))
        #expect(renderView.preferredFramesPerSecond == 60)

        _ = renderer.updatePacing(for: RenderPacingInputs(animationState: .animating(.expressiveListen)))
        #expect(renderer.currentPacingMode == .lowPowerIdle)
        #expect(renderView.preferredFramesPerSecond == 15)

        _ = renderer.updatePacing(for: RenderPacingInputs(animationState: .animating(.expressiveGreet)))
        #expect(renderer.currentPacingMode == .responsive)
        #expect(renderView.preferredFramesPerSecond == 60)

        _ = renderer.updatePacing(for: RenderPacingInputs(animationState: .animating(.expressiveThink)))
        #expect(renderer.currentPacingMode == .lowPowerIdle)
        #expect(renderView.preferredFramesPerSecond == 15)

        _ = renderer.updatePacing(for: RenderPacingInputs(isWindowVisible: false, animationState: .animating(.expressiveThink)))
        #expect(renderer.currentPacingMode == .paused)
        #expect(renderer.isPaused == true)

        renderer.shutdown()
    }

    @Test("RenderPacingPolicy keeps active talking responsive at 60 FPS without regressing settled idle or posture cadence")
    @MainActor
    func renderPacingTalkingAndPostureRegression() throws {
        let config = RenderingConfiguration(
            preferredFramesPerSecond: 60,
            idlePreferredFramesPerSecond: 15,
            adaptiveIdlePacingEnabled: true
        )

        #expect(RenderPacingPolicy.resolve(
            inputs: RenderPacingInputs(animationState: .transitioning(to: .expressiveTalk)),
            configuration: config
        ) == RenderPacingDecision(mode: .responsive, isPaused: false, targetFramesPerSecond: 60))

        #expect(RenderPacingPolicy.resolve(
            inputs: RenderPacingInputs(animationState: .animating(.expressiveTalk)),
            configuration: config
        ) == RenderPacingDecision(mode: .responsive, isPaused: false, targetFramesPerSecond: 60))

        #expect(RenderPacingPolicy.resolve(
            inputs: RenderPacingInputs(animationState: .transitioning(to: .resetToNeutral)),
            configuration: config
        ) == RenderPacingDecision(mode: .responsive, isPaused: false, targetFramesPerSecond: 60))

        #expect(RenderPacingPolicy.resolve(
            inputs: RenderPacingInputs(animationState: .animating(.expressiveListen)),
            configuration: config
        ) == RenderPacingDecision(mode: .lowPowerIdle, isPaused: false, targetFramesPerSecond: 15))

        #expect(RenderPacingPolicy.resolve(
            inputs: RenderPacingInputs(animationState: .animating(.postureSit)),
            configuration: config
        ) == RenderPacingDecision(mode: .lowPowerIdle, isPaused: false, targetFramesPerSecond: 15))

        let hostView = DesktopContentView(frame: NSRect(x: 0, y: 0, width: 240, height: 240))
        let renderer = DesktopRenderer(configuration: config)
        renderer.attach(to: hostView)
        let renderView = try #require(renderer.renderView)

        _ = renderer.updatePacing(for: RenderPacingInputs(animationState: .animating(.expressiveListen)))
        #expect(renderView.preferredFramesPerSecond == 15)

        _ = renderer.updatePacing(for: RenderPacingInputs(animationState: .animating(.expressiveTalk)))
        #expect(renderer.currentPacingMode == .responsive)
        #expect(renderView.preferredFramesPerSecond == 60)

        _ = renderer.updatePacing(for: RenderPacingInputs(animationState: .animating(.postureSit)))
        #expect(renderer.currentPacingMode == .lowPowerIdle)
        #expect(renderView.preferredFramesPerSecond == 15)

        _ = renderer.updatePacing(for: RenderPacingInputs(isSystemSleeping: true, animationState: .animating(.expressiveTalk)))
        #expect(renderer.currentPacingMode == .paused)
        #expect(renderer.isPaused == true)

        renderer.shutdown()
    }
}
