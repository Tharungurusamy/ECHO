import AppKit
import EchoBehaviour
import EchoBridge
import EchoPlatform
import EchoPresence
import Foundation
import Testing
@testable import EchoApp

@Suite("Milestone J3 — LearningHistoryViewModel, Undo & Lazy Window Tests")
struct EchoAppJ3Tests {
    @Test("LearningHistoryViewModel refreshes events, labels gated items, and runs one-click Undo")
    @MainActor
    func learningHistoryViewModelRefreshAndUndo() async throws {
        let initialEvent = BridgeLearningEvent(
            id: 42,
            eventUid: "fb_j3_01",
            feedbackType: "explicit_preference",
            targetDomain: "behaviour",
            source: "chat_turn",
            signalSummary: "Stop following my cursor while coding",
            extractedKey: "cursor_gaze",
            extractedValue: "Disable cursor gaze following",
            polarity: -0.9,
            confidence: 0.94,
            classifierMethod: "deterministic_rule",
            applied: true
        )
        let gatedEvent = BridgeLearningEvent(
            id: 43,
            eventUid: "fb_j3_02",
            feedbackType: "implicit_dismissal",
            targetDomain: "behaviour",
            source: "desktop_signal",
            signalSummary: "Dragged shortly after wander",
            extractedKey: "wander",
            polarity: -0.7,
            confidence: 0.65,
            classifierMethod: "desktop_detector",
            applied: false,
            afterState: ["gate_status": .string("pending_repetition")]
        )
        let revertedEvent = BridgeLearningEvent(
            id: 42,
            eventUid: "fb_j3_01",
            feedbackType: "explicit_preference",
            targetDomain: "behaviour",
            source: "chat_turn",
            signalSummary: "Stop following my cursor while coding",
            extractedKey: "cursor_gaze",
            extractedValue: "Disable cursor gaze following",
            polarity: -0.9,
            confidence: 0.94,
            classifierMethod: "deterministic_rule",
            applied: true,
            revertedAt: "2026-12-10T07:35:00Z"
        )
        let activeDelta = BridgePolicyDelta(
            deltaUid: "pd_j3_01",
            targetKey: "cursor_gaze",
            contextScope: "development",
            delta: -0.495,
            sourceEventId: 42
        )

        var syncedDeltasCount = -1
        let viewModel = LearningHistoryViewModel(
            listEventsHandler: { _, _, _ in
                BridgeLearningEventsListResponse(items: [gatedEvent, initialEvent], count: 2)
            },
            listDeltasHandler: { _, _ in
                BridgePolicyDeltasListResponse(items: [activeDelta], count: 1)
            },
            rollbackHandler: { eventId in
                #expect(eventId == 42)
                return BridgeLearningRollbackResponse(
                    reverted: true,
                    alreadyReverted: false,
                    event: revertedEvent,
                    restoredDelta: nil,
                    activeDeltas: []
                )
            },
            onActiveDeltasUpdated: { deltas in
                syncedDeltasCount = deltas.count
            }
        )

        await viewModel.refresh()
        #expect(viewModel.events.count == 2)
        #expect(viewModel.activeDeltas.count == 1)
        #expect(viewModel.gateBadgeTitle(for: gatedEvent) == "Gated (Needs Repetition)")
        #expect(viewModel.gateBadgeTitle(for: initialEvent) == "Applied")
        #expect(viewModel.canUndo(initialEvent) == true)

        let didUndo = await viewModel.undoEvent(initialEvent)
        #expect(didUndo == true)
        #expect(syncedDeltasCount == 0)
        #expect(viewModel.activeDeltas.isEmpty)
        #expect(viewModel.events.first(where: { $0.id == 42 })?.isReverted == true)
        #expect(viewModel.canUndo(revertedEvent) == false)
    }

    @Test("AppDelegate lazily opens and tears down LearningHistoryWindowController from StatusBarController (J3)")
    @MainActor
    func appDelegateLearningHistoryLazyLifecycle() throws {
        let suiteName = "com.echo.tests.learninghistory.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("echo-app-j3-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = SettingsStore(userDefaults: defaults)
        var activatedWindows = 0
        let delegate = AppDelegate(
            configuration: AppConfiguration(appName: "ECHO", activationPolicy: .prohibited),
            contextMonitor: EchoContextMonitor(configuration: ContextConfiguration(isMonitoringEnabled: false)),
            activityMonitor: EchoActivityMonitor(configuration: ActivityConfiguration(isActivityMonitoringEnabled: false)),
            settingsStore: store,
            keychainStore: InMemoryKeychainStore(),
            settingsActivationHandler: { _ in activatedWindows += 1 },
            installPopoverEventMonitors: false,
            activationPolicyApplier: { _ in },
            quitHandler: {},
            memoryStorageURL: tempDir.appendingPathComponent("echo_memory.sqlite3"),
            startsSidecarOnLaunch: false
        )
        delegate.applicationWillFinishLaunching(Notification(name: NSApplication.willFinishLaunchingNotification, object: nil))
        delegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification, object: nil))
        defer {
            delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification, object: NSApplication.shared))
        }

        // Preserve invariant: SettingsTab remains exactly 3 tabs.
        #expect(SettingsTab.allCases == [.presence, .behavior, .memory])

        let menuItem = delegate.statusBarController?.menu.items.first(where: {
            $0.tag == StatusBarController.MenuTag.openLearningHistory.rawValue
        })
        #expect(menuItem != nil)
        #expect(menuItem?.title == "What ECHO Learned…")
        #expect(delegate.learningHistoryWindowController.isWindowOpen == false)

        delegate.openLearningHistory()
        #expect(delegate.learningHistoryWindowController.isWindowOpen == true)
        #expect(delegate.learningHistoryWindowController.activeViewModel != nil)
        #expect(activatedWindows == 1)

        delegate.learningHistoryWindowController.close()
        #expect(delegate.learningHistoryWindowController.isWindowOpen == false)
        #expect(delegate.learningHistoryWindowController.activeViewModel == nil)
    }
}
