import AppKit

/// Borderless, transparent, non-activating panel representing ECHO's desktop window.
@MainActor
public final class DesktopPanel: NSPanel {
    public override var canBecomeKey: Bool { false }
    public override var canBecomeMain: Bool { false }

    public init(contentRect: NSRect, configuration: DesktopWindowConfiguration) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        apply(configuration: configuration)
    }

    public func apply(configuration: DesktopWindowConfiguration) {
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        isMovable = false
        isMovableByWindowBackground = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        level = configuration.windowLevel.nsWindowLevel
        collectionBehavior = configuration.collectionBehavior
        ignoresMouseEvents = configuration.ignoresMouseEvents
        alphaValue = CGFloat(configuration.windowOpacity)
    }
}
