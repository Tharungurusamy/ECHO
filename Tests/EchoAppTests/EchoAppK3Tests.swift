import AppKit
import EchoBehaviour
import EchoBridge
import EchoPlatform
import EchoPresence
import Foundation
import Testing
@testable import EchoApp

@Suite("Milestone K3 — PersonalitySettingsViewModel, Tray Wiring & Non-Regression Tests")
struct EchoAppK3Tests {
    private actor TraitRecorder {
        var traits: BridgePersonalityTraits?
        func record(_ value: BridgePersonalityTraits?) {
            traits = value
        }
    }

    @Test("PersonalitySettingsViewModel tunes 8D traits safely, switches presets, refreshes InternalState, and preserves non-sentience copy")
    @MainActor
    func personalitySettingsViewModelTuningAndNonSentience() async {
        var currentState = InternalState(
            energy: 0.72,
            engagement: 0.58,
            curiosity: 0.64,
            focus: 0.77,
            playfulness: 0.35,
            calmness: 0.81
        )
        var appliedPresets: [String] = []
        let recorder = TraitRecorder()

        let balancedResp = BridgePersonalityStateResponse(
            profile: BridgePersonalityProfile(
                preset: "balanced",
                name: "Balanced",
                traits: BridgePersonalityTraits()
            ),
            priors: BridgePersonalityBehaviourPriors(
                wanderUtilityBias: 0.0,
                lookAroundUtilityBias: 0.0,
                sitUtilityBias: 0.0,
                wanderMultiplier: 1.0,
                ambientCueMultiplier: 1.0,
                sitMultiplier: 1.0,
                baselineEnergy: 0.65,
                baselineEngagement: 0.50,
                baselineCuriosity: 0.55,
                baselineFocus: 0.55,
                baselinePlayfulness: 0.50,
                baselineCalmness: 0.55
            ),
            presets: ["balanced", "calm", "playful", "curious", "focused_mentor"],
            stylePreview: "Active persona preset: Balanced. Explicit user preferences always override."
        )

        let viewModel = PersonalitySettingsViewModel(
            fetchHandler: { balancedResp },
            updateHandler: { req in
                if let preset = req.preset, preset == "focused_mentor" {
                    return BridgePersonalityStateResponse(
                        profile: BridgePersonalityProfile(
                            preset: "focused_mentor",
                            name: "Focused Mentor",
                            traits: BridgePersonalityTraits(
                                curiosity: 0.70,
                                humor: 0.20,
                                playfulness: 0.22,
                                sociability: 0.52,
                                confidence: 0.78,
                                patience: 0.85,
                                calmness: 0.82,
                                initiative: 0.62
                            )
                        ),
                        priors: BridgePersonalityBehaviourPriors(
                            wanderUtilityBias: -0.09,
                            lookAroundUtilityBias: 0.05,
                            sitUtilityBias: 0.14,
                            wanderMultiplier: 0.82,
                            ambientCueMultiplier: 0.96,
                            sitMultiplier: 1.18,
                            baselineEnergy: 0.62,
                            baselineEngagement: 0.60,
                            baselineCuriosity: 0.70,
                            baselineFocus: 0.84,
                            baselinePlayfulness: 0.22,
                            baselineCalmness: 0.82
                        ),
                        presets: ["balanced", "calm", "playful", "curious", "focused_mentor"],
                        stylePreview: "Active persona preset: Focused Mentor. Give clear, direct recommendations."
                    )
                }

                await recorder.record(req.traits)
                return BridgePersonalityStateResponse(
                    profile: BridgePersonalityProfile(
                        preset: "custom",
                        name: req.name ?? "Custom",
                        traits: req.traits ?? BridgePersonalityTraits()
                    ),
                    priors: balancedResp.priors,
                    presets: ["balanced", "calm", "playful", "curious", "focused_mentor"],
                    stylePreview: "Active persona preset: \(req.name ?? "Custom")."
                )
            },
            internalStateProvider: { currentState },
            onPersonalityApplied: { response in
                appliedPresets.append(response.profile.preset)
            }
        )

        // Verify explicit non-sentience framing copy.
        let noticeLower = PersonalitySettingsViewModel.nonSentienceNotice.lowercased()
        #expect(noticeLower.contains("non-sentient"))
        #expect(noticeLower.contains("no real feelings"))

        await viewModel.refresh()
        #expect(viewModel.selectedPreset == "balanced")
        #expect(viewModel.availablePresets.count == 5)
        #expect(viewModel.internalState.focus == 0.77)

        // Switch preset -> updates priors & callback cleanly.
        let switched = await viewModel.selectPreset("focused_mentor")
        #expect(switched == true)
        #expect(viewModel.selectedPreset == "focused_mentor")
        #expect(viewModel.profileName == "Focused Mentor")
        #expect(viewModel.priors.baselineFocus == 0.84)
        #expect(appliedPresets == ["focused_mentor"])

        // Tune traits with out-of-range + NaN protection.
        let priorPlayfulness = viewModel.traitValue(for: .playfulness)
        viewModel.updateTrait(.curiosity, value: 1.8)
        viewModel.updateTrait(.humor, value: -0.4)
        viewModel.updateTrait(.playfulness, value: .nan)
        viewModel.updateProfileName("Deep Work")

        #expect(viewModel.traitValue(for: .curiosity) == 1.0)
        #expect(viewModel.traitValue(for: .humor) == 0.0)
        #expect(viewModel.traitValue(for: .playfulness) == priorPlayfulness)
        #expect(viewModel.hasUnsavedCustomChanges == true)

        currentState = InternalState(energy: 0.90, engagement: 0.61, curiosity: 0.72, focus: 0.88, playfulness: 0.30, calmness: 0.86)
        let savedCustom = await viewModel.applyCustomChanges()
        #expect(savedCustom == true)
        #expect(viewModel.hasUnsavedCustomChanges == false)
        let capturedTraits = await recorder.traits
        #expect(capturedTraits?.curiosity == 1.0)
        #expect(capturedTraits?.humor == 0.0)
        #expect(viewModel.internalState.energy == 0.90)
        #expect(viewModel.internalState.focus == 0.88)
        #expect(appliedPresets == ["focused_mentor", "custom"])
    }

