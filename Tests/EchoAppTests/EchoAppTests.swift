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
        defer { try? FileManager.default.removeItem(at: memoryDir) }

        let delegate = AppDelegate(
            configuration: AppConfiguration(),
            windowController: windowController,
            renderer: renderer,
            movementController: movementController,
            interactionController: interactionController,
            behaviorController: behaviorController,
            contextMonitor: contextMonitor,
            activityMonitor: activityMonitor,
            memoryCoordinator: memoryCoordinator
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
    }
}
