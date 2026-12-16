import AppKit
import Darwin
import EchoBehaviour
import EchoBridge
import EchoPlatform
import EchoPresence
import Testing
@testable import EchoApp

@Suite("Milestone A1 — Application Bootstrap Tests")
struct EchoAppTests {
    @Test("AppConfiguration provides expected default metadata")
    func defaultConfiguration() {
        let config = AppConfiguration()
        #expect(config.appName == "ECHO")
        #expect(config.bundleIdentifier == "com.echo.desktop")
        #expect(config.version == "0.1.0")
        #expect(config.buildNumber == "1")
        #expect(config.activationPolicy == .regular)
    }

    @Test("AppConfiguration.from(bundle:) falls back cleanly when Info.plist is absent")
    func unbundledConfigurationFallback() {
        let config = AppConfiguration.from(bundle: Bundle(for: AppDelegate.self))
        #expect(!config.appName.isEmpty)
        #expect(!config.bundleIdentifier.isEmpty)
        #expect(!config.version.isEmpty)
    }

    @Test("AppLifecycleTracker records startup through termination cleanly")
    @MainActor
    func lifecycleTransitions() {
        let tracker = AppLifecycleTracker()
        #expect(tracker.phase == .notStarted)
        #expect(tracker.history.isEmpty)

        tracker.record(.willFinishLaunching)
        #expect(tracker.phase == .initializing)

        tracker.record(.didFinishLaunching)
        #expect(tracker.phase == .launched)

        tracker.record(.didBecomeActive)
        #expect(tracker.phase == .active)

        tracker.record(.didResignActive)
        #expect(tracker.phase == .inactive)

        tracker.record(.didBecomeActive)
        #expect(tracker.phase == .active)

        tracker.record(.shouldTerminate)
        #expect(tracker.phase == .terminating)

        // Resigning active during shutdown should not revert terminating phase.
        tracker.record(.didResignActive)
        #expect(tracker.phase == .terminating)

        tracker.record(.willTerminate)
        #expect(tracker.phase == .terminated)
        #expect(tracker.history == [
            .willFinishLaunching,
            .didFinishLaunching,
            .didBecomeActive,
            .didResignActive,
            .didBecomeActive,
            .shouldTerminate,
            .didResignActive,
            .willTerminate,
        ])
    }

    @Test("ApplicationMenuBuilder constructs native ECHO application menu")
    @MainActor
    func applicationMenuStructure() throws {
        let dummyTarget = NSObject()
        let menu = ApplicationMenuBuilder().buildMainMenu(appName: "ECHO", target: dummyTarget)

        #expect(menu.items.count == 1)
        let appMenuItem = try #require(menu.items.first)
        #expect(appMenuItem.title == "ECHO")

        let submenu = try #require(appMenuItem.submenu)
        let nonSeparatorTitles = submenu.items.filter { !$0.isSeparatorItem }.map(\.title)
        #expect(nonSeparatorTitles == [
            "About ECHO",
            "Hide ECHO",
            "Hide Others",
            "Show All",
            "Quit ECHO",
        ])

        let about = try #require(submenu.item(withTitle: "About ECHO"))
        #expect(about.action == #selector(NSApplication.orderFrontStandardAboutPanel(_:)))
        #expect(about.target === dummyTarget)

        let hide = try #require(submenu.item(withTitle: "Hide ECHO"))
        #expect(hide.action == #selector(NSApplication.hide(_:)))
        #expect(hide.keyEquivalent == "h")
        #expect(hide.target === dummyTarget)

        let hideOthers = try #require(submenu.item(withTitle: "Hide Others"))
        #expect(hideOthers.action == #selector(NSApplication.hideOtherApplications(_:)))
        #expect(hideOthers.keyEquivalent == "h")
        #expect(hideOthers.keyEquivalentModifierMask == [.command, .option])

        let showAll = try #require(submenu.item(withTitle: "Show All"))
        #expect(showAll.action == #selector(NSApplication.unhideAllApplications(_:)))

        let quit = try #require(submenu.item(withTitle: "Quit ECHO"))
        #expect(quit.action == #selector(NSApplication.terminate(_:)))
        #expect(quit.keyEquivalent == "q")
        #expect(quit.target === dummyTarget)
    }

    @Test("AppDelegate wires menu, coordinates desktop window and renderer, and updates lifecycle tracker")
    @MainActor
    func appDelegateLifecycleCallbacks() throws {
        let app = NSApplication.shared
        let screen = ScreenDescriptor(
            id: "test-primary",
            frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
            visibleFrame: CGRect(x: 0, y: 40, width: 1440, height: 830),
            isPrimary: true
        )
        let windowController = DesktopWindowController(screenProvider: { [screen] })
        let renderer = DesktopRenderer()
        let movementController = EchoMovementController(windowController: windowController, screenProvider: { [screen] })
        let interactionController = EchoInteractionController(
            windowController: windowController,
            movementController: movementController
        )
        let behaviorController = EchoBehaviorController(
            windowController: windowController,
            movementController: movementController,
            interactionController: interactionController,
            screenProvider: { [screen] }
        )
        let contextCenter = NotificationCenter()
        let contextMonitor = EchoContextMonitor(
            configuration: ContextConfiguration(isMonitoringEnabled: true, usesEventDrivenMonitoring: true),
            snapshotProvider: {
                ForegroundApplicationSnapshot(
                    applicationName: "Xcode",
                    bundleIdentifier: "com.apple.dt.Xcode",
                    isFullscreen: false
                )
            },
            workspaceNotificationCenter: contextCenter
        )
        let activityCenter = NotificationCenter()
        let activityMonitor = EchoActivityMonitor(
            configuration: ActivityConfiguration(idleThreshold: 60, awayThreshold: 300, monitoringInterval: 5),
            inactivityProvider: { 10.0 },
            workspaceNotificationCenter: activityCenter
        )
        let memoryDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("echo-app-test-mem-\(UUID().uuidString)", isDirectory: true)
        let memoryDBURL = memoryDir.appendingPathComponent("echo_memory.sqlite3")
        let memoryCoordinator = try MemoryCoordinator(storageURL: memoryDBURL)
        let defaultsSuite = "com.echo.app-tests.\(UUID().uuidString)"
        let isolatedDefaults = UserDefaults(suiteName: defaultsSuite)!
        let settingsStore = SettingsStore(userDefaults: isolatedDefaults)
        defer {
            try? FileManager.default.removeItem(at: memoryDir)
            UserDefaults.standard.removePersistentDomain(forName: defaultsSuite)
        }

        let delegate = AppDelegate(
            configuration: AppConfiguration(),
            windowController: windowController,
            renderer: renderer,
            movementController: movementController,
            interactionController: interactionController,
            behaviorController: behaviorController,
            contextMonitor: contextMonitor,
            activityMonitor: activityMonitor,
            memoryCoordinator: memoryCoordinator,
            settingsStore: settingsStore,
            statusItemProviderFactory: { MockStatusItemProvider() },
            settingsActivationHandler: { _ in },
            activationPolicyApplier: { _ in },
            quitHandler: {},
            renderDemotionDelay: 0,
            startsSidecarOnLaunch: false
        )

        delegate.applicationWillFinishLaunching(Notification(name: NSApplication.willFinishLaunchingNotification, object: app))
        #expect(delegate.lifecycleTracker.phase == .initializing)
        #expect(app.mainMenu?.items.first?.submenu?.item(withTitle: "Quit ECHO") != nil)

        delegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification, object: app))
        #expect(delegate.lifecycleTracker.phase == .launched)
        #expect(windowController.isVisible == true)
        #expect(windowController.panel != nil)
        #expect(windowController.panel?.ignoresMouseEvents == false)
        #expect(renderer.isAttached == true)
        #expect(renderer.isPaused == false)
        #expect(renderer.renderView?.onPointerEvent != nil)
        #expect(renderer.scene?.activeContentNode is EchoCharacterNode)
        #expect(renderer.scene?.animationCoordinator.state == .idle)
        #expect(movementController.state == .idle)
        #expect(interactionController.state == .idle)
        #expect(behaviorController.mode == .resting)
        #expect(behaviorController.hasScheduledDecisionTimer == true)
        #expect(contextMonitor.isMonitoring == true)
        #expect(behaviorController.currentContext.contextCategory == .development)
        #expect(activityMonitor.isMonitoring == true)
        #expect(behaviorController.currentActivityState == .active)

        delegate.setActivityMonitoringEnabled(false)
        #expect(activityMonitor.isMonitoring == false)
        #expect(behaviorController.currentActivityState == .unknown)
        #expect(behaviorController.currentContext.contextCategory == .development)
        delegate.setActivityMonitoringEnabled(true)
        #expect(activityMonitor.isMonitoring == true)
        #expect(behaviorController.currentActivityState == .active)

        delegate.setPersonalityPreset(.playful)
        #expect(behaviorController.personalityCoordinator.profile.preset == .playful)
        #expect(abs((renderer.scene?.animationCoordinator.reactionIntensity ?? 1.0) - behaviorController.activePresencePolicy.reactionIntensity) < 0.001)
        delegate.setPersonalityPreset(.balanced)
        #expect(behaviorController.personalityCoordinator.profile.preset == .balanced)

        #expect(movementController.move(to: CGPoint(x: 400, y: 200)) == true)
        #expect(movementController.state == .moving)
        #expect(renderer.scene?.animationCoordinator.state == .animating(.locomotionWalk))

        interactionController.handle(.mouseDown(globalPoint: CGPoint(x: 450, y: 250)))
        #expect(movementController.state == .cancelled)
        interactionController.handle(.mouseUp(globalPoint: CGPoint(x: 450, y: 250), wasDragged: false))
        #expect(renderer.scene?.animationCoordinator.state == .animating(.interactionTapReact))
        #expect(behaviorController.mode == .observing)

        windowController.hide()
        #expect(interactionController.state == .idle)
        #expect(renderer.isPaused == true)
        #expect(renderer.scene?.animationCoordinator.state == .paused)
        #expect(behaviorController.mode == .paused)
        #expect(behaviorController.hasScheduledDecisionTimer == false)
        #expect(contextMonitor.isMonitoring == false)
        windowController.show()
        #expect(renderer.isPaused == false)
        #expect(renderer.scene?.animationCoordinator.state == .idle)
        #expect(behaviorController.mode == .resting)
        #expect(contextMonitor.isMonitoring == true)
        #expect(behaviorController.currentContext.contextCategory == .development)

        // System sleep suspends renderer & behavior; wake restores cleanly
        _ = activityMonitor.updateSystemLifecycleState(isSleeping: true)
        #expect(behaviorController.currentActivityState == .sleeping)
        #expect(behaviorController.mode == .paused)
        #expect(renderer.isPaused == true)
        _ = activityMonitor.updateSystemLifecycleState(isSleeping: false)
        #expect(behaviorController.currentActivityState == .active)
        #expect(behaviorController.mode == .resting)
        #expect(renderer.isPaused == false)

        delegate.applicationDidBecomeActive(Notification(name: NSApplication.didBecomeActiveNotification, object: app))
        #expect(delegate.lifecycleTracker.phase == .active)

        delegate.applicationDidResignActive(Notification(name: NSApplication.didResignActiveNotification, object: app))
        #expect(delegate.lifecycleTracker.phase == .inactive)

        let reply = delegate.applicationShouldTerminate(app)
        #expect(reply == .terminateNow)
        #expect(delegate.lifecycleTracker.phase == .terminating)

        let savedRecord = try delegate.memoryCoordinator.createExplicitMemory(
            category: .fact,
            content: "AppDelegate lifecycle test record"
        )
        let candidateBatch = try delegate.candidateEngine.processText("I prefer short explanations.", dryRun: false)
        #expect(candidateBatch.submittedCount == 1)

        delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification, object: app))
        #expect(delegate.lifecycleTracker.phase == .terminated)
        #expect(windowController.isVisible == false)
        #expect(renderer.isAttached == false)
        #expect(renderer.scene == nil)
        #expect(behaviorController.mode == .paused)
        #expect(behaviorController.hasScheduledDecisionTimer == false)
        #expect(contextMonitor.isMonitoring == false)
        #expect(contextMonitor.currentContext == .unavailable)
        #expect(activityMonitor.isMonitoring == false)
        #expect(activityMonitor.hasScheduledTimer == false)
        #expect(activityMonitor.currentState == .unknown)

        // Verify persisted memory survives clean AppDelegate shutdown
        let reopenedMemory = try MemoryCoordinator(storageURL: memoryDBURL)
        defer { reopenedMemory.shutdown() }
        #expect(try reopenedMemory.readMemory(id: savedRecord.id, recordAccess: false)?.content == "AppDelegate lifecycle test record")
        #expect(try reopenedMemory.listMemories(category: .preference, source: .derivedSummary).count == 1)
    }
}