    @Test("PersonalitySettingsViewModel surfaces friendly offline error banner when fetch fails")
    @MainActor
    func personalitySettingsOfflineErrorBanner() async {
        struct DummyOfflineError: LocalizedError {
            var errorDescription: String? { "Socket disconnected" }
        }
        let vm = PersonalitySettingsViewModel(
            fetchHandler: { throw DummyOfflineError() },
            updateHandler: { _ in throw DummyOfflineError() }
        )
        await vm.refresh()
        #expect(vm.errorBanner?.contains("Socket disconnected") == true)
        let saved = await vm.selectPreset("calm")
        #expect(saved == false)
        #expect(vm.errorBanner?.contains("Socket disconnected") == true)
    }

    @Test("AppDelegate wires tray/Settings Personality & Style window lazily and preserves Rapid Learning overrides across preset syncs (K3)")
    @MainActor
    func appDelegateLazyPersonalityWindowAndRapidLearningCoherence() throws {
        let suiteName = "com.echo.tests.k3.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("echo-app-k3-\(UUID().uuidString.prefix(8))", isDirectory: true)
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

        // Preserve invariant: SettingsTab remains 3 tabs.
        #expect(SettingsTab.allCases == [.presence, .behavior, .memory])

        // Tray item exists and PersonalitySettingsWindowController starts closed (zero idle cost).
        let menuItem = delegate.statusBarController?.menu.items.first(where: {
            $0.tag == StatusBarController.MenuTag.openPersonalitySettings.rawValue
        })
        #expect(menuItem != nil)
        #expect(menuItem?.title == "Personality & Style…")
        #expect(delegate.personalitySettingsWindowController.isWindowOpen == false)

        // Open via SettingsViewModel button hook cleanly.
        delegate.openSettings(tab: .behavior)
        #expect(activatedWindows == 1)
        delegate.settingsWindowController.activeViewModel?.openPersonalitySettings()
        #expect(delegate.personalitySettingsWindowController.isWindowOpen == true)
        #expect(delegate.personalitySettingsWindowController.activeViewModel != nil)
        #expect(activatedWindows == 2)

        delegate.personalitySettingsWindowController.close()
        delegate.settingsWindowController.close()
        #expect(delegate.personalitySettingsWindowController.isWindowOpen == false)
        #expect(delegate.personalitySettingsWindowController.activeViewModel == nil)

        // Apply Rapid Learning cursor_gaze suppression (-0.495) and verify preset WS switches preserve it.
        delegate.behaviorController.applyPolicyDeltas([
            BehaviourPolicyDelta(
                id: "pd_k3_gaze",
                targetKey: "cursor_gaze",
                contextScope: "global",
                delta: -0.495
            )
        ])
        #expect(delegate.behaviorController.allowsCursorGaze == false)

        // Push a live WS personality.updated to "playful" and verify Swift behavior priors + baseline sync + Rapid Learning preservation.
        let playfulEvent = BridgeEventMessage(
            type: "personality.updated",
            timestamp: "2026-12-10T10:00:00Z",
            sequence: 20,
            payload: [
                "profile": .object([
                    "preset": .string("playful"),
                    "name": .string("Playful"),
                    "traits": .object([
                        "curiosity": .number(0.68),
                        "humor": .number(0.82),
                        "playfulness": .number(0.86),
                        "sociability": .number(0.80),
                        "confidence": .number(0.65),
                        "patience": .number(0.48),
                        "calmness": .number(0.35),
                        "initiative": .number(0.70),
                    ]),
                ]),
                "priors": .object([
                    "wander_utility_bias": .number(0.16),
                    "look_around_utility_bias": .number(0.08),
                    "sit_utility_bias": .number(-0.12),
                    "wander_multiplier": .number(1.24),
                    "ambient_cue_multiplier": .number(1.18),
                    "sit_multiplier": .number(0.82),
                    "baseline_energy": .number(0.70),
                    "baseline_engagement": .number(0.62),
                    "baseline_curiosity": .number(0.68),
                    "baseline_focus": .number(0.42),
                    "baseline_playfulness": .number(0.86),
                    "baseline_calmness": .number(0.35),
                ]),
            ]
        )
        delegate.handleSidecarEvent(playfulEvent)

        #expect(store.settings.personalityPreset == .playful)
        #expect(delegate.behaviorController.personalityCoordinator.profile.preset == .playful)
        #expect(delegate.behaviorController.personalityBehaviourPriors.wanderUtilityBias == 0.16)
        #expect(delegate.behaviorController.arbitrator.internalStateEngine.configuration.baselinePlayfulness == 0.86)
        #expect(delegate.behaviorController.arbitrator.internalStateEngine.configuration.baselineCalmness == 0.35)
        // Rapid Learning override remains intact!
        #expect(delegate.behaviorController.allowsCursorGaze == false)
    }
}
