import AppKit
import SpriteKit

/// Coordinates SpriteKit rendering surface lifecycle independently of window management.
@MainActor
public final class DesktopRenderer {
    public let configuration: RenderingConfiguration
    public private(set) var renderView: SpriteKitRenderView?
    public private(set) var scene: EchoRenderScene?
    public private(set) var isAttached: Bool = false
    public private(set) var isPaused: Bool = false
    public var onPointerEvent: ((PointerEvent) -> Void)? {
        didSet {
            renderView?.onPointerEvent = onPointerEvent
        }
    }

    public init(configuration: RenderingConfiguration = RenderingConfiguration()) {
        self.configuration = configuration
    }

    /// Attaches the transparent SpriteKit surface to the host content view and presents the scene.
    public func attach(to hostView: DesktopContentView) {
        if isAttached, let existingView = renderView {
            if existingView.superview !== hostView {
                existingView.frame = hostView.bounds
                hostView.addSubview(existingView)
            }
            return
        }

        let initialSize = hostView.bounds.size
        let view = SpriteKitRenderView(frame: hostView.bounds, configuration: configuration)
        view.onPointerEvent = onPointerEvent
        let renderScene = EchoRenderScene(size: initialSize)
        renderScene.scaleMode = configuration.sceneScaleMode
        renderScene.backgroundColor = .clear

        hostView.addSubview(view)
        view.presentScene(renderScene)

        self.renderView = view
        self.scene = renderScene
        self.isAttached = true
        setPaused(false)
    }

    /// Updates surface and scene dimensions cleanly when the host container resizes.
    public func updateSize(_ size: CGSize) {
        guard size.width > 0, size.height > 0 else {
            return
        }
        renderView?.frame = CGRect(origin: .zero, size: size)
        scene?.size = size
    }

    /// Synchronizes rendering and animation activity with window visibility to avoid idle GPU/CPU work.
    public func setVisible(_ visible: Bool) {
        if visible {
            if configuration.pausesWhenHidden {
                setPaused(false)
            }
            scene?.animationCoordinator.resume()
        } else {
            scene?.animationCoordinator.pause()
            if configuration.pausesWhenHidden {
                setPaused(true)
            }
        }
    }

    public func setPaused(_ paused: Bool) {
        isPaused = paused
        renderView?.isPaused = paused
        scene?.isPaused = paused
    }

    /// Adjusts the SpriteKit render cadence dynamically within `[1, 120]` FPS.
    public func setPreferredFramesPerSecond(_ fps: Int) {
        renderView?.preferredFramesPerSecond = min(max(1, fps), 120)
    }

    /// Cleanly tears down animations, scene presentation, and detaches the rendering view.
    public func shutdown() {
        scene?.animationCoordinator.stop(immediate: true)
        setPaused(true)
        renderView?.presentScene(nil)
        renderView?.removeFromSuperview()
        scene = nil
        renderView = nil
        isAttached = false
    }
}
