import AppKit
import SwiftUI

/// Lazily instantiates ECHO's Rapid Learning history & Undo window (`PHASE-J J3`).
/// Drops all references when closed so closed UI incurs zero idle CPU or memory overhead.
@MainActor
public final class LearningHistoryWindowController: NSObject, NSWindowDelegate {
    public private(set) var window: NSWindow?
    public private(set) var activeViewModel: LearningHistoryViewModel?
    public var isWindowOpen: Bool { window != nil }

    private let viewModelFactory: () -> LearningHistoryViewModel
    private let activationHandler: (NSWindow) -> Void

    public init(
        viewModelFactory: @escaping () -> LearningHistoryViewModel,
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
            Task { await existingVM.refresh() }
            activationHandler(existingWindow)
            return
        }

        let viewModel = viewModelFactory()
        let rootView = LearningHistoryView(viewModel: viewModel)
        let hostingController = NSHostingController(rootView: rootView)

        let createdWindow = NSWindow(contentViewController: hostingController)
        createdWindow.title = "What ECHO Learned"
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
