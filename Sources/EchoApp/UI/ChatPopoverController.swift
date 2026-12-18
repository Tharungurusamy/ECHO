import AppKit
import EchoPresence
import SwiftUI

private final class ChatFloatingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// Lazily instantiates, anchors, repositions, and tears down ECHO's floating conversation popover (`G4`).
@MainActor
public final class ChatPopoverController: NSObject, NSWindowDelegate {
    public static let defaultPopoverSize = CGSize(width: 380, height: 460)
    public static let expandedWorkspaceSize = CGSize(width: 820, height: 590)

    public private(set) var panel: NSPanel?
    public private(set) var activeViewModel: ChatPopoverViewModel?
    public var isPopoverOpen: Bool { panel != nil }
    public var hasActiveMonitors: Bool { windowMoveObserver != nil || escapeMonitor != nil }

    private var cachedTurns: [ChatConversationTurn] = []
    private var windowMoveObserver: NSObjectProtocol?
    private var escapeMonitor: Any?

    private let viewModelFactory: ([ChatConversationTurn], @escaping @MainActor ([ChatConversationTurn]) -> Void) -> ChatPopoverViewModel
    private let anchorWindowProvider: () -> NSWindow?
    private let anchorFrameProvider: () -> CGRect?
    private let screensProvider: () -> [ScreenDescriptor]
    private let activationHandler: (NSPanel) -> Void
    private let onVisibilityChanged: (Bool) -> Void
    private let installLocalEventMonitors: Bool

    public init(
        viewModelFactory: @escaping ([ChatConversationTurn], @escaping @MainActor ([ChatConversationTurn]) -> Void) -> ChatPopoverViewModel,
        anchorWindowProvider: @escaping () -> NSWindow?,
        anchorFrameProvider: @escaping () -> CGRect?,
        screensProvider: @escaping () -> [ScreenDescriptor] = {
            ScreenDescriptor.currentScreens()
        },
        activationHandler: @escaping (NSPanel) -> Void = { panel in
            NSApp.activate(ignoringOtherApps: true)
            panel.makeKeyAndOrderFront(nil)
        },
        onVisibilityChanged: @escaping (Bool) -> Void = { _ in },
        installLocalEventMonitors: Bool = true
    ) {
        self.viewModelFactory = viewModelFactory
        self.anchorWindowProvider = anchorWindowProvider
        self.anchorFrameProvider = anchorFrameProvider
        self.screensProvider = screensProvider
        self.activationHandler = activationHandler
        self.onVisibilityChanged = onVisibilityChanged
        self.installLocalEventMonitors = installLocalEventMonitors
        super.init()
    }

    isolated deinit {
        removeObserversAndMonitors()
    }

    /// Toggles the floating popover open or closed.
    public func toggle() {
        if isPopoverOpen {
            close()
        } else {
            open()
        }
    }

    /// Opens or focuses the anchored floating popover, instantiating it lazily when closed.
    public func open() {
        if let existingPanel = panel, let existingVM = activeViewModel {
            repositionIfOpen()
            existingVM.focusInput()
            activationHandler(existingPanel)
            return
        }

        let viewModel = viewModelFactory(cachedTurns) { [weak self] updatedTurns in
            self?.cachedTurns = updatedTurns.filter { !$0.isStreaming }
        }
        viewModel.onWorkspaceExpansionChanged = { [weak self] _ in
            self?.repositionIfOpen(animateResize: true)
        }

        let initialSize = viewModel.isWorkspaceExpanded ? Self.expandedWorkspaceSize : Self.defaultPopoverSize
        let rootView = ChatPopoverView(
            viewModel: viewModel,
            onDismiss: { [weak self] in
                self?.close()
            }
        )
        let hostingController = NSHostingController(rootView: rootView)
        let createdPanel = ChatFloatingPanel(
            contentRect: NSRect(origin: .zero, size: initialSize),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        createdPanel.isOpaque = false
        createdPanel.backgroundColor = .clear
        createdPanel.hasShadow = true
        createdPanel.level = .floating
        createdPanel.isFloatingPanel = true
        createdPanel.hidesOnDeactivate = false
        createdPanel.isReleasedWhenClosed = false
        createdPanel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        createdPanel.isMovableByWindowBackground = true
        createdPanel.contentViewController = hostingController
        createdPanel.setContentSize(initialSize)
        createdPanel.delegate = self

        self.activeViewModel = viewModel
        self.panel = createdPanel

        repositionIfOpen()
        installObserversAndMonitors()
        viewModel.openPopover()
        activationHandler(createdPanel)
        onVisibilityChanged(true)
    }

    /// Repositions (and resizes when expanded/collapsed) the popover near ECHO inside the screen's `visibleFrame`.
    public func repositionIfOpen(animateResize: Bool = false) {
        guard let panel else { return }
        let targetSize = (activeViewModel?.isWorkspaceExpanded == true)
            ? Self.expandedWorkspaceSize
            : Self.defaultPopoverSize
        let screens = screensProvider()
        guard let anchorFrame = anchorFrameProvider() else {
            if let fallbackScreen = ScreenGeometry.primaryScreen(from: screens) {
                let centered = ScreenGeometry.initialOrigin(
                    for: targetSize,
                    in: fallbackScreen,
                    placement: .center
                )
                panel.setFrame(NSRect(origin: centered, size: targetSize), display: true, animate: animateResize)
            } else {
                panel.setContentSize(targetSize)
            }
            return
        }

        guard let targetScreen = ScreenGeometry.targetScreen(for: anchorFrame, from: screens)
            ?? ScreenGeometry.primaryScreen(from: screens) else {
            panel.setContentSize(targetSize)
            return
        }

        let origin = ScreenGeometry.anchoredPopoverOrigin(
            for: targetSize,
            anchorFrame: anchorFrame,
            within: targetScreen.visibleFrame,
            spacing: 12
        )
        panel.setFrame(NSRect(origin: origin, size: targetSize), display: true, animate: animateResize)
    }

    /// Closes and releases the floating popover cleanly (`window = nil`, zero background monitors).
    public func close() {
        guard let existingPanel = panel else {
            removeObserversAndMonitors()
            return
        }
        teardown(existingPanel)
    }

    public func windowWillClose(_ notification: Notification) {
        guard let closingPanel = notification.object as? NSPanel, closingPanel === panel else {
            return
        }
        teardown(closingPanel)
    }

    private func teardown(_ targetPanel: NSPanel) {
        removeObserversAndMonitors()

        if let viewModel = activeViewModel {
            viewModel.dismissPopover()
            cachedTurns = viewModel.turns.filter { !$0.isStreaming }
        }

        targetPanel.delegate = nil
        targetPanel.contentViewController = nil
        panel = nil
        activeViewModel = nil

        if targetPanel.isVisible {
            targetPanel.close()
        }
        onVisibilityChanged(false)
    }

    private func installObserversAndMonitors() {
        removeObserversAndMonitors()

        if let anchorWindow = anchorWindowProvider() {
            windowMoveObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didMoveNotification,
                object: anchorWindow,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.repositionIfOpen()
                }
            }
        }

        if installLocalEventMonitors {
            escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, self.isPopoverOpen, event.keyCode == 53 else {
                    return event
                }
                self.close()
                return nil
            }
        }
    }

    private func removeObserversAndMonitors() {
        if let windowMoveObserver {
            NotificationCenter.default.removeObserver(windowMoveObserver)
            self.windowMoveObserver = nil
        }
        if let escapeMonitor {
            NSEvent.removeMonitor(escapeMonitor)
            self.escapeMonitor = nil
        }
    }
}
