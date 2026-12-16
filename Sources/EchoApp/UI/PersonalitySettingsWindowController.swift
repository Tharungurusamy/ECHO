import AppKit
import SwiftUI

/// Lazily instantiates ECHO's 8D Personality & Internal State window (`PHASE-K K3`).
/// Drops all window/ViewModel references on close so closed UI incurs zero idle CPU or memory cost.
@MainActor
public final class PersonalitySettingsWindowController: NSObject, NSWindowDelegate {
    public private(set) var window: NSWindow?
    public private(set) var activeViewModel: PersonalitySettingsViewModel?
    public var isWindowOpen: Bool { window != nil }

    private let viewModelFactory: () -> PersonalitySettingsViewModel
    private let activationHandler: (NSWindow) -> Void

    public init(
        viewModelFactory: @escaping () -> PersonalitySettingsViewModel,
        activationHandler: @escaping (NSWindow) -> Void = { window in
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
        }
    ) {
        self.viewModelFactory = viewModelFactory
        self.activationHandler = activationHandler
        super.init()
    }

    public func open() {
        if let existingWindow = window, let existingVM = activeViewModel {
            existingVM.refreshInternalState()
            Task { await existingVM.refresh() }
            activationHandler(existingWindow)
            return
        }

        let viewModel = viewModelFactory()
        let rootView = PersonalitySettingsView(viewModel: viewModel)
        let hostingController = NSHostingController(rootView: rootView)

        let createdWindow = NSWindow(contentViewController: hostingController)
        createdWindow.title = "Personality & Style"
        createdWindow.styleMask = [.titled, .closable, .miniaturizable, .resizable]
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
