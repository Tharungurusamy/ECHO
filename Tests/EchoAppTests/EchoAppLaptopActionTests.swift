import AppKit
import Foundation
import Testing
@testable import EchoApp
@testable import EchoBridge
@testable import EchoPlatform
@testable import EchoPresence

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
        #expect(
            ChatPopoverViewModel.detectDesktopActionGoal("hey", forceActionMode: true)
                == nil
        )
        #expect(
            ChatPopoverViewModel.detectDesktopActionGoal("hello!", forceActionMode: true)
                == nil
        )
        #expect(
            ChatPopoverViewModel.detectDesktopActionGoal("open whatsap", forceActionMode: false)
                == "open whatsap"
        )
        #expect(
            ChatPopoverViewModel.detectDesktopActionGoal("open chrome please", forceActionMode: false)
                == "open chrome"
        )
        let recentWhatsAppTurn = ChatConversationTurn(
            role: .assistant,
            content: "Would you like me to open WhatsApp?"
        )
        #expect(
            ChatPopoverViewModel.detectDesktopActionGoal(
                "open it",
                forceActionMode: false,
                recentTurns: [recentWhatsAppTurn]
            ) == "open whatsapp"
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
        #expect(vm.turns.last?.isActionTurn == true)
        #expect(vm.turns.last?.content.contains("Opened Calculator") == true)
        #expect(vm.phase == .listening)
    }

    @Test("AppDelegate.formatHumanAgentOutcome strips robotic verification log headers into natural speech")
    @MainActor
    func formatsHumanAgentOutcomeCleanly() {
        let openTask = BridgeAgentTaskResponse(
            id: "t1",
            goal: "open Calculator",
            status: "completed",
            currentStepIndex: 1,
            errorMessage: nil,
            resultSummary: "Completed task 'open Calculator' (1/1 steps verified cleanly).\nOpened Calculator",
            createdAt: "2026-12-16T23:30:00Z",
            updatedAt: "2026-12-16T23:30:01Z",
            completedAt: "2026-12-16T23:30:01Z",
            steps: []
        )
        #expect(AppDelegate.formatHumanAgentOutcome(openTask) == "Opened Calculator.")

        let emptySearchTask = BridgeAgentTaskResponse(
            id: "t2",
            goal: "find files on Desktop",
            status: "completed",
            currentStepIndex: 1,
            errorMessage: nil,
            resultSummary: "Completed task 'find files on Desktop' (1/1 steps verified cleanly).\nFound 0 file(s): ",
            createdAt: "2026-12-16T23:30:00Z",
            updatedAt: "2026-12-16T23:30:01Z",
            completedAt: "2026-12-16T23:30:01Z",
            steps: []
        )
        #expect(AppDelegate.formatHumanAgentOutcome(emptySearchTask) == "I didn't find any matching files there.")

        let multiSearchTask = BridgeAgentTaskResponse(
            id: "t3",
            goal: "list PDFs in Downloads",
            status: "completed",
            currentStepIndex: 1,
            errorMessage: nil,
            resultSummary: "Completed task 'list PDFs in Downloads' (1/1 steps verified cleanly).\nFound 2 file(s): a.pdf, b.pdf",
            createdAt: "2026-12-16T23:30:00Z",
            updatedAt: "2026-12-16T23:30:01Z",
            completedAt: "2026-12-16T23:30:01Z",
            steps: []
        )
        #expect(AppDelegate.formatHumanAgentOutcome(multiSearchTask) == "Found 2 files: a.pdf, b.pdf.")
    }

    @Test("ChatPopoverViewModel does not call cognitive cancel endpoint for agent_ requests")
    @MainActor
    func cancelAgentActionSkipsCognitiveCancelHandler() async {
        final class CancelBox: @unchecked Sendable {
            private let lock = NSLock()
            private var _cancelledIds: [String] = []
            func append(_ id: String) { lock.lock(); _cancelledIds.append(id); lock.unlock() }
            var cancelledIds: [String] { lock.lock(); defer { lock.unlock() }; return _cancelledIds }
        }
        let box = CancelBox()

        let vm = ChatPopoverViewModel(
            streamHandler: { _ in AsyncThrowingStream { $0.finish() } },
            cancelHandler: { requestId in
                box.append(requestId)
                return BridgeCognitiveCancelResponse(accepted: true, requestId: requestId, status: "cancelled")
            },
            agentTaskHandler: { _ in
                try await Task.sleep(nanoseconds: 5_000_000_000)
                return "Done"
            }
        )

        vm.draftInput = "open Calculator"
        let task = vm.submitMessage()
        try? await Task.sleep(nanoseconds: 20_000_000)
        vm.cancelActiveTurn()
        await task?.value

        #expect(box.cancelledIds.isEmpty)
        #expect(vm.turns.count == 1)
    }

    @Test("ChatPopoverViewModel delegates unmatched natural requests via neural intentClassifier")
    @MainActor
    func neuralIntentClassifierRoutesAndFallsBackCleanly() async {
        final class RouteBox: @unchecked Sendable {
            private let lock = NSLock()
            private var _agentGoals: [String] = []
            private var _chatPrompts: [String] = []
            func addAgent(_ goal: String) { lock.lock(); _agentGoals.append(goal); lock.unlock() }
            func addChat(_ text: String) { lock.lock(); _chatPrompts.append(text); lock.unlock() }
            var agentGoals: [String] { lock.lock(); defer { lock.unlock() }; return _agentGoals }
            var chatPrompts: [String] { lock.lock(); defer { lock.unlock() }; return _chatPrompts }
        }
        let box = RouteBox()

        let vm = ChatPopoverViewModel(
            streamHandler: { req in
                if let last = req.messages.last?.content {
                    box.addChat(last)
                }
                return AsyncThrowingStream { cont in
                    cont.yield(.token(BridgeCognitiveTokenEvent(delta: "Actors isolate state.", index: 0)))
                    cont.yield(.done(BridgeCognitiveDoneEvent(requestId: "r1", provider: "ollama_local", model: "qwen", finishReason: "stop", emittedChunks: 1, usage: nil)))
                    cont.finish()
                }
            },
            cancelHandler: { requestId in
                BridgeCognitiveCancelResponse(accepted: true, requestId: requestId, status: "cancelled")
            },
            agentTaskHandler: { goal in
                box.addAgent(goal)
                return "Opened WhatsApp cleanly."
            },
            intentClassifier: { text, _ in
                if text.lowercased().contains("pull up whatsap") {
                    return "open WhatsApp"
                }
                return nil
            }
        )

        vm.draftInput = "can u pull up whatsap?"
        let firstTask = vm.submitMessage()
        await firstTask?.value
        #expect(box.agentGoals == ["open WhatsApp"])
        #expect(vm.turns.last?.isActionTurn == true)
        #expect(vm.turns.last?.content == "Opened WhatsApp cleanly.")

        vm.draftInput = "explain swift actors"
        let secondTask = vm.submitMessage()
        await secondTask?.value
        #expect(box.chatPrompts == ["explain swift actors"])
        #expect(vm.turns.last?.isActionTurn == false)
        #expect(vm.turns.last?.content == "Actors isolate state.")
    }

    @Test("BridgeRouteClassifyRequest and Response encode snake_case wire JSON")
    func bridgeRouteClassifyCodableRoundTrip() throws {
        let req = BridgeRouteClassifyRequest(text: "any pdfs in downloads?", recentTurns: ["hi"])
        let reqData = try JSONEncoder().encode(req)
        let reqObj = try #require(JSONSerialization.jsonObject(with: reqData) as? [String: Any])
        #expect(reqObj["text"] as? String == "any pdfs in downloads?")
        #expect(reqObj["recent_turns"] as? [String] == ["hi"])

        let rawJSON = """
        {
          "intent": "fs_search",
          "confidence": 0.96,
          "is_desktop_action": true,
          "should_use_rag": false,
          "tool_name": "fs.search",
          "step_title": "Search Downloads (*.pdf)",
          "action_goal": "any pdfs in downloads?",
          "root_hint": "downloads",
          "file_type": "*.pdf",
          "is_followup": false,
          "safety_blocked": false,
          "blocked_reason": null,
          "latency_ms": 0.28,
          "bundle_version": "v1.0.0"
        }
        """
        let decoded = try JSONDecoder().decode(
            BridgeRouteClassifyResponse.self,
            from: Data(rawJSON.utf8)
        )
        #expect(decoded.intent == "fs_search")
        #expect(decoded.isDesktopAction == true)
        #expect(decoded.toolName == "fs.search")
        #expect(decoded.actionGoal == "any pdfs in downloads?")
        #expect(decoded.bundleVersion == "v1.0.0")
    }

    @Test("BridgeDLBenchResponse and BridgeDLContinualResponse decode DL-4 wire JSON")
    func bridgeDL4ResponsesDecodeCleanly() throws {
        let benchJSON = """
        {
          "generated_at_iso": "2026-12-17T14:35:08Z",
          "fast_mode": true,
          "total_eval_seconds": 1.024,
          "all_gates_passed": true,
          "failed_gates": [],
          "behaviour": {"bundle_version": "v0.3.0", "val_top1_accuracy": 0.972},
          "rag": {"bundle_version": "v1.0.0", "neural_recall_at_5": 0.9583},
          "intent_router": {"bundle_version": "v1.0.0", "neural_latency_p95_ms": 0.2781}
        }
        """
        let bench = try JSONDecoder().decode(BridgeDLBenchResponse.self, from: Data(benchJSON.utf8))
        #expect(bench.allGatesPassed == true)
        #expect(bench.failedGates.isEmpty)
        #expect(bench.fastMode == true)

        let contJSON = """
        {
          "bandit_updates_applied": 2,
          "bandit_checkpoint_path": "/tmp/neural_ucb_v0.3.0.pt",
          "router_replay_samples": 4,
          "router_promoted": true,
          "previous_router_version": "v1.0.0",
          "new_router_version": "v1.0.1",
          "rejected_reasons": []
        }
        """
        let cont = try JSONDecoder().decode(BridgeDLContinualResponse.self, from: Data(contJSON.utf8))
        #expect(cont.banditUpdatesApplied == 2)
        #expect(cont.routerPromoted == true)
        #expect(cont.newRouterVersion == "v1.0.1")
    }

    @Test("BehaviourInspectorViewModel runs DL bench & continual learning with busy and error handling")
    @MainActor
    func behaviourInspectorDLControlsAndErrorState() async throws {
        let benchPayload = try JSONDecoder().decode(
            BridgeDLBenchResponse.self,
            from: Data(
                """
                {
                  "generated_at_iso": "2026-12-18T09:00:00Z",
                  "fast_mode": true,
                  "total_eval_seconds": 0.91,
                  "all_gates_passed": true,
                  "failed_gates": [],
                  "behaviour": {"bundle_version": "v0.3.0", "val_top1_accuracy": 0.972, "golden_safety_violations": 0, "neural_ucb_updates": 300},
                  "rag": {"bundle_version": "v1.0.0", "neural_recall_at_5": 0.9583, "neural_mrr": 0.809},
                  "intent_router": {"bundle_version": "v1.0.0", "neural_intent_accuracy": 0.9371, "neural_latency_p95_ms": 0.28}
                }
                """.utf8
            )
        )
        let contPayload = try JSONDecoder().decode(
            BridgeDLContinualResponse.self,
            from: Data(
                """
                {
                  "bandit_updates_applied": 3,
                  "bandit_checkpoint_path": "/tmp/neural_ucb_v0.3.0.pt",
                  "router_replay_samples": 5,
                  "router_promoted": true,
                  "previous_router_version": "v1.0.0",
                  "new_router_version": "v1.0.1",
                  "rejected_reasons": []
                }
                """.utf8
            )
        )

        let vm = BehaviourInspectorViewModel(
            snapshotProvider: { BehaviourInspectorSnapshot() },
            onFetchDLBench: { benchPayload },
            onRunContinualLearning: { contPayload }
        )

        await vm.runDLBenchNow()
        #expect(vm.isDLBenchRunning == false)
        #expect(vm.dlErrorBanner == nil)
        #expect(vm.dlBenchReport?.allGatesPassed == true)
        #expect(vm.dlBenchReport?.behaviour["bundle_version"]?.stringValue == "v0.3.0")
        #expect(vm.dlBenchReport?.behaviour["neural_ucb_updates"]?.intValue == 300)
        #expect(vm.statusMessage?.contains("All DL gates passed") == true)

        await vm.runContinualLearningNow()
        #expect(vm.isContinualRunning == false)
        #expect(vm.continualResult?.newRouterVersion == "v1.0.1")
        #expect(vm.statusMessage?.contains("promoted router v1.0.1") == true)

        let failingVM = BehaviourInspectorViewModel(
            snapshotProvider: { BehaviourInspectorSnapshot() },
            onFetchDLBench: { throw NSError(domain: "EchoDLTest", code: 503, userInfo: [NSLocalizedDescriptionKey: "offline"]) }
        )
        await failingVM.runDLBenchNow()
        #expect(failingVM.dlBenchReport == nil)
        #expect(failingVM.dlErrorBanner?.contains("DL Bench failed") == true)
    }

    @Test("V2.2A defaults stop auto-TTS voice-first replies and support Custom + Fallback engine config")
    @MainActor
    func multiProviderAndTextFirstSettingsDefaults() throws {
        let defaults = EchoSettings.default
        #expect(defaults.isAutoReadRepliesEnabled == false)
        #expect(defaults.llmCustomBaseURL.isEmpty)
        #expect(defaults.llmFallbackProviderId.isEmpty)
        #expect(LLMProviderKind.custom.requiresAPIKey == false)
        #expect(LLMProviderKind.custom.supportsOptionalAPIKey == true)

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("echo_v22a_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let settingsStore = SettingsStore(userDefaults: UserDefaults(suiteName: "echo.v22a.\(UUID().uuidString)")!)
        let memCoord = try MemoryCoordinator(storageURL: dir.appendingPathComponent("mem.sqlite3"))
        let vm = SettingsViewModel(
            settingsStore: settingsStore,
            memoryCoordinator: memCoord,
            keychainStore: InMemoryKeychainStore(),
            onRepositionDefaultAction: {},
            onClearSavedOriginAction: {},
            onRunMaintenanceAction: { MemoryMaintenanceReport() },
            onReviewStateMutated: {}
        )

        vm.applyCustomEndpointPreset(
            baseURL: "https://api.groq.com/openai/v1",
            fastModel: "llama-3.1-8b-instant",
            reasoningModel: "llama-3.3-70b-versatile",
            label: "Groq Cloud"
        )
        #expect(vm.selectedLLMProvider == .custom)
        #expect(vm.settings.llmCustomBaseURL == "https://api.groq.com/openai/v1")
        #expect(vm.settings.llmFastModel == "llama-3.1-8b-instant")

        vm.apiKeyDraft = "gsk_test_key_123456"
        #expect(vm.saveAPIKeyDraft() == true)
        #expect(vm.maskedAPIKeySummary != nil)

        vm.selectFallbackProvider(.gemini)
        #expect(vm.selectedFallbackProvider == .gemini)
        #expect(vm.settings.llmFallbackProviderId == "gemini")
    }

    @Test("V2.2B enables Wikipedia & free web research by default and opens https citations cleanly")
    @MainActor
    func webResearchSettingsAndCitationHandling() async throws {
        let defaults = EchoSettings.default
        #expect(defaults.isWebResearchEnabled == true)

        // Legacy settings JSON omitting isWebResearchEnabled still defaults cleanly to true.
        let legacyData = Data(#"{"llmProviderId":"ollama_local"}"#.utf8)
        let decodedLegacy = try JSONDecoder().decode(EchoSettings.self, from: legacyData)
        #expect(decodedLegacy.isWebResearchEnabled == true)

        final class RequestRecorder: @unchecked Sendable {
            private let lock = NSLock()
            private var items: [BridgeCognitiveChatRequest] = []
            private var webEnabledFlag = false

            func append(_ item: BridgeCognitiveChatRequest) {
                lock.lock()
                items.append(item)
                lock.unlock()
            }

            func setWebEnabled(_ enabled: Bool) {
                lock.lock()
                webEnabledFlag = enabled
                lock.unlock()
            }

            func isWebEnabled() -> Bool {
                lock.lock()
                let value = webEnabledFlag
                lock.unlock()
                return value
            }

            func snapshot() -> [BridgeCognitiveChatRequest] {
                lock.lock()
                let copy = items
                lock.unlock()
                return copy
            }
        }

        let recorder = RequestRecorder()
        var openedURLs: [URL] = []

        let vm = ChatPopoverViewModel(
            streamHandler: { req in
                recorder.append(req)
                return AsyncThrowingStream { continuation in
                    continuation.yield(
                        .done(
                            BridgeCognitiveDoneEvent(
                                requestId: req.requestId ?? "req",
                                provider: "custom",
                                model: "qwen2.5",
                                finishReason: "stop",
                                emittedChunks: 1,
                                usage: nil
                            )
                        )
                    )
                    continuation.finish()
                }
            },
            cancelHandler: { _ in BridgeCognitiveCancelResponse(accepted: true, requestId: "req", status: "cancelled") },
            webResearchEnabledProvider: { recorder.isWebEnabled() },
            openURLHandler: { url in
                openedURLs.append(url)
                return true
            }
        )

        vm.draftInput = "Search Wikipedia for Alan Turing"
        await vm.submitMessage()?.value
        let firstSnapshot = recorder.snapshot()
        #expect(firstSnapshot.count == 1)
        #expect(firstSnapshot[0].includeWebContext == false)
        #expect(firstSnapshot[0].webResearchMode == "off")

        recorder.setWebEnabled(true)
        vm.draftInput = "Search Wikipedia for Alan Turing"
        await vm.submitMessage()?.value
        let secondSnapshot = recorder.snapshot()
        #expect(secondSnapshot.count == 2)
        #expect(secondSnapshot[1].includeWebContext == true)
        #expect(secondSnapshot[1].webResearchMode == "auto")

        let wikiCitation = BridgeRagCitation(
            citationIndex: 1,
            chunkId: 910_001,
            sourceId: 910_001,
            collection: "wikipedia",
            sourcePath: "Alan Turing",
            fileUri: "https://en.wikipedia.org/wiki/Alan_Turing",
            chunkIndex: 0,
            snippet: "English mathematician and computer scientist.",
            rrfScore: 1.0,
            lexicalScore: 1.0
        )
        #expect(vm.openCitation(wikiCitation) == true)
        #expect(openedURLs.first?.absoluteString == "https://en.wikipedia.org/wiki/Alan_Turing")
    }

    @Test("V2.2C detects imperative project/game build goals without hijacking coding questions")
    @MainActor
    func projectAndGameCreationRoutingDetection() {
        #expect(
            ChatPopoverViewModel.detectDesktopActionGoal(
                "create a snake game",
                forceActionMode: false
            ) == "create a snake game"
        )
        #expect(
            ChatPopoverViewModel.detectDesktopActionGoal(
                "Can you build a tic tac toe web app on Desktop?",
                forceActionMode: false
            ) == nil
        )
        #expect(
            ChatPopoverViewModel.detectDesktopActionGoal(
                "Can you build a tic tac toe web app on Desktop",
                forceActionMode: false
            ) == "Can you build a tic tac toe web app on Desktop"
        )
        #expect(
            ChatPopoverViewModel.detectDesktopActionGoal(
                "How do I create a snake game in Python?",
                forceActionMode: false
            ) == nil
        )
    }

    @Test("V2.2D parses Markdown/code cards, handles Copy/Save/VS Code actions, and expands popover safely")
    @MainActor
    func vsCodeStyleWorkspacePanelAndCodeCards() async throws {
        let sample = """
        Here is a quick script:
        ```python
        print("hello echo")
        ```
        Now run `echo_snippet_1.py` or stream next block:
        ```html
        <h1>Live</h1>
        """
        let segments = ChatWorkspaceParser.parseSegments(sample)
        #expect(segments.count == 4)
        #expect(segments[0] == .markdown(id: 0, text: "Here is a quick script:"))
        #expect(segments[1] == .codeBlock(id: 1, language: "python", code: "print(\"hello echo\")"))
        #expect(segments[3] == .codeBlock(id: 3, language: "html", code: "<h1>Live</h1>"))

        final class ActionLog: @unchecked Sendable {
            private let lock = NSLock()
            var copied: [String] = []
            var savedPaths: [String] = []
            var openedVSCode: [String] = []

            func recordCopy(_ text: String) {
                lock.lock()
                copied.append(text)
                lock.unlock()
            }

            func recordSave(_ path: String) {
                lock.lock()
                savedPaths.append(path)
                lock.unlock()
            }

            func recordVSCode(_ path: String) {
                lock.lock()
                openedVSCode.append(path)
                lock.unlock()
            }
        }

        let log = ActionLog()
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("echo-v22d-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let screen = ScreenDescriptor(
            id: "main",
            frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
            visibleFrame: CGRect(x: 0, y: 30, width: 1440, height: 845),
            backingScaleFactor: 2.0,
            isPrimary: true
        )

        let controller = ChatPopoverController(
            viewModelFactory: { initialTurns, onTurnsChanged in
                ChatPopoverViewModel(
                    initialTurns: initialTurns,
                    streamHandler: { _ in AsyncThrowingStream { $0.finish() } },
                    cancelHandler: { _ in BridgeCognitiveCancelResponse(accepted: true, requestId: "r", status: "cancelled") },
                    onTurnsChanged: onTurnsChanged,
                    copyTextHandler: { log.recordCopy($0) },
                    saveSnippetHandler: { filename, content in
                        let dest = tempDir.appendingPathComponent(filename)
                        try content.write(to: dest, atomically: true, encoding: .utf8)
                        log.recordSave(dest.path)
                        return dest.path
                    },
                    openInVSCodeHandler: { path in
                        log.recordVSCode(path)
                    },
                    workspaceScanner: { [] }
                )
            },
            anchorWindowProvider: { nil },
            anchorFrameProvider: { CGRect(x: 1180, y: 200, width: 140, height: 180) },
            screensProvider: { [screen] },
            activationHandler: { _ in },
            installLocalEventMonitors: false
        )

        controller.open()
        defer { controller.close() }
        let vm = try #require(controller.activeViewModel)
        let compactFrame = try #require(controller.panel?.frame)
        #expect(compactFrame.size == ChatPopoverController.defaultPopoverSize)

        vm.toggleWorkspaceExpansion()
        #expect(vm.isWorkspaceExpanded == true)
        let expandedFrame = try #require(controller.panel?.frame)
        #expect(expandedFrame.size == ChatPopoverController.expandedWorkspaceSize)
        #expect(screen.visibleFrame.contains(expandedFrame))

        vm.copyCodeSnippet("print(42)")
        #expect(log.copied == ["print(42)"])
        #expect(vm.workspaceToast?.contains("Copied") == true)

        await vm.saveAndOpenSnippetInVSCode("<h1>Hi</h1>", language: "html")
        #expect(log.savedPaths.count == 1)
        #expect(log.openedVSCode == log.savedPaths)
        #expect(vm.workspaceFiles.count == 1)
        #expect(vm.selectedWorkspacePreview == "<h1>Hi</h1>")

        vm.toggleWorkspaceExpansion()
        #expect(vm.isWorkspaceExpanded == false)
        #expect(controller.panel?.frame.size == ChatPopoverController.defaultPopoverSize)
    }

    @Test("V2.3 configures Launch at Login cleanly and preserves character glow rig invariants")
    @MainActor
    func launchAtLoginAndCharacterPolish() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("echo-v23-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let settingsStore = SettingsStore(
            userDefaults: UserDefaults(suiteName: "echo.v23.\(UUID().uuidString)")!
        )
        let memCoord = try MemoryCoordinator(storageURL: dir.appendingPathComponent("mem.sqlite3"))
        let loginMgr = InMemoryLaunchAtLoginManager(isEnabled: false)
        let vm = SettingsViewModel(
            settingsStore: settingsStore,
            memoryCoordinator: memCoord,
            keychainStore: InMemoryKeychainStore(),
            launchAtLoginManager: loginMgr,
            onRepositionDefaultAction: {},
            onClearSavedOriginAction: {},
            onRunMaintenanceAction: { MemoryMaintenanceReport() },
            onReviewStateMutated: {}
        )

        #expect(vm.isLaunchAtLoginEnabled == false)
        vm.setLaunchAtLogin(true)
        #expect(vm.isLaunchAtLoginEnabled == true)
        #expect(vm.launchAtLoginError == nil)

        let unbundled = SMAppServiceLaunchAtLoginManager(isBundledAppProvider: { false })
        #expect(unbundled.isEnabled == false)
        #expect(throws: LaunchAtLoginError.requiresAppBundle) {
            try unbundled.setEnabled(true)
        }

        let head = CharacterHeadNode(configuration: CharacterAppearanceConfiguration())
        #expect(head.visor.glowWidth > 0.5)
        #expect(head.face.leftEye.glowWidth > 0.5)
        #expect(head.perceptionBadge.isHidden == true)
    }

    @Test("V2.4 supports workspace folder browsing, inline editing, and sandboxed console output")
    @MainActor
    func workspaceEditorAndSafeConsoleRunner() async throws {
        // 1. Verify BridgeAgentTaskStepResponse decodes typed step output payloads.
        let stepJSON = """
        {
          "id": "step_1",
          "task_id": "task_1",
          "step_index": 0,
          "title": "Run main.py",
          "tool_name": "code.run",
          "risk_tier": 3,
          "status": "completed",
          "error_message": null,
          "output": {
            "path": "/Users/tharun/Desktop/EchoProjects/calc/main.py",
            "interpreter": "python3",
            "exit_code": 0,
            "stdout": "42\\n",
            "stderr": "",
            "timed_out": false,
            "truncated": false,
            "duration_ms": 18.4,
            "ok": true
          }
        }
        """
        let decodedStep = try JSONDecoder().decode(BridgeAgentTaskStepResponse.self, from: Data(stepJSON.utf8))
        #expect(decodedStep.output?["interpreter"]?.stringValue == "python3")
        #expect(decodedStep.output?["exit_code"]?.intValue == 0)
        #expect(decodedStep.output?["stdout"]?.stringValue == "42\n")

        // 2. Verify folder containment & recursive tree scan (skips dotfiles & symlinks).
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("echo-v24-\(UUID().uuidString.prefix(8))", isDirectory: true)
        let fakeHome = tempRoot.appendingPathComponent("Home", isDirectory: true)
        let desktopFolder = fakeHome.appendingPathComponent("Desktop/MyApp", isDirectory: true)
        let srcFolder = desktopFolder.appendingPathComponent("src", isDirectory: true)
        try FileManager.default.createDirectory(at: srcFolder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let pyFile = srcFolder.appendingPathComponent("main.py")
        try "print('v1')\n".write(to: pyFile, atomically: true, encoding: .utf8)
        let dotFile = desktopFolder.appendingPathComponent(".secret.py")
        try "print('secret')\n".write(to: dotFile, atomically: true, encoding: .utf8)
        let symlinkFile = desktopFolder.appendingPathComponent("link.py")
        try FileManager.default.createSymbolicLink(at: symlinkFile, withDestinationURL: pyFile)

        #expect(ChatWorkspaceParser.isAllowedWorkspaceFolder(desktopFolder, homeURL: fakeHome) == true)
        #expect(ChatWorkspaceParser.isAllowedWorkspaceFolder(fakeHome.appendingPathComponent(".ssh"), homeURL: fakeHome) == false)

        let scanned = ChatWorkspaceParser.scanWorkspaceEntries(in: desktopFolder)
        #expect(scanned.contains(where: { $0.title == "src/main.py" && $0.isRunnableCode && $0.isEditableText }))
        #expect(!scanned.contains(where: { $0.title.contains(".secret") || $0.title.contains("link.py") }))

        // 3. Verify ChatPopoverViewModel open folder -> edit -> auto-save & run -> clear console.
        final class RunnerLog: @unchecked Sendable {
            private let lock = NSLock()
            var savedWrites: [(String, String)] = []
            var runPaths: [String] = []

            func recordWrite(path: String, content: String) {
                lock.lock()
                savedWrites.append((path, content))
                lock.unlock()
            }

            func recordRun(path: String) {
                lock.lock()
                runPaths.append(path)
                lock.unlock()
            }
        }
        let log = RunnerLog()

        let vm = ChatPopoverViewModel(
            streamHandler: { _ in AsyncThrowingStream { $0.finish() } },
            cancelHandler: { _ in BridgeCognitiveCancelResponse(accepted: true, requestId: "r", status: "cancelled") },
            saveWorkspaceFileHandler: { path, content in
                try content.write(to: URL(fileURLWithPath: path), atomically: true, encoding: .utf8)
                log.recordWrite(path: path, content: content)
            },
            runCodeFileHandler: { path in
                log.recordRun(path: path)
                return WorkspaceExecutionOutput(
                    path: path,
                    interpreter: "python3",
                    exitCode: 0,
                    stdout: "v2\n",
                    stderr: "",
                    timedOut: false,
                    truncated: false,
                    durationMs: 12.0
                )
            },
            folderPickerHandler: { desktopFolder },
            folderValidator: { ChatWorkspaceParser.isAllowedWorkspaceFolder($0, homeURL: fakeHome) }
        )

        // Rejected folder outside Desktop/Documents/Downloads raises friendly banner.
        #expect(vm.loadWorkspaceFolder(at: fakeHome.appendingPathComponent(".ssh")) == false)
        #expect(vm.errorBanner?.contains("Desktop") == true)
        vm.dismissError()

        // Valid folder loads files and selects main.py.
        #expect(vm.openWorkspaceFolder() == true)
        #expect(vm.selectedWorkspaceFile?.title == "src/main.py")
        #expect(vm.selectedWorkspacePreview == "print('v1')\n")

        // Edit draft tracks dirty flag, and runSelectedWorkspaceCode saves first then executes cleanly.
        vm.toggleWorkspaceEditMode()
        #expect(vm.isWorkspaceEditing == true)
        vm.workspaceEditorDraft = "print('v2')\n"
        #expect(vm.hasUnsavedWorkspaceChanges == true)

        let runResult = await vm.runSelectedWorkspaceCode()
        #expect(runResult?.succeeded == true)
        #expect(log.savedWrites.count == 1)
        #expect(log.runPaths.count == 1)
        #expect(vm.isWorkspaceEditing == false)
        #expect(vm.hasUnsavedWorkspaceChanges == false)
        #expect(vm.isConsoleExpanded == true)
        #expect(vm.consoleOutput?.stdout == "v2\n")

        vm.clearWorkspaceConsole()
        #expect(vm.consoleOutput == nil)
        #expect(vm.isConsoleExpanded == false)
    }

    @Test("V2.5 enforces local-only WebKit preview policy and AI active-file editing")
    @MainActor
    func embeddedPreviewPolicyAndAIEdit() async throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("echo-v25-\(UUID().uuidString.prefix(8))", isDirectory: true)
        let projectDir = tempRoot.appendingPathComponent("Desktop/EchoProjects/snake", isDirectory: true)
        let cssDir = projectDir.appendingPathComponent("styles", isDirectory: true)
        let outsideFile = tempRoot.appendingPathComponent("secret.html")
        try FileManager.default.createDirectory(at: cssDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let indexHTML = projectDir.appendingPathComponent("index.html")
        let cssFile = cssDir.appendingPathComponent("app.css")
        try "<h1>Snake Game V1</h1>".write(to: indexHTML, atomically: true, encoding: .utf8)
        try "body { color: white; }".write(to: cssFile, atomically: true, encoding: .utf8)
        try "<h1>Outside</h1>".write(to: outsideFile, atomically: true, encoding: .utf8)

        #expect(WorkspaceWebPreviewPolicy.isAllowedNavigation(url: indexHTML, projectDirectory: projectDir) == true)
        #expect(WorkspaceWebPreviewPolicy.isAllowedNavigation(url: cssFile, projectDirectory: projectDir) == true)
        #expect(WorkspaceWebPreviewPolicy.isAllowedNavigation(url: outsideFile, projectDirectory: projectDir) == false)
        #expect(
            WorkspaceWebPreviewPolicy.isAllowedNavigation(
                url: URL(string: "https://evil.example.com")!,
                projectDirectory: projectDir
            ) == false
        )

        final class EditLog: @unchecked Sendable {
            private let lock = NSLock()
            var edits: [(String, String)] = []

            func record(_ path: String, _ instruction: String) {
                lock.lock()
                edits.append((path, instruction))
                lock.unlock()
            }
        }
        let editLog = EditLog()

        let vm = ChatPopoverViewModel(
            streamHandler: { _ in AsyncThrowingStream { $0.finish() } },
            cancelHandler: { _ in BridgeCognitiveCancelResponse(accepted: true, requestId: "r", status: "cancelled") },
            aiEditFileHandler: { path, instruction in
                editLog.record(path, instruction)
                let updated = "<h1>Snake Game V2 (Dark Mode)</h1>"
                try updated.write(to: URL(fileURLWithPath: path), atomically: true, encoding: .utf8)
                return updated
            },
            workspaceScanner: { [] }
        )

        let htmlEntry = WorkspaceFileEntry(title: "index.html", path: indexHTML.path, language: "html", sourceKind: .project)
        let cssEntry = WorkspaceFileEntry(title: "app.css", path: cssFile.path, language: "css", sourceKind: .file)

        vm.selectWorkspaceFile(htmlEntry)
        let rev0 = vm.previewRevision
        vm.setWorkspaceViewMode(.preview)
        #expect(vm.workspaceViewMode == .preview)
        #expect(vm.previewRevision == rev0 + 1)

        vm.reloadWorkspacePreview()
        #expect(vm.previewRevision == rev0 + 2)

        vm.aiEditInstruction = "add Dark Mode title"
        let ok = await vm.submitAIEditForSelectedFile()
        #expect(ok == true)
        #expect(editLog.edits.count == 1)
        #expect(vm.aiEditInstruction.isEmpty)
        #expect(vm.selectedWorkspacePreview == "<h1>Snake Game V2 (Dark Mode)</h1>")
        #expect(vm.workspaceViewMode == .preview)
        #expect(vm.previewRevision == rev0 + 3)

        // Switching to a non-HTML file falls out of .preview mode automatically.
        vm.selectWorkspaceFile(cssEntry)
        #expect(vm.workspaceViewMode == .view)
        vm.setWorkspaceViewMode(.preview)
        #expect(vm.workspaceViewMode == .view)
    }

    @Test("V2.6 persists auto continual learning setting, decodes DL history, and updates inspector UI")
    @MainActor
    func continualHistoryDecodingAndAutoReplayToggle() async throws {
        // 1. Legacy JSON without isAutoContinualLearningEnabled decodes safely to false.
        let legacyJSON = """
        {"llmProviderId":"ollama_local","llmFastModel":"qwen2.5:7b"}
        """
        let decodedSettings = try JSONDecoder().decode(EchoSettings.self, from: Data(legacyJSON.utf8))
        #expect(decodedSettings.isAutoContinualLearningEnabled == false)

        // 2. Decode BridgeDLContinualHistoryResponse cleanly.
        let histJSON = """
        {
          "active_router_version": "v1.0.1",
          "pending_router_replay_samples": 6,
          "pending_feedback_events": 2,
          "last_cycle_at": "2026-12-19T06:00:00Z",
          "cooldown_remaining_seconds": 0.0,
          "ready_for_auto_cycle": true,
          "total_cycles": 1,
          "history": [
            {
              "trace_id": "dl4_abc123",
              "recorded_at": "2026-12-19T06:00:00Z",
              "bandit_updates": 2,
              "replay_samples": 6,
              "router_promoted": true,
              "previous_version": "v1.0.0",
              "new_version": "v1.0.1",
              "rejected_reasons": [],
              "outcome": "promoted"
            }
          ]
        }
        """
        let decodedHist = try JSONDecoder().decode(BridgeDLContinualHistoryResponse.self, from: Data(histJSON.utf8))
        #expect(decodedHist.activeRouterVersion == "v1.0.1")
        #expect(decodedHist.readyForAutoCycle == true)
        #expect(decodedHist.history.count == 1)
        #expect(decodedHist.history[0].routerPromoted == true)

        final class ToggleState: @unchecked Sendable {
            private let lock = NSLock()
            var autoEnabled: Bool = false
            var historyCalls: Int = 0

            func setAuto(_ v: Bool) {
                lock.lock()
                autoEnabled = v
                lock.unlock()
            }

            func isAuto() -> Bool {
                lock.lock()
                defer { lock.unlock() }
                return autoEnabled
            }

            func bumpHistory() {
                lock.lock()
                historyCalls += 1
                lock.unlock()
            }
        }
        let state = ToggleState()
        let runPayload = try JSONDecoder().decode(
            BridgeDLContinualResponse.self,
            from: Data(
                """
                {
                  "bandit_updates_applied": 2,
                  "bandit_checkpoint_path": null,
                  "router_replay_samples": 6,
                  "router_promoted": true,
                  "previous_router_version": "v1.0.0",
                  "new_router_version": "v1.0.1",
                  "rejected_reasons": []
                }
                """.utf8
            )
        )

        let inspectorVM = BehaviourInspectorViewModel(
            snapshotProvider: { BehaviourInspectorSnapshot() },
            onRunContinualLearning: { runPayload },
            onFetchContinualHistory: {
                state.bumpHistory()
                return decodedHist
            },
            isAutoContinualLearningProvider: { state.isAuto() },
            onSetAutoContinualLearning: { state.setAuto($0) }
        )

        #expect(inspectorVM.isAutoContinualLearningEnabled == false)
        inspectorVM.setAutoContinualLearningEnabled(true)
        #expect(inspectorVM.isAutoContinualLearningEnabled == true)
        #expect(state.isAuto() == true)

        await inspectorVM.runContinualLearningNow()
        #expect(inspectorVM.continualResult?.newRouterVersion == "v1.0.1")
        #expect(inspectorVM.continualHistory?.totalCycles == 1)
        #expect(state.historyCalls == 1)
    }

    @Test("EQ3 opt-in ChatPopoverViewModel forwards emotion awareness toggle into cognitive requests")
    @MainActor
    func emotionAwarenessToggleWiring() async throws {
        let defaults = EchoSettings.default
        #expect(defaults.isEmotionAwarenessEnabled == false)

        final class FlagState: @unchecked Sendable {
            private let lock = NSLock()
            private var emotionEnabled = false
            private var sentFlags: [Bool] = []

            func setEmotionEnabled(_ value: Bool) {
                lock.lock()
                emotionEnabled = value
                lock.unlock()
            }

            func isEmotionEnabled() -> Bool {
                lock.lock()
                let value = emotionEnabled
                lock.unlock()
                return value
            }

            func record(_ req: BridgeCognitiveChatRequest) {
                lock.lock()
                sentFlags.append(req.includeEmotionContext)
                lock.unlock()
            }

            func snapshot() -> [Bool] {
                lock.lock()
                let copy = sentFlags
                lock.unlock()
                return copy
            }
        }

        let state = FlagState()
        let vm = ChatPopoverViewModel(
            streamHandler: { req in
                state.record(req)
                return AsyncThrowingStream { continuation in
                    continuation.yield(
                        .done(
                            BridgeCognitiveDoneEvent(
                                requestId: req.requestId ?? "req",
                                provider: "custom",
                                model: "qwen2.5",
                                finishReason: "stop",
                                emittedChunks: 1,
                                usage: nil
                            )
                        )
                    )
                    continuation.finish()
                }
            },
            cancelHandler: { _ in BridgeCognitiveCancelResponse(accepted: true, requestId: "req", status: "cancelled") },
            emotionAwarenessEnabledProvider: { state.isEmotionEnabled() }
        )

        vm.draftInput = "Everything broke right before my demo"
        await vm.submitMessage()?.value
        #expect(state.snapshot() == [false])

        state.setEmotionEnabled(true)
        vm.draftInput = "Wait, why does this keep happening?"
        await vm.submitMessage()?.value
        #expect(state.snapshot() == [false, true])
    }

    @Test("EQ4 metadata updates ChatPopoverViewModel tone badge, header toggle, and calibrated talk intensity")
    @MainActor
    func eq4MetadataBadgeToggleAndCalibration() async throws {
        var toggledValues: [Bool] = []
        var detectedCallbacks: [BridgeEmotionToneMetadata] = []
        let expectedTone = BridgeEmotionToneMetadata(
            primaryEmotion: "sadness",
            detectedEmotions: [BridgeDetectedEmotion(emotion: "sadness", probability: 0.91)],
            sessionTrend: "sustained_distressed"
        )

        let vm = ChatPopoverViewModel(
            streamHandler: { req in
                AsyncThrowingStream { continuation in
                    continuation.yield(
                        .metadata(
                            BridgeCognitiveMetadataEvent(
                                requestId: req.requestId ?? "req",
                                provider: "ollama_local",
                                model: "qwen2.5:7b",
                                tier: "fast",
                                estimatedPromptTokens: 48,
                                trimmedTurnCount: 0,
                                droppedContextCount: 0,
                                emotionTone: expectedTone
                            )
                        )
                    )
                    continuation.yield(
                        .done(
                            BridgeCognitiveDoneEvent(
                                requestId: req.requestId ?? "req",
                                provider: "ollama_local",
                                model: "qwen2.5:7b",
                                finishReason: "stop",
                                emittedChunks: 1,
                                usage: nil
                            )
                        )
                    )
                    continuation.finish()
                }
            },
            cancelHandler: { _ in BridgeCognitiveCancelResponse(accepted: true, requestId: "req", status: "cancelled") },
            emotionAwarenessEnabledProvider: { true },
            onSetEmotionAwarenessEnabled: { toggledValues.append($0) },
            onEmotionToneDetected: { detectedCallbacks.append($0) }
        )

        #expect(vm.isEmotionAwarenessEnabled == true)
        vm.draftInput = "Everything crashed before my presentation"
        await vm.submitMessage()?.value

        #expect(vm.detectedToneBadge == expectedTone)
        #expect(vm.detectedToneBadge?.displayTrendLabel == "Supportive")
        #expect(detectedCallbacks == [expectedTone])

        vm.clearConversation()
        #expect(vm.detectedToneBadge == nil)

        vm.toggleEmotionAwareness()
        #expect(vm.isEmotionAwarenessEnabled == false)
        #expect(toggledValues == [false])

        #expect(AppDelegate.calibratedTalkIntensity(baseIntensity: 0.60, for: "sadness") <= 0.38)
        #expect(AppDelegate.calibratedTalkIntensity(baseIntensity: 0.50, for: "joy") >= 0.68)
        #expect(AppDelegate.calibratedTalkIntensity(baseIntensity: 0.45, for: "curiosity") >= 0.56)
        #expect(AppDelegate.calibratedTalkIntensity(baseIntensity: 0.52, for: nil) == 0.52)
    }

    @Test("EQ6 handleChatEmotionTone modulates SpeechPlaybackCoordinator prosody and resets cleanly on idle")
    @MainActor
    func eq6AppDelegateTTSProsodyModulationAndReset() throws {
        let suite = "com.echo.tests.eq6.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }

        var initial = EchoSettings.default
        initial.isVoiceEnabled = true
        initial.isVoiceMuted = false
        initial.isEmotionAwarenessEnabled = true
        let settingsStore = SettingsStore(userDefaults: defaults, defaultSettings: initial)
        _ = settingsStore.apply(initial)

        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("echo-eq6-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let delegate = AppDelegate(
            configuration: AppConfiguration(appName: "ECHO", activationPolicy: .prohibited),
            contextMonitor: EchoContextMonitor(configuration: ContextConfiguration(isMonitoringEnabled: false)),
            activityMonitor: EchoActivityMonitor(configuration: ActivityConfiguration(isActivityMonitoringEnabled: false)),
            settingsStore: settingsStore,
            keychainStore: InMemoryKeychainStore(),
            settingsActivationHandler: { _ in },
            installPopoverEventMonitors: false,
            activationPolicyApplier: { _ in },
            quitHandler: {},
            memoryStorageURL: tempDir.appendingPathComponent("echo_memory.sqlite3"),
            startsSidecarOnLaunch: false,
            ttsProvider: MockTTSProvider(),
            enableVoiceOutput: false
        )
        delegate.applicationWillFinishLaunching(Notification(name: NSApplication.willFinishLaunchingNotification, object: nil))
        delegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification, object: nil))
        defer {
            delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification, object: nil))
        }

        let baseline = delegate.speechPlaybackCoordinator.currentConfiguration

        delegate.handleChatEmotionTone(
            BridgeEmotionToneMetadata(
                primaryEmotion: "sadness",
                detectedEmotions: [BridgeDetectedEmotion(emotion: "sadness", probability: 0.89)],
                sessionTrend: "sustained_distressed"
            )
        )
        let gentleConfig = delegate.speechPlaybackCoordinator.currentConfiguration
        #expect(gentleConfig.rate < baseline.rate)
        #expect(gentleConfig.pitchMultiplier < baseline.pitchMultiplier)

        delegate.handleChatEmotionTone(
            BridgeEmotionToneMetadata(
                primaryEmotion: "gratitude",
                detectedEmotions: [BridgeDetectedEmotion(emotion: "gratitude", probability: 0.94)],
                sessionTrend: "improving"
            )
        )
        let warmConfig = delegate.speechPlaybackCoordinator.currentConfiguration
        #expect(warmConfig.rate > baseline.rate)
        #expect(warmConfig.pitchMultiplier > baseline.pitchMultiplier)

        delegate.syncBehaviorToChatPhase(.idle, talkIntensity: nil)
        #expect(delegate.speechPlaybackCoordinator.currentConfiguration == baseline)
    }

    @Test("V2.7C ApprovalSheet extracts diff preview and ChatPopoverViewModel runs multi-file edits & saved skills")
    @MainActor
    func v27ApprovalDiffPreviewMultiFileEditAndSkills() async throws {
        let approvalPayload = try JSONDecoder().decode(
            BridgeAgentApprovalRequestPayload.self,
            from: Data(
                """
                {
                  "request_id": "req-diff-1",
                  "task_id": "task-diff-1",
                  "step_id": "step-diff-1",
                  "tool_name": "fs.write_file",
                  "risk_tier": 2,
                  "risk_label": "workspace_write",
                  "arguments_summary": {
                    "path": "/Users/tharun/Desktop/demo/calc.py",
                    "overwrite": true,
                    "diff_preview": "--- a/calc.py\\n+++ b/calc.py\\n@@ -1 +1 @@\\n-return a - b\\n+return a + b"
                  },
                  "target_paths": ["/Users/tharun/Desktop/demo/calc.py"],
                  "target_urls": [],
                  "status": "pending",
                  "created_at": "2026-12-26T16:40:00Z",
                  "expires_at": "2026-12-26T16:42:00Z"
                }
                """.utf8
            )
        )
        let approvalVM = ApprovalSheetViewModel(initialRequest: approvalPayload) { req in
            BridgeAgentApproveResponse(
                requestId: req.requestId,
                status: "approved",
                approved: true,
                approvalToken: "tok",
                tokenId: nil,
                expiresAt: nil
            )
        }
        #expect(approvalVM.activeDiffPreview?.contains("+return a + b") == true)
        #expect(approvalVM.sortedArgumentPairs.contains { $0.key == "diff_preview" } == false)

        let skillRecord = try JSONDecoder().decode(
            BridgeMemoryRecord.self,
            from: Data(
                """
                {
                  "id": 77,
                  "memory_type": "procedural",
                  "source": "auto_learned_skill",
                  "confidence": 0.85,
                  "importance": 0.75,
                  "created_at": "2026-12-26T16:30:00Z",
                  "last_accessed_at": "2026-12-26T16:30:00Z",
                  "user_pinned": false,
                  "title": "Inspect Demo Workspace",
                  "trigger_pattern": "Inspect Demo Workspace",
                  "steps": ["fs.list_tree: List files", "fs.read_excerpt: Read README"],
                  "success_count": 3,
                  "failure_count": 0
                }
                """.utf8
            )
        )

        final class CallRecorder: @unchecked Sendable {
            private let lock = NSLock()
            private var workspaceCalls: [(String, String)] = []
            private var agentGoals: [String] = []

            func recordWorkspace(_ folder: String, _ instruction: String) {
                lock.lock()
                workspaceCalls.append((folder, instruction))
                lock.unlock()
            }

            func recordGoal(_ goal: String) {
                lock.lock()
                agentGoals.append(goal)
                lock.unlock()
            }

            func snapshotWorkspace() -> [(String, String)] {
                lock.lock()
                let copy = workspaceCalls
                lock.unlock()
                return copy
            }

            func snapshotGoals() -> [String] {
                lock.lock()
                let copy = agentGoals
                lock.unlock()
                return copy
            }
        }

        let recorder = CallRecorder()
        let workspaceFolder = "/Users/tharun/Desktop/DemoProject"
        let sampleEntry = WorkspaceFileEntry(
            title: "calc.py",
            path: "\(workspaceFolder)/calc.py",
            language: "python",
            sourceKind: .file
        )

        let vm = ChatPopoverViewModel(
            streamHandler: { _ in AsyncThrowingStream { $0.finish() } },
            cancelHandler: { _ in BridgeCognitiveCancelResponse(accepted: true, requestId: "r", status: "cancelled") },
            agentTaskHandler: { goal in
                recorder.recordGoal(goal)
                return "Completed \(goal)."
            },
            aiEditWorkspaceHandler: { folder, instruction in
                recorder.recordWorkspace(folder, instruction)
                return ["\(folder)/calc.py", "\(folder)/test_calc.py"]
            },
            proceduralSkillsLoader: { [skillRecord] },
            workspaceScanner: { [sampleEntry] }
        )

        vm.refreshWorkspaceFiles()
        vm.selectWorkspaceFile(sampleEntry)
        vm.isWorkspaceMultiFileEdit = true
        vm.aiEditInstruction = "Fix add() and verify tests"

        let updated = await vm.submitAIEditForSelectedFile()
        #expect(updated == true)
        let workspaceCalls = recorder.snapshotWorkspace()
        #expect(workspaceCalls.count == 1)
        #expect(workspaceCalls[0].0 == workspaceFolder)
        #expect(vm.workspaceToast?.contains("2 workspace file(s)") == true)

        await vm.loadLearnedSkills()
        #expect(vm.learnedSkills.count == 1)
        await vm.runLearnedSkill(skillRecord)?.value
        #expect(vm.isActionModeEnabled == true)
        #expect(recorder.snapshotGoals().contains("Inspect Demo Workspace"))
    }
}
