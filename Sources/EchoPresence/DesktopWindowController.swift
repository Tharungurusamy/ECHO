import AppKit

/// Owns creation, positioning, screen clamping, and visibility lifecycle of ECHO's desktop window.
@MainActor
public final class DesktopWindowController {
    public private(set) var configuration: DesktopWindowConfiguration
    public private(set) var panel: DesktopPanel?
    public private(set) var contentView: DesktopContentView?
    public private(set) var isVisible: Bool = false
    public var onVisibilityChanged: ((Bool) -> Void)?

    private let screenProvider: () -> [ScreenDescriptor]
    private var screenObserver: NSObjectProtocol?

    public init(
        configuration: DesktopWindowConfiguration = DesktopWindowConfiguration(),
        screenProvider: @escaping () -> [ScreenDescriptor] = { ScreenDescriptor.currentScreens() }
    ) {
        self.configuration = configuration
        self.screenProvider = screenProvider
    }

    isolated deinit {
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
        }
    }

    /// Creates the single managed desktop panel if it does not yet exist.
    @discardableResult
    public func createWindowIfNeeded() -> DesktopPanel {
        if let existing = panel {
            return existing
        }

        let initialFrame = computeInitialFrame()
        let createdPanel = DesktopPanel(contentRect: initialFrame, configuration: configuration)
        let surface = DesktopContentView(frame: NSRect(origin: .zero, size: initialFrame.size))
        createdPanel.contentView = surface

        self.panel = createdPanel
        self.contentView = surface
        observeScreenChangesIfNeeded()
        return createdPanel
    }

    /// Shows the desktop window without stealing keyboard focus from active applications.
    public func show() {
        let targetPanel = createWindowIfNeeded()
        ensureWithinVisibleScreenBounds()
        targetPanel.orderFrontRegardless()
        isVisible = true
        onVisibilityChanged?(true)
    }

    /// Hides the desktop window without destroying it.
    public func hide() {
        panel?.orderOut(nil)
        isVisible = false
        onVisibilityChanged?(false)
    }

    /// Toggles window visibility.
    public func toggleVisibility() {
        if isVisible {
            hide()
        } else {
            show()
        }
    }

    /// Updates window origin, clamping within the appropriate display's visible frame when requested.
    public func setPosition(_ origin: CGPoint, clampToVisibleFrame: Bool = true) {
        let targetPanel = createWindowIfNeeded()
        let size = targetPanel.frame.size
        let resolvedOrigin: CGPoint

        if clampToVisibleFrame {
            let candidateFrame = CGRect(origin: origin, size: size)
            if let screen = ScreenGeometry.targetScreen(for: candidateFrame, from: screenProvider()) {
                resolvedOrigin = ScreenGeometry.clampOrigin(origin, windowSize: size, within: screen.visibleFrame)
            } else {
                resolvedOrigin = origin
            }
        } else {
            resolvedOrigin = origin
        }

        targetPanel.setFrameOrigin(resolvedOrigin)
    }

    /// Repositions the window using the configured placement on the primary display.
    public func repositionToDefault() {
        let targetPanel = createWindowIfNeeded()
        let frame = computeInitialFrame()
        targetPanel.setFrame(frame, display: true)
    }

    /// Updates click-through behaviour dynamically.
    public func setIgnoresMouseEvents(_ ignores: Bool) {
        configuration = configuration.with(ignoresMouseEvents: ignores)
        panel?.ignoresMouseEvents = ignores
    }

    /// Updates the desktop window level preset dynamically.
    public func setWindowLevel(_ windowLevel: DesktopWindowLevel) {
        configuration = configuration.with(windowLevel: windowLevel)
        panel?.level = windowLevel.nsWindowLevel
    }

    /// Updates bounded desktop window opacity (`[0.35, 1.0]`).
    public func setOpacity(_ opacity: Double) {
        configuration = configuration.with(windowOpacity: opacity)
        panel?.alphaValue = CGFloat(configuration.windowOpacity)
    }

    /// Updates bounded character/window scale (`[0.65, 1.50]`), anchoring near current center and clamping inside display bounds.
    public func setCharacterScale(_ scale: Double) {
        let updated = configuration.with(characterScale: scale)
        configuration = updated
        guard let targetPanel = panel else {
            return
        }

        let newSize = updated.effectiveWindowSize
        let currentFrame = targetPanel.frame
        let centeredOrigin = CGPoint(
            x: currentFrame.midX - (newSize.width / 2.0),
            y: currentFrame.midY - (newSize.height / 2.0)
        )
        let candidateFrame = CGRect(origin: centeredOrigin, size: newSize)
        let screens = screenProvider()
        let resolvedOrigin: CGPoint
        if let targetScreen = ScreenGeometry.targetScreen(for: candidateFrame, from: screens)
            ?? ScreenGeometry.primaryScreen(from: screens) {
            resolvedOrigin = ScreenGeometry.clampOrigin(centeredOrigin, windowSize: newSize, within: targetScreen.visibleFrame)
        } else {
            resolvedOrigin = centeredOrigin
        }
        targetPanel.setFrame(CGRect(origin: resolvedOrigin, size: newSize), display: true)
    }

    /// Restores a previously saved desktop origin safely across monitor topology changes,
    /// falling back to default placement if `savedOrigin` is missing, non-finite, or no displays are available.
    @discardableResult
    public func restoreWindowOrigin(_ savedOrigin: CGPoint?) -> Bool {
        let targetPanel = createWindowIfNeeded()
        let screens = screenProvider()
        guard let savedOrigin,
              savedOrigin.x.isFinite,
              savedOrigin.y.isFinite,
              !screens.isEmpty else {
            repositionToDefault()
            return false
        }

        let size = targetPanel.frame.size
        let candidate = CGRect(origin: savedOrigin, size: size)
        guard let targetScreen = ScreenGeometry.targetScreen(for: candidate, from: screens)
            ?? ScreenGeometry.primaryScreen(from: screens) else {
            repositionToDefault()
            return false
        }

        let clampedOrigin = ScreenGeometry.clampOrigin(
            savedOrigin,
            windowSize: size,
            within: targetScreen.visibleFrame
        )
        targetPanel.setFrameOrigin(clampedOrigin)
        return true
    }

    /// Re-clamps the managed window inside the nearest valid display's visible frame.
    public func ensureWithinVisibleScreenBounds() {
        guard let targetPanel = panel else {
            return
        }
        let screens = screenProvider()
        guard let targetScreen = ScreenGeometry.targetScreen(for: targetPanel.frame, from: screens)
            ?? ScreenGeometry.primaryScreen(from: screens) else {
            return
        }

        let clampedOrigin = ScreenGeometry.clampOrigin(
            targetPanel.frame.origin,
            windowSize: targetPanel.frame.size,
            within: targetScreen.visibleFrame
        )
        if clampedOrigin != targetPanel.frame.origin {
            targetPanel.setFrameOrigin(clampedOrigin)
        }
    }

    /// Dismisses and cleans up observers when the application terminates.
    public func close() {
        hide()
        panel?.close()
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
            self.screenObserver = nil
        }
    }

    private func computeInitialFrame() -> CGRect {
        let scaledSize = configuration.effectiveWindowSize
        let screens = screenProvider()
        guard let primary = ScreenGeometry.primaryScreen(from: screens) else {
            return CGRect(origin: .zero, size: scaledSize)
        }
        let origin = ScreenGeometry.initialOrigin(
            for: scaledSize,
            in: primary,
            placement: configuration.placement
        )
        return CGRect(origin: origin, size: scaledSize)
    }

    private func observeScreenChangesIfNeeded() {
        guard screenObserver == nil else {
            return
        }
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.ensureWithinVisibleScreenBounds()
            }
        }
    }
}
