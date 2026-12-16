import AppKit
import EchoBehaviour
import EchoBridge
import EchoPlatform
import EchoPresence
import Foundation
import Testing
@testable import EchoApp

@Suite("Milestone M2 — AppDelegate On-Trigger Tier 0/1 Context & Redaction Integration Tests", .serialized)
struct EchoAppM2Tests {
    @Test("AppDelegate routes opt-in & TCC through PerceptionGate into AppContextProvider & AXContextReader with zero secret leakage")
    @MainActor
    func appDelegateTier0AndTier1PerceptionFlow() async throws {
        let suiteName = "com.echo.tests.m2.perception.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("echo-app-m2-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let settingsStore = SettingsStore(userDefaults: defaults)
        let tccProvider = InMemoryPerceptionTCCProvider(accessibilityStatus: .granted)
        let frontmostProvider = MockFrontmostAppProvider(
            initialApp: FrontmostAppDescriptor(
                bundleIdentifier: "com.apple.dt.Xcode",
                localizedName: "Xcode",
                processIdentifier: 444
            )
        )
        let rawSecret = "ghp_" + "ZxCvBnM1234567890QrStUvWx"
        let axQuerier = MockAXElementQuerier(
            windowTitle: "ECHO — AppDelegate.swift",
            selectedText: "let token = \"\(rawSecret)\"\nprint(42)"
        )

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
            perceptionTCCProvider: tccProvider,
            frontmostAppProvider: frontmostProvider,
            axElementQuerier: axQuerier
        )
        delegate.applicationWillFinishLaunching(Notification(name: NSApplication.willFinishLaunchingNotification, object: nil))
        delegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification, object: nil))
        defer {
            delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification, object: NSApplication.shared))
        }

        // Disabled by default -> Tier 0 & Tier 1 stay blocked without invoking AX queries.
        if case .blocked(let decision) = await delegate.captureOnDemandTier0Context() {
            #expect(decision.blockReason == .tierDisabled(.tier0AppMetadata))
        } else {
            Issue.record("Expected Tier 0 disabled by default")
        }
        if case .blocked = await delegate.captureOnDemandTier1Context() {
            #expect(axQuerier.titleReadCount == 0)
        } else {
            Issue.record("Expected Tier 1 disabled by default")
        }

        // Enable Tier 0 & Tier 1 via SettingsStore -> both capture cleanly with SecretRedactor enforced.
        settingsStore.update {
            $0.isPerceptionTier0Enabled = true
            $0.isPerceptionTier1Enabled = true
        }

        if case .captured(let tier0) = await delegate.captureOnDemandTier0Context() {
            #expect(tier0.category == .development)
            #expect(tier0.applicationName == "Xcode")
        } else {
            Issue.record("Expected captured Tier 0 context")
        }

        if case .captured(let tier1) = await delegate.captureOnDemandTier1Context() {
            #expect(tier1.windowTitle == "ECHO — AppDelegate.swift")
            #expect(tier1.redactionCount >= 1)
            #expect(tier1.selectedText?.contains(rawSecret) == false)
            #expect(tier1.selectedText?.contains("[REDACTED_SECRET]") == true)
            #expect(tier1.selectedText?.contains("print(42)") == true)
        } else {
            Issue.record("Expected captured redacted Tier 1 context")
        }

        // Switching to denylisted 1Password blocks immediately with 0 additional AX reads.
        let prevTitleReads = axQuerier.titleReadCount
        frontmostProvider.setFrontmostApp(
            FrontmostAppDescriptor(bundleIdentifier: "com.1password.1password", localizedName: "1Password", processIdentifier: 445)
        )
        if case .blocked(let decision) = await delegate.captureOnDemandTier1Context() {
            #expect(decision.blockReason == .denylistedApplication(bundleIdentifier: "com.1password.1password"))
            #expect(axQuerier.titleReadCount == prevTitleReads)
        } else {
            Issue.record("Expected 1Password denylist block")
        }
    }
}
