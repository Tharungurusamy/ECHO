import AppKit
import SwiftUI

/// Lazily instantiates ECHO's Perception & TCC Privacy Onboarding window (`PHASE-M M1`).
/// Drops references on close so closed windows incur zero idle CPU/RAM cost.
@MainActor
public final class PerceptionOnboardingWindowController: NSObject, NSWindowDelegate {
    public private(set) var window: NSWindow?
    public private(set) var activeViewModel: PerceptionOnboardingViewModel?
    public var isWindowOpen: Bool { window != nil }

    private let viewModelFactory: () -> PerceptionOnboardingViewModel
    private let activationHandler: (NSWindow) -> Void

    public init(
        viewModelFactory: @escaping () -> PerceptionOnboardingViewModel,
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
            existingVM.refresh()
            activationHandler(existingWindow)
            return
        }

        let viewModel = viewModelFactory()
        let rootView = PerceptionOnboardingView(viewModel: viewModel)
        let hostingController = NSHostingController(rootView: rootView)

        let createdWindow = NSWindow(contentViewController: hostingController)
        createdWindow.title = "Perception & Privacy"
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
