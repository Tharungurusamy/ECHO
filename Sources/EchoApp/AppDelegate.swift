import AppKit
import EchoPresence

/// Handles AppKit application lifecycle callbacks and coordinates window, rendering, movement, interaction, behavior, and menu setup.
@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate {
    public let configuration: AppConfiguration
    public let lifecycleTracker: AppLifecycleTracker
    public let windowController: DesktopWindowController
    public let renderer: DesktopRenderer
    public let movementController: EchoMovementController
    public let interactionController: EchoInteractionController
    public let behaviorController: EchoBehaviorController
    public let contextMonitor: EchoContextMonitor
    public let activityMonitor: EchoActivityMonitor
    public let memoryCoordinator: MemoryCoordinator
    private let menuBuilder: ApplicationMenuBuilder

    public init(
        configuration: AppConfiguration = .from(),
        lifecycleTracker: AppLifecycleTracker = AppLifecycleTracker(),
        windowController: DesktopWindowController = DesktopWindowController(),
        renderer: DesktopRenderer = DesktopRenderer(),
        movementController: EchoMovementController? = nil,
        interactionController: EchoInteractionController? = nil,
        behaviorController: EchoBehaviorController? = nil,
        contextMonitor: EchoContextMonitor? = nil,
        activityMonitor: EchoActivityMonitor? = nil,
        memoryCoordinator: MemoryCoordinator? = nil,
        menuBuilder: ApplicationMenuBuilder = ApplicationMenuBuilder()
    ) {
        self.configuration = configuration
        self.lifecycleTracker = lifecycleTracker
        self.windowController = windowController
        self.renderer = renderer
        let resolvedMovement = movementController ?? EchoMovementController(windowController: windowController)
        let resolvedInteraction = interactionController ?? EchoInteractionController(
            windowController: windowController,
            movementController: resolvedMovement
        )
        self.movementController = resolvedMovement
        self.interactionController = resolvedInteraction
        self.behaviorController = behaviorController ?? EchoBehaviorController(
            windowController: windowController,
            movementController: resolvedMovement,
            interactionController: resolvedInteraction
        )
        self.contextMonitor = contextMonitor ?? EchoContextMonitor()
        self.activityMonitor = activityMonitor ?? EchoActivityMonitor()
        self.memoryCoordinator = memoryCoordinator
            ?? (try? MemoryCoordinator(storageURL: SQLiteMemoryStore.defaultStorageURL()))
            ?? MemoryCoordinator(repository: InMemoryMemoryStore())
        self.menuBuilder = menuBuilder
        super.init()
    }

    public func applicationWillFinishLaunching(_ notification: Notification) {
        lifecycleTracker.record(.willFinishLaunching)
        if let app = notification.object as? NSApplication {
            app.setActivationPolicy(configuration.activationPolicy)
            app.mainMenu = menuBuilder.buildMainMenu(appName: configuration.appName, target: app)
        }
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        lifecycleTracker.record(.didFinishLaunching)
        windowController.createWindowIfNeeded()
        windowController.setIgnoresMouseEvents(false)
        if let contentView = windowController.contentView {
            contentView.onBoundsSizeChanged = { [weak renderer] newSize in
                renderer?.updateSize(newSize)
            }
            renderer.attach(to: contentView)
        }
        movementController.attach(to: windowController)
        interactionController.attach(
            windowController: windowController,
            movementController: movementController
        )
        behaviorController.attach(
            windowController: windowController,
            movementController: movementController,
            interactionController: interactionController
        )
        renderer.onPointerEvent = { [weak interactionController] event in
            interactionController?.handle(event)
        }
        movementController.onMovementEvent = { [weak renderer, weak behaviorController] event in
            renderer?.scene?.animationCoordinator.handleMovementEvent(event)
            behaviorController?.handleMovementEvent(event)
        }
        interactionController.onInteractionEvent = { [weak renderer, weak behaviorController] event in
            renderer?.scene?.animationCoordinator.handleInteractionEvent(event)
            behaviorController?.handleInteractionEvent(event)
        }
        behaviorController.onBehaviorEvent = { [weak renderer] event in
            renderer?.scene?.animationCoordinator.handleBehaviorEvent(event)
        }
        behaviorController.onReactionIntensityChanged = { [weak renderer] intensity in
            renderer?.scene?.animationCoordinator.updateReactionIntensity(intensity)
        }
        renderer.scene?.animationCoordinator.updateReactionIntensity(behaviorController.activePresencePolicy.reactionIntensity)
        behaviorController.onSystemSleepSuspensionChanged = { [weak renderer, weak windowController] suspended in
            let windowVisible = windowController?.isVisible ?? false
            renderer?.setVisible(windowVisible && !suspended)
        }
        contextMonitor.onContextEvent = { [weak behaviorController] event in
            behaviorController?.handleContextEvent(event)
        }
        activityMonitor.onActivityEvent = { [weak behaviorController] event in
            behaviorController?.handleActivityEvent(event)
        }
        renderer.scene?.animationCoordinator.onTapReactionCompleted = { [weak interactionController, weak behaviorController] in
            interactionController?.completeTapReaction()
            behaviorController?.handleTapReactionCompleted()
        }
        windowController.onVisibilityChanged = { [weak renderer, weak movementController, weak interactionController, weak behaviorController, weak contextMonitor] visible in
            interactionController?.handleVisibilityChanged(visible)
            movementController?.handleVisibilityChanged(visible)
            behaviorController?.handleVisibilityChanged(visible)
            if visible {
                contextMonitor?.start()
            } else {
                contextMonitor?.stop()
            }
            let suspended = behaviorController?.activePresencePolicy.suspendsAnimationLoops ?? false
            renderer?.setVisible(visible && !suspended)
        }
        windowController.show()
        behaviorController.start()
        contextMonitor.start()
        activityMonitor.start()
        _ = try? memoryCoordinator.applyLifecycleMaintenance()
    }

    /// Programmatically enables or disables coarse desktop activity monitoring.
    public func setActivityMonitoringEnabled(_ enabled: Bool) {
        activityMonitor.setMonitoringEnabled(enabled)
    }

    /// Programmatically updates activity thresholds and polling cadence.
    public func updateActivityConfiguration(_ configuration: ActivityConfiguration) {
        activityMonitor.updateConfiguration(configuration)
    }

    /// Programmatically overrides the activity behavior policy.
    public func updateActivityPolicy(_ policy: ActivityBehaviorPolicy) {
        behaviorController.updateActivityPolicy(policy)
    }

    /// Restores the default activity behavior policy.
    public func resetActivityPolicy() {
        behaviorController.resetActivityPolicy()
    }

    /// Programmatically switches ECHO's personality preset without triggering disruptive movement.
    public func setPersonalityPreset(_ preset: PersonalityPreset) {
        behaviorController.setPersonalityPreset(preset)
    }

    /// Programmatically applies a validated personality profile.
    public func updatePersonalityProfile(_ profile: PersonalityProfile) {
        behaviorController.updatePersonalityProfile(profile)
    }

    /// Programmatically updates personality emotional decay and sensitivity parameters.
    public func updatePersonalityConfiguration(_ configuration: PersonalityConfiguration) {
        behaviorController.updatePersonalityConfiguration(configuration)
    }

    public func applicationDidBecomeActive(_ notification: Notification) {
        lifecycleTracker.record(.didBecomeActive)
    }

    public func applicationDidResignActive(_ notification: Notification) {
        lifecycleTracker.record(.didResignActive)
    }

    public func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        lifecycleTracker.record(.shouldTerminate)
        return .terminateNow
    }

    public func applicationWillTerminate(_ notification: Notification) {
        memoryCoordinator.shutdown()
        activityMonitor.shutdown()
        contextMonitor.shutdown()
        behaviorController.shutdown()
        interactionController.shutdown()
        movementController.shutdown()
        renderer.shutdown()
        windowController.close()
        lifecycleTracker.record(.willTerminate)
    }
}
