import AppKit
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
            renderDemotionDelay: 0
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
            memoryStorageURL: dbURL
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
            activationPolicyApplier: { _ in },
            quitHandler: {},
            renderDemotionDelay: 0.08,
            memoryStorageURL: tempDir.appendingPathComponent("mem.sqlite3")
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
        let settleDeadline = Date().addingTimeInterval(1.5)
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
        try await Task.sleep(for: .milliseconds(160))
        #expect(renderer.currentPacingMode == .lowPowerIdle)

        // Tap promotes to 60 FPS and demotes cleanly once tap animation returns to .idle and notifies completion.
        interactionController.handle(.mouseDown(globalPoint: CGPoint(x: 450, y: 240)))
        interactionController.handle(.mouseUp(globalPoint: CGPoint(x: 450, y: 240), wasDragged: false))
        #expect(renderer.currentPacingMode == .responsive)
        renderer.scene?.animationCoordinator.stop(immediate: true)
        renderer.scene?.animationCoordinator.startIdle()
        renderer.scene?.animationCoordinator.onTapReactionCompleted?()
        try await Task.sleep(for: .milliseconds(160))
        #expect(renderer.currentPacingMode == .lowPowerIdle)
        #expect(renderer.currentPreferredFramesPerSecond == 15)

        // Adaptive disabled holds 60 FPS; re-enabling restores 15 FPS idle; sleep pauses rendering.
        settingsStore.update { $0.adaptiveIdleFPS = false }
        #expect(renderer.currentPacingMode == .responsive)
        #expect(renderer.currentPreferredFramesPerSecond == 60)
        settingsStore.update { $0.adaptiveIdleFPS = true }
        try await Task.sleep(for: .milliseconds(160))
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
}
