import AppKit
import EchoBehaviour
import EchoBridge
import EchoPlatform
import EchoPresence
import Foundation
import Testing
@testable import EchoApp

@Suite("Milestone K1 — AppDelegate Live WS Personality Priors Sync Tests")
struct EchoAppK1Tests {
    @Test("AppDelegate.handleSidecarEvent updates EchoBehaviorController.personalityBehaviourPriors immediately")
    @MainActor
    func handleSidecarEventUpdatesPersonalityPriors() throws {
        let suiteName = "com.echo.tests.k1.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("echo-app-k1-\(UUID().uuidString.prefix(8))", isDirectory: true)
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

        #expect(delegate.behaviorController.personalityBehaviourPriors == .neutral)

        let payload: [String: BridgeJSONValue] = [
            "profile": .object([
                "preset": .string("calm"),
                "name": .string("Calm"),
                "traits": .object([
                    "curiosity": .number(0.38),
                    "humor": .number(0.25),
                    "playfulness": .number(0.22),
                    "sociability": .number(0.40),
                    "confidence": .number(0.62),
                    "patience": .number(0.88),
                    "calmness": .number(0.90),
                    "initiative": .number(0.25),
                ]),
            ]),
            "priors": .object([
                "wander_utility_bias": .number(-0.18),
                "look_around_utility_bias": .number(-0.05),
                "sit_utility_bias": .number(0.14),
                "wander_multiplier": .number(0.71),
                "ambient_cue_multiplier": .number(0.92),
                "sit_multiplier": .number(1.22),
                "baseline_energy": .number(0.52),
                "baseline_engagement": .number(0.53),
                "baseline_curiosity": .number(0.38),
                "baseline_focus": .number(0.88),
                "baseline_playfulness": .number(0.22),
                "baseline_calmness": .number(0.90),
            ]),
        ]
        let wsMessage = BridgeEventMessage(
            type: "personality.updated",
            timestamp: "2026-12-10T08:00:00Z",
            sequence: 11,
            payload: payload
        )

        delegate.handleSidecarEvent(wsMessage)

        let synced = delegate.behaviorController.personalityBehaviourPriors
        #expect(synced.wanderUtilityBias == -0.18)
        #expect(synced.sitUtilityBias == 0.14)
        #expect(synced.wanderMultiplier == 0.71)
        #expect(synced.baselineCalmness == 0.90)
    }
}
