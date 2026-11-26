import AppKit
import SpriteKit

/// Transparent `SKView` configured for Retina desktop compositing and direct pointer events inside `DesktopContentView`.
@MainActor
public final class SpriteKitRenderView: SKView {
    public override var isOpaque: Bool { false }
    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    public var onPointerEvent: ((PointerEvent) -> Void)?
    private var trackingAreaRef: NSTrackingArea?

    public init(frame frameRect: NSRect, configuration: RenderingConfiguration) {
        super.init(frame: frameRect)
        apply(configuration: configuration)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    public func apply(configuration: RenderingConfiguration) {
        allowsTransparency = true
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        layer?.isOpaque = false
        autoresizingMask = [.width, .height]

        preferredFramesPerSecond = configuration.preferredFramesPerSecond
        ignoresSiblingOrder = configuration.ignoresSiblingOrder
        showsFPS = configuration.showsDebugStatistics
        showsNodeCount = configuration.showsDebugStatistics
        showsDrawCount = configuration.showsDebugStatistics
    }

    /// Interactive character silhouette bounds inside the view, leaving outer corners click-through.
    public func interactiveHitRect() -> NSRect {
        bounds.insetBy(dx: bounds.width * 0.16, dy: bounds.height * 0.10)
    }

    public override func hitTest(_ point: NSPoint) -> NSView? {
        let localPoint = convert(point, from: superview)
        guard interactiveHitRect().contains(localPoint) else {
            return nil
        }
        return super.hitTest(point)
    }

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: interactiveHitRect(),
            options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    public override func mouseEntered(with event: NSEvent) {
        onPointerEvent?(.hoverEntered)
    }

    public override func mouseExited(with event: NSEvent) {
        onPointerEvent?(.hoverExited)
    }

    public override func mouseMoved(with event: NSEvent) {
        let local = convert(event.locationInWindow, from: nil)
        let inScene = CGPoint(x: local.x - bounds.midX, y: local.y - bounds.midY)
        onPointerEvent?(.cursorMoved(inScenePoint: inScene, globalPoint: NSEvent.mouseLocation))
    }

    public override func mouseDown(with event: NSEvent) {
        onPointerEvent?(.mouseDown(globalPoint: NSEvent.mouseLocation))
    }

    public override func mouseDragged(with event: NSEvent) {
        let delta = CGSize(width: event.deltaX, height: -event.deltaY)
        onPointerEvent?(.dragMoved(globalPoint: NSEvent.mouseLocation, delta: delta))
    }

    public override func mouseUp(with event: NSEvent) {
        onPointerEvent?(.mouseUp(globalPoint: NSEvent.mouseLocation, wasDragged: false))
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        synchronizeBackingScale()
    }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        synchronizeBackingScale()
    }

    private func synchronizeBackingScale() {
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
        layer?.contentsScale = scale
    }
}
