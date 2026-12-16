import AppKit
import EchoBehaviour
import EchoBridge
import EchoPlatform
import EchoPresence
import Foundation
import Testing
@testable import EchoApp

private struct AggressiveUnsafeBanditProvider: BehaviourScoreProvider {
    func scoreBehaviours(
        snapshot: BehaviourScoreContextSnapshot,
        candidates: [BehaviourID]
    ) -> [BehaviourID: Double]? {
        // Deliberately push unsafe distracting actions to 1.0 to verify Stage 1-4 guardrails hold.
        return [
            .wander: 1.0,
            .lookAround: 1.0,
            .greet: 1.0,
            .idle: 0.05,
            .sit: 0.05,
            .workFocus: 0.1,
        ]
    }
}

@Suite("Milestone O3 — Shadow Mode, Opt-In Bandit & Instant Revert Tests", .serialized)
struct EchoAppO3Tests {
    @Test("EchoSettings defaults bandit/shadow flags to false and AppDelegate/SettingsViewModel sync instant revert")
    @MainActor
    func settingsAndInstantRevert() throws {
        // Legacy JSON without O3 fields decodes safely to false
        let legacyJSON = Data("{\"isAutonomousBehaviorEnabled\":true}".utf8)
        let decodedLegacy = try JSONDecoder().decode(EchoSettings.self, from: legacyJSON)
        #expect(decodedLegacy.isAdaptiveBanditScoringEnabled == false)
        #expect(decodedLegacy.isBehaviourShadowModeEnabled == false)
        #expect(SettingsTab.allCases == [.presence, .behavior, .memory])

        let suiteName = "com.echo.tests.o3.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("echo-app-o3-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let settingsStore = SettingsStore(userDefaults: defaults)
        let keychain = InMemoryKeychainStore()
        let delegate = AppDelegate(
            configuration: AppConfiguration(appName: "ECHO", activationPolicy: .prohibited),
            contextMonitor: EchoContextMonitor(configuration: ContextConfiguration(isMonitoringEnabled: false)),
            activityMonitor: EchoActivityMonitor(configuration: ActivityConfiguration(isActivityMonitoringEnabled: false)),
            settingsStore: settingsStore,
            keychainStore: keychain,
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

        let viewModel = SettingsViewModel(
            initialTab: .behavior,
            settingsStore: settingsStore,
            memoryCoordinator: delegate.memoryCoordinator,
            keychainStore: keychain,
            onRepositionDefaultAction: {},
            onClearSavedOriginAction: {},
            onRunMaintenanceAction: { MemoryMaintenanceReport() },
            onReviewStateMutated: {}
        )

        #expect(delegate.remoteNNScoreProvider?.currentPolicyOptions() == .supervisedDefault)

        // Enable shadow mode + opt-in bandit scoring -> live sync via AppDelegate.applySettings
        viewModel.updateSettings {
            $0.isBehaviourShadowModeEnabled = true
            $0.isAdaptiveBanditScoringEnabled = true
        }
        #expect(
            delegate.remoteNNScoreProvider?.currentPolicyOptions()
                == BehaviourPolicyRoutingOptions(policyMode: .contextualBandit, shadowModeEnabled: true)
        )

        // One-click instant revert back to supervised MLP while preserving shadow logging setting
        viewModel.revertToSupervisedMLPScoring()
        #expect(viewModel.settings.isAdaptiveBanditScoringEnabled == false)
        #expect(
            delegate.remoteNNScoreProvider?.currentPolicyOptions()
                == BehaviourPolicyRoutingOptions(policyMode: .supervisedMLP, shadowModeEnabled: true)
        )
    }

    @Test("EchoBehaviour Stage 1-4 guardrails block unsafe bandit suggestions during typing and quiet mode")
    func stageGuardrailsBlockUnsafeBanditScores() {
        let now = Date(timeIntervalSince1970: 1_765_000_000)
        var arbiter = BehaviourArbitrator(initialTime: now)
        let provider = AggressiveUnsafeBanditProvider()

        let typingSnapshot = BehaviourScoreContextSnapshot(
            timestamp: now,
            contextCategoryName: "development",
            isFullscreen: false,
            activityStateName: "active",
            awayDurationSeconds: 0,
            typingInactivitySeconds: 0.4,
            isQuietModeEnabled: false,
            isAutonomousMovementEnabled: true,
            allowsWanderingByPolicy: false,
            allowsAmbientCuesByPolicy: false,
            internalState: InternalState(energy: 0.8, engagement: 0.6, curiosity: 0.7)
        )
        let typingScores = UtilityScorer.score(
            candidates: FeasibilityMask.defaultAutonomousCandidates,
            snapshot: typingSnapshot,
            scoreProvider: provider
        )
        let typingStep = arbiter.evaluateTick(
            safetyInput: SafetyGateInput(
                isWindowVisible: true,
                isQuietModeEnabled: false,
                typingInactivitySeconds: 0.4
            ),
            utilityScores: typingScores.finalScores,
            now: now
        )
        #expect(typingStep.directive.behaviourID != .wander)
        #expect(typingStep.safetyDecision.allowsWandering == false)

        let quietSnapshot = BehaviourScoreContextSnapshot(
            timestamp: now.addingTimeInterval(30),
            contextCategoryName: "communication",
            isFullscreen: true,
            activityStateName: "active",
            awayDurationSeconds: 0,
            typingInactivitySeconds: 20,
            isQuietModeEnabled: true,
            isAutonomousMovementEnabled: true,
            allowsWanderingByPolicy: false,
            allowsAmbientCuesByPolicy: false,
            internalState: InternalState(energy: 0.8, engagement: 0.6, curiosity: 0.7)
        )
        let quietScores = UtilityScorer.score(
            candidates: FeasibilityMask.defaultAutonomousCandidates,
            snapshot: quietSnapshot,
            scoreProvider: provider
        )
        let quietStep = arbiter.evaluateTick(
            safetyInput: SafetyGateInput(
                isWindowVisible: true,
                isQuietModeEnabled: true,
                typingInactivitySeconds: 20
            ),
            utilityScores: quietScores.finalScores,
            now: now.addingTimeInterval(30)
        )
        #expect(quietStep.directive.behaviourID != .wander)
        #expect(quietStep.safetyDecision.allowsAutonomousBehavior == false)
    }
}
