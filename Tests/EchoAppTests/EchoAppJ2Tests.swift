import AppKit
import EchoBehaviour
import EchoBridge
import EchoPlatform
import EchoPresence
import Foundation
import Testing
@testable import EchoApp

@Suite("Milestone J2 — AppDelegate Live WS Policy Delta Sync Tests")
struct EchoAppJ2Tests {
    @Test("AppDelegate.handleSidecarEvent updates EchoBehaviorController policyDeltaStore and cursor gaze immediately")
    @MainActor
    func handleSidecarEventUpdatesBehaviorControllerImmediately() throws {
        let suiteName = "com.echo.tests.j2.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("echo-app-j2-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let delegate = AppDelegate(
            configuration: AppConfiguration(appName: "ECHO", activationPolicy: .prohibited),
            contextMonitor: EchoContextMonitor(configuration: ContextConfiguration(isMonitoringEnabled: false)),
            activityMonitor: EchoActivityMonitor(configuration: ActivityConfiguration(isActivityMonitoringEnabled: false)),
            settingsStore: SettingsStore(userDefaults: defaults),
            keychainStore: InMemoryKeychainStore(),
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

        delegate.behaviorController.handleContextEvent(
            .contextUpdated(
                DesktopContext(
                    foregroundApplicationName: "Xcode",
                    foregroundBundleIdentifier: "com.apple.dt.Xcode",
                    contextCategory: .development,
                    isFullscreen: false
                )
            )
        )
        #expect(delegate.behaviorController.allowsCursorGaze == true)

        let deltaObj: [String: BridgeJSONValue] = [
            "delta_uid": .string("pd_ws_001"),
            "target_key": .string("cursor_gaze"),
            "context_scope": .string("development"),
            "delta": .number(-0.5),
            "active": .bool(true),
            "updated_at": .string("2026-12-09T15:00:00Z"),
        ]
        let wsMessage = BridgeEventMessage(
            type: "learning.policy_delta_updated",
            timestamp: "2026-12-09T15:00:00Z",
            sequence: 7,
            payload: [
                "updated_deltas": .array([.object(deltaObj)]),
                "active_deltas": .array([.object(deltaObj)]),
            ]
        )

        delegate.handleSidecarEvent(wsMessage)

        #expect(delegate.behaviorController.allowsCursorGaze == false)
        #expect(delegate.behaviorController.resolvedPolicyModifier(forKey: "cursor_gaze") == -0.5)
    }
}
