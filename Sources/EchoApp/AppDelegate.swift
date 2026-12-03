import AppKit
import EchoPresence

/// Handles AppKit application lifecycle callbacks and coordinates window, rendering, movement,
/// interaction, behavior, settings persistence, tray UI, render pacing, and local memory lifecycle.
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
    public let candidateEngine: MemoryCandidateEngine
    public let settingsStore: SettingsStore
    public private(set) var statusBarController: StatusBarController?
    public private(set) lazy var settingsWindowController: SettingsWindowController = makeSettingsWindowController()

    public var hasScheduledMaintenanceTimer: Bool { maintenanceTimer != nil }
    public var hasScheduledRenderDemotionTimer: Bool { renderDemotionTask != nil }

    private let menuBuilder: ApplicationMenuBuilder
    private let statusItemProviderFactory: @MainActor () -> any StatusItemProviding
    private let settingsActivationHandler: ((NSWindow) -> Void)?
    private let activationPolicyApplier: (@MainActor (NSApplication.ActivationPolicy) -> Void)?
    private let quitHandler: (@MainActor () -> Void)?
    private let renderDemotionDelay: TimeInterval

    private var maintenanceTimer: Timer?
    private var renderDemotionTask: Task<Void, Never>?
    private var isApplyingSettings = false
    private var isRunningMaintenance = false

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
        candidateEngine: MemoryCandidateEngine? = nil,
        menuBuilder: ApplicationMenuBuilder = ApplicationMenuBuilder(),
        settingsStore: SettingsStore = SettingsStore(),
        statusItemProviderFactory: (@MainActor () -> any StatusItemProviding)? = nil,
        settingsActivationHandler: ((NSWindow) -> Void)? = nil,
        activationPolicyApplier: (@MainActor (NSApplication.ActivationPolicy) -> Void)? = nil,
        quitHandler: (@MainActor () -> Void)? = nil,
        renderDemotionDelay: TimeInterval = 0.35,
        memoryStorageURL: URL? = nil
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

        let resolvedMemoryCoordinator: MemoryCoordinator
        if let memoryCoordinator {
            resolvedMemoryCoordinator = memoryCoordinator
        } else {
            let intendedURL = memoryStorageURL ?? SQLiteMemoryStore.defaultStorageURL()
            do {
                resolvedMemoryCoordinator = try MemoryCoordinator(storageURL: intendedURL)
            } catch {
                resolvedMemoryCoordinator = MemoryCoordinator(
                    repository: InMemoryMemoryStore(),
                    storeStatus: .ephemeralFallback(
                        intendedURL: intendedURL,
                        errorDescription: error.localizedDescription
                    )
                )
            }
        }
        self.memoryCoordinator = resolvedMemoryCoordinator
        self.candidateEngine = candidateEngine ?? MemoryCandidateEngine(memoryCoordinator: resolvedMemoryCoordinator)
        self.menuBuilder = menuBuilder
        self.settingsStore = settingsStore
        self.statusItemProviderFactory = statusItemProviderFactory ?? { SystemStatusItemAdapter() }
        self.settingsActivationHandler = settingsActivationHandler
        self.activationPolicyApplier = activationPolicyApplier
        self.quitHandler = quitHandler
        self.renderDemotionDelay = max(0.0, renderDemotionDelay)
        super.init()
    }

    isolated deinit {
        invalidateMaintenanceTimer()
        invalidateRenderDemotionTimer()
    }

    public func applicationWillFinishLaunching(_ notification: Notification) {
        lifecycleTracker.record(.willFinishLaunching)
        let initialPolicy: NSApplication.ActivationPolicy = settingsStore.settings.menuBarOnlyMode
            ? .accessory
            : configuration.activationPolicy
        if let app = notification.object as? NSApplication {
            applyActivationPolicy(initialPolicy, on: app)
            app.mainMenu = menuBuilder.buildMainMenu(appName: configuration.appName, target: app)
        } else {
            applyActivationPolicy(initialPolicy, on: NSApp)
        }
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        lifecycleTracker.record(.didFinishLaunching)

        let initialSettings = settingsStore.settings
        windowController.setWindowLevel(initialSettings.windowLevel)
        windowController.setOpacity(initialSettings.windowOpacity)
        windowController.setCharacterScale(initialSettings.characterScale)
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
        movementController.onMovementEvent = { [weak self, weak renderer, weak behaviorController] event in
            renderer?.scene?.animationCoordinator.handleMovementEvent(event)
            behaviorController?.handleMovementEvent(event)
            switch event {
            case .started:
                self?.synchronizeRenderPacing(immediate: true)
            case .updated:
                break
            case .ended:
                self?.persistCurrentWindowOriginIfVisible()
                self?.synchronizeRenderPacing(immediate: false)
            }
        }
        interactionController.onInteractionEvent = { [weak self, weak renderer, weak behaviorController] event in
            renderer?.scene?.animationCoordinator.handleInteractionEvent(event)
            behaviorController?.handleInteractionEvent(event)
            switch event {
            case .hoverChanged(let isHovering):
                self?.synchronizeRenderPacing(immediate: isHovering)
                self?.statusBarController?.refresh()
            case .cursorGazeUpdated, .dragStarted, .tapTriggered:
                self?.synchronizeRenderPacing(immediate: true)
            case .dragEnded:
                self?.persistCurrentWindowOriginIfVisible()
                self?.synchronizeRenderPacing(immediate: false)
                self?.statusBarController?.refresh()
            }
        }
        behaviorController.onBehaviorEvent = { [weak self, weak renderer, weak behaviorController] event in
            let accepted = renderer?.scene?.animationCoordinator.handleBehaviorEvent(event) ?? false
            behaviorController?.reconcileEventDispatch(event, accepted: accepted)
            switch event {
            case .modeChanged:
                self?.statusBarController?.refresh()
                self?.synchronizeRenderPacing(immediate: false)
            case .wanderRequested, .ambientCueTriggered:
                self?.synchronizeRenderPacing(immediate: true)
            case .postureRequested(let directive):
                if accepted {
                    self?.synchronizeRenderPacing(immediate: directive != .neutral)
                }
                self?.statusBarController?.refresh()
                self?.settingsWindowController.activeViewModel?.refreshExpressionPreviewState()
            case .greetingRequested:
                if accepted {
                    self?.synchronizeRenderPacing(immediate: true)
                }
                self?.statusBarController?.refresh()
                self?.settingsWindowController.activeViewModel?.refreshExpressionPreviewState()
            case .listeningStarted, .thinkingStarted, .talkingStarted:
                if accepted {
                    self?.synchronizeRenderPacing(immediate: true)
                }
                self?.statusBarController?.refresh()
                self?.settingsWindowController.activeViewModel?.refreshExpressionPreviewState()
            case .talkingIntensityUpdated:
                break
            case .expressiveSessionEnded(let immediate):
                if accepted {
                    self?.synchronizeRenderPacing(immediate: immediate)
                }
                self?.statusBarController?.refresh()
                self?.settingsWindowController.activeViewModel?.refreshExpressionPreviewState()
            }
        }
        behaviorController.onReactionIntensityChanged = { [weak renderer] intensity in
            renderer?.scene?.animationCoordinator.updateReactionIntensity(intensity)
        }
        behaviorController.onSystemSleepSuspensionChanged = { [weak self, weak renderer, weak windowController] suspended in
            let windowVisible = windowController?.isVisible ?? false
            renderer?.setVisible(windowVisible && !suspended)
            self?.synchronizeRenderPacing(immediate: true)
            self?.statusBarController?.refresh()
            self?.settingsWindowController.activeViewModel?.refreshExpressionPreviewState()
        }
        contextMonitor.onContextEvent = { [weak behaviorController] event in
            behaviorController?.handleContextEvent(event)
        }
        activityMonitor.onActivityEvent = { [weak behaviorController] event in
            behaviorController?.handleActivityEvent(event)
        }
        renderer.scene?.animationCoordinator.onTapReactionCompleted = { [weak self, weak interactionController, weak behaviorController] in
            interactionController?.completeTapReaction()
            behaviorController?.handleTapReactionCompleted()
            self?.synchronizeRenderPacing(immediate: false)
        }
        renderer.scene?.animationCoordinator.onGreetCompleted = { [weak self, weak behaviorController] in
            behaviorController?.handleGreetCompleted()
            self?.synchronizeRenderPacing(immediate: false)
            self?.statusBarController?.refresh()
            self?.settingsWindowController.activeViewModel?.refreshExpressionPreviewState()
        }
        windowController.onVisibilityChanged = { [weak self, weak renderer, weak movementController, weak interactionController, weak behaviorController, weak contextMonitor] visible in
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
            if let self, !self.isApplyingSettings {
                self.isApplyingSettings = true
                self.settingsStore.update { $0.isDesktopPresenceVisible = visible }
                self.isApplyingSettings = false
            }
            self?.synchronizeRenderPacing(immediate: true)
            self?.statusBarController?.refresh()
            self?.settingsWindowController.activeViewModel?.refreshExpressionPreviewState()
        }

        settingsStore.onSettingsChanged = { [weak self] updated in
            self?.applySettings(updated)
        }

        // Restore saved window origin before visibility and initial policy reconciliation.
        _ = windowController.restoreWindowOrigin(initialSettings.savedWindowOrigin?.cgPoint)

        // Apply behavioral, personality, activity, and memory toggles before starting loops.
        behaviorController.setAutonomousEnabled(initialSettings.isAutonomousBehaviorEnabled)
        behaviorController.setPersonalityPreset(initialSettings.personalityPreset)
        renderer.scene?.animationCoordinator.updateReactionIntensity(behaviorController.activePresencePolicy.reactionIntensity)
        activityMonitor.setMonitoringEnabled(initialSettings.isActivityMonitoringEnabled)
        memoryCoordinator.setAutomaticCandidateProcessingEnabled(initialSettings.allowsAutomaticMemoryProcessing)

        if initialSettings.isDesktopPresenceVisible {
            windowController.show()
        } else {
            windowController.hide()
        }

        behaviorController.start()
        if windowController.isVisible {
            contextMonitor.start()
        } else {
            contextMonitor.stop()
        }
        activityMonitor.start()

        installStatusBarControllerIfNeeded()
        _ = try? runMaintenanceNow()
        schedulePeriodicMaintenanceTimer()
        synchronizeRenderPacing(immediate: true)
        statusBarController?.refresh()
    }

    // MARK: - Settings & Presence Controls

    /// Applies updated `EchoSettings` across live ECHO controllers without breaking lifecycle invariants.
    public func applySettings(_ settings: EchoSettings) {
        guard !isApplyingSettings else {
            statusBarController?.refresh()
            return
        }
        isApplyingSettings = true
        defer {
            isApplyingSettings = false
            statusBarController?.refresh()
        }

        if windowController.isVisible != settings.isDesktopPresenceVisible {
            if settings.isDesktopPresenceVisible {
                windowController.show()
            } else {
                windowController.hide()
            }
        }
        if windowController.configuration.windowLevel != settings.windowLevel {
            windowController.setWindowLevel(settings.windowLevel)
        }
        if abs(windowController.configuration.windowOpacity - settings.windowOpacity) > 0.0001 {
            windowController.setOpacity(settings.windowOpacity)
        }
        if abs(windowController.configuration.characterScale - settings.characterScale) > 0.0001 {
            windowController.setCharacterScale(settings.characterScale)
        }

        if behaviorController.isAutonomousEnabled != settings.isAutonomousBehaviorEnabled {
            behaviorController.setAutonomousEnabled(settings.isAutonomousBehaviorEnabled)
        }
        if behaviorController.personalityCoordinator.profile.preset != settings.personalityPreset {
            behaviorController.setPersonalityPreset(settings.personalityPreset)
            renderer.scene?.animationCoordinator.updateReactionIntensity(behaviorController.activePresencePolicy.reactionIntensity)
        }
        if activityMonitor.isMonitoring != settings.isActivityMonitoringEnabled {
            activityMonitor.setMonitoringEnabled(settings.isActivityMonitoringEnabled)
        }
        if memoryCoordinator.allowsAutomaticCandidateProcessing != settings.allowsAutomaticMemoryProcessing {
            memoryCoordinator.setAutomaticCandidateProcessingEnabled(settings.allowsAutomaticMemoryProcessing)
        }

        let desiredPolicy: NSApplication.ActivationPolicy = settings.menuBarOnlyMode
            ? .accessory
            : configuration.activationPolicy
        applyActivationPolicy(desiredPolicy, on: NSApp)
        synchronizeRenderPacing(immediate: true)
    }

    public func toggleDesktopVisibility() {
        settingsStore.update { $0.isDesktopPresenceVisible.toggle() }
    }

    public func toggleAutonomousBehavior() {
        settingsStore.update { $0.isAutonomousBehaviorEnabled.toggle() }
    }

    public func repositionToDefault() {
        windowController.repositionToDefault()
        persistCurrentWindowOriginIfVisible()
        statusBarController?.refresh()
    }

    public func clearSavedWindowOrigin() {
        settingsStore.update { $0.savedWindowOrigin = nil }
        windowController.repositionToDefault()
        statusBarController?.refresh()
    }

    public func openSettings(tab: SettingsTab = .presence) {
        settingsWindowController.open(tab: tab)
    }

    @discardableResult
    public func triggerAnimationPreview(_ preset: AnimationPreviewPreset, talkIntensity: CGFloat? = nil) -> Bool {
        let accepted = behaviorController.triggerAnimationPreview(preset, talkIntensity: talkIntensity)
        statusBarController?.refresh()
        settingsWindowController.activeViewModel?.refreshExpressionPreviewState()
        return accepted
    }

    @discardableResult
    public func updatePreviewTalkingIntensity(_ intensity: CGFloat) -> Bool {
        let accepted = behaviorController.updateTalkingIntensity(intensity)
        statusBarController?.refresh()
        settingsWindowController.activeViewModel?.refreshExpressionPreviewState()
        return accepted
    }

    public func currentAnimationPreviewState() -> AnimationPreviewStateSnapshot {
        let previewAllowed = windowController.isVisible
            && behaviorController.mode != .paused
            && behaviorController.activePresencePolicy.behaviorModeOverride != .paused
        return AnimationPreviewStateSnapshot(
            posture: behaviorController.activePostureIntent,
            session: behaviorController.activeExpressionSession,
            isGreetingActive: behaviorController.isGreetingActive,
            isPreviewAvailable: previewAllowed
        )
    }

    // MARK: - Programmatic Controller APIs (Preserved for A1–A13 + Synchronized with SettingsStore)

    /// Programmatically enables or disables coarse desktop activity monitoring.
    public func setActivityMonitoringEnabled(_ enabled: Bool) {
        activityMonitor.setMonitoringEnabled(enabled)
        if !isApplyingSettings {
            isApplyingSettings = true
            settingsStore.update { $0.isActivityMonitoringEnabled = enabled }
            isApplyingSettings = false
        }
        statusBarController?.refresh()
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
        renderer.scene?.animationCoordinator.updateReactionIntensity(behaviorController.activePresencePolicy.reactionIntensity)
        if !isApplyingSettings {
            isApplyingSettings = true
            settingsStore.update { $0.personalityPreset = preset }
            isApplyingSettings = false
        }
        statusBarController?.refresh()
    }

    /// Programmatically applies a validated personality profile.
    public func updatePersonalityProfile(_ profile: PersonalityProfile) {
        behaviorController.updatePersonalityProfile(profile)
    }

    /// Programmatically updates personality emotional decay and sensitivity parameters.
    public func updatePersonalityConfiguration(_ configuration: PersonalityConfiguration) {
        behaviorController.updatePersonalityConfiguration(configuration)
    }

    // MARK: - Maintenance & Render Pacing

    @discardableResult
    public func runMaintenanceNow() throws -> MemoryMaintenanceReport {
        guard !isRunningMaintenance else {
            return memoryCoordinator.lastMaintenanceReport ?? MemoryMaintenanceReport()
        }
        isRunningMaintenance = true
        defer { isRunningMaintenance = false }
        let report = try memoryCoordinator.applyLifecycleMaintenance()
        statusBarController?.refresh()
        settingsWindowController.activeViewModel?.refreshMemoryState()
        return report
    }

    public func synchronizeRenderPacing(immediate: Bool) {
        let decision = RenderPacingPolicy.resolve(
            inputs: currentRenderPacingInputs(),
            configuration: renderer.configuration
        )

        if decision.mode == .responsive || decision.mode == .paused || immediate || renderDemotionDelay <= 0 {
            invalidateRenderDemotionTimer()
            renderer.applyPacing(decision)
            return
        }

        // Coalesce low-power demotion briefly so rapid hover/tap bursts do not thrash FPS.
        if renderer.currentPacingMode == .lowPowerIdle {
            invalidateRenderDemotionTimer()
            return
        }
        guard renderDemotionTask == nil else { return }
        let delay = renderDemotionDelay
        renderDemotionTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self else { return }
            self.renderDemotionTask = nil
            let refreshed = RenderPacingPolicy.resolve(
                inputs: self.currentRenderPacingInputs(),
                configuration: self.renderer.configuration
            )
            self.renderer.applyPacing(refreshed)
        }
    }

    public func currentRenderPacingInputs() -> RenderPacingInputs {
        let isMoving: Bool
        switch movementController.state {
        case .preparing, .moving, .decelerating:
            isMoving = true
        case .idle, .arrived, .interrupted, .cancelled, .failed:
            isMoving = false
        }

        let isInteracting = interactionController.isHovering
            || (interactionController.state != .idle && interactionController.state != .hovering)

        return RenderPacingInputs(
            isWindowVisible: windowController.isVisible,
            isSystemSleeping: behaviorController.activePresencePolicy.suspendsAnimationLoops,
            isAdaptivePacingEnabled: settingsStore.settings.adaptiveIdleFPS,
            isUserInteracting: isInteracting,
            isHovering: interactionController.isHovering,
            isMoving: isMoving,
            behaviorMode: behaviorController.mode,
            animationState: renderer.scene?.animationCoordinator.state ?? .idle
        )
    }

    public func currentStatusBarSnapshot() -> StatusBarStateSnapshot {
        let pendingCount = (try? memoryCoordinator.listPendingReviewItems().count) ?? 0
        let atCapacity = (try? memoryCoordinator.reviewQueueDiagnostics().isAtCapacity) ?? false
        let degraded: Bool
        switch memoryCoordinator.storeStatus {
        case .persistentSQLite:
            degraded = false
        case .ephemeralFallback:
            degraded = true
        }
        return StatusBarStateSnapshot(
            presenceMode: behaviorController.mode,
            isWindowVisible: windowController.isVisible,
            settings: settingsStore.settings,
            pendingReviewCount: pendingCount,
            isDegradedMemoryStore: degraded,
            isReviewQueueAtCapacity: atCapacity,
            activePosture: behaviorController.activePostureIntent,
            activeExpressionSession: behaviorController.activeExpressionSession,
            isGreetingActive: behaviorController.isGreetingActive
        )
    }

    // MARK: - NSApplicationDelegate Lifecycle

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
        invalidateMaintenanceTimer()
        invalidateRenderDemotionTimer()
        statusBarController?.shutdown()
        statusBarController = nil
        settingsWindowController.close()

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

    // MARK: - Private Wiring Helpers

    private func installStatusBarControllerIfNeeded() {
        guard statusBarController == nil else { return }
        let handlers = StatusBarController.Handlers(
            stateProvider: { [weak self] in
                self?.currentStatusBarSnapshot() ?? StatusBarStateSnapshot(
                    presenceMode: .paused,
                    isWindowVisible: false,
                    settings: .default,
                    pendingReviewCount: 0,
                    isDegradedMemoryStore: false,
                    isReviewQueueAtCapacity: false
                )
            },
            onToggleVisibility: { [weak self] in self?.toggleDesktopVisibility() },
            onToggleAutonomous: { [weak self] in self?.toggleAutonomousBehavior() },
            onRepositionToDefault: { [weak self] in self?.repositionToDefault() },
            onSelectPersonalityPreset: { [weak self] preset in
                self?.settingsStore.update { $0.personalityPreset = preset }
            },
            onSelectWindowLevel: { [weak self] level in
                self?.settingsStore.update { $0.windowLevel = level }
            },
            onPreviewAnimation: { [weak self] preset in
                _ = self?.triggerAnimationPreview(preset)
            },
            onToggleActivityMonitoring: { [weak self] in
                self?.settingsStore.update { $0.isActivityMonitoringEnabled.toggle() }
            },
            onToggleAutomaticMemory: { [weak self] in
                self?.settingsStore.update { $0.allowsAutomaticMemoryProcessing.toggle() }
            },
            onToggleMenuBarOnly: { [weak self] in
                self?.settingsStore.update { $0.menuBarOnlyMode.toggle() }
            },
            onOpenSettings: { [weak self] in self?.openSettings(tab: .presence) },
            onOpenMemoryReview: { [weak self] in self?.openSettings(tab: .memory) },
            onQuit: { [weak self] in self?.performQuit() }
        )
        statusBarController = StatusBarController(
            statusItem: statusItemProviderFactory(),
            handlers: handlers
        )
    }

    private func makeSettingsWindowController() -> SettingsWindowController {
        SettingsWindowController(
            viewModelFactory: { [weak self] tab in
                guard let self else {
                    fatalError("SettingsWindowController outlived AppDelegate")
                }
                return SettingsViewModel(
                    initialTab: tab,
                    settingsStore: self.settingsStore,
                    memoryCoordinator: self.memoryCoordinator,
                    onRepositionDefaultAction: { [weak self] in self?.repositionToDefault() },
                    onClearSavedOriginAction: { [weak self] in self?.clearSavedWindowOrigin() },
                    onRunMaintenanceAction: { [weak self] in
                        try self?.runMaintenanceNow() ?? MemoryMaintenanceReport()
                    },
                    onReviewStateMutated: { [weak self] in
                        self?.statusBarController?.refresh()
                    },
                    previewStateProvider: { [weak self] in
                        self?.currentAnimationPreviewState() ?? AnimationPreviewStateSnapshot(isPreviewAvailable: false)
                    },
                    onTriggerPreviewAction: { [weak self] preset, intensity in
                        self?.triggerAnimationPreview(preset, talkIntensity: intensity) ?? false
                    },
                    onUpdatePreviewTalkIntensityAction: { [weak self] intensity in
                        self?.updatePreviewTalkingIntensity(intensity) ?? false
                    }
                )
            },
            activationHandler: settingsActivationHandler ?? { window in
                NSApp.activate(ignoringOtherApps: true)
                window.makeKeyAndOrderFront(nil)
            }
        )
    }

    private func schedulePeriodicMaintenanceTimer() {
        invalidateMaintenanceTimer()
        let interval = memoryCoordinator.configuration.lifecycleMaintenanceInterval
        let timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                _ = try? self?.runMaintenanceNow()
            }
        }
        maintenanceTimer = timer
    }

    private func invalidateMaintenanceTimer() {
        maintenanceTimer?.invalidate()
        maintenanceTimer = nil
    }

    private func invalidateRenderDemotionTimer() {
        renderDemotionTask?.cancel()
        renderDemotionTask = nil
    }

    private func persistCurrentWindowOriginIfVisible() {
        guard !isApplyingSettings,
              let origin = windowController.panel?.frame.origin,
              let codable = CodableWindowOrigin(point: origin) else {
            return
        }
        isApplyingSettings = true
        settingsStore.update { $0.savedWindowOrigin = codable }
        isApplyingSettings = false
    }

    private func applyActivationPolicy(_ policy: NSApplication.ActivationPolicy, on application: NSApplication?) {
        if let activationPolicyApplier {
            activationPolicyApplier(policy)
        } else {
            application?.setActivationPolicy(policy)
        }
    }

    private func performQuit() {
        if let quitHandler {
            quitHandler()
        } else {
            NSApp.terminate(nil)
        }
    }
}
