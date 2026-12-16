import AppKit
import EchoBridge
import SwiftUI

/// Lazily instantiates ECHO's native human Approval Sheet window when a Tier 2/3 action requests confirmation (`PHASE-N N2`).
@MainActor
public final class ApprovalSheetWindowController: NSObject, NSWindowDelegate {
    public private(set) var window: NSWindow?
    public private(set) var activeViewModel: ApprovalSheetViewModel?
    public var isWindowOpen: Bool { window != nil }

    private let viewModelFactory: (BridgeAgentApprovalRequestPayload) -> ApprovalSheetViewModel
    private let activationHandler: (NSWindow) -> Void

    public init(
        viewModelFactory: @escaping (BridgeAgentApprovalRequestPayload) -> ApprovalSheetViewModel,
        activationHandler: @escaping (NSWindow) -> Void = { window in
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
        }
    ) {
        self.viewModelFactory = viewModelFactory
        self.activationHandler = activationHandler
        super.init()
    }

    public func present(request: BridgeAgentApprovalRequestPayload) {
        if let existingWindow = window, let existingVM = activeViewModel {
            existingVM.enqueue(request)
            activationHandler(existingWindow)
            return
        }

        let viewModel = viewModelFactory(request)
        viewModel.onAllResolved = { [weak self] in
            self?.close()
        }
        let rootView = ApprovalSheetView(viewModel: viewModel)
        let hostingController = NSHostingController(rootView: rootView)

        let createdWindow = NSWindow(contentViewController: hostingController)
        createdWindow.title = "ECHO · Action Approval"
        createdWindow.styleMask = [.titled, .closable]
        createdWindow.level = .modalPanel
        createdWindow.isReleasedWhenClosed = false
        createdWindow.center()
        createdWindow.delegate = self

        self.activeViewModel = viewModel
        self.window = createdWindow
        activationHandler(createdWindow)
    }

    public func handleRemoteResolution(requestId: String) {
        activeViewModel?.removeResolved(requestId: requestId)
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
