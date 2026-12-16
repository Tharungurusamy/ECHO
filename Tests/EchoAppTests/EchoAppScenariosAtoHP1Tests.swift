import AppKit
import CoreGraphics
import EchoBehaviour
import EchoBridge
import EchoPlatform
import EchoPresence
import Foundation
import Testing
@testable import EchoApp

@Suite("Milestone P1 — Native Swift Scenarios A-H Integration Suite", .serialized)
struct EchoAppScenariosAtoHP1Tests {
    @Test("Scenarios A-H execute cohesively across EchoBehaviour, EchoPresence, EchoPlatform, and EchoApp")
    @MainActor
    func nativeScenariosAtoHCohesiveness() async throws {
        let suiteName = "com.echo.tests.p1.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("echo-app-p1-\(UUID().uuidString.prefix(8))", isDirectory: true)
        let workspaceDir = tempDir.appendingPathComponent("workspace", isDirectory: true)
        try FileManager.default.createDirectory(at: workspaceDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let settingsStore = SettingsStore(userDefaults: defaults)
        settingsStore.update {
            $0.isPerceptionTier0Enabled = true
            $0.isPerceptionTier1Enabled = true
            $0.isPerceptionTier2Enabled = true
        }

        let tccProvider = InMemoryPerceptionTCCProvider(
            accessibilityStatus: .granted,
            screenCaptureStatus: .granted
        )
        let frontmost = MockFrontmostAppProvider(
            initialApp: FrontmostAppDescriptor(
                bundleIdentifier: "com.apple.dt.Xcode",
                localizedName: "Xcode",
                processIdentifier: 444
            )
        )
        let rawSecret = "ghp_" + "ZxCvBnM1234567890QrStUvWx"
        let axQuerier = MockAXElementQuerier(
            windowTitle: "ECHOApp.swift",
            selectedText: "TOKEN=\(rawSecret) and caching bug"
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
            memoryStorageURL: tempDir.appendingPathComponent("echo_p1_native.sqlite3"),
            startsSidecarOnLaunch: false,
            perceptionTCCProvider: tccProvider,
            frontmostAppProvider: frontmost,
            axElementQuerier: axQuerier
        )
        delegate.applicationWillFinishLaunching(
            Notification(name: NSApplication.willFinishLaunchingNotification, object: nil)
        )
        delegate.applicationDidFinishLaunching(
            Notification(name: NSApplication.didFinishLaunchingNotification, object: nil)
        )
        defer {
            delegate.applicationWillTerminate(
                Notification(name: NSApplication.willTerminateNotification, object: nil)
            )
        }

        // ── Scenario A: Idle Behaviour Arbitration + Offline Feature Encoding ──
        let now = Date(timeIntervalSince1970: 1_765_500_000)
        var arbiter = BehaviourArbitrator(initialTime: now)
        let idleSnapshot = BehaviourScoreContextSnapshot(
            timestamp: now,
            contextCategoryName: "development",
            activityStateName: "active",
            typingInactivitySeconds: 0.5,
            allowsWanderingByPolicy: false,
            allowsAmbientCuesByPolicy: false,
            internalState: InternalState(energy: 0.78, engagement: 0.55, curiosity: 0.45)
        )
        let encodedV1 = BehaviourFeatureEncoder.encode(snapshot: idleSnapshot)
        #expect(encodedV1.values.count == 32)
        let idleStep = arbiter.evaluateTick(
            safetyInput: SafetyGateInput(isWindowVisible: true, typingInactivitySeconds: 0.5),
            utilityScores: UtilityScorer.score(snapshot: idleSnapshot).finalScores,
            now: now
        )
        #expect(idleStep.directive.behaviourID != .wander)

        // ── Scenario B: Immediate User Interaction Override (`listen -> think -> talk -> idle`) ──
        delegate.behaviorController.start()
        #expect(delegate.behaviorController.beginListening(allowDuringHover: true))
        #expect(delegate.behaviorController.beginThinking(allowDuringHover: true))
        #expect(delegate.behaviorController.startTalking(intensity: 0.65, allowDuringHover: true))
        #expect(delegate.behaviorController.endExpressiveSession(immediate: true))

        // ── Scenario C & D: Memory Creation (Secret Guard) + Local Recall ──
        let safeFact = try delegate.candidateEngine.processText(
            "Remember my thesis deadline is April 2 and I prefer concise notes."
        )
        #expect(safeFact.decisions.contains { $0.status == .accepted })
        let secretRejected = try delegate.candidateEngine.processText(
            "Remember my API key is \(rawSecret)"
        )
        #expect(secretRejected.decisions.allSatisfy { $0.status != .accepted })
        let recalled = try delegate.memoryCoordinator.search(
            MemoryQuery(text: "thesis deadline", limit: 5)
        )
        #expect(!recalled.isEmpty)

        // ── Scenario E: Implicit Rapid Learning Delta Clamping & Revert ──
        let deltaStore = BehaviourPolicyDeltaStore(deltas: [
            BehaviourPolicyDelta(id: "p1-stop-wander", targetKey: "wander", contextScope: "coding", delta: -0.9)
        ])
        let clampedDeltas = deltaStore.resolvedBehaviourDeltas(forContextCategory: "development")
        #expect(clampedDeltas[.wander] == -0.5)

        // ── Scenario F: Agent Allowlist Containment & Physical Status Cues ──
        let validator = AgentAllowlistValidator(
            allowedRoots: [workspaceDir],
            allowedHTTPSDomains: ["docs.python.org"]
        )
        let allowedNote = workspaceDir.appendingPathComponent("note.md")
        #expect(try validator.validateFileURL(allowedNote).lastPathComponent == "note.md")
        #expect(throws: AgentAllowlistError.self) {
            try validator.validateFileURL(URL(fileURLWithPath: "/etc/passwd"))
        }
        #expect(throws: AgentAllowlistError.self) {
            try validator.validateHTTPSURL("http://docs.python.org")
        }
        delegate.behaviorController.updateAgentTaskState(.running)
        delegate.behaviorController.updateAgentTaskState(.completed)
        delegate.behaviorController.updateAgentTaskState(.idle)

        // ── Scenario G: Voice Lock-Free RMS Envelope Smoothing & Reset ──
        let smoother = AtomicAudioEnvelopeSmoother()
        let smoothed = smoother.ingest(rms: 0.42)
        #expect(smoothed > 0.0 && smoothed <= 1.0)
        smoother.reset()
        #expect(smoother.currentLevel == 0.0)

        // ── Scenario H: Opt-In Tier 1 Perception Secret Redaction + Sensitive-App Denylist ──
        guard case .captured(let tier1) = await delegate.captureOnDemandTier1Context() else {
            Issue.record("Expected Tier 1 perception read to succeed cleanly under granted opt-in + TCC")
            return
        }
        #expect(!(tier1.selectedText ?? "").contains(rawSecret))
        #expect((tier1.selectedText ?? "").contains("caching bug"))

        frontmost.setFrontmostApp(
            FrontmostAppDescriptor(
                bundleIdentifier: "com.1password.1password",
                localizedName: "1Password",
                processIdentifier: 445
            )
        )
        if case .blocked(let decision) = await delegate.captureOnDemandTier1Context() {
            #expect(decision.blockReason == .denylistedApplication(bundleIdentifier: "com.1password.1password"))
        } else {
            Issue.record("Expected 1Password to be blocked 100% by PerceptionDenylist")
        }
    }
}
