import AppKit

/// Transparent, layer-backed content surface designed to host ECHO's rendering view.
@MainActor
public final class DesktopContentView: NSView {
    public override var isOpaque: Bool { false }
    public var onBoundsSizeChanged: ((CGSize) -> Void)?

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        configureSurface()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    private func configureSurface() {
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        layer?.isOpaque = false
        autoresizingMask = [.width, .height]
    }

    public override func layout() {
        super.layout()
        onBoundsSizeChanged?(bounds.size)
    }

    public override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        // If subviews (e.g., SpriteKitRenderView) declined the point as transparent margin, pass through.
        if !subviews.isEmpty && hit === self {
            return nil
        }
        return hit
    }

    public override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        onBoundsSizeChanged?(newSize)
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
