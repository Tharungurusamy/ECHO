import AppKit
import SwiftUI

/// Lazily instantiates ECHO's SwiftUI Knowledge Collections window (`PHASE-I I4`).
/// Tears down all references on close so closed UI imposes zero idle CPU or memory overhead.
@MainActor
public final class KnowledgeCollectionsWindowController: NSObject, NSWindowDelegate {
    public private(set) var window: NSWindow?
    public private(set) var activeViewModel: KnowledgeCollectionsViewModel?
    public var isWindowOpen: Bool { window != nil }

    private let viewModelFactory: () -> KnowledgeCollectionsViewModel
    private let activationHandler: (NSWindow) -> Void

    public init(
        viewModelFactory: @escaping () -> KnowledgeCollectionsViewModel,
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
        let rootView = KnowledgeCollectionsView(viewModel: viewModel)
        let hostingController = NSHostingController(rootView: rootView)

        let createdWindow = NSWindow(contentViewController: hostingController)
        createdWindow.title = "ECHO Knowledge Collections"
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