// MARK: - Hermetic Mock & Stage 2C Integration Tests

@MainActor
private final class MockStatusItemProvider: StatusItemProviding {
    var menu: NSMenu?
    var isVisible: Bool = false
    private(set) var configuredTitle: String = ""
    private(set) var configuredSymbolName: String?
    private(set) var configuredAccessibilityDescription: String = ""
    private(set) var didInvalidate: Bool = false

    func configureButton(title: String, systemSymbolName: String?, accessibilityDescription: String) {
        configuredTitle = title
        configuredSymbolName = systemSymbolName
        configuredAccessibilityDescription = accessibilityDescription
    }

    func invalidate() {
        didInvalidate = true
        isVisible = false
        menu = nil
    }
}

@MainActor
@Suite("Milestone A14 Stage 2C — Application Shell, Settings, Tray & Memory Review Integration")
struct EchoAppStage2CTests {
    private func makeHarness(
        suiteName: String? = nil,
        memoryStorageURL: URL? = nil,
        memoryCoordinator: MemoryCoordinator? = nil,
        activationPolicies: (@MainActor (NSApplication.ActivationPolicy) -> Void)? = nil,
        activatedWindows: ((NSWindow) -> Void)? = nil,
        onQuit: (@MainActor () -> Void)? = nil
    ) throws -> (
        delegate: AppDelegate,
        settingsStore: SettingsStore,
        mockStatusItem: MockStatusItemProvider,
        suiteName: String,
        tempDir: URL
    ) {
        let resolvedSuite = suiteName ?? "com.echo.stage2c.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: resolvedSuite)!
        let settingsStore = SettingsStore(userDefaults: defaults)

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("echo-stage2c-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let dbURL = memoryStorageURL ?? tempDir.appendingPathComponent("echo_memory.sqlite3")

        let screen = ScreenDescriptor(
            id: "stage2c-primary",
            frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
            visibleFrame: CGRect(x: 0, y: 40, width: 1440, height: 830),
            isPrimary: true
        )
        let windowController = DesktopWindowController(screenProvider: { [screen] })
        let renderer = DesktopRenderer()
        let movementController = EchoMovementController(windowController: windowController, screenProvider: { [screen] })
        let interactionController = EchoInteractionController(
            windowController: windowController,
            movementController: movementController
        )
        let behaviorController = EchoBehaviorController(
            windowController: windowController,
            movementController: movementController,
            interactionController: interactionController,
            screenProvider: { [screen] }
        )
        let contextMonitor = EchoContextMonitor(
            configuration: ContextConfiguration(isMonitoringEnabled: true, usesEventDrivenMonitoring: true),
            snapshotProvider: {
                ForegroundApplicationSnapshot(applicationName: "Xcode", bundleIdentifier: "com.apple.dt.Xcode", isFullscreen: false)
            },
            workspaceNotificationCenter: NotificationCenter()
        )
        let activityMonitor = EchoActivityMonitor(
            configuration: ActivityConfiguration(idleThreshold: 60, awayThreshold: 300, monitoringInterval: 5),
            inactivityProvider: { 5.0 },
            workspaceNotificationCenter: NotificationCenter()
        )

        let mockStatus = MockStatusItemProvider()
        let delegate = AppDelegate(
            configuration: AppConfiguration(),
            windowController: windowController,
            renderer: renderer,
            movementController: movementController,
            interactionController: interactionController,
            behaviorController: behaviorController,
            contextMonitor: contextMonitor,
            activityMonitor: activityMonitor,
            memoryCoordinator: memoryCoordinator,
            settingsStore: settingsStore,
            statusItemProviderFactory: { mockStatus },
            settingsActivationHandler: activatedWindows ?? { _ in },
            activationPolicyApplier: activationPolicies ?? { _ in },
            quitHandler: onQuit ?? {},
            renderDemotionDelay: 0,
            memoryStorageURL: dbURL,
            startsSidecarOnLaunch: false
        )
        return (delegate, settingsStore, mockStatus, resolvedSuite, tempDir)
    }

    @Test("AppDelegate applies persisted settings at startup, synchronizes live changes, respects relaunch visibility, and maintains adaptive FPS")
    func settingsSynchronizationAndRelaunchPersistence() throws {
        let suiteName = "com.echo.stage2c.relaunch.\(UUID().uuidString)"
        defer { UserDefaults.standard.removePersistentDomain(forName: suiteName) }

        var recordedPolicies: [NSApplication.ActivationPolicy] = []
        let h1 = try makeHarness(
            suiteName: suiteName,
            activationPolicies: { recordedPolicies.append($0) }
        )
        defer { try? FileManager.default.removeItem(at: h1.tempDir) }

        let app = NSApplication.shared
        h1.delegate.applicationWillFinishLaunching(Notification(name: NSApplication.willFinishLaunchingNotification, object: app))
        h1.delegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification, object: app))

        // Clean launch defaults match A1-A13: .regular policy, visible, resting at 15 FPS low-power idle.
        #expect(recordedPolicies.last == .regular)
        #expect(h1.delegate.windowController.isVisible == true)
        #expect(h1.delegate.renderer.currentPacingMode == .lowPowerIdle)
        #expect(h1.delegate.renderer.currentPreferredFramesPerSecond == 15)
        #expect(h1.delegate.hasScheduledMaintenanceTimer == true)
        #expect(h1.delegate.memoryCoordinator.configuration.lifecycleMaintenanceInterval == 6 * 3_600)
        #expect(h1.delegate.memoryCoordinator.lastMaintenanceReport != nil)

        // Hover instantaneously ramps SpriteKit to 60 FPS responsive; exit steps cleanly back down to 15 FPS.
        h1.delegate.interactionController.handle(.hoverEntered)
        #expect(h1.delegate.renderer.currentPacingMode == .responsive)
        #expect(h1.delegate.renderer.currentPreferredFramesPerSecond == 60)
        h1.delegate.interactionController.handle(.hoverExited)
        #expect(h1.delegate.renderer.currentPacingMode == .lowPowerIdle)
        #expect(h1.delegate.renderer.currentPreferredFramesPerSecond == 15)

        // Mutate settings live and verify immediate controller synchronization + persistence.
        let origin = try #require(CodableWindowOrigin(point: CGPoint(x: 500, y: 300)))
        h1.settingsStore.update { settings in
            settings.windowOpacity = 0.65
            settings.characterScale = 1.25
            settings.windowLevel = .desktop
            settings.personalityPreset = .curious
            settings.adaptiveIdleFPS = false
            settings.isActivityMonitoringEnabled = false
            settings.allowsAutomaticMemoryProcessing = false
            settings.isAutonomousBehaviorEnabled = false
            settings.menuBarOnlyMode = true
            settings.savedWindowOrigin = origin
            settings.isDesktopPresenceVisible = false
        }

        #expect(h1.delegate.windowController.configuration.windowOpacity == 0.65)
        #expect(h1.delegate.windowController.configuration.characterScale == 1.25)
        #expect(h1.delegate.windowController.panel?.frame.size == CGSize(width: 300, height: 300))
        #expect(h1.delegate.windowController.configuration.windowLevel == .desktop)
        #expect(h1.delegate.behaviorController.personalityCoordinator.profile.preset == .curious)
        #expect(h1.delegate.activityMonitor.isMonitoring == false)
        #expect(h1.delegate.memoryCoordinator.allowsAutomaticCandidateProcessing == false)
        #expect(h1.delegate.behaviorController.isAutonomousEnabled == false)
        #expect(recordedPolicies.last == .accessory)
        #expect(h1.delegate.windowController.isVisible == false)

