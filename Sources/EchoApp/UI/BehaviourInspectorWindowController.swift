import AppKit
import SwiftUI

/// Lazily instantiates ECHO's SwiftUI Behaviour Debug Inspector window and runs live 2 Hz refresh
/// ONLY while open so closed UI imposes zero idle CPU or memory overhead (`Stage D4`).
@MainActor
public final class BehaviourInspectorWindowController: NSObject, NSWindowDelegate {
    public private(set) var window: NSWindow?
    public private(set) var activeViewModel: BehaviourInspectorViewModel?
    public var isWindowOpen: Bool { window != nil }
    public var hasActiveRefreshTimer: Bool { refreshTimer != nil }

    private let viewModelFactory: () -> BehaviourInspectorViewModel
    private let activationHandler: (NSWindow) -> Void
    private let refreshInterval: TimeInterval
    private var refreshTimer: Timer?

    public init(
        refreshInterval: TimeInterval = 0.5,
        viewModelFactory: @escaping () -> BehaviourInspectorViewModel,
        activationHandler: @escaping (NSWindow) -> Void = { window in
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
        }
    ) {
        self.refreshInterval = max(0.2, refreshInterval)
        self.viewModelFactory = viewModelFactory
        self.activationHandler = activationHandler
        super.init()
    }

    isolated deinit {
        invalidateRefreshTimer()
    }

    public func open() {
        if let existingWindow = window, let existingVM = activeViewModel {
            existingVM.refresh()
            startRefreshTimerIfNeeded()
            activationHandler(existingWindow)
            return
        }

        let viewModel = viewModelFactory()
        let rootView = BehaviourInspectorView(viewModel: viewModel)
        let hostingController = NSHostingController(rootView: rootView)

        let createdWindow = NSWindow(contentViewController: hostingController)
        createdWindow.title = "ECHO Behaviour Inspector"
        createdWindow.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        createdWindow.isReleasedWhenClosed = false
        createdWindow.center()
        createdWindow.delegate = self

        self.activeViewModel = viewModel
        self.window = createdWindow
        startRefreshTimerIfNeeded()
        activationHandler(createdWindow)
    }

    public func close() {
        window?.close()
    }

    public func windowWillClose(_ notification: Notification) {
        invalidateRefreshTimer()
        window?.delegate = nil
        window?.contentViewController = nil
        window = nil
        activeViewModel = nil
    }

    private func startRefreshTimerIfNeeded() {
        guard refreshTimer == nil else { return }
        refreshTimer = Timer.scheduledTimer(withTimeInterval: refreshInterval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.activeViewModel?.refresh()
            }
        }
    }

    private func invalidateRefreshTimer() {
        refreshTimer?.invalidate()
        refreshTimer = nil
    }
}
