import AppKit
import SwiftUI

/// Lazily instantiates ECHO's SwiftUI 5-Type Memory Inspector window (`PHASE-H H4`).
/// Drops references on close so closed UI imposes zero idle CPU or memory overhead.
@MainActor
public final class MemoryInspectorWindowController: NSObject, NSWindowDelegate {
    public private(set) var window: NSWindow?
    public private(set) var activeViewModel: MemoryInspectorViewModel?
    public var isWindowOpen: Bool { window != nil }

    private let viewModelFactory: () -> MemoryInspectorViewModel
    private let activationHandler: (NSWindow) -> Void

    public init(
        viewModelFactory: @escaping () -> MemoryInspectorViewModel,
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
        let rootView = MemoryInspectorView(viewModel: viewModel)
        let hostingController = NSHostingController(rootView: rootView)

        let createdWindow = NSWindow(contentViewController: hostingController)
        createdWindow.title = "ECHO Memory Inspector"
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