        // Clean termination cancels periodic maintenance timer and tears down tray/window.
        h1.delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification, object: app))
        #expect(h1.delegate.hasScheduledMaintenanceTimer == false)
        #expect(h1.delegate.statusBarController == nil)
        #expect(h1.mockStatusItem.didInvalidate == true)

        // Second launch with same UserDefaults suite honors persisted hidden visibility & settings.
        var secondPolicies: [NSApplication.ActivationPolicy] = []
        let h2 = try makeHarness(
            suiteName: suiteName,
            memoryStorageURL: h1.tempDir.appendingPathComponent("echo_memory.sqlite3"),
            activationPolicies: { secondPolicies.append($0) }
        )
        defer {
            h2.delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification, object: app))
            try? FileManager.default.removeItem(at: h2.tempDir)
        }

        h2.delegate.applicationWillFinishLaunching(Notification(name: NSApplication.willFinishLaunchingNotification, object: app))
        h2.delegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification, object: app))

        #expect(secondPolicies.last == .accessory)
        #expect(h2.delegate.windowController.isVisible == false)
        #expect(h2.delegate.renderer.isPaused == true)
        #expect(h2.delegate.contextMonitor.isMonitoring == false)
        #expect(h2.delegate.behaviorController.personalityCoordinator.profile.preset == .curious)
        #expect(h2.delegate.windowController.configuration.windowOpacity == 0.65)
        #expect(h2.delegate.windowController.configuration.characterScale == 1.25)
    }

    @Test("StatusBarController stays accessible in accessory mode, reflects pending review state, and drives lazy SettingsWindowController")
    func statusBarAndLazySettingsWindow() throws {
        var activatedCount = 0
        var quitCount = 0
        let h = try makeHarness(
            activatedWindows: { _ in activatedCount += 1 },
            onQuit: { quitCount += 1 }
        )
        defer {
            h.delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification, object: NSApplication.shared))
            try? FileManager.default.removeItem(at: h.tempDir)
            UserDefaults.standard.removePersistentDomain(forName: h.suiteName)
        }

        h.delegate.applicationWillFinishLaunching(Notification(name: NSApplication.willFinishLaunchingNotification, object: NSApplication.shared))
        h.delegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification, object: NSApplication.shared))

        let tray = try #require(h.delegate.statusBarController)
        #expect(h.mockStatusItem.isVisible == true)
        #expect(h.mockStatusItem.menu === tray.menu)
        #expect(h.delegate.settingsWindowController.isWindowOpen == false)

        // Seed conflict -> triggers pending review item badge in tray menu.
        _ = try h.delegate.memoryCoordinator.createExplicitMemory(category: .preference, content: "I prefer dark mode.")
        _ = try h.delegate.candidateEngine.processText("I prefer light mode.", dryRun: false)
        tray.refresh()

        let reviewItem = try #require(tray.menu.item(withTag: StatusBarController.MenuTag.openMemoryReview.rawValue))
        #expect(reviewItem.title.contains("1 Pending"))

        // Switch into menuBarOnlyMode (.accessory) and trigger Settings from tray.
        h.settingsStore.update { $0.menuBarOnlyMode = true }
        let menuBarToggle = try #require(tray.menu.item(withTag: StatusBarController.MenuTag.toggleMenuBarOnly.rawValue))
        #expect(menuBarToggle.state == .on)

        tray.menu.performActionForItem(at: tray.menu.index(of: reviewItem))
        #expect(h.delegate.settingsWindowController.isWindowOpen == true)
        #expect(activatedCount == 1)
        #expect(h.delegate.settingsWindowController.activeViewModel?.selectedTab == .memory)
        #expect(SettingsTab.allCases == [.presence, .behavior, .memory])

        // Close Settings window -> lazy instance releases cleanly.
        h.delegate.settingsWindowController.close()
        #expect(h.delegate.settingsWindowController.isWindowOpen == false)
        #expect(h.delegate.settingsWindowController.activeViewModel == nil)

        // Visibility toggle via tray hides/shows ECHO cleanly.
        let visItem = try #require(tray.menu.item(withTag: StatusBarController.MenuTag.toggleVisibility.rawValue))
        #expect(visItem.title == "Hide ECHO")
        tray.menu.performActionForItem(at: tray.menu.index(of: visItem))
        #expect(h.delegate.windowController.isVisible == false)
        #expect(visItem.title == "Show ECHO")

        // Quit menu item invokes clean quit handler.
        let quitItem = try #require(tray.menu.item(withTag: StatusBarController.MenuTag.quit.rawValue))
        tray.menu.performActionForItem(at: tray.menu.index(of: quitItem))
        #expect(quitCount == 1)
    }

    @Test("SettingsViewModel surfaces SQLite degraded fallback, resolves pending reviews safely, and reuses A12 export/import/clear")
    func memoryGovernanceUIAndDegradedFallback() throws {
        // 1. Point SQLite store URL to an existing non-directory file parent to force safe initialization failure -> ephemeral fallback.
        let blockerDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("echo-degraded-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: blockerDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: blockerDir) }
        let blockingFile = blockerDir.appendingPathComponent("not-a-directory")
        try Data("block".utf8).write(to: blockingFile)
        let badDBURL = blockingFile.appendingPathComponent("echo_memory.sqlite3")

        let degradedHarness = try makeHarness(memoryStorageURL: badDBURL)
        defer {
            degradedHarness.delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification, object: NSApplication.shared))
            try? FileManager.default.removeItem(at: degradedHarness.tempDir)
            UserDefaults.standard.removePersistentDomain(forName: degradedHarness.suiteName)
        }

        degradedHarness.delegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification, object: NSApplication.shared))
        if case .ephemeralFallback(let intended, let desc) = degradedHarness.delegate.memoryCoordinator.storeStatus {
            #expect(intended == badDBURL)
            #expect(!desc.isEmpty)
        } else {
            Issue.record("Expected ephemeralFallback when SQLite cannot open")
        }
        let degradedTray = try #require(degradedHarness.delegate.statusBarController)
        let healthMenuItem = try #require(degradedTray.menu.item(withTag: StatusBarController.MenuTag.storeHealthHeader.rawValue))
        #expect(healthMenuItem.isHidden == false)
        #expect(healthMenuItem.title.contains("Ephemeral"))

        // 2. Full healthy Memory tab flow: review queue, supersession confirmation, stale error, capacity diagnostics, and export/import/clear.
        let healthy = try makeHarness()
        defer {
            healthy.delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification, object: NSApplication.shared))
            try? FileManager.default.removeItem(at: healthy.tempDir)
            UserDefaults.standard.removePersistentDomain(forName: healthy.suiteName)
        }
        healthy.delegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification, object: NSApplication.shared))
        healthy.delegate.openSettings(tab: .memory)
        let vm = try #require(healthy.delegate.settingsWindowController.activeViewModel)

        let explicitDark = try healthy.delegate.memoryCoordinator.createExplicitMemory(category: .preference, content: "I prefer dark mode.")
        _ = try healthy.delegate.candidateEngine.processText("I prefer light mode.", dryRun: false)
        vm.refreshMemoryState()

        #expect(vm.pendingReviewItems.count == 1)
        let pending = vm.pendingReviewItems[0]

        // Unconfirmed supersession is rejected cleanly with diagnostic banner; item stays pending.
        #expect(vm.supersedeReviewItem(id: pending.id, explicitUserConfirmed: false) == false)
        #expect(vm.operationBanner?.isError == true)
        #expect(vm.pendingReviewItems.count == 1)

        // Confirmed supersession updates persisted store atomically and clears pending row.
        #expect(vm.supersedeReviewItem(id: pending.id, explicitUserConfirmed: true) == true)
        #expect(vm.pendingReviewItems.isEmpty)
        #expect(try healthy.delegate.memoryCoordinator.readMemory(id: explicitDark.id, recordAccess: false)?.status == .superseded)

        // Export -> Clear -> Import round-trip preserves memory and isolates SettingsStore cleanly.
        let exportURL = healthy.tempDir.appendingPathComponent("export.json")
        #expect(vm.writeExport(to: exportURL) == true)

        healthy.settingsStore.update { $0.windowOpacity = 0.80 }
        #expect(vm.clearAllMemoriesConfirmed() == true)
        #expect(vm.totalStoredMemoryCount == 0)
        #expect(healthy.settingsStore.settings.windowOpacity == 0.80) // Settings preserved cleanly on Clear Memories

        let importReport = try #require(vm.importMemories(from: exportURL, mergePolicy: .skipExisting))
        #expect(importReport.importedCount >= 2)
        #expect(vm.totalStoredMemoryCount >= 2)

        // Verify resetSettingsToDefaults() does not erase persisted memories.
        vm.resetSettingsToDefaults()
        #expect(healthy.settingsStore.settings == .default)
        #expect(try healthy.delegate.memoryCoordinator.listMemories(includeArchived: true).count >= 2)

        // Verify invalid import payload surfaces error banner safely without crashing.
        #expect(vm.importMemories(from: Data("not-json".utf8)) == nil)
        #expect(vm.operationBanner?.isError == true)

        // Verify approveAsNew, dismiss, and stale-target banner error handling via SettingsViewModel.
        _ = try healthy.delegate.candidateEngine.processText("I prefer light blue accents.", dryRun: false)
        let explicitRoutine = try healthy.delegate.memoryCoordinator.createExplicitMemory(category: .routine, content: "I usually walk at 6pm.")
        _ = try healthy.delegate.candidateEngine.processText("I usually walk at 7am.", dryRun: false)
        let pendingApprove = try MemoryReviewItem(
            proposedCategory: .fact,
            proposedContent: "Project targets macOS 15.",
            matchRelation: .nearDuplicateUncertainty,
            matchedRecordID: nil,
            similarity: 0.72,
            qualityScore: 0.85,
            classificationConfidence: 0.85,
            decisionKind: .deferred
        )
        let pendingDismiss = try MemoryReviewItem(
            proposedCategory: .fact,
            proposedContent: "Temporary dismissed note.",
            matchRelation: .nearDuplicateUncertainty,
            matchedRecordID: nil,
            similarity: 0.70,
            qualityScore: 0.65,
            classificationConfidence: 0.70,
            decisionKind: .deferred
        )
        let staleItem = try MemoryReviewItem(
            proposedCategory: .routine,
            proposedContent: "I usually walk at 9pm.",
            matchRelation: .potentialSupersession,
            matchedRecordID: explicitRoutine.id,
            similarity: 0.80,
            qualityScore: 0.80,
            classificationConfidence: 0.80,
            decisionKind: .conflictReview
        )
        _ = try healthy.delegate.memoryCoordinator.enqueueReviewCandidate(pendingApprove)
        _ = try healthy.delegate.memoryCoordinator.enqueueReviewCandidate(pendingDismiss)
        _ = try healthy.delegate.memoryCoordinator.enqueueReviewCandidate(staleItem)
        _ = try healthy.delegate.memoryCoordinator.deleteMemory(id: explicitRoutine.id)

        vm.refreshMemoryState()
        #expect(vm.approveReviewItem(id: pendingApprove.id) == true)
        #expect(vm.dismissReviewItem(id: pendingDismiss.id) == true)
        #expect(vm.supersedeReviewItem(id: staleItem.id, explicitUserConfirmed: true) == false)
        #expect(vm.operationBanner?.isError == true)
        #expect(vm.operationBanner?.message.contains("stale") == true)
    }

    @Test("Stage 2D regression: debounced demotion settling guard, drag/tap/adaptive toggles, and timer cleanup")
    func debouncedRenderPacingAndResponsiveTransitions() async throws {
        let suiteName = "com.echo.stage2d.pacing.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let settingsStore = SettingsStore(userDefaults: defaults)
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("echo-stage2d-pacing-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: tempDir)
            UserDefaults.standard.removePersistentDomain(forName: suiteName)
        }

        let screen = ScreenDescriptor(
            id: "stage2d-primary",
            frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
            visibleFrame: CGRect(x: 0, y: 40, width: 1440, height: 830),
            isPrimary: true
        )
        let windowController = DesktopWindowController(screenProvider: { [screen] })
        let renderer = DesktopRenderer()
        let movementController = EchoMovementController(windowController: windowController, screenProvider: { [screen] })
        let interactionController = EchoInteractionController(windowController: windowController, movementController: movementController)
        let behaviorController = EchoBehaviorController(
            windowController: windowController,
            movementController: movementController,
            interactionController: interactionController,
            screenProvider: { [screen] }
        )
        let contextMonitor = EchoContextMonitor(
            configuration: ContextConfiguration(isMonitoringEnabled: false),
            workspaceNotificationCenter: NotificationCenter()
        )
        let activityMonitor = EchoActivityMonitor(
            configuration: ActivityConfiguration(isActivityMonitoringEnabled: true),
            inactivityProvider: { 5.0 },
            typingAgeProvider: { 5.0 },
            workspaceNotificationCenter: NotificationCenter()
        )
        let delegate = AppDelegate(
            windowController: windowController,
            renderer: renderer,
            movementController: movementController,
            interactionController: interactionController,
            behaviorController: behaviorController,
            contextMonitor: contextMonitor,
            activityMonitor: activityMonitor,
            settingsStore: settingsStore,
            statusItemProviderFactory: { MockStatusItemProvider() },
            settingsActivationHandler: { _ in },
            opensChatPopoverOnTap: false,
            activationPolicyApplier: { _ in },
            quitHandler: {},
            renderDemotionDelay: 0.08,
            memoryStorageURL: tempDir.appendingPathComponent("mem.sqlite3"),
            startsSidecarOnLaunch: false
        )

        delegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification, object: NSApplication.shared))
        #expect(renderer.currentPacingMode == .lowPowerIdle)
        #expect(renderer.currentPreferredFramesPerSecond == 15)

        // Hover promotes immediately; exit arms settling guard without immediate drop; quick re-hover cancels guard cleanly.
        interactionController.handle(.hoverEntered)
        #expect(renderer.currentPacingMode == .responsive)
        #expect(renderer.currentPreferredFramesPerSecond == 60)

        interactionController.handle(.hoverExited)
        #expect(delegate.hasScheduledRenderDemotionTimer == true)
        #expect(renderer.currentPacingMode == .responsive)

        interactionController.handle(.hoverEntered)
        #expect(delegate.hasScheduledRenderDemotionTimer == false)
        #expect(renderer.currentPacingMode == .responsive)

        // Allow settling guard to fire -> demotes cleanly to 15 FPS.
        interactionController.handle(.hoverExited)
        #expect(delegate.hasScheduledRenderDemotionTimer == true)
        let settleDeadline = Date().addingTimeInterval(3.0)
        while delegate.hasScheduledRenderDemotionTimer && Date() < settleDeadline {
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(delegate.hasScheduledRenderDemotionTimer == false)
        #expect(renderer.currentPacingMode == .lowPowerIdle)
        #expect(renderer.currentPreferredFramesPerSecond == 15)

        // Dragging promotes to 60 FPS and persists saved origin on end; settling returns to 15 FPS.
        interactionController.handle(.mouseDown(globalPoint: CGPoint(x: 400, y: 200)))
        interactionController.handle(.dragMoved(globalPoint: CGPoint(x: 450, y: 240), delta: CGSize(width: 50, height: 40)))
        #expect(renderer.currentPacingMode == .responsive)
        interactionController.handle(.mouseUp(globalPoint: CGPoint(x: 450, y: 240), wasDragged: true))
        #expect(settingsStore.settings.savedWindowOrigin != nil)
        let dragSettleDeadline = Date().addingTimeInterval(3.0)
        while renderer.currentPacingMode != .lowPowerIdle && Date() < dragSettleDeadline {
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(renderer.currentPacingMode == .lowPowerIdle)

        // Tap promotes to 60 FPS and demotes cleanly once tap animation returns to .idle and notifies completion.
        interactionController.handle(.mouseDown(globalPoint: CGPoint(x: 450, y: 240)))
        interactionController.handle(.mouseUp(globalPoint: CGPoint(x: 450, y: 240), wasDragged: false))
        #expect(renderer.currentPacingMode == .responsive)
        renderer.scene?.animationCoordinator.stop(immediate: true)
        renderer.scene?.animationCoordinator.startIdle()
        renderer.scene?.animationCoordinator.onTapReactionCompleted?()
        let tapSettleDeadline = Date().addingTimeInterval(3.0)
        while renderer.currentPacingMode != .lowPowerIdle && Date() < tapSettleDeadline {
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(renderer.currentPacingMode == .lowPowerIdle)
        #expect(renderer.currentPreferredFramesPerSecond == 15)

        // Adaptive disabled holds 60 FPS; re-enabling restores 15 FPS idle; sleep pauses rendering.
        settingsStore.update { $0.adaptiveIdleFPS = false }
        #expect(renderer.currentPacingMode == .responsive)
        #expect(renderer.currentPreferredFramesPerSecond == 60)
        settingsStore.update { $0.adaptiveIdleFPS = true }
        let adaptiveSettleDeadline = Date().addingTimeInterval(3.0)
        while renderer.currentPacingMode != .lowPowerIdle && Date() < adaptiveSettleDeadline {
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(renderer.currentPacingMode == .lowPowerIdle)

        _ = activityMonitor.updateSystemLifecycleState(isSleeping: true)
        #expect(renderer.currentPacingMode == .paused)
        #expect(renderer.isPaused == true)
        _ = activityMonitor.updateSystemLifecycleState(isSleeping: false)
        #expect(renderer.isPaused == false)

        // Pending demotion timer cancels cleanly on termination.
        interactionController.handle(.hoverEntered)
        interactionController.handle(.hoverExited)
        #expect(delegate.hasScheduledRenderDemotionTimer == true)
        delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification, object: NSApplication.shared))
        #expect(delegate.hasScheduledRenderDemotionTimer == false)
    }

    @Test("Stage B5.3A integration: AppDelegate forwards behavior posture & greeting directives and reconciles coordinator acceptance/completion")
    func appDelegateBehaviorPostureGreetingAndPacingIntegration() async throws {
        let harness = try makeHarness()
        defer {
            try? FileManager.default.removeItem(at: harness.tempDir)
            UserDefaults.standard.removePersistentDomain(forName: harness.suiteName)
        }
        let delegate = harness.delegate
        let behavior = delegate.behaviorController
        let renderer = delegate.renderer

        delegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification, object: NSApplication.shared))
        let coordinator = try #require(renderer.scene?.animationCoordinator)

        // 1. Behavior posture request routes cleanly into coordinator and updates render pacing.
        #expect(behavior.requestPosture(.sitting) == true)
        #expect(behavior.activePostureIntent == .sitting)
        #expect(coordinator.posture == .sitting)
        #expect(coordinator.state == .transitioning(to: .postureSit))
        #expect(renderer.currentPacingMode == .responsive)

        // 2. Explicit greeting routes through AppDelegate, runs expressiveGreet, and completion callback reconciles behavior + pacing.
        #expect(behavior.requestGreeting(reason: .explicitRequest) == true)
        #expect(behavior.isGreetingActive == true)
        #expect(coordinator.state == .animating(.expressiveGreet))
        #expect(renderer.currentPacingMode == .responsive)

        coordinator.stop(immediate: true)
        coordinator.startIdle()
        coordinator.onGreetCompleted?()
        #expect(behavior.isGreetingActive == false)
        let settleDeadline = Date().addingTimeInterval(1.5)
        while delegate.hasScheduledRenderDemotionTimer && Date() < settleDeadline {
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(renderer.currentPacingMode == .lowPowerIdle)

        // 3. Coordinator rejection while non-interruptible talk is active reconciles behavior intent back cleanly.
        #expect(coordinator.startTalking(intensity: 0.6) == true)
        behavior.handleGreetCompleted()
        #expect(behavior.requestGreeting(reason: .explicitRequest) == false)
        #expect(behavior.isGreetingActive == false)
        #expect(coordinator.state == .animating(.expressiveTalk))

        delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification, object: NSApplication.shared))
    }

    @Test("Stage B5.3B integration: AppDelegate routes listening, thinking, talking sessions and restores low-power pacing on session end")
    func appDelegateBehaviorExpressiveSessionsAndPacingIntegration() async throws {
        let harness = try makeHarness()
        defer {
            try? FileManager.default.removeItem(at: harness.tempDir)
            UserDefaults.standard.removePersistentDomain(forName: harness.suiteName)
        }
        let delegate = harness.delegate
        let behavior = delegate.behaviorController
        let renderer = delegate.renderer

        delegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification, object: NSApplication.shared))
        let coordinator = try #require(renderer.scene?.animationCoordinator)

        #expect(behavior.beginListening() == true)
        #expect(behavior.activeExpressionSession == .listening)
        #expect(coordinator.state == .transitioning(to: .expressiveListen))
        #expect(renderer.currentPacingMode == .responsive)

        #expect(behavior.beginThinking() == true)
        #expect(behavior.activeExpressionSession == .thinking)
        #expect(coordinator.state == .transitioning(to: .expressiveThink))
        #expect(renderer.currentPacingMode == .responsive)

        #expect(behavior.startTalking(intensity: 0.85) == true)
        #expect(behavior.activeExpressionSession == .talking)
        #expect(coordinator.state == .animating(.expressiveTalk))
        #expect(renderer.currentPacingMode == .responsive)

        #expect(behavior.updateTalkingIntensity(0.25) == true)
        #expect(coordinator.currentTalkIntensity == 0.25)
        #expect(renderer.currentPacingMode == .responsive)

        #expect(behavior.stopTalking(immediate: true) == true)
        #expect(behavior.activeExpressionSession == .none)
        #expect(coordinator.state == .idle)

        let settleDeadline = Date().addingTimeInterval(1.5)
        while delegate.hasScheduledRenderDemotionTimer && Date() < settleDeadline {
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(renderer.currentPacingMode == .lowPowerIdle)

        delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification, object: NSApplication.shared))
    }

    @Test("Stage B5.4 integration: StatusBarController Preview Animation submenu and Settings Behavior tab drive all expressive states and obey hidden/paused gates")
    func statusBarAndSettingsAnimationPreviewIntegration() async throws {
        let h = try makeHarness()
        defer {
            h.delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification, object: NSApplication.shared))
            try? FileManager.default.removeItem(at: h.tempDir)
            UserDefaults.standard.removePersistentDomain(forName: h.suiteName)
        }
        let delegate = h.delegate
        delegate.applicationWillFinishLaunching(Notification(name: NSApplication.willFinishLaunchingNotification, object: NSApplication.shared))
        delegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification, object: NSApplication.shared))

        let tray = try #require(delegate.statusBarController)
        let coordinator = try #require(delegate.renderer.scene?.animationCoordinator)
        let previewRoot = try #require(tray.menu.item(withTag: StatusBarController.MenuTag.previewAnimationSubmenu.rawValue))
        let previewMenu = try #require(previewRoot.submenu)
        #expect(previewMenu.items.count == AnimationPreviewPreset.allCases.count)

        func performTrayPreview(_ preset: AnimationPreviewPreset) throws {
            let item = try #require(previewMenu.items.first { ($0.representedObject as? String) == preset.rawValue })
            #expect(item.isEnabled == true)
            previewMenu.performActionForItem(at: previewMenu.index(of: item))
        }

        // 1. Trigger Sit, Sleep, Greet, Listen, Think, and Talk from the tray Preview submenu.
        try performTrayPreview(.sit)
        #expect(coordinator.posture == .sitting)
        #expect(delegate.currentAnimationPreviewState().posture == .sitting)

        try performTrayPreview(.greet)
        #expect(delegate.behaviorController.isGreetingActive == true)
        #expect(coordinator.state == .animating(.expressiveGreet))

        try performTrayPreview(.talkCalm)
        #expect(coordinator.state == .animating(.expressiveTalk))
        #expect(coordinator.currentTalkIntensity == 0.35)

        // 2. Open Settings -> Behavior tab and exercise live talk intensity + preset transitions.
        delegate.openSettings(tab: .behavior)
        let vm = try #require(delegate.settingsWindowController.activeViewModel)
        #expect(vm.selectedTab == .behavior)
        #expect(vm.previewState.session == .talking)
        #expect(vm.previewState.displayTitle == "Talking")

        #expect(vm.updatePreviewTalkIntensity(0.75) == true)
        #expect(coordinator.currentTalkIntensity == 0.75)

        #expect(vm.triggerAnimationPreview(.think) == true)
        #expect(vm.previewState.session == .thinking)
        #expect(coordinator.state == .transitioning(to: .expressiveThink))

        #expect(vm.triggerAnimationPreview(.idle) == true)
        #expect(vm.previewState.displayTitle == "Idle (Neutral)")
        #expect(delegate.behaviorController.activeExpressionSession == .none)
        #expect(delegate.behaviorController.activePostureIntent == .neutral)

        // 3. Hiding ECHO disables tray preview items and blocks Settings preview triggers cleanly.
        delegate.toggleDesktopVisibility()
        tray.refresh()
        #expect(delegate.windowController.isVisible == false)
        for item in previewMenu.items {
            #expect(item.isEnabled == false)
        }
        #expect(vm.previewState.isPreviewAvailable == false)
        #expect(vm.triggerAnimationPreview(.listen) == false)
        #expect(vm.updatePreviewTalkIntensity(0.9) == false)
    }

    @Test("Stage D4 integration: AppDelegate loads external behaviour config, opens full-data BehaviourInspector from tray, drives controls, and stops refresh on close")
    func externalBehaviourConfigAndLazyInspectorLifecycle() throws {
        let suiteName = "com.echo.staged4.inspector.\(UUID().uuidString)"
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("echo-d4-app-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer {
            UserDefaults.standard.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }

        let configURL = tempDir.appendingPathComponent("default_behaviour.json")
        let customConfigJSON = """
        {
          "schemaVersion": 1,
          "decisionCadenceHz": 4.0,
          "safetyGate": { "typingSuppressionWindow": 5.0, "suppressesCursorReactionWhileTyping": true },
          "hysteresis": { "switchThreshold": 0.25, "interruptionResumeMaxAge": 30.0, "maxStackDepth": 3 }
        }
        """
        try Data(customConfigJSON.utf8).write(to: configURL)

        let screen = ScreenDescriptor(
            id: "primary",
            frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
            visibleFrame: CGRect(x: 0, y: 25, width: 1440, height: 850),
            isPrimary: true
        )
        let dbURL = tempDir.appendingPathComponent("echo_memory.sqlite3")
        let defaults = UserDefaults(suiteName: suiteName)!
        let settingsStore = SettingsStore(userDefaults: defaults)
        let windowController = DesktopWindowController(screenProvider: { [screen] })
        let renderer = DesktopRenderer(configuration: RenderingConfiguration(preferredFramesPerSecond: 60, idlePreferredFramesPerSecond: 15, adaptiveIdlePacingEnabled: true))
        let movementController = EchoMovementController(windowController: windowController, screenProvider: { [screen] })
        let interactionController = EchoInteractionController(windowController: windowController, movementController: movementController)
        let contextMonitor = EchoContextMonitor(
            configuration: ContextConfiguration(isMonitoringEnabled: true, usesEventDrivenMonitoring: true),
            snapshotProvider: {
                ForegroundApplicationSnapshot(applicationName: "Xcode", bundleIdentifier: "com.apple.dt.Xcode", isFullscreen: false)
            },
            workspaceNotificationCenter: NotificationCenter()
        )
        let activityMonitor = EchoActivityMonitor(
            configuration: ActivityConfiguration(idleThreshold: 60, awayThreshold: 300, monitoringInterval: 5),
            inactivityProvider: { 12.0 },
            workspaceNotificationCenter: NotificationCenter()
        )
        let mockStatus = MockStatusItemProvider()

        let delegate = AppDelegate(
            windowController: windowController,
            renderer: renderer,
            movementController: movementController,
            interactionController: interactionController,
            contextMonitor: contextMonitor,
            activityMonitor: activityMonitor,
            settingsStore: settingsStore,
            statusItemProviderFactory: { mockStatus },
            settingsActivationHandler: { _ in },
            activationPolicyApplier: { _ in },
            quitHandler: {},
            renderDemotionDelay: 0,
            memoryStorageURL: dbURL,
            behaviourConfigURL: configURL,
            startsSidecarOnLaunch: false
        )
        defer { delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification, object: NSApplication.shared)) }

        delegate.applicationWillFinishLaunching(Notification(name: NSApplication.willFinishLaunchingNotification, object: NSApplication.shared))
        delegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification, object: NSApplication.shared))

        // 1. Verify external JSON config loaded into AppDelegate -> EchoBehaviorController cleanly.
        #expect(delegate.behaviorController.configLoadResult.wasFallback == false)
        #expect(delegate.behaviorController.effectiveDecisionCadenceHz == 4.0)
        #expect(delegate.behaviorController.safetyGateConfiguration.typingSuppressionWindow == 5.0)
        #expect(delegate.behaviourInspectorWindowController.isWindowOpen == false)
        #expect(delegate.behaviourInspectorWindowController.hasActiveRefreshTimer == false)

        // 2. Open Behaviour Inspector via tray menu item & inspect live full-data snapshot.
        let tray = try #require(delegate.statusBarController)
        let inspectorMenuItem = try #require(tray.menu.item(withTag: StatusBarController.MenuTag.openBehaviourInspector.rawValue))
        tray.menu.performActionForItem(at: tray.menu.index(of: inspectorMenuItem))

        #expect(delegate.behaviourInspectorWindowController.isWindowOpen == true)
        #expect(delegate.behaviourInspectorWindowController.hasActiveRefreshTimer == true)

        let inspectorVM = try #require(delegate.behaviourInspectorWindowController.activeViewModel)
        #expect(inspectorVM.snapshot.renderPacingMode == .lowPowerIdle)
        #expect(inspectorVM.snapshot.preferredFPS == 15)

        inspectorVM.evaluateStepNow()

        #expect(inspectorVM.snapshot.desktopContext.foregroundApplicationName == "Xcode")
        #expect(inspectorVM.snapshot.desktopContext.contextCategory == .development)
        #expect(inspectorVM.snapshot.renderPacingMode == delegate.renderer.currentPacingMode)
        #expect(inspectorVM.snapshot.preferredFPS == delegate.renderer.currentPreferredFramesPerSecond)
        #expect(inspectorVM.snapshot.utilityBreakdown != nil)
        #expect(inspectorVM.snapshot.configLoadResult.sourceDescription == configURL.path)

        // 3. Drive Quiet Mode and Config Reload directly through BehaviourInspectorViewModel.
        inspectorVM.setQuietModeEnabled(true)
        #expect(delegate.behaviorController.isQuietModeEnabled == true)
        #expect(inspectorVM.snapshot.currentDirective.behaviourID == .workFocus)
        #expect(inspectorVM.snapshot.safetyDecision.blockReasons.contains(.quietMode))
        inspectorVM.setQuietModeEnabled(false)

        try Data("invalid json".utf8).write(to: configURL)
        let fallbackLoad = inspectorVM.reloadConfig()
        #expect(fallbackLoad.wasFallback == true)
        #expect(inspectorVM.snapshot.configLoadResult.wasFallback == true)

        // 4. Closing Behaviour Inspector releases window, VM, and refresh timer cleanly.
        delegate.behaviourInspectorWindowController.close()
        #expect(delegate.behaviourInspectorWindowController.isWindowOpen == false)
        #expect(delegate.behaviourInspectorWindowController.hasActiveRefreshTimer == false)
        #expect(delegate.behaviourInspectorWindowController.activeViewModel == nil)
    }

    @Test("Milestone F3 — AppDelegate launches SidecarSupervisor asynchronously and stops it synchronously without orphans")
    @MainActor
    func appDelegateLaunchesAndStopsSidecarCleanly() async throws {
        let shortId = String(UUID().uuidString.prefix(8)).lowercased()
        let dataDir = URL(fileURLWithPath: "/tmp/eaf3_\(shortId)", isDirectory: true)
        let socketURL = dataDir.appendingPathComponent("echo.sock", isDirectory: false)
        try FileManager.default.createDirectory(at: dataDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dataDir) }

        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let backendDir = repoRoot.appendingPathComponent("backend", isDirectory: true)
        let pythonURL = backendDir.appendingPathComponent(".venv/bin/python", isDirectory: false)
        #expect(FileManager.default.isExecutableFile(atPath: pythonURL.path) == true)

        let defaultsSuite = "com.echo.f3.lifecycle.\(UUID().uuidString)"
        let isolatedDefaults = try #require(UserDefaults(suiteName: defaultsSuite))
        defer { UserDefaults.standard.removePersistentDomain(forName: defaultsSuite) }

        let screen = ScreenDescriptor(
            id: "f3-primary",
            frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
            visibleFrame: CGRect(x: 0, y: 40, width: 1440, height: 830),
            isPrimary: true
        )
        let windowController = DesktopWindowController(screenProvider: { [screen] })
        let renderer = DesktopRenderer()
        let movementController = EchoMovementController(windowController: windowController, screenProvider: { [screen] })
        let interactionController = EchoInteractionController(windowController: windowController, movementController: movementController)
        let contextMonitor = EchoContextMonitor(
            configuration: ContextConfiguration(isMonitoringEnabled: false),
            snapshotProvider: {
                ForegroundApplicationSnapshot(
                    applicationName: "Finder",
                    bundleIdentifier: "com.apple.finder",
                    isFullscreen: false
                )
            },
            workspaceNotificationCenter: NotificationCenter()
        )
        let activityMonitor = EchoActivityMonitor(
            configuration: ActivityConfiguration(idleThreshold: 60, awayThreshold: 300, monitoringInterval: 60),
            inactivityProvider: { 0 },
            workspaceNotificationCenter: NotificationCenter()
        )
        let sidecarConfig = SidecarConfiguration(
            pythonExecutableURL: pythonURL,
            backendDirectoryURL: backendDir,
            dataDirectoryURL: dataDir,
            socketPathURL: socketURL,
            startupTimeout: 10.0
        )

        let delegate = AppDelegate(
            windowController: windowController,
            renderer: renderer,
            movementController: movementController,
            interactionController: interactionController,
            contextMonitor: contextMonitor,
            activityMonitor: activityMonitor,
            settingsStore: SettingsStore(userDefaults: isolatedDefaults),
            statusItemProviderFactory: { MockStatusItemProvider() },
            settingsActivationHandler: { _ in },
            activationPolicyApplier: { _ in },
            quitHandler: {},
            renderDemotionDelay: 0,
            memoryStorageURL: dataDir.appendingPathComponent("memory.sqlite3"),
            sidecarConfiguration: sidecarConfig,
            startsSidecarOnLaunch: true
        )

        let app = NSApplication.shared
        delegate.applicationWillFinishLaunching(Notification(name: NSApplication.willFinishLaunchingNotification, object: app))
        delegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification, object: app))

        let deadline = Date().addingTimeInterval(10.0)
        while delegate.sidecarSupervisor.state != .running && Date() < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }

        #expect(delegate.sidecarSupervisor.state == .running)
        let spawnedPID = try #require(delegate.sidecarSupervisor.childPID)
        #expect(delegate.sidecarSupervisor.lastHealth?.status == "ok")
        #expect(delegate.sidecarSupervisor.lastHealth?.pid == Int(spawnedPID))

        delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification, object: app))

        #expect(delegate.sidecarSupervisor.state == .stopped)
        #expect(delegate.sidecarSupervisor.connectionState == .offline)
        #expect(delegate.sidecarSupervisor.childPID == nil)
        #expect(FileManager.default.fileExists(atPath: socketURL.path) == false)
        #expect(kill(spawnedPID, 0) != 0)
    }

    @Test("Milestone F4 — EchoBehaviour and tray/inspector stay responsive during sidecar SIGKILL and recover automatically")
    @MainActor
    func degradedModeKeepsBehaviourSmoothAndRecoversAfterCrash() async throws {
        let shortId = String(UUID().uuidString.prefix(8)).lowercased()
        let dataDir = URL(fileURLWithPath: "/tmp/eaf4_\(shortId)", isDirectory: true)
        let socketURL = dataDir.appendingPathComponent("echo.sock", isDirectory: false)
        try FileManager.default.createDirectory(at: dataDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dataDir) }

        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let backendDir = repoRoot.appendingPathComponent("backend", isDirectory: true)
        let pythonURL = backendDir.appendingPathComponent(".venv/bin/python", isDirectory: false)

        let defaultsSuite = "com.echo.f4.resilience.\(UUID().uuidString)"
        let isolatedDefaults = try #require(UserDefaults(suiteName: defaultsSuite))
        defer { UserDefaults.standard.removePersistentDomain(forName: defaultsSuite) }

        let screen = ScreenDescriptor(
            id: "f4-primary",
            frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
            visibleFrame: CGRect(x: 0, y: 40, width: 1440, height: 830),
            isPrimary: true
        )
        let windowController = DesktopWindowController(screenProvider: { [screen] })
        let renderer = DesktopRenderer()
        let movementController = EchoMovementController(windowController: windowController, screenProvider: { [screen] })
        let interactionController = EchoInteractionController(windowController: windowController, movementController: movementController)
        let contextMonitor = EchoContextMonitor(
            configuration: ContextConfiguration(isMonitoringEnabled: false),
            snapshotProvider: {
                ForegroundApplicationSnapshot(applicationName: "Xcode", bundleIdentifier: "com.apple.dt.Xcode", isFullscreen: false)
            },
            workspaceNotificationCenter: NotificationCenter()
        )
        let activityMonitor = EchoActivityMonitor(
            configuration: ActivityConfiguration(idleThreshold: 60, awayThreshold: 300, monitoringInterval: 60),
            inactivityProvider: { 10.0 },
            typingAgeProvider: { 10.0 },
            workspaceNotificationCenter: NotificationCenter()
        )
        let sidecarConfig = SidecarConfiguration(
            pythonExecutableURL: pythonURL,
            backendDirectoryURL: backendDir,
            dataDirectoryURL: dataDir,
            socketPathURL: socketURL,
            startupTimeout: 10.0,
            healthPollInterval: 0.04,
            autoRestartEnabled: true,
            maxRestartAttempts: 3,
            initialRestartDelay: 0.08,
            backoffMultiplier: 2.0,
            maxRestartDelay: 1.0
        )

        let delegate = AppDelegate(
            windowController: windowController,
            renderer: renderer,
            movementController: movementController,
            interactionController: interactionController,
            contextMonitor: contextMonitor,
            activityMonitor: activityMonitor,
            settingsStore: SettingsStore(userDefaults: isolatedDefaults),
            statusItemProviderFactory: { MockStatusItemProvider() },
            settingsActivationHandler: { _ in },
            activationPolicyApplier: { _ in },
            quitHandler: {},
            renderDemotionDelay: 0,
            memoryStorageURL: dataDir.appendingPathComponent("memory.sqlite3"),
            sidecarConfiguration: sidecarConfig,
            startsSidecarOnLaunch: true
        )

        let app = NSApplication.shared
        delegate.applicationWillFinishLaunching(Notification(name: NSApplication.willFinishLaunchingNotification, object: app))
        delegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification, object: app))
        defer { delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification, object: app)) }

        let startupDeadline = Date().addingTimeInterval(10.0)
        while delegate.sidecarSupervisor.connectionState != .healthy && Date() < startupDeadline {
            try await Task.sleep(for: .milliseconds(40))
        }
        #expect(delegate.sidecarSupervisor.connectionState == .healthy)
        let initialPID = try #require(delegate.sidecarSupervisor.childPID)

        let tray = try #require(delegate.statusBarController)
        let backendHeader = try #require(tray.menu.item(withTag: StatusBarController.MenuTag.backendStatusHeader.rawValue))
        #expect(backendHeader.title == "AI Backend: Healthy")

        // Kill echo_core mid-run and confirm EchoBehaviour + Inspector keep operating without blocking.
        Darwin.kill(initialPID, SIGKILL)
        delegate.behaviorController.evaluateNextBehaviorStep()
        let duringCrashSnapshot = delegate.currentBehaviourInspectorSnapshot()
        #expect(duringCrashSnapshot.presenceMode != .paused)
        #expect(duringCrashSnapshot.safetyDecision.allowsAutonomousBehavior == true)

        var sawDegradedOrRecovered = false
        let recoveryDeadline = Date().addingTimeInterval(10.0)
        while Date() < recoveryDeadline {
            delegate.behaviorController.evaluateNextBehaviorStep()
            let conn = delegate.sidecarSupervisor.connectionState
            if conn == .degraded {
                sawDegradedOrRecovered = true
            }
            if conn == .healthy,
               let newPID = delegate.sidecarSupervisor.childPID,
               newPID != initialPID {
                sawDegradedOrRecovered = true
                break
            }
            try await Task.sleep(for: .milliseconds(40))
        }

        #expect(sawDegradedOrRecovered == true)
        #expect(delegate.sidecarSupervisor.connectionState == .healthy)
        let recoveredPID = try #require(delegate.sidecarSupervisor.childPID)
        #expect(recoveredPID != initialPID)
        tray.refresh()
        #expect(backendHeader.title == "AI Backend: Healthy")
        let recoveredInspector = delegate.currentBehaviourInspectorSnapshot()
        #expect(recoveredInspector.backendConnectionState == .healthy)
        #expect(recoveredInspector.backendTotalRestarts >= 1)

        delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification, object: app))
        #expect(delegate.sidecarSupervisor.connectionState == .offline)
        #expect(kill(recoveredPID, 0) != 0)
    }

    @Test("Milestone E4 — Live PyTorch NN scores inform UtilityScorer while Stage 1 SafetyGate blocks unsafe suggestions and falls back offline")
    @MainActor
    func e4LiveSidecarNNIntegrationAndAdversarialFallback() async throws {
        let shortId = String(UUID().uuidString.prefix(8)).lowercased()
        let dataDir = URL(fileURLWithPath: "/tmp/eae4_\(shortId)", isDirectory: true)
        let socketURL = dataDir.appendingPathComponent("echo.sock", isDirectory: false)
        try FileManager.default.createDirectory(at: dataDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dataDir) }

        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let backendDir = repoRoot.appendingPathComponent("backend", isDirectory: true)
        let pythonURL = backendDir.appendingPathComponent(".venv/bin/python", isDirectory: false)

        let defaultsSuite = "com.echo.e4.integration.\(UUID().uuidString)"
        let isolatedDefaults = try #require(UserDefaults(suiteName: defaultsSuite))
        defer { UserDefaults.standard.removePersistentDomain(forName: defaultsSuite) }

        let screen = ScreenDescriptor(
            id: "e4-primary",
            frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
            visibleFrame: CGRect(x: 0, y: 40, width: 1440, height: 830),
            isPrimary: true
        )
        final class MutableAgeBox: @unchecked Sendable {
            var seconds: TimeInterval? = 30.0
        }
        let ageBox = MutableAgeBox()
        let windowController = DesktopWindowController(screenProvider: { [screen] })
        let renderer = DesktopRenderer()
        let movementController = EchoMovementController(windowController: windowController, screenProvider: { [screen] })
        let interactionController = EchoInteractionController(windowController: windowController, movementController: movementController)
        let contextMonitor = EchoContextMonitor(
            configuration: ContextConfiguration(isMonitoringEnabled: false),
            snapshotProvider: {
                ForegroundApplicationSnapshot(applicationName: "Safari", bundleIdentifier: "com.apple.Safari", isFullscreen: false)
            },
            workspaceNotificationCenter: NotificationCenter()
        )
        let activityMonitor = EchoActivityMonitor(
            configuration: ActivityConfiguration(idleThreshold: 60, awayThreshold: 300, monitoringInterval: 60),
            inactivityProvider: { ageBox.seconds ?? 30.0 },
            typingAgeProvider: { ageBox.seconds },
            workspaceNotificationCenter: NotificationCenter()
        )
        let sidecarConfig = SidecarConfiguration(
            pythonExecutableURL: pythonURL,
            backendDirectoryURL: backendDir,
            dataDirectoryURL: dataDir,
            socketPathURL: socketURL,
            startupTimeout: 10.0,
            healthPollInterval: 0.04
        )

        let delegate = AppDelegate(
            windowController: windowController,
            renderer: renderer,
            movementController: movementController,
            interactionController: interactionController,
            contextMonitor: contextMonitor,
            activityMonitor: activityMonitor,
            settingsStore: SettingsStore(userDefaults: isolatedDefaults),
            statusItemProviderFactory: { MockStatusItemProvider() },
            settingsActivationHandler: { _ in },
            activationPolicyApplier: { _ in },
            quitHandler: {},
            renderDemotionDelay: 0,
            memoryStorageURL: dataDir.appendingPathComponent("memory.sqlite3"),
            sidecarConfiguration: sidecarConfig,
            startsSidecarOnLaunch: true
        )

        let app = NSApplication.shared
        delegate.applicationWillFinishLaunching(Notification(name: NSApplication.willFinishLaunchingNotification, object: app))
        delegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification, object: app))
        defer { delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification, object: app)) }

        let startupDeadline = Date().addingTimeInterval(10.0)
        while delegate.sidecarSupervisor.connectionState != .healthy && Date() < startupDeadline {
            try await Task.sleep(for: .milliseconds(40))
        }
        #expect(delegate.sidecarSupervisor.connectionState == .healthy)

        // 1. Evaluate step with live PyTorch NN active -> utilityBreakdown & inspector show live NN scores
        delegate.behaviorController.evaluateNextBehaviorStep()
        let breakdownLive = try #require(delegate.behaviorController.lastUtilityBreakdown)
        #expect(breakdownLive.advisoryNNScores != nil)

        let snapLive = delegate.currentBehaviourInspectorSnapshot()
        #expect(snapLive.nnTelemetry?.modelVersion == "v0.1.0")
        #expect(snapLive.nnTelemetry?.schemaVerified == true)
        #expect(snapLive.nnTelemetry?.topBehaviour != nil)

        // 2. Active typing overrides NN suggestions unconditionally via Stage 1 HardSafetyGate
        ageBox.seconds = 0.25
        activityMonitor.refreshActivityState()
        delegate.behaviorController.evaluateNextBehaviorStep()
        let snapTyping = delegate.currentBehaviourInspectorSnapshot()
        #expect(snapTyping.currentDirective.behaviourID == .workFocus)
        #expect(snapTyping.safetyDecision.blockReasons.contains(.activeTyping))

        // 3. Stopping sidecar falls back cleanly to pure rules (advisoryNNScores == nil)
        ageBox.seconds = 30.0
        activityMonitor.refreshActivityState()
        await delegate.sidecarSupervisor.stop()
        delegate.behaviorController.evaluateNextBehaviorStep()
        let breakdownOffline = try #require(delegate.behaviorController.lastUtilityBreakdown)
        #expect(breakdownOffline.advisoryNNScores == nil)
        #expect(delegate.currentBehaviourInspectorSnapshot().nnTelemetry?.statusDetail == "Offline fallback (rules only)")
    }

    @Test("G1 settings Keychain secret isolation, legacy JSON compatibility, and live UDS cognitive sync")
    @MainActor
    func cognitiveSettingsKeychainAndLiveSidecarSync() async throws {
        // Legacy A14 JSON payload without cognitive keys decodes with keyless local Ollama defaults cleanly
        let legacyJSON = #"{"isDesktopPresenceVisible":false,"personalityPreset":"calm"}"#
        let decodedLegacy = try JSONDecoder().decode(EchoSettings.self, from: Data(legacyJSON.utf8))
        #expect(decodedLegacy.isDesktopPresenceVisible == false)
        #expect(decodedLegacy.personalityPreset == .calm)
        #expect(decodedLegacy.llmProviderId == "ollama_local")
        #expect(decodedLegacy.llmDefaultTier == "fast")
        #expect(decodedLegacy.llmFastModel == "qwen2.5:7b")
        #expect(decodedLegacy.llmReasoningModel == "qwen2.5:14b")

        let suiteName = "com.echo.g1.cognitive.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { UserDefaults.standard.removePersistentDomain(forName: suiteName) }

        let tempDir = URL(fileURLWithPath: "/tmp/echo_g1_\(String(UUID().uuidString.prefix(8)).lowercased())", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let backendDir = repoRoot.appendingPathComponent("backend", isDirectory: true)
        let pythonURL = backendDir.appendingPathComponent(".venv/bin/python", isDirectory: false)
        let sidecarConfig = SidecarConfiguration(
            pythonExecutableURL: pythonURL,
            backendDirectoryURL: backendDir,
            dataDirectoryURL: tempDir,
            socketPathURL: tempDir.appendingPathComponent("run/echo.sock"),
            startupTimeout: 10.0,
            healthPollInterval: 0.05
        )

        let settingsStore = SettingsStore(userDefaults: defaults)
        let keychain = InMemoryKeychainStore()
        let screen = ScreenDescriptor(
            id: "g1-primary",
            frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
            visibleFrame: CGRect(x: 0, y: 40, width: 1440, height: 830),
            isPrimary: true
        )
        let windowController = DesktopWindowController(screenProvider: { [screen] })
        let delegate = AppDelegate(
            configuration: AppConfiguration(activationPolicy: .prohibited),
            windowController: windowController,
            renderer: DesktopRenderer(),
            behaviorController: EchoBehaviorController(
                windowController: windowController,
                movementController: EchoMovementController(windowController: windowController, screenProvider: { [screen] }),
                interactionController: EchoInteractionController(
                    windowController: windowController,
                    movementController: EchoMovementController(windowController: windowController, screenProvider: { [screen] })
                )
            ),
            settingsStore: settingsStore,
            keychainStore: keychain,
            statusItemProviderFactory: { MockStatusItemProvider() },
            settingsActivationHandler: { _ in },
            activationPolicyApplier: { _ in },
            quitHandler: {},
            renderDemotionDelay: 0,
            memoryStorageURL: tempDir.appendingPathComponent("memory.sqlite3"),
            sidecarConfiguration: sidecarConfig,
            startsSidecarOnLaunch: true
        )

        let app = NSApplication.shared
        delegate.applicationWillFinishLaunching(Notification(name: NSApplication.willFinishLaunchingNotification, object: app))
        delegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification, object: app))
        defer { delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification, object: app)) }

        let startupDeadline = Date().addingTimeInterval(10.0)
        while delegate.sidecarSupervisor.connectionState != .healthy && Date() < startupDeadline {
            try await Task.sleep(for: .milliseconds(40))
        }
        #expect(delegate.sidecarSupervisor.connectionState == .healthy)

        let viewModel = SettingsViewModel(
            initialTab: .behavior,
            settingsStore: settingsStore,
            memoryCoordinator: delegate.memoryCoordinator,
            keychainStore: keychain,
            onRepositionDefaultAction: {},
            onClearSavedOriginAction: {},
            onRunMaintenanceAction: { MemoryMaintenanceReport() },
            onReviewStateMutated: {},
            onCognitiveConfigChangedAction: { _, clearKey in
                delegate.syncCognitiveConfigToSidecar(clearKey: clearKey)
            }
        )

        // Confirm clean-launch default syncs keyless Local Ollama cleanly as ready (no API key needed)
        var initialLocalHealth: BridgeCognitiveHealthResponse?
        let localDeadline = Date().addingTimeInterval(4.0)
        while Date() < localDeadline {
            if let current = try? await delegate.sidecarSupervisor.udsClient.cognitiveHealth(),
               current.provider == "ollama_local" && current.status == "ready" {
                initialLocalHealth = current
                break
            }
            try await Task.sleep(for: .milliseconds(40))
        }
        #expect(initialLocalHealth?.provider == "ollama_local")
        #expect(initialLocalHealth?.status == "ready")
        #expect(initialLocalHealth?.hasApiKey == false)

        // Switching to a cloud provider stores its API key strictly inside Keychain (never UserDefaults)
        viewModel.selectLLMProvider(.openai)
        let testSecret = "sk-proj-EchoG1KeychainIsolation998877"
        viewModel.selectLLMDefaultTier(.reasoning)
        viewModel.apiKeyDraft = testSecret
        #expect(viewModel.saveAPIKeyDraft() == true)
        #expect(viewModel.apiKeyDraft.isEmpty)
        #expect(viewModel.maskedAPIKeySummary == "••••••••8877")
        #expect((try? keychain.readAPIKey(for: .openai)) == testSecret)

        // Confirm UserDefaults serialized settings contains ZERO secrets
        let storedDomain = defaults.persistentDomain(forName: suiteName) ?? [:]
        let serializedDescription = String(describing: storedDomain)
        #expect(!serializedDescription.contains(testSecret))

        // Confirm sidecar received RAM-only secret & tier over UDS
        var remoteHealth: BridgeCognitiveHealthResponse?
        let syncDeadline = Date().addingTimeInterval(4.0)
        while Date() < syncDeadline {
            if let current = try? await delegate.sidecarSupervisor.udsClient.cognitiveHealth(),
               current.hasApiKey && current.defaultTier == "reasoning" {
                remoteHealth = current
                break
            }
            try await Task.sleep(for: .milliseconds(40))
        }
        #expect(remoteHealth?.status == "ready")
        #expect(remoteHealth?.hasApiKey == true)
        #expect(remoteHealth?.defaultTier == "reasoning")

        // Confirm removing key updates sidecar back to unconfigured
        #expect(viewModel.removeStoredAPIKey() == true)
        #expect(viewModel.maskedAPIKeySummary == nil)

        var clearedHealth: BridgeCognitiveHealthResponse?
        let clearDeadline = Date().addingTimeInterval(4.0)
        while Date() < clearDeadline {
            if let current = try? await delegate.sidecarSupervisor.udsClient.cognitiveHealth(),
               !current.hasApiKey {
                clearedHealth = current
                break
            }
            try await Task.sleep(for: .milliseconds(40))
        }
        #expect(clearedHealth?.status == "unconfigured")
        #expect(clearedHealth?.hasApiKey == false)
    }

    @Test("ChatPopoverViewModel streams SSE tokens, redacts errors, and drives listen/think/talk/idle phases (G4)")
    @MainActor
    func chatPopoverViewModelStreamsCancelsAndSyncsPhases() async {
        final class CancelBox: @unchecked Sendable {
            private let lock = NSLock()
            private var ids: [String] = []
            func append(_ id: String) { lock.lock(); ids.append(id); lock.unlock() }
            var snapshot: [String] { lock.lock(); defer { lock.unlock() }; return ids }
        }
        var recordedPhases: [ChatConversationPhase] = []
        let cancelBox = CancelBox()

        let vm = ChatPopoverViewModel(
            streamHandler: { request in
                AsyncThrowingStream { continuation in
                    continuation.yield(.metadata(BridgeCognitiveMetadataEvent(
                        requestId: request.requestId ?? "req-1",
                        provider: "openai",
                        model: "gpt-4o-mini",
                        tier: "fast",
                        estimatedPromptTokens: 12,
                        trimmedTurnCount: 0,
                        droppedContextCount: 0
                    )))
                    continuation.yield(.token(BridgeCognitiveTokenEvent(delta: "Hello ", index: 0)))
                    continuation.yield(.token(BridgeCognitiveTokenEvent(delta: "world!", index: 1)))
                    continuation.yield(.done(BridgeCognitiveDoneEvent(
                        requestId: request.requestId ?? "req-1",
                        provider: "openai",
                        model: "gpt-4o-mini",
                        finishReason: "stop",
                        emittedChunks: 2,
                        usage: nil
                    )))
                    continuation.finish()
                }
            },
            cancelHandler: { requestId in
                cancelBox.append(requestId)
                return BridgeCognitiveCancelResponse(accepted: true, requestId: requestId, status: "cancelled")
            },
            onPhaseChanged: { phase, _ in
                recordedPhases.append(phase)
            }
        )

        vm.openPopover()
        #expect(vm.phase == .listening)
        vm.draftInput = "Hi ECHO"
        let task = vm.submitMessage()
        #expect(vm.phase == .thinking)
        await task?.value

        #expect(vm.phase == .listening)
        #expect(vm.turns.count == 2)
        #expect(vm.turns[0].role == .user)
        #expect(vm.turns[0].content == "Hi ECHO")
        #expect(vm.turns[1].role == .assistant)
        #expect(vm.turns[1].content == "Hello world!")
        #expect(recordedPhases == [.listening, .thinking, .talking, .talking, .listening])

        vm.dismissPopover()
        #expect(vm.phase == .idle)
        #expect(recordedPhases.last == .idle)

        // Cooperative cancellation mid-stream invokes backend cancel endpoint and clears cleanly.
        let cancellableVM = ChatPopoverViewModel(
            streamHandler: { _ in
                AsyncThrowingStream { continuation in
                    continuation.yield(.token(BridgeCognitiveTokenEvent(delta: "Partial ", index: 0)))
                    Task {
                        try? await Task.sleep(for: .seconds(5))
                        continuation.finish()
                    }
                }
            },
            cancelHandler: { requestId in
                cancelBox.append(requestId)
                return BridgeCognitiveCancelResponse(accepted: true, requestId: requestId, status: "cancelled")
            }
        )
        cancellableVM.openPopover()
        cancellableVM.draftInput = "Long answer"
        let streamTask = cancellableVM.submitMessage()
        let tokenDeadline = Date().addingTimeInterval(2.0)
        while cancellableVM.turns.last?.content != "Partial " && Date() < tokenDeadline {
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(cancellableVM.turns.last?.content == "Partial ")
        cancellableVM.cancelActiveTurn(returnToListening: true)
        await streamTask?.value
        let cancelDeadline = Date().addingTimeInterval(2.0)
        while cancelBox.snapshot.isEmpty && Date() < cancelDeadline {
            try? await Task.sleep(for: .milliseconds(10))
        }

        #expect(cancellableVM.phase == .listening)
        #expect(!cancelBox.snapshot.isEmpty)
        #expect(cancellableVM.turns.last?.isCancelled == true)

        // Error sanitizer strips secret-like tokens cleanly.
        let redacted = ChatPopoverViewModel.sanitizedErrorMessage("Auth failed with key sk-proj-SecretValue9999999")
        #expect(!redacted.contains("sk-proj-SecretValue9999999"))
        #expect(redacted.contains("[REDACTED]"))
    }

    @Test("ChatPopoverController lazily opens, clamps inside screen edges, and releases all monitors on close (G4)")
    @MainActor
    func chatPopoverControllerLazyLifecycleAndRepositioning() {
        var anchorFrame = CGRect(x: 1020, y: 1200, width: 240, height: 240)
        let primaryScreen = ScreenDescriptor(
            id: "primary",
            frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
            visibleFrame: CGRect(x: 0, y: 40, width: 1440, height: 835),
            isPrimary: true
        )
        var visibilityEvents: [Bool] = []

        let controller = ChatPopoverController(
            viewModelFactory: { initialTurns, onTurnsChanged in
                ChatPopoverViewModel(
                    initialTurns: initialTurns,
                    streamHandler: { _ in AsyncThrowingStream { $0.finish() } },
                    cancelHandler: { requestId in
                        BridgeCognitiveCancelResponse(accepted: true, requestId: requestId, status: "cancelled")
                    },
                    onTurnsChanged: onTurnsChanged
                )
            },
            anchorWindowProvider: { nil },
            anchorFrameProvider: { anchorFrame },
            screensProvider: { [primaryScreen] },
            activationHandler: { _ in },
            onVisibilityChanged: { visibilityEvents.append($0) },
            installLocalEventMonitors: false
        )

        #expect(controller.isPopoverOpen == false)
        #expect(controller.panel == nil)
        #expect(controller.hasActiveMonitors == false)

        controller.open()
        #expect(controller.isPopoverOpen == true)
        #expect(controller.panel != nil)
        #expect(controller.panel?.isFloatingPanel == true)
        #expect(controller.panel?.hidesOnDeactivate == false)
        #expect(controller.activeViewModel?.phase == .listening)
        if let frame = controller.panel?.frame {
            #expect(primaryScreen.visibleFrame.contains(frame))
        } else {
            Issue.record("Expected ChatPopoverController panel frame after open()")
        }

        // Moving ECHO near bottom-left edge repositions popover inside visibleFrame.
        anchorFrame = CGRect(x: 8, y: 50, width: 240, height: 240)
        controller.repositionIfOpen()
        if let repositioned = controller.panel?.frame {
            #expect(primaryScreen.visibleFrame.contains(repositioned))
        }

        controller.close()
        #expect(controller.isPopoverOpen == false)
        #expect(controller.panel == nil)
        #expect(controller.activeViewModel == nil)
        #expect(controller.hasActiveMonitors == false)
        #expect(visibilityEvents == [true, false])
    }

    @Test("AppDelegate wires tap toggle, status menu Ask ECHO item, and live listen -> think -> talk -> idle sync (G4)")
    @MainActor
    func appDelegateChatPopoverDrivesListenThinkTalkIdleAndStatusMenu() async {
        let suiteName = "echo_app_g4_delegate_\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settingsStore = SettingsStore(userDefaults: defaults)
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("echo_app_g4_\(UUID().uuidString)", isDirectory: true)
        let dbURL = tempDir.appendingPathComponent("memory.sqlite", isDirectory: false)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        var recordedBehaviorEvents: [BehaviorEvent] = []
        let mockStatusItem = MockStatusItemProvider()
        let delegate = AppDelegate(
            configuration: AppConfiguration(appName: "ECHO", activationPolicy: .prohibited),
            contextMonitor: EchoContextMonitor(configuration: ContextConfiguration(isMonitoringEnabled: false)),
            activityMonitor: EchoActivityMonitor(configuration: ActivityConfiguration(isActivityMonitoringEnabled: false)),
            settingsStore: settingsStore,
            keychainStore: InMemoryKeychainStore(),
            statusItemProviderFactory: { mockStatusItem },
            settingsActivationHandler: { _ in },
            chatPopoverActivationHandler: { _ in },
            chatStreamHandler: { request in
                AsyncThrowingStream { continuation in
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(25))
                        continuation.yield(.token(BridgeCognitiveTokenEvent(delta: "I am listening and replying.", index: 0)))
                        continuation.yield(.done(BridgeCognitiveDoneEvent(
                            requestId: request.requestId ?? "req-app",
                            provider: "openai",
                            model: "gpt-4o-mini",
                            finishReason: "stop",
                            emittedChunks: 1,
                            usage: nil
                        )))
                        continuation.finish()
                    }
                }
            },
            chatCancelHandler: { requestId in
                BridgeCognitiveCancelResponse(accepted: true, requestId: requestId, status: "cancelled")
            },
            installPopoverEventMonitors: false,
            activationPolicyApplier: { _ in },
            quitHandler: {},
            memoryStorageURL: dbURL,
            startsSidecarOnLaunch: false
        )
        delegate.applicationWillFinishLaunching(Notification(name: NSApplication.willFinishLaunchingNotification, object: nil))
        delegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification, object: nil))
        defer {
            delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification, object: NSApplication.shared))
        }

        let previousHandler = delegate.behaviorController.onBehaviorEvent
        delegate.behaviorController.onBehaviorEvent = { event in
            recordedBehaviorEvents.append(event)
            previousHandler?(event)
        }

        // StatusBar menu includes Ask ECHO… item (`⌘K`).
        let askItem = delegate.statusBarController?.menu.items.first(where: {
            $0.tag == StatusBarController.MenuTag.openChatPopover.rawValue
        })
        #expect(askItem != nil)
        #expect(askItem?.title == "Ask ECHO…")
        #expect(askItem?.keyEquivalent == "k")

        // Tap ECHO opens popover, waits cleanly for tap bounce completion, then enters listening.
        delegate.interactionController.handle(.mouseDown(globalPoint: CGPoint(x: 420, y: 240)))
        delegate.interactionController.handle(.mouseUp(globalPoint: CGPoint(x: 420, y: 240), wasDragged: false))
        #expect(delegate.chatPopoverController.isPopoverOpen == true)
        #expect(delegate.renderer.scene?.animationCoordinator.state == .animating(.interactionTapReact))

        delegate.renderer.scene?.animationCoordinator.stop(immediate: true)
        delegate.renderer.scene?.animationCoordinator.startIdle()
        delegate.renderer.scene?.animationCoordinator.onTapReactionCompleted?()
        #expect(delegate.behaviorController.activeExpressionSession == .listening)
        #expect(delegate.currentStatusBarSnapshot().isChatPopoverOpen == true)

        // Submitting message transitions listening -> thinking -> talking -> listening.
        guard let viewModel = delegate.chatPopoverController.activeViewModel else {
            Issue.record("Expected active ChatPopoverViewModel while popover is open")
            return
        }
        viewModel.draftInput = "Status check?"
        let chatTask = viewModel.submitMessage()
        #expect(delegate.behaviorController.activeExpressionSession == .thinking)
        await chatTask?.value
        #expect(delegate.behaviorController.activeExpressionSession == .listening)

        // Closing popover ends expressive session smoothly back to calm idle state.
        delegate.closeChatPopover()
        #expect(delegate.chatPopoverController.isPopoverOpen == false)
        #expect(delegate.behaviorController.activeExpressionSession == .none)
        #expect(recordedBehaviorEvents.contains(.listeningStarted))
        #expect(recordedBehaviorEvents.contains(.thinkingStarted))
        #expect(recordedBehaviorEvents.contains(where: {
            if case .talkingStarted = $0 { return true }
            return false
        }))
        #expect(recordedBehaviorEvents.contains(.expressiveSessionEnded(immediate: false)))
    }

    @Test("MemoryInspectorViewModel supports search, edit, pin, delete, recall preview, and offline handling (H4)")
    @MainActor
    func memoryInspectorViewModelLifecycleAndCRUD() async {
        final class FakeStore: @unchecked Sendable {
            var state: BackendConnectionState = .healthy
            var items: [BridgeMemoryRecord] = [
                BridgeMemoryRecord(
                    id: 1,
                    memoryType: .semantic,
                    source: "llm_fast",
                    confidence: 0.85,
                    importance: 0.70,
                    createdAt: "2026-12-06T10:00:00Z",
                    lastAccessedAt: "2026-12-06T10:05:00Z",
                    userPinned: false,
                    subject: "editor",
                    fact: "User prefers dark mode",
                    category: "ui"
                ),
                BridgeMemoryRecord(
                    id: 2,
                    memoryType: .procedural,
                    source: "learned_workflow",
                    confidence: 0.80,
                    importance: 0.85,
                    createdAt: "2026-12-06T10:01:00Z",
                    lastAccessedAt: "2026-12-06T10:02:00Z",
                    userPinned: true,
                    title: "Deploy App",
                    triggerPattern: "deploy echo",
                    steps: ["verify.sh", "codesign"],
                    successCount: 2,
                    failureCount: 0,
                    lastVerifiedAt: "2026-12-06T10:02:00Z"
                ),
            ]
        }
        let store = FakeStore()
        let vm = MemoryInspectorViewModel(
            searchHandler: { query, typeFilter in
                store.items.filter { item in
                    let typeOK = typeFilter == nil || item.memoryType == typeFilter
                    let q = query.lowercased()
                    let textOK = q.isEmpty || item.displayTitle.lowercased().contains(q) || item.displayBody.lowercased().contains(q)
                    return typeOK && textOK
                }
            },
            createHandler: { req in
                let created = BridgeMemoryRecord(
                    id: 99,
                    memoryType: req.memoryType,
                    source: "explicit_user",
                    confidence: 1.0,
                    importance: 0.8,
                    createdAt: "2026-12-06T11:00:00Z",
                    lastAccessedAt: "2026-12-06T11:00:00Z",
                    userPinned: req.userPinned ?? false,
                    subject: req.subject,
                    fact: req.fact,
                    category: req.category
                )
                store.items.append(created)
                return created
            },
            updateHandler: { type, id, upd in
                guard let idx = store.items.firstIndex(where: { $0.memoryType == type && $0.id == id }) else {
                    throw NSError(domain: "echo.tests", code: 404)
                }
                let old = store.items[idx]
                let next = BridgeMemoryRecord(
                    id: old.id,
                    memoryType: old.memoryType,
                    source: old.source,
                    confidence: upd.confidence ?? old.confidence,
                    importance: upd.importance ?? old.importance,
                    createdAt: old.createdAt,
                    lastAccessedAt: "2026-12-06T11:10:00Z",
                    userPinned: upd.userPinned ?? old.userPinned,
                    subject: upd.subject ?? old.subject,
                    fact: upd.fact ?? old.fact,
                    category: upd.category ?? old.category,
                    title: upd.title ?? old.title,
                    triggerPattern: upd.triggerPattern ?? old.triggerPattern,
                    steps: upd.steps ?? old.steps
                )
                store.items[idx] = next
                return next
            },
            deleteHandler: { type, id in
                let before = store.items.count
                store.items.removeAll { $0.memoryType == type && $0.id == id }
                return store.items.count < before
            },
            recallPreviewHandler: { _ in
                [
                    BridgeRecalledMemoryItem(
                        memoryType: .procedural,
                        recordId: 2,
                        score: 0.92,
                        recencyScore: 0.98,
                        importanceScore: 0.85,
                        relevanceScore: 0.95,
                        title: "Deploy App",
                        content: "Deploy App (trigger: deploy echo): verify.sh -> codesign",
                        source: "learned_workflow",
                        confidence: 0.80,
                        importance: 0.85,
                        userPinned: true,
                        createdAt: "2026-12-06T10:01:00Z",
                        lastAccessedAt: "2026-12-06T10:02:00Z"
                    )
                ]
            },
            backendStateProvider: { store.state }
        )

        await vm.refresh()
        #expect(vm.records.count == 2)
        #expect(vm.selectedRecord?.id == 1)

        // Edit selected semantic memory + pin it
        vm.draftPrimaryText = "User prefers solarized dark mode"
        vm.draftPinned = true
        #expect(await vm.saveDraftEdits() == true)
        #expect(vm.selectedRecord?.fact == "User prefers solarized dark mode")
        #expect(vm.selectedRecord?.userPinned == true)

        // Search filters down cleanly
        vm.searchQuery = "deploy"
        await vm.refresh()
        #expect(vm.records.count == 1)
        #expect(vm.selectedRecord?.memoryType == .procedural)

        // Recall preview populates scores
        vm.recallPreviewQuery = "deploy echo"
        await vm.runRecallPreview()
        #expect(vm.recalledPreview.count == 1)
        #expect(vm.recalledPreview.first?.score == 0.92)

        // Delete removes item cleanly
        let procItem = try! #require(vm.selectedRecord)
        #expect(await vm.deleteRecord(procItem) == true)
        #expect(vm.records.isEmpty)

        // Offline sidecar guard surfaces clear banner
        store.state = .offline
        await vm.refresh()
        #expect(vm.errorBanner?.contains("offline") == true)
    }

    @Test("AppDelegate exposes Memory Inspector menu item and lazy open/close lifecycle (H4)")
    @MainActor
    func appDelegateMemoryInspectorWindowLifecycle() throws {
        let suiteName = "com.echo.tests.h4.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("echo-app-h4-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = SettingsStore(userDefaults: defaults)
        var activatedWindows = 0
        let mockStatusItem = MockStatusItemProvider()
        let delegate = AppDelegate(
            configuration: AppConfiguration(appName: "ECHO", activationPolicy: .prohibited),
            contextMonitor: EchoContextMonitor(configuration: ContextConfiguration(isMonitoringEnabled: false)),
            activityMonitor: EchoActivityMonitor(configuration: ActivityConfiguration(isActivityMonitoringEnabled: false)),
            settingsStore: store,
            keychainStore: InMemoryKeychainStore(),
            statusItemProviderFactory: { mockStatusItem },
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

        let menuItem = delegate.statusBarController?.menu.items.first(where: {
            $0.tag == StatusBarController.MenuTag.openMemoryInspector.rawValue
        })
        #expect(menuItem != nil)
        #expect(menuItem?.title == "Memory Inspector…")
        #expect(delegate.memoryInspectorWindowController.isWindowOpen == false)

        delegate.openMemoryInspector()
        #expect(delegate.memoryInspectorWindowController.isWindowOpen == true)
        #expect(delegate.memoryInspectorWindowController.activeViewModel != nil)
        #expect(activatedWindows == 1)

        delegate.memoryInspectorWindowController.close()
        #expect(delegate.memoryInspectorWindowController.isWindowOpen == false)
        #expect(delegate.memoryInspectorWindowController.activeViewModel == nil)
    }

    @Test("KnowledgeCollectionsViewModel and ChatPopoverViewModel handle RAG ingest, search, and clickable citations (I4)")
    @MainActor
    func knowledgeCollectionsAndChatPopoverCitations() async {
        final class FakeRagBackend: @unchecked Sendable {
            var openedURLs: [URL] = []
            var sources: [BridgeRagSourceSummary] = []
            var stats = BridgeRagStats(
                sourceCount: 0,
                chunkCount: 0,
                ftsCount: 0,
                vectorCount: 0,
                inSync: true,
                collections: []
            )
        }

        let fake = FakeRagBackend()
        let vm = KnowledgeCollectionsViewModel(
            listHandler: { _ in
                BridgeRagCollectionsResponse(stats: fake.stats, sources: fake.sources)
            },
            ingestHandler: { req in
                let src = BridgeRagSourceSummary(
                    id: 7,
                    path: req.path,
                    collection: req.collection,
                    mediaType: "markdown",
                    fileSize: 128,
                    chunkCount: 2,
                    updatedAt: "2026-12-09T14:00:00Z"
                )
                fake.sources = [src]
                fake.stats = BridgeRagStats(
                    sourceCount: 1,
                    chunkCount: 2,
                    ftsCount: 2,
                    vectorCount: 2,
                    inSync: true,
                    collections: [req.collection]
                )
                return BridgeRagIngestResponse(
                    path: req.path,
                    collection: req.collection,
                    ingestedCount: 1,
                    updatedCount: 0,
                    skippedCount: 0,
                    errorCount: 0,
                    stats: fake.stats
                )
            },
            deleteHandler: { id in
                fake.sources.removeAll { $0.id == id }
                fake.stats = BridgeRagStats(
                    sourceCount: 0,
                    chunkCount: 0,
                    ftsCount: 0,
                    vectorCount: 0,
                    inSync: true,
                    collections: []
                )
                return BridgeRagDeleteResponse(deleted: true, sourceId: id, stats: fake.stats)
            },
            reindexHandler: { _ in
                BridgeRagReindexResponse(reindexedChunks: 2, prunedSources: 0, stats: fake.stats)
            },
            searchHandler: { req in
                let cit = BridgeRagCitation(
                    citationIndex: 1,
                    chunkId: 10,
                    sourceId: 7,
                    collection: "docs",
                    sourcePath: "/tmp/guide.md",
                    fileUri: "file:///tmp/guide.md",
                    section: "Setup",
                    pageNumber: nil,
                    chunkIndex: 0,
                    snippet: "Run ./scripts/verify.sh",
                    rrfScore: 0.032,
                    lexicalScore: 0.85,
                    vectorScore: 0.61,
                    matchedModes: ["lexical", "vector"]
                )
                let hit = BridgeRagHybridHit(
                    chunkId: 10,
                    sourceId: 7,
                    collection: "docs",
                    sourcePath: "/tmp/guide.md",
                    section: "Setup",
                    pageNumber: nil,
                    chunkIndex: 0,
                    content: "Run ./scripts/verify.sh",
                    rrfScore: 0.032,
                    lexicalRank: 1,
                    vectorRank: 1,
                    lexicalScore: 0.85,
                    vectorScore: 0.61,
                    matchedModes: ["lexical", "vector"]
                )
                return BridgeRagSearchResponse(
                    query: req.query,
                    hits: [hit],
                    citations: [cit],
                    packedContext: "[1] /tmp/guide.md",
                    usedTokens: 20,
                    count: 1
                )
            },
            openURLHandler: { url in
                fake.openedURLs.append(url)
                return true
            }
        )

        vm.targetCollectionName = "docs"
        await vm.ingestPath("/tmp/guide.md")
        #expect(vm.sources.count == 1)
        #expect(vm.stats?.inSync == true)

        vm.searchQuery = "verify.sh"
        await vm.runSearch()
        #expect(vm.searchCitations.count == 1)
        let firstCitation = vm.searchCitations[0]
        #expect(vm.openCitation(firstCitation) == true)
        #expect(fake.openedURLs.last?.absoluteString == "file:///tmp/guide.md")

        await vm.reindexAll()
        #expect(vm.statusBanner?.contains("Re-indexed 2") == true)

        await vm.deleteSource(id: 7)
        #expect(vm.sources.isEmpty)

        // Verify ChatPopoverViewModel stores and opens citations received via SSE metadata/done events.
        let chatVM = ChatPopoverViewModel(
            streamHandler: { _ in
                AsyncThrowingStream { continuation in
                    continuation.yield(.metadata(BridgeCognitiveMetadataEvent(
                        requestId: "r-cit",
                        provider: "openai",
                        model: "gpt-4o",
                        tier: "fast",
                        estimatedPromptTokens: 40,
                        trimmedTurnCount: 0,
                        droppedContextCount: 0,
                        citations: [firstCitation]
                    )))
                    continuation.yield(.token(BridgeCognitiveTokenEvent(delta: "Use verify.sh [1].", index: 0)))
                    continuation.yield(.done(BridgeCognitiveDoneEvent(
                        requestId: "r-cit",
                        provider: "openai",
                        model: "gpt-4o",
                        finishReason: "stop",
                        emittedChunks: 1,
                        usage: nil,
                        citations: [firstCitation]
                    )))
                    continuation.finish()
                }
            },
            cancelHandler: { requestId in
                BridgeCognitiveCancelResponse(accepted: true, requestId: requestId, status: "cancelled")
            },
            openURLHandler: { url in
                fake.openedURLs.append(url)
                return true
            }
        )
        chatVM.draftInput = "How do we verify?"
        let task = chatVM.submitMessage()
        await task?.value
        #expect(chatVM.turns.last?.citations.count == 1)
        #expect(chatVM.openCitation(firstCitation) == true)
        #expect(fake.openedURLs.count == 2)
    }

    @Test("AppDelegate lazily opens and tears down KnowledgeCollectionsWindowController from StatusBarController (I4)")
    @MainActor
    func appDelegateKnowledgeCollectionsLazyLifecycle() throws {
        let suiteName = "com.echo.tests.knowledgecollections.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("echo-app-i4-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = SettingsStore(userDefaults: defaults)
        var activatedWindows = 0
        let mockStatusItem = MockStatusItemProvider()
        let delegate = AppDelegate(
            configuration: AppConfiguration(appName: "ECHO", activationPolicy: .prohibited),
            contextMonitor: EchoContextMonitor(configuration: ContextConfiguration(isMonitoringEnabled: false)),
            activityMonitor: EchoActivityMonitor(configuration: ActivityConfiguration(isActivityMonitoringEnabled: false)),
            settingsStore: store,
            keychainStore: InMemoryKeychainStore(),
            statusItemProviderFactory: { mockStatusItem },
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

        let menuItem = delegate.statusBarController?.menu.items.first(where: {
            $0.tag == StatusBarController.MenuTag.openKnowledgeCollections.rawValue
        })
        #expect(menuItem != nil)
        #expect(menuItem?.title == "Knowledge Collections…")
        #expect(delegate.knowledgeCollectionsWindowController.isWindowOpen == false)

        delegate.openKnowledgeCollections()
        #expect(delegate.knowledgeCollectionsWindowController.isWindowOpen == true)
        #expect(delegate.knowledgeCollectionsWindowController.activeViewModel != nil)
        #expect(activatedWindows == 1)

        delegate.knowledgeCollectionsWindowController.close()
        #expect(delegate.knowledgeCollectionsWindowController.isWindowOpen == false)
        #expect(delegate.knowledgeCollectionsWindowController.activeViewModel == nil)
    }
}
