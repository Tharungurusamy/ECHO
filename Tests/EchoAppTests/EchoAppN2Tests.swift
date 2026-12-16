import AppKit
import EchoBehaviour
import EchoBridge
import EchoPlatform
import EchoPresence
import Foundation
import Testing
@testable import EchoApp

private final class DecisionRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var decisions: [BridgeAgentApproveRequest] = []

    func append(_ req: BridgeAgentApproveRequest) {
        lock.withLock {
            decisions.append(req)
        }
    }

    func snapshot() -> [BridgeAgentApproveRequest] {
        lock.withLock { decisions }
    }
}

@Suite("Milestone N2 — Approval Sheet UI & WebSocket Approval Flow Tests", .serialized)
struct EchoAppN2Tests {
    @Test("WS agent.approval_requested lazily opens ApprovalSheet, inspects parameters, approves/denies, and tears down cleanly")
    @MainActor
    func approvalSheetWebsocketLifecycleAndDecisionFlow() async throws {
        let suiteName = "com.echo.tests.n2.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("echo-app-n2-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let recorder = DecisionRecorder()
        let submitHandler: ApprovalSheetViewModel.SubmitApprovalHandler = { request in
            recorder.append(request)
            return BridgeAgentApproveResponse(
                requestId: request.requestId,
                status: request.approved ? "approved" : "denied",
                approved: request.approved,
                approvalToken: request.approved ? "single-use-hmac-token-123" : nil,
                tokenId: request.approved ? "tok-1" : nil,
                expiresAt: "2026-12-12T13:00:00Z"
            )
        }

        let delegate = AppDelegate(
            configuration: AppConfiguration(appName: "ECHO", activationPolicy: .prohibited),
            contextMonitor: EchoContextMonitor(configuration: ContextConfiguration(isMonitoringEnabled: false)),
            activityMonitor: EchoActivityMonitor(configuration: ActivityConfiguration(isActivityMonitoringEnabled: false)),
            settingsStore: SettingsStore(userDefaults: defaults),
            keychainStore: InMemoryKeychainStore(),
            settingsActivationHandler: { _ in },
            installPopoverEventMonitors: false,
            activationPolicyApplier: { _ in },
            quitHandler: {},
            memoryStorageURL: tempDir.appendingPathComponent("echo_memory.sqlite3"),
            startsSidecarOnLaunch: false,
            approvalSubmitHandler: submitHandler
        )
        delegate.applicationWillFinishLaunching(Notification(name: NSApplication.willFinishLaunchingNotification, object: nil))
        delegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification, object: nil))
        defer {
            delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification, object: nil))
        }

        #expect(delegate.approvalSheetWindowController.isWindowOpen == false)

        // Decode incoming WS agent.approval_requested event over BridgeEventMessage
        let wsJSON = """
        {
          "type": "agent.approval_requested",
          "timestamp": "2026-12-12T12:50:00Z",
          "sequence": 42,
          "payload": {
            "request_id": "req-n2-1",
            "task_id": "task-n2-1",
            "step_id": "step-n2-1",
            "tool_name": "fs.organize",
            "risk_tier": 2,
            "risk_label": "Destructive/External",
            "arguments_summary": {
              "dest_path": "/Users/demo/Workspace/archive/report.md",
              "source_path": "/Users/demo/Workspace/report.md"
            },
            "target_paths": [
              "/Users/demo/Workspace/report.md",
              "/Users/demo/Workspace/archive/report.md"
            ],
            "target_urls": [],
            "status": "pending",
            "created_at": "2026-12-12T12:50:00Z",
            "expires_at": "2026-12-12T12:52:00Z"
          }
        }
        """
        let event = try JSONDecoder().decode(BridgeEventMessage.self, from: #require(wsJSON.data(using: .utf8)))
        delegate.handleSidecarEvent(event)

        #expect(delegate.approvalSheetWindowController.isWindowOpen == true)
        let vm = try #require(delegate.approvalSheetWindowController.activeViewModel)
        #expect(vm.activeRequest?.requestId == "req-n2-1")
        #expect(vm.activeRequest?.toolName == "fs.organize")
        #expect(vm.activeRequest?.riskTier == 2)
        #expect(vm.activeRequest?.targetPaths.count == 2)
        #expect(vm.sortedArgumentPairs.map(\.key) == ["dest_path", "source_path"])

        // Approve action -> calls submitHandler, clears queue, and closes lazy window!
        let approveResp = await vm.submitDecision(approved: true)
        #expect(approveResp?.approved == true)
        #expect(approveResp?.approvalToken == "single-use-hmac-token-123")
        #expect(delegate.approvalSheetWindowController.isWindowOpen == false)
        #expect(delegate.approvalSheetWindowController.activeViewModel == nil)

        // Second approval request + remote cancellation/denial path
        let secondReq = BridgeAgentApprovalRequestPayload(
            requestId: "req-n2-2",
            taskId: "task-n2-2",
            stepId: "step-n2-2",
            toolName: "browser.open_url",
            riskTier: 2,
            riskLabel: "Destructive/External",
            argumentsSummary: ["url": .string("https://docs.python.org")],
            targetUrls: ["https://docs.python.org"]
        )
        delegate.presentAgentApprovalRequest(secondReq)
        #expect(delegate.approvalSheetWindowController.isWindowOpen == true)
        let vm2 = try #require(delegate.approvalSheetWindowController.activeViewModel)
        vm2.denialReason = "Wrong destination domain"
        let denyResp = await vm2.submitDecision(approved: false)
        #expect(denyResp?.approved == false)
        #expect(denyResp?.status == "denied")
        #expect(delegate.approvalSheetWindowController.isWindowOpen == false)

        let decisions = recorder.snapshot()
        #expect(decisions.count == 2)
        #expect(decisions[0].requestId == "req-n2-1")
        #expect(decisions[0].approved == true)
        #expect(decisions[1].requestId == "req-n2-2")
        #expect(decisions[1].approved == false)
        #expect(decisions[1].reason == "Wrong destination domain")
    }
}
