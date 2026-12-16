import AppKit
import EchoBehaviour
import EchoBridge
import EchoPlatform
import EchoPresence
import Foundation
import Testing
@testable import EchoApp

@Suite("Milestone N3 — Agent Task Status WS Cues & Character WorkFocus Sync Tests", .serialized)
struct EchoAppN3Tests {
    @Test("WS agent.task_status transitions ECHO cleanly through planning -> workFocus -> attentive -> completed greet -> idle")
    @MainActor
    func websocketTaskStatusDrivesCharacterPresenceCues() throws {
        let suiteName = "com.echo.tests.n3.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("echo-app-n3-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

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
            startsSidecarOnLaunch: false
        )
        delegate.applicationWillFinishLaunching(Notification(name: NSApplication.willFinishLaunchingNotification, object: nil))
        delegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification, object: nil))
        defer {
            delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification, object: nil))
        }

        delegate.behaviorController.start()
        var recordedEvents: [BehaviorEvent] = []
        let origHandler = delegate.behaviorController.onBehaviorEvent
        delegate.behaviorController.onBehaviorEvent = { event in
            recordedEvents.append(event)
            origHandler?(event)
        }

        func sendTaskStatus(_ status: String, cue: String) throws {
            let json = """
            {
              "type": "agent.task_status",
              "timestamp": "2026-12-12T12:58:00Z",
              "sequence": 1,
              "payload": {
                "task_id": "task-n3-1",
                "goal": "Summarize repository notes",
                "status": "\(status)",
                "current_step_index": 0,
                "behaviour_cue": "\(cue)"
              }
            }
            """
            let event = try JSONDecoder().decode(BridgeEventMessage.self, from: #require(json.data(using: .utf8)))
            delegate.handleSidecarEvent(event)
        }

        // 1. planning -> thinking cue
        try sendTaskStatus("planning", cue: "thinking")
        #expect(delegate.behaviorController.activeAgentTaskState == .planning)
        #expect(recordedEvents.contains(.thinkingStarted))

        // 2. running -> enters workFocus cleanly
        try sendTaskStatus("running", cue: "work_focus")
        #expect(delegate.behaviorController.activeAgentTaskState == .running)
        #expect(delegate.behaviorController.currentBehaviourID == .workFocus)

        // 3. awaiting_approval -> perks attentively
        try sendTaskStatus("awaiting_approval", cue: "attentive")
        #expect(delegate.behaviorController.activeAgentTaskState == .awaitingApproval)
        #expect(recordedEvents.contains(.ambientCueTriggered(.subtlePerk)))

        // 4. completed -> restores out of workFocus cleanly & greets
        try sendTaskStatus("completed", cue: "completed")
        #expect(delegate.behaviorController.activeAgentTaskState == .completed)
        #expect(delegate.behaviorController.currentBehaviourID != .workFocus)
        #expect(recordedEvents.contains(.greetingRequested(reason: .explicitRequest)))

        // 5. running -> failed cleanly drops workFocus back to idle
        try sendTaskStatus("running", cue: "work_focus")
        #expect(delegate.behaviorController.currentBehaviourID == .workFocus)
        try sendTaskStatus("failed", cue: "failed")
        #expect(delegate.behaviorController.activeAgentTaskState == .failed)
        #expect(delegate.behaviorController.currentBehaviourID == .idle)
    }
}
