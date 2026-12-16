import Foundation
import Testing
@testable import EchoApp
@testable import EchoBridge

@Suite("Desktop Action Routing & Safe Laptop Interaction Bridge Tests")
struct EchoAppLaptopActionTests {
    @Test("ChatPopoverViewModel detects safe desktop action requests cleanly without false positives")
    @MainActor
    func detectsDesktopActionRequestsCleanly() {
        #expect(
            ChatPopoverViewModel.detectDesktopActionGoal("open Calculator", forceActionMode: false)
                == "open Calculator"
        )
        #expect(
            ChatPopoverViewModel.detectDesktopActionGoal("find PDFs in Downloads", forceActionMode: false)
                == "find PDFs in Downloads"
        )
        #expect(
            ChatPopoverViewModel.detectDesktopActionGoal("/do open Notes", forceActionMode: false)
                == "open Notes"
        )
        #expect(
            ChatPopoverViewModel.detectDesktopActionGoal("Explain Swift actors", forceActionMode: false)
                == nil
        )
        #expect(
            ChatPopoverViewModel.detectDesktopActionGoal("Explain Swift actors", forceActionMode: true)
                == "Explain Swift actors"
        )
    }

    @Test("ChatPopoverViewModel routes laptop action through agentTaskHandler instead of passive chat")
    @MainActor
    func routesDesktopActionToAgentHandler() async {
        final class CaptureBox: @unchecked Sendable {
            private let lock = NSLock()
            private var _streamed: [String] = []
            private var _goals: [String] = []
            func addStreamed(_ s: String) { lock.lock(); _streamed.append(s); lock.unlock() }
            func addGoal(_ g: String) { lock.lock(); _goals.append(g); lock.unlock() }
            var streamed: [String] { lock.lock(); defer { lock.unlock() }; return _streamed }
            var goals: [String] { lock.lock(); defer { lock.unlock() }; return _goals }
        }
        let capture = CaptureBox()

        let vm = ChatPopoverViewModel(
            streamHandler: { req in
                capture.addStreamed(req.messages.last?.content ?? "")
                return AsyncThrowingStream { continuation in
                    continuation.finish()
                }
            },
            cancelHandler: { requestId in
                BridgeCognitiveCancelResponse(accepted: true, requestId: requestId, status: "cancelled")
            },
            agentTaskHandler: { goal in
                capture.addGoal(goal)
                return "Completed task '\(goal)' (1/1 steps verified cleanly).\nOpened Calculator"
            }
        )

        vm.draftInput = "open Calculator"
        let task = vm.submitMessage()
        await task?.value

        #expect(capture.streamed.isEmpty)
        #expect(capture.goals == ["open Calculator"])
        #expect(vm.turns.count == 2)
        #expect(vm.turns.last?.content.contains("Opened Calculator") == true)
        #expect(vm.phase == .listening)
    }
}
