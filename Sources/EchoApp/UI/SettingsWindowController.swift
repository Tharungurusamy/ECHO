import AppKit
import SwiftUI

/// Lazily instantiates and releases ECHO's SwiftUI Settings window on demand so closed UI uses zero render overhead.
@MainActor
public final class SettingsWindowController: NSObject, NSWindowDelegate {
    public private(set) var window: NSWindow?
    public var isWindowOpen: Bool { window != nil }

    private let viewModelFactory: (SettingsTab) -> SettingsViewModel
    private let activationHandler: (NSWindow) -> Void

    public init(
        viewModelFactory: @escaping (SettingsTab) -> SettingsViewModel,
        activationHandler: @escaping (NSWindow) -> Void = { window in
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
        }
    ) {
        self.viewModelFactory = viewModelFactory
        self.activationHandler = activationHandler
        super.init()
    }

    public private(set) var activeViewModel: SettingsViewModel?

    /// Opens or focuses the Settings window at the requested tab, creating it lazily when absent.
    public func open(tab: SettingsTab = .presence) {
        if let existingWindow = window, let existingVM = activeViewModel {
            existingVM.selectedTab = tab
            existingVM.refreshAllState()
            activationHandler(existingWindow)
            return
        }

        let viewModel = viewModelFactory(tab)
        let rootView = SettingsView(viewModel: viewModel)
        let hostingController = NSHostingController(rootView: rootView)

        let createdWindow = NSWindow(contentViewController: hostingController)
        createdWindow.title = "ECHO Settings"
        createdWindow.styleMask = [.titled, .closable, .miniaturizable]
        createdWindow.isReleasedWhenClosed = false
        createdWindow.center()
        createdWindow.delegate = self

        self.activeViewModel = viewModel
        self.window = createdWindow
        activationHandler(createdWindow)
    }

    public func close() {
        window?.close()
    }

    public func windowWillClose(_ notification: Notification) {
        window?.delegate = nil
        window?.contentViewController = nil
        window = nil
        activeViewModel = nil
    }
}
