import AppKit
import EchoBehaviour
import EchoBridge
import EchoPlatform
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
    public let keychainStore: any KeychainStoring
    public let perceptionGate: PerceptionGate
    public let appContextProvider: AppContextProvider
    public let axContextReader: AXContextReader
    public let screenContextReader: ScreenContextReader
    public let perceptionAuditLog: PerceptionPrivacyAuditLog
    public private(set) var isPerceivingActive: Bool = false
    public var onPerceivingStateChanged: ((Bool) -> Void)?
    public let audioSessionEngine: AudioSessionEngine
    public let routeMonitor: (any AudioRouteObserving)?
    public let pushToTalkHotkey: any PushToTalkHotkeyManaging
    public let sttProvider: any STTProvider
    public let speechPlaybackCoordinator: SpeechPlaybackCoordinator
    public let sidecarSupervisor: SidecarSupervisor
    public let remoteNNScoreProvider: RemoteNNScoreProvider?
    public private(set) var statusBarController: StatusBarController?
    public private(set) lazy var settingsWindowController: SettingsWindowController = makeSettingsWindowController()
    public private(set) lazy var behaviourInspectorWindowController: BehaviourInspectorWindowController = makeBehaviourInspectorWindowController()
    public private(set) lazy var memoryInspectorWindowController: MemoryInspectorWindowController = makeMemoryInspectorWindowController()
    public private(set) lazy var knowledgeCollectionsWindowController: KnowledgeCollectionsWindowController = makeKnowledgeCollectionsWindowController()
    public private(set) lazy var learningHistoryWindowController: LearningHistoryWindowController = makeLearningHistoryWindowController()
    public private(set) lazy var personalitySettingsWindowController: PersonalitySettingsWindowController = makePersonalitySettingsWindowController()
    public private(set) lazy var perceptionOnboardingWindowController: PerceptionOnboardingWindowController = makePerceptionOnboardingWindowController()
    public private(set) lazy var approvalSheetWindowController: ApprovalSheetWindowController = makeApprovalSheetWindowController()
    public private(set) lazy var chatPopoverController: ChatPopoverController = makeChatPopoverController()

    public var hasScheduledMaintenanceTimer: Bool { maintenanceTimer != nil }
    public var hasScheduledRenderDemotionTimer: Bool { renderDemotionTask != nil }

    private let menuBuilder: ApplicationMenuBuilder
    private let statusItemProviderFactory: @MainActor () -> any StatusItemProviding
    private let settingsActivationHandler: ((NSWindow) -> Void)?
    private let chatPopoverActivationHandler: ((NSPanel) -> Void)?
    private let chatStreamHandler: ChatPopoverViewModel.StreamHandler?
    private let chatCancelHandler: ChatPopoverViewModel.CancelHandler?
    private let chatAgentTaskHandler: ChatPopoverViewModel.AgentTaskHandler?
    private let approvalSubmitHandler: ApprovalSheetViewModel.SubmitApprovalHandler?
    private let opensChatPopoverOnTap: Bool
    private let installPopoverEventMonitors: Bool
    private let activationPolicyApplier: (@MainActor (NSApplication.ActivationPolicy) -> Void)?
    private let quitHandler: (@MainActor () -> Void)?
    private let renderDemotionDelay: TimeInterval
    private let behaviourConfigURL: URL?
    private let startsSidecarOnLaunch: Bool
    private let shouldRegisterGlobalHotkeyOnLaunch: Bool
    private let autoTranscribeVoice: Bool
    private let isVoiceOutputEnabled: Bool
    private let ttsConfiguration: TTSConfiguration
    private let frontmostAppProvider: any FrontmostAppProviding
    private let launchAtLoginManager: any LaunchAtLoginManaging

    private var maintenanceTimer: Timer?
    private var renderDemotionTask: Task<Void, Never>?
    private var activeTranscriptionTask: Task<Void, Never>?
    private var pendingCognitiveSyncTask: Task<Void, Never>?
    private var isApplyingSettings = false
    private var isSyncingPersonalityFromSidecar = false
    private var isRunningMaintenance = false
    private var isHotkeyRegistered = false
    private var isAutoContinualCycleInFlight = false
    private var activeChatToneTalkIntensity: CGFloat?
    private var activeChatToneTTSConfig: TTSConfiguration?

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
        keychainStore: any KeychainStoring = SecurityKeychainStore(),
        statusItemProviderFactory: (@MainActor () -> any StatusItemProviding)? = nil,
        settingsActivationHandler: ((NSWindow) -> Void)? = nil,
        chatPopoverActivationHandler: ((NSPanel) -> Void)? = nil,
        chatStreamHandler: ChatPopoverViewModel.StreamHandler? = nil,
        chatCancelHandler: ChatPopoverViewModel.CancelHandler? = nil,
        chatAgentTaskHandler: ChatPopoverViewModel.AgentTaskHandler? = nil,
        opensChatPopoverOnTap: Bool = true,
        installPopoverEventMonitors: Bool = true,
        activationPolicyApplier: (@MainActor (NSApplication.ActivationPolicy) -> Void)? = nil,
        quitHandler: (@MainActor () -> Void)? = nil,
        renderDemotionDelay: TimeInterval = 0.35,
        memoryStorageURL: URL? = nil,
        behaviourConfigURL: URL? = nil,
        internalStateCheckpointURL: URL? = nil,
        sidecarConfiguration: SidecarConfiguration? = nil,
        scoreProvider: (any BehaviourScoreProvider)? = nil,
        startsSidecarOnLaunch: Bool = true,
        audioSessionEngine: AudioSessionEngine? = nil,
        routeMonitor: (any AudioRouteObserving)? = nil,
        pushToTalkHotkey: (any PushToTalkHotkeyManaging)? = nil,
        sttProvider: (any STTProvider)? = nil,
        autoTranscribeVoice: Bool? = nil,
        ttsProvider: (any TTSProvider)? = nil,
        ttsConfiguration: TTSConfiguration = TTSConfiguration(),
        enableVoiceOutput: Bool? = nil,
        perceptionTCCProvider: (any PerceptionTCCProviding)? = nil,
        frontmostAppProvider: (any FrontmostAppProviding)? = nil,
        axElementQuerier: (any AXElementQuerying)? = nil,
        axContextConfiguration: AXContextConfiguration = AXContextConfiguration(),
        screenFrameCapturer: (any ScreenFrameCapturing)? = nil,
        localTextRecognizer: (any LocalTextRecognizing)? = nil,
        screenCaptureConfiguration: ScreenCaptureConfiguration = ScreenCaptureConfiguration(),
        perceptionAuditStorageURL: URL? = nil,
        approvalSubmitHandler: ApprovalSheetViewModel.SubmitApprovalHandler? = nil,
        launchAtLoginManager: (any LaunchAtLoginManaging)? = nil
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
        self.behaviourConfigURL = behaviourConfigURL
        let loadedBehaviourConfig = behaviourConfigURL.map { BehaviourConfigLoader.load(fromFileURL: $0) }
            ?? BehaviourConfigLoader.loadDefault()

        let resolvedSupervisor = SidecarSupervisor(configuration: sidecarConfiguration ?? .discoverDefault())
        let createdRemoteProvider: RemoteNNScoreProvider?
        let resolvedScoreProvider: any BehaviourScoreProvider
        if let scoreProvider {
            createdRemoteProvider = scoreProvider as? RemoteNNScoreProvider
            resolvedScoreProvider = scoreProvider
        } else {
            let remote = RemoteNNScoreProvider(supervisor: resolvedSupervisor)
            createdRemoteProvider = remote
            resolvedScoreProvider = remote
        }
        self.sidecarSupervisor = resolvedSupervisor
        self.remoteNNScoreProvider = createdRemoteProvider
        let resolvedCheckpointURL = internalStateCheckpointURL ?? (
            memoryStorageURL?.deletingLastPathComponent().appendingPathComponent("internal_state_checkpoint.json")
            ?? SQLiteMemoryStore.defaultStorageURL().deletingLastPathComponent().appendingPathComponent("internal_state_checkpoint.json")
        )
        self.behaviorController = behaviorController ?? EchoBehaviorController(
            configLoadResult: loadedBehaviourConfig,
            scoreProvider: resolvedScoreProvider,
            windowController: windowController,
            movementController: resolvedMovement,
            interactionController: resolvedInteraction,
            internalStateCheckpointURL: resolvedCheckpointURL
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
        self.keychainStore = keychainStore
        let currentSettings = settingsStore.settings
        createdRemoteProvider?.setPolicyOptions(
            banditEnabled: currentSettings.isAdaptiveBanditScoringEnabled,
            shadowModeEnabled: currentSettings.isBehaviourShadowModeEnabled
        )
        let resolvedTCC = perceptionTCCProvider
            ?? (configuration.activationPolicy == .prohibited ? InMemoryPerceptionTCCProvider() : SystemPerceptionTCCProvider())
        let gate = PerceptionGate(
            policy: PerceptionTierPolicy(
                isTier0Enabled: currentSettings.isPerceptionTier0Enabled,
                isTier1AccessibilityEnabled: currentSettings.isPerceptionTier1Enabled,
                isTier2ScreenCaptureEnabled: currentSettings.isPerceptionTier2Enabled
            ),
            denylist: PerceptionDenylist(customBundleIDs: currentSettings.perceptionCustomDenylistBundleIDs),
            tccProvider: resolvedTCC
        )
        self.perceptionGate = gate
        let resolvedFrontmostProvider: any FrontmostAppProviding = frontmostAppProvider ?? NSWorkspaceFrontmostAppProvider()
        self.frontmostAppProvider = resolvedFrontmostProvider
        self.appContextProvider = AppContextProvider(
            perceptionGate: gate,
            frontmostAppProvider: resolvedFrontmostProvider
        )
        self.axContextReader = AXContextReader(
            configuration: axContextConfiguration,
            perceptionGate: gate,
            frontmostAppProvider: resolvedFrontmostProvider,
            axQuerier: axElementQuerier ?? SystemAXElementQuerier()
        )
        self.screenContextReader = ScreenContextReader(
            configuration: screenCaptureConfiguration,
            perceptionGate: gate,
            frontmostAppProvider: resolvedFrontmostProvider,
            frameCapturer: screenFrameCapturer ?? SingleShotCapturer(),
            textRecognizer: localTextRecognizer ?? VisionTextRecognizer()
        )
        if let perceptionAuditStorageURL {
            self.perceptionAuditLog = PerceptionPrivacyAuditLog(storageURL: perceptionAuditStorageURL)
        } else if configuration.activationPolicy == .prohibited {
            self.perceptionAuditLog = .inMemory()
        } else {
            let defaultAuditURL = SQLiteMemoryStore.defaultStorageURL()
                .deletingLastPathComponent()
                .appendingPathComponent("perception_audit.jsonl")
            self.perceptionAuditLog = PerceptionPrivacyAuditLog(storageURL: defaultAuditURL)
        }
        let resolvedRouteMonitor = routeMonitor ?? (configuration.activationPolicy == .prohibited ? nil : SystemAudioRouteMonitor())
        self.routeMonitor = resolvedRouteMonitor
        self.audioSessionEngine = audioSessionEngine ?? AudioSessionEngine(routeMonitor: resolvedRouteMonitor)
        self.pushToTalkHotkey = pushToTalkHotkey ?? CarbonPushToTalkHotkey()
        self.sttProvider = sttProvider ?? AppleSpeechSTTProvider()
        self.ttsConfiguration = ttsConfiguration
        self.speechPlaybackCoordinator = SpeechPlaybackCoordinator(
            provider: ttsProvider ?? AppleSpeechTTSProvider(),
            configuration: ttsConfiguration
        )
        self.shouldRegisterGlobalHotkeyOnLaunch = (pushToTalkHotkey != nil) || (configuration.activationPolicy != .prohibited)
        self.autoTranscribeVoice = autoTranscribeVoice ?? ((sttProvider != nil) || (configuration.activationPolicy != .prohibited))
        self.isVoiceOutputEnabled = enableVoiceOutput ?? ((ttsProvider != nil) || (configuration.activationPolicy != .prohibited))
        self.startsSidecarOnLaunch = startsSidecarOnLaunch
        self.statusItemProviderFactory = statusItemProviderFactory ?? { SystemStatusItemAdapter() }
        self.settingsActivationHandler = settingsActivationHandler
        self.chatPopoverActivationHandler = chatPopoverActivationHandler
        self.chatStreamHandler = chatStreamHandler
        self.chatCancelHandler = chatCancelHandler
        self.chatAgentTaskHandler = chatAgentTaskHandler
        self.approvalSubmitHandler = approvalSubmitHandler
        self.launchAtLoginManager = launchAtLoginManager
            ?? (configuration.activationPolicy == .prohibited ? InMemoryLaunchAtLoginManager() : SMAppServiceLaunchAtLoginManager())
        self.opensChatPopoverOnTap = opensChatPopoverOnTap
        self.installPopoverEventMonitors = installPopoverEventMonitors
        self.activationPolicyApplier = activationPolicyApplier
        self.quitHandler = quitHandler
        self.renderDemotionDelay = max(0.0, renderDemotionDelay)
        super.init()

        self.sidecarSupervisor.onConnectionStateChanged = { [weak self] state in
            self?.statusBarController?.refresh()
            if state == .healthy {
                self?.syncCognitiveConfigToSidecar(clearKey: false)
                self?.syncPolicyDeltasFromSidecar()
                self?.syncPersonalityFromSidecar()
            }
        }
        self.sidecarSupervisor.onEventReceived = { [weak self] event in
            self?.handleSidecarEvent(event)
        }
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
                self?.chatPopoverController.repositionIfOpen()
            case .ended:
                self?.persistCurrentWindowOriginIfVisible()
                self?.chatPopoverController.repositionIfOpen()
                self?.synchronizeRenderPacing(immediate: false)
            }
        }
        interactionController.onInteractionEvent = { [weak self, weak renderer, weak behaviorController] event in
            if case .cursorGazeUpdated = event, behaviorController?.allowsCursorGaze == false {
                return
            }
            renderer?.scene?.animationCoordinator.handleInteractionEvent(event)
            behaviorController?.handleInteractionEvent(event)
            switch event {
            case .hoverChanged(let isHovering):
                self?.synchronizeRenderPacing(immediate: isHovering)
                self?.statusBarController?.refresh()
            case .cursorGazeUpdated, .dragStarted:
                self?.synchronizeRenderPacing(immediate: true)
            case .tapTriggered:
                self?.synchronizeRenderPacing(immediate: true)
                if self?.opensChatPopoverOnTap == true {
                    self?.toggleChatPopover()
                }
            case .dragEnded:
                self?.persistCurrentWindowOriginIfVisible()
                self?.chatPopoverController.repositionIfOpen()
                if let self, self.chatPopoverController.isPopoverOpen {
                    let targetPhase = self.chatPopoverController.activeViewModel?.phase ?? .listening
                    self.syncBehaviorToChatPhase(targetPhase, talkIntensity: nil)
                }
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
            case .listeningIntensityUpdated, .talkingIntensityUpdated:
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
        behaviorController.onFeedbackSignalCaptured = { [weak self] signal in
            self?.forwardDesktopFeedbackSignal(signal)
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
        activityMonitor.onSnapshotUpdated = { [weak behaviorController] snapshot in
            behaviorController?.handleTypingInactivityUpdated(snapshot.typingInactivityDuration)
        }
        renderer.scene?.animationCoordinator.onTapReactionCompleted = { [weak self, weak interactionController, weak behaviorController] in
            interactionController?.completeTapReaction()
            behaviorController?.handleTapReactionCompleted()
            if let self, self.chatPopoverController.isPopoverOpen {
                let targetPhase = self.chatPopoverController.activeViewModel?.phase ?? .listening
                self.syncBehaviorToChatPhase(targetPhase, talkIntensity: nil)
            }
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
                self?.chatPopoverController.repositionIfOpen()
            } else {
                self?.chatPopoverController.close()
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
        installAudioSessionCallbacks()
        speechPlaybackCoordinator.updateConfiguration(effectiveTTSConfiguration(from: initialSettings))
        syncPushToTalkHotkeyRegistration(for: initialSettings)
        if startsSidecarOnLaunch {
            sidecarSupervisor.startInBackground()
        }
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
            if !isSyncingPersonalityFromSidecar {
                pushPresetToSidecarIfHealthy(settings.personalityPreset)
            }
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
        if !settings.isEmotionAwarenessEnabled || !settings.isVoiceEnabled || settings.isVoiceMuted {
            activeChatToneTTSConfig = nil
        }
        speechPlaybackCoordinator.updateConfiguration(effectiveTTSConfiguration(from: settings))
        if !settings.isVoiceEnabled || settings.isVoiceMuted {
            speechPlaybackCoordinator.interruptImmediately()
        }
        if !settings.isVoiceEnabled && audioSessionEngine.state == .listening {
            cancelVoiceCapture()
        }
        syncPushToTalkHotkeyRegistration(for: settings)
        perceptionGate.updatePolicy(
            PerceptionTierPolicy(
                isTier0Enabled: settings.isPerceptionTier0Enabled,
                isTier1AccessibilityEnabled: settings.isPerceptionTier1Enabled,
                isTier2ScreenCaptureEnabled: settings.isPerceptionTier2Enabled
            )
        )
        perceptionGate.updateCustomDenylist(settings.perceptionCustomDenylistBundleIDs)
        remoteNNScoreProvider?.setPolicyOptions(
            banditEnabled: settings.isAdaptiveBanditScoringEnabled,
            shadowModeEnabled: settings.isBehaviourShadowModeEnabled
        )
        synchronizeRenderPacing(immediate: true)
        syncCognitiveConfigToSidecar(clearKey: false)
    }

    private func effectiveTTSConfiguration(from settings: EchoSettings) -> TTSConfiguration {
        let resolvedVoice = settings.preferredVoiceIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedVolume: Float = (settings.isVoiceEnabled && !settings.isVoiceMuted)
            ? ttsConfiguration.volume
            : 0.0
        return TTSConfiguration(
            voiceIdentifier: resolvedVoice.isEmpty ? ttsConfiguration.voiceIdentifier : resolvedVoice,
            rate: ttsConfiguration.rate,
            pitchMultiplier: ttsConfiguration.pitchMultiplier,
            volume: resolvedVolume,
            bargeInRmsFloor: ttsConfiguration.bargeInRmsFloor
        )
    }

    private func syncPushToTalkHotkeyRegistration(for settings: EchoSettings) {
        let shouldBeRegistered = shouldRegisterGlobalHotkeyOnLaunch
            && settings.isVoiceEnabled
            && settings.pushToTalkShortcutEnabled
        if shouldBeRegistered && !isHotkeyRegistered {
            isHotkeyRegistered = pushToTalkHotkey.register(
                combo: .optionSpace,
                onPressed: { [weak self] in
                    Task { @MainActor in
                        await self?.startVoiceCapture()
                    }
                },
                onReleased: { [weak self] in
                    self?.stopVoiceCaptureIfActive()
                }
            )
        } else if !shouldBeRegistered && isHotkeyRegistered {
            pushToTalkHotkey.unregister()
            isHotkeyRegistered = false
        }
    }

    /// Synchronizes non-secret LLM routing preferences and RAM-only Keychain secret to `echo_core` over UDS (`G1`).
    public func syncCognitiveConfigToSidecar(clearKey: Bool) {
        guard sidecarSupervisor.connectionState == .healthy else {
            return
        }
        let current = settingsStore.settings
        let provider = LLMProviderKind(rawValue: current.llmProviderId) ?? .ollamaLocal
        let storedKey: String? = clearKey
            ? nil
            : (provider.supportsOptionalAPIKey ? (try? keychainStore.readAPIKey(for: provider)) : nil)
        let customBase = current.llmCustomBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedBase = customBase.isEmpty ? provider.defaultBaseURL : customBase

        let fallbackKind: LLMProviderKind? = {
            let token = current.llmFallbackProviderId.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !token.isEmpty else { return nil }
            return LLMProviderKind(rawValue: token)
        }()
        let fallbackKey: String? = fallbackKind.flatMap { fb in
            fb.supportsOptionalAPIKey ? (try? keychainStore.readAPIKey(for: fb)) : nil
        }

        let request = BridgeCognitiveConfigRequest(
            provider: provider.rawValue,
            defaultTier: current.llmDefaultTier,
            fastModel: current.llmFastModel,
            reasoningModel: current.llmReasoningModel,
            baseUrl: resolvedBase,
            apiKey: storedKey,
            clearApiKey: clearKey,
            fallbackProvider: fallbackKind?.rawValue,
            fallbackFastModel: fallbackKind?.defaultFastModel,
            fallbackReasoningModel: fallbackKind?.defaultReasoningModel,
            fallbackBaseUrl: fallbackKind?.defaultBaseURL,
            fallbackApiKey: fallbackKey,
            clearFallbackApiKey: false
        )
        let client = sidecarSupervisor.udsClient
        let previousTask = pendingCognitiveSyncTask
        pendingCognitiveSyncTask = Task {
            _ = await previousTask?.value
            _ = try? await client.configureCognitive(request)
        }
    }

    /// Synchronizes active Stage 3 policy deltas from `echo_core` over UDS on startup/reconnect (`PHASE-J J2`).
    public func syncPolicyDeltasFromSidecar() {
        guard sidecarSupervisor.connectionState == .healthy else {
            return
        }
        let client = sidecarSupervisor.udsClient
        Task { [weak self] in
            guard let response = try? await client.fetchPolicyDeltas() else { return }
            let domainDeltas = response.items.map { $0.toBehaviourPolicyDelta() }
            await MainActor.run {
                self?.behaviorController.applyPolicyDeltas(domainDeltas)
            }
        }
    }

    /// Synchronizes persisted `PersonalityBehaviourPriors` from `echo_core` over UDS (`PHASE-K K1`/`K3`).
    public func syncPersonalityFromSidecar() {
        guard sidecarSupervisor.connectionState == .healthy else {
            return
        }
        let client = sidecarSupervisor.udsClient
        Task { [weak self] in
            guard let response = try? await client.fetchPersonalityState() else { return }
            let domainPriors = response.priors.toDomainPriors()
            let presetID = response.profile.preset
            await MainActor.run {
                self?.applyPersonalityUpdateFromSidecar(presetID: presetID, priors: domainPriors)
            }
        }
    }

    /// Handles incoming WebSocket `/v1/events` messages from `echo_core` (`J2`/`K1`/`K3` live `WS` push).
    public func handleSidecarEvent(_ event: BridgeEventMessage) {
        if let update = event.decodePolicyDeltaUpdate() {
            let domainDeltas = update.activeDeltas.map { $0.toBehaviourPolicyDelta() }
            behaviorController.applyPolicyDeltas(domainDeltas)
        } else if let personalityUpdate = event.decodePersonalityUpdated() {
            applyPersonalityUpdateFromSidecar(
                presetID: personalityUpdate.profile.preset,
                priors: personalityUpdate.priors.toDomainPriors()
            )
        } else if let approvalRequest = event.decodeAgentApprovalRequested() {
            presentAgentApprovalRequest(approvalRequest)
        } else if let approvalResolved = event.decodeAgentApprovalResolved() {
            approvalSheetWindowController.handleRemoteResolution(requestId: approvalResolved.requestId)
        } else if let taskStatus = event.decodeAgentTaskStatus() {
            let mapped = AgentTaskPresenceState(wireStatus: taskStatus.status)
            behaviorController.updateAgentTaskState(mapped)
        }
    }

    /// Presents ECHO's native Approval Sheet for a pending Tier 2/3 action (`PHASE-N N2`).
    public func presentAgentApprovalRequest(_ request: BridgeAgentApprovalRequestPayload) {
        approvalSheetWindowController.present(request: request)
    }

    private func applyPersonalityUpdateFromSidecar(
        presetID: String,
        priors: PersonalityBehaviourPriors
    ) {
        behaviorController.applyPersonalityPriors(priors)
        if let mapped = PersonalityPreset(rawValue: presetID),
           behaviorController.personalityCoordinator.profile.preset != mapped {
            isSyncingPersonalityFromSidecar = true
            behaviorController.setPersonalityPreset(mapped)
            renderer.scene?.animationCoordinator.updateReactionIntensity(
                behaviorController.activePresencePolicy.reactionIntensity
            )
            if !isApplyingSettings {
                isApplyingSettings = true
                settingsStore.update { $0.personalityPreset = mapped }
                isApplyingSettings = false
            }
            isSyncingPersonalityFromSidecar = false
        }
        statusBarController?.refresh()
        personalitySettingsWindowController.activeViewModel?.refreshInternalState()
    }

    private func pushPresetToSidecarIfHealthy(_ preset: PersonalityPreset) {
        guard sidecarSupervisor.connectionState == .healthy else {
            return
        }
        let client = sidecarSupervisor.udsClient
        let rawPreset = preset.rawValue
        Task {
            _ = try? await client.updatePersonalityState(
                BridgePersonalityUpdateRequest(preset: rawPreset)
            )
        }
    }

    private func forwardDesktopFeedbackSignal(_ signal: ImplicitDesktopFeedbackSignal) {
        guard sidecarSupervisor.connectionState == .healthy else {
            return
        }
        let request = BridgeLearningApplyRequest(
            desktopSignal: BridgeDesktopFeedbackSignalPayload(
                cueKind: signal.cueKind.rawValue,
                relatedBehaviour: signal.relatedBehaviour.rawValue,
                elapsedSeconds: signal.elapsedSecondsSinceAction,
                contextCategory: signal.contextCategoryName,
                confidence: signal.confidence,
                polarity: signal.polarity
            ),
            source: "desktop_interaction"
        )
        let client = sidecarSupervisor.udsClient
        Task {
            _ = try? await client.applyLearningFeedback(request)
        }
    }

    public func toggleDesktopVisibility() {
        settingsStore.update { $0.isDesktopPresenceVisible.toggle() }
    }

    public func toggleAutonomousBehavior() {
        settingsStore.update { $0.isAutonomousBehaviorEnabled.toggle() }
    }

    public func toggleVoiceMute() {
        settingsStore.update { $0.isVoiceMuted.toggle() }
    }

    public func repositionToDefault() {
        windowController.repositionToDefault()
        persistCurrentWindowOriginIfVisible()
        chatPopoverController.repositionIfOpen()
        statusBarController?.refresh()
    }

    public func clearSavedWindowOrigin() {
        settingsStore.update { $0.savedWindowOrigin = nil }
        windowController.repositionToDefault()
        chatPopoverController.repositionIfOpen()
        statusBarController?.refresh()
    }

    /// Interrupts active TTS playback and active LLM SSE streaming immediately (<150 ms) and enters `.listen` (`PHASE-L L3`).
    public func triggerBargeIn() {
        speechPlaybackCoordinator.interruptImmediately()
        activeTranscriptionTask?.cancel()
        activeTranscriptionTask = nil
        chatPopoverController.activeViewModel?.cancelActiveTurn(returnToListening: true)
        _ = behaviorController.beginListening(allowDuringHover: true)
        statusBarController?.refresh()
    }

    /// Cancels active voice capture, stops TTS, wipes RAM buffers, and releases listen state (`L1`/`L2`/`L3`).
    public func cancelVoiceCapture() {
        speechPlaybackCoordinator.interruptImmediately()
        activeTranscriptionTask?.cancel()
        activeTranscriptionTask = nil
        audioSessionEngine.cancelSession()
        chatPopoverController.activeViewModel?.finishVoiceTranscriptionWithEmptyOrNoise()
        if chatPopoverController.activeViewModel?.isSending != true {
            _ = behaviorController.endExpressiveSession(immediate: false)
        }
        statusBarController?.refresh()
    }

    /// Starts mic TCC permission check + volatile RAM capture; interrupts active speech/SSE immediately on barge-in (`L1`/`L3`).
    @discardableResult
    public func startVoiceCapture() async -> MicrophonePermissionOutcome {
        guard settingsStore.settings.isVoiceEnabled else {
            let outcome = MicrophonePermissionOutcome(
                status: .denied,
                isGranted: false,
                recoveryMessage: "Voice Mode is disabled in ECHO Settings.",
                systemSettingsURL: nil
            )
            chatPopoverController.activeViewModel?.setVoiceCaptureState(
                isCapturing: false,
                level: 0.0,
                recoveryMessage: outcome.recoveryMessage,
                recoveryURL: nil
            )
            statusBarController?.refresh()
            return outcome
        }
        if speechPlaybackCoordinator.isSpeaking || chatPopoverController.activeViewModel?.isSending == true {
            triggerBargeIn()
        }
        if audioSessionEngine.state == .listening {
            return MicrophonePermissionOutcome(status: .authorized, isGranted: true)
        }
        openChatPopover()
        let outcome = await audioSessionEngine.startSession()
        if outcome.isGranted {
            _ = behaviorController.beginListening(allowDuringHover: true)
            chatPopoverController.activeViewModel?.setVoiceCaptureState(isCapturing: true, level: 0.0)
        } else {
            chatPopoverController.activeViewModel?.setVoiceCaptureState(
                isCapturing: false,
                level: 0.0,
                recoveryMessage: outcome.recoveryMessage,
                recoveryURL: outcome.systemSettingsURL
            )
        }
        statusBarController?.refresh()
        return outcome
    }

    /// Stops active voice capture cleanly and returns the volatile RAM audio payload (`L1`).
    @discardableResult
    public func stopVoiceCaptureIfActive() -> CapturedAudioBuffer? {
        guard audioSessionEngine.state == .listening else {
            return nil
        }
        let buffer = audioSessionEngine.stopSession()
        chatPopoverController.activeViewModel?.setVoiceCaptureState(isCapturing: false, level: 0.0)
        if !autoTranscribeVoice, chatPopoverController.activeViewModel?.isSending != true {
            _ = behaviorController.endExpressiveSession(immediate: false)
        }
        statusBarController?.refresh()
        return buffer
    }

    /// Toggles microphone capture from the popover mic button (`L1`).
    public func toggleVoiceCapture() async {
        if audioSessionEngine.state == .listening {
            _ = stopVoiceCaptureIfActive()
        } else {
            _ = await startVoiceCapture()
        }
    }

    private func installAudioSessionCallbacks() {
        audioSessionEngine.onEnvelopeLevelUpdated = { [weak self] level in
            Task { @MainActor [weak self] in
                guard let self, self.audioSessionEngine.state == .listening else { return }
                _ = self.behaviorController.updateListeningIntensity(CGFloat(level))
            }
        }
        audioSessionEngine.onRouteRecovered = { [weak self] reason, succeeded in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if succeeded {
                    self.synchronizeRenderPacing(immediate: true)
                } else {
                    let message = self.audioSessionEngine.lastErrorDescription
                        ?? "Audio device changed (\(reason.rawValue)) and capture could not recover."
                    self.chatPopoverController.activeViewModel?.setVoiceCaptureState(
                        isCapturing: false,
                        level: 0.0,
                        recoveryMessage: message,
                        recoveryURL: nil
                    )
                    if self.chatPopoverController.activeViewModel?.isSending != true,
                       self.behaviorController.activeExpressionSession == .listening {
                        _ = self.behaviorController.endExpressiveSession(immediate: false)
                    }
                }
                self.statusBarController?.refresh()
            }
        }
        speechPlaybackCoordinator.onEnvelopeLevelUpdated = { [weak self] level in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let voiceAllowed = self.isVoiceOutputEnabled
                    && self.settingsStore.settings.isVoiceEnabled
                    && !self.settingsStore.settings.isVoiceMuted
                _ = self.behaviorController.updateTalkingIntensity(voiceAllowed ? CGFloat(level) : 0.0)
            }
        }
        audioSessionEngine.onMetricsUpdated = { [weak self] metrics in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let speakingOrStreaming = self.speechPlaybackCoordinator.isSpeaking
                    || (self.chatPopoverController.activeViewModel?.isSending ?? false)
                // Barge-in during playback requires crossing the speaker-echo safety floor.
                if speakingOrStreaming && metrics.isSpeechDetected && metrics.rms >= self.ttsConfiguration.bargeInRmsFloor {
                    self.triggerBargeIn()
                }
                guard self.audioSessionEngine.state == .listening else { return }
                self.chatPopoverController.activeViewModel?.setVoiceCaptureState(
                    isCapturing: true,
                    level: metrics.rms
                )
            }
        }
        audioSessionEngine.onSessionEnded = { [weak self] state, buffer in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.chatPopoverController.activeViewModel?.setVoiceCaptureState(
                    isCapturing: false,
                    level: 0.0
                )
                let endedNormally = (state == .endedSpeechDetected || state == .endedSilenceTimeout)
                guard self.autoTranscribeVoice, endedNormally else {
                    if self.chatPopoverController.activeViewModel?.isSending != true,
                       self.behaviorController.activeExpressionSession == .listening {
                        _ = self.behaviorController.endExpressiveSession(immediate: false)
                    }
                    self.statusBarController?.refresh()
                    return
                }

                guard !buffer.samples.isEmpty, buffer.peakRMS >= 0.008 else {
                    self.chatPopoverController.activeViewModel?.finishVoiceTranscriptionWithEmptyOrNoise()
                    if self.chatPopoverController.activeViewModel?.isSending != true,
                       self.behaviorController.activeExpressionSession == .listening {
                        _ = self.behaviorController.endExpressiveSession(immediate: false)
                    }
                    self.statusBarController?.refresh()
                    return
                }

                self.activeTranscriptionTask?.cancel()
                self.activeTranscriptionTask = Task { @MainActor [weak self] in
                    await self?.transcribeAndSubmitCapturedAudio(buffer)
                }
            }
        }
    }

    /// Streams partial transcripts into `ChatPopoverViewModel` and feeds meaningful final utterances to `CognitiveEngine` (`L2`).
    public func transcribeAndSubmitCapturedAudio(_ buffer: CapturedAudioBuffer) async {
        defer {
            activeTranscriptionTask = nil
            statusBarController?.refresh()
        }

        guard let vm = chatPopoverController.activeViewModel else { return }
        var latestTranscript = ""

        do {
            for try await segment in sttProvider.transcribeStream(audio: buffer, localeIdentifier: nil) {
                if Task.isCancelled { return }
                latestTranscript = segment.text
                vm.updatePartialTranscript(segment.text)
            }
            if Task.isCancelled { return }
            _ = vm.submitVoiceTranscript(latestTranscript, peakRMS: buffer.peakRMS)
            if !vm.isSending {
                _ = behaviorController.endExpressiveSession(immediate: false)
            }
        } catch let sttError as STTProviderError {
            switch sttError {
            case .permissionDenied(let message, let recoveryURL):
                vm.setVoiceCaptureState(
                    isCapturing: false,
                    level: 0.0,
                    recoveryMessage: message,
                    recoveryURL: recoveryURL
                )
            case .emptyAudio, .cancelled:
                vm.finishVoiceTranscriptionWithEmptyOrNoise()
            case .recognizerUnavailable(let message), .transcriptionFailed(let message):
                vm.finishVoiceTranscriptionWithEmptyOrNoise()
                vm.setVoiceCaptureState(isCapturing: false, level: 0.0, recoveryMessage: message)
            }
            if !vm.isSending {
                _ = behaviorController.endExpressiveSession(immediate: false)
            }
        } catch {
            vm.finishVoiceTranscriptionWithEmptyOrNoise()
            if !vm.isSending {
                _ = behaviorController.endExpressiveSession(immediate: false)
            }
        }
    }

    /// Opens the anchored conversation popover beside ECHO.
    public func openChatPopover() {
        if !windowController.isVisible {
            windowController.show()
        }
        chatPopoverController.open()
    }

    /// Closes the anchored conversation popover and returns ECHO to calm idle behavior.
    public func closeChatPopover() {
        chatPopoverController.close()
    }

    /// Toggles the anchored conversation popover beside ECHO.
    public func toggleChatPopover() {
        if chatPopoverController.isPopoverOpen {
            closeChatPopover()
        } else {
            openChatPopover()
        }
    }

    /// Computes a bounded `[0.36, 0.84]` conversational talk intensity calibrated from GoEmotions tone (`EQ4.2`).
    public static func calibratedTalkIntensity(baseIntensity: CGFloat?, for primaryEmotion: String?) -> CGFloat {
        let base = min(0.84, max(0.36, baseIntensity ?? 0.52))
        guard let normalized = primaryEmotion?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !normalized.isEmpty else {
            return base
        }
        let gentleTones: Set<String> = [
            "sadness", "grief", "disappointment", "fear", "nervousness", "remorse", "embarrassment",
        ]
        let upbeatTones: Set<String> = [
            "joy", "excitement", "gratitude", "admiration", "amusement", "love", "pride", "optimism",
        ]
        let engagedTones: Set<String> = [
            "curiosity", "confusion", "realization", "surprise", "desire",
        ]
        if gentleTones.contains(normalized) {
            return min(base, 0.38)
        }
        if upbeatTones.contains(normalized) {
            return max(base, 0.68)
        }
        if engagedTones.contains(normalized) {
            return max(base, 0.56)
        }
        return base
    }

    /// Applies subtle, bounded chat-session talk & TTS prosody calibration from GoEmotions metadata without touching idle loops.
    public func handleChatEmotionTone(_ tone: BridgeEmotionToneMetadata) {
        activeChatToneTalkIntensity = Self.calibratedTalkIntensity(
            baseIntensity: nil,
            for: tone.primaryEmotion
        )
        let currentSettings = settingsStore.settings
        guard currentSettings.isEmotionAwarenessEnabled else {
            return
        }
        let baselineTTS = effectiveTTSConfiguration(from: currentSettings)
        let calibratedTTS = TTSConfiguration.calibrated(
            from: baselineTTS,
            emotion: tone.primaryEmotion,
            sessionTrend: tone.sessionTrend
        )
        activeChatToneTTSConfig = calibratedTTS
        speechPlaybackCoordinator.updateConfiguration(calibratedTTS)
    }

    /// Synchronizes `EchoBehaviorController` expressive sessions to the active chat popover phase.
    public func syncBehaviorToChatPhase(_ phase: ChatConversationPhase, talkIntensity: CGFloat?) {
        switch phase {
        case .idle:
            activeChatToneTalkIntensity = nil
            if activeChatToneTTSConfig != nil {
                activeChatToneTTSConfig = nil
                speechPlaybackCoordinator.updateConfiguration(
                    effectiveTTSConfiguration(from: settingsStore.settings)
                )
            }
            _ = behaviorController.endExpressiveSession(immediate: false)
        case .listening:
            activeChatToneTalkIntensity = nil
            if activeChatToneTTSConfig != nil {
                activeChatToneTTSConfig = nil
                speechPlaybackCoordinator.updateConfiguration(
                    effectiveTTSConfiguration(from: settingsStore.settings)
                )
            }
            let animState = renderer.scene?.animationCoordinator.state
            if animState != .animating(.interactionTapReact) {
                _ = behaviorController.beginListening(allowDuringHover: true)
            }
        case .thinking:
            _ = behaviorController.beginThinking(allowDuringHover: true)
        case .talking:
            let base = talkIntensity ?? 0.52
            let resolvedIntensity: CGFloat
            if let toneTarget = activeChatToneTalkIntensity {
                resolvedIntensity = min(0.84, max(0.36, (base * 0.65) + (toneTarget * 0.35)))
            } else {
                resolvedIntensity = base
            }
            _ = behaviorController.startTalking(intensity: resolvedIntensity, allowDuringHover: true)
        }
        statusBarController?.refresh()
        settingsWindowController.activeViewModel?.refreshExpressionPreviewState()
    }

    public func openSettings(tab: SettingsTab = .presence) {
        settingsWindowController.open(tab: tab)
    }

    public func openBehaviourInspector() {
        behaviourInspectorWindowController.open()
    }

    public func openMemoryInspector() {
        memoryInspectorWindowController.open()
    }

    public func openKnowledgeCollections() {
        knowledgeCollectionsWindowController.open()
    }

    public func openLearningHistory() {
        learningHistoryWindowController.open()
    }

    public func openPersonalitySettings() {
        personalitySettingsWindowController.open()
    }

    public func openPerceptionSettings() {
        perceptionOnboardingWindowController.open()
    }

    /// Updates the unmistakable visual `"Perceiving"` indicator on both character rig and tray (`PHASE-M M4`).
    public func setPerceivingIndicatorActive(_ active: Bool) {
        isPerceivingActive = active
        renderer.scene?.animationCoordinator.setPerceivingActive(active)
        statusBarController?.refresh()
        onPerceivingStateChanged?(active)
    }

    /// Reads Tier 0 foreground app metadata strictly on demand through `PerceptionGate` (`M2`, audited `M4`).
    public func captureOnDemandTier0Context() async -> PerceptionReadOutcome<Tier0AppContextSnapshot> {
        let outcome = await appContextProvider.readCurrentContext()
        let frontmost = await frontmostAppProvider.currentFrontmostApplication()
        switch outcome {
        case .captured(let snapshot):
            recordPerceptionAudit(
                tier: .tier0AppMetadata,
                appName: snapshot.applicationName ?? frontmost?.localizedName,
                bundleIdentifier: snapshot.bundleIdentifier ?? frontmost?.bundleIdentifier,
                outcome: .captured
            )
        default:
            recordPerceptionAudit(
                tier: .tier0AppMetadata,
                appName: frontmost?.localizedName,
                bundleIdentifier: frontmost?.bundleIdentifier,
                outcome: mapAuditOutcome(from: outcome)
            )
        }
        return outcome
    }

    /// Reads secret-redacted Tier 1 focused window title & selection strictly on demand through `PerceptionGate` (`M2`, `M4`).
    public func captureOnDemandTier1Context() async -> PerceptionReadOutcome<Tier1AXContextSnapshot> {
        setPerceivingIndicatorActive(true)
        defer { setPerceivingIndicatorActive(false) }

        let outcome = await axContextReader.captureFocusedContext()
        let frontmost = await frontmostAppProvider.currentFrontmostApplication()
        switch outcome {
        case .captured(let snapshot):
            recordPerceptionAudit(
                tier: .tier1AccessibilityText,
                appName: snapshot.applicationName ?? frontmost?.localizedName,
                bundleIdentifier: snapshot.bundleIdentifier ?? frontmost?.bundleIdentifier,
                outcome: .captured,
                redactionCount: snapshot.redactionCount
            )
        default:
            recordPerceptionAudit(
                tier: .tier1AccessibilityText,
                appName: frontmost?.localizedName,
                bundleIdentifier: frontmost?.bundleIdentifier,
                outcome: mapAuditOutcome(from: outcome)
            )
        }
        return outcome
    }

    /// Captures one frame and runs secret-redacted local Apple `Vision` OCR strictly on demand (`M3`, `M4`).
    public func captureOnDemandTier2Context() async -> PerceptionReadOutcome<Tier2ScreenContextSnapshot> {
        setPerceivingIndicatorActive(true)
        defer { setPerceivingIndicatorActive(false) }

        let outcome = await screenContextReader.captureScreenOCRContext()
        let frontmost = await frontmostAppProvider.currentFrontmostApplication()
        switch outcome {
        case .captured(let snapshot):
            recordPerceptionAudit(
                tier: .tier2ScreenCapture,
                appName: snapshot.applicationName ?? frontmost?.localizedName,
                bundleIdentifier: snapshot.bundleIdentifier ?? frontmost?.bundleIdentifier,
                outcome: .captured,
                redactionCount: snapshot.redactionCount
            )
        default:
            recordPerceptionAudit(
                tier: .tier2ScreenCapture,
                appName: frontmost?.localizedName,
                bundleIdentifier: frontmost?.bundleIdentifier,
                outcome: mapAuditOutcome(from: outcome)
            )
        }
        return outcome
    }

    /// Captures and encodes a cropped/downscaled RAM JPEG strictly under dual opt-in + per-request consent (`PHASE-M M4`).
    public func captureOnDemandMultimodalImage(
        perRequestConsent: Bool,
        cropNormalizedRect: CGRect? = nil,
        maxDimension: Int = 1024,
        jpegQuality: Double = 0.72
    ) async -> PerceptionReadOutcome<Tier2MultimodalImagePayload> {
        setPerceivingIndicatorActive(true)
        defer { setPerceivingIndicatorActive(false) }

        let settingsOptIn = settingsStore.settings.isPerceptionMultimodalConsentEnabled
        let outcome = await screenContextReader.captureConsentedMultimodalImage(
            settingsOptInEnabled: settingsOptIn,
            perRequestConsent: perRequestConsent,
            cropNormalizedRect: cropNormalizedRect,
            maxDimension: maxDimension,
            jpegQuality: jpegQuality
        )
        let frontmost = await frontmostAppProvider.currentFrontmostApplication()
        switch outcome {
        case .captured(let payload):
            recordPerceptionAudit(
                tier: .tier2ScreenCapture,
                appName: payload.applicationName ?? frontmost?.localizedName,
                bundleIdentifier: payload.bundleIdentifier ?? frontmost?.bundleIdentifier,
                outcome: .captured,
                usedMultimodalImage: true
            )
        default:
            recordPerceptionAudit(
                tier: .tier2ScreenCapture,
                appName: frontmost?.localizedName,
                bundleIdentifier: frontmost?.bundleIdentifier,
                outcome: mapAuditOutcome(from: outcome),
                usedMultimodalImage: true
            )
        }
        return outcome
    }

    private func mapAuditOutcome<Snapshot>(from outcome: PerceptionReadOutcome<Snapshot>) -> PerceptionAuditOutcome {
        switch outcome {
        case .captured:
            return .captured
        case .blocked(let decision):
            switch decision.blockReason {
            case .denylistedApplication, .privateWindowDetected:
                return .blockedByDenylist
            case .tierDisabled, .none:
                return .blockedByUserSetting
            case .multimodalConsentRequired:
                return .blockedByConsent
            case .permissionDenied:
                return .blockedByTCC
            }
        case .timedOut:
            return .timedOut
        case .unavailable:
            return .unavailable
        }
    }

    private func recordPerceptionAudit(
        tier: PerceptionTier,
        appName: String?,
        bundleIdentifier: String?,
        outcome: PerceptionAuditOutcome,
        usedMultimodalImage: Bool = false,
        redactionCount: Int = 0
    ) {
        let entry = perceptionAuditLog.record(
            PerceptionAuditEntry(
                tier: tier,
                appName: appName,
                bundleIdentifier: bundleIdentifier,
                outcome: outcome,
                usedMultimodalImage: usedMultimodalImage,
                redactionCount: redactionCount
            )
        )
        if sidecarSupervisor.connectionState == .healthy {
            let client = sidecarSupervisor.udsClient
            let request = BridgePerceptionAuditEventRequest(
                eventId: entry.id,
                timestamp: entry.timestamp,
                tier: entry.tier,
                appName: entry.appName,
                bundleIdentifier: entry.bundleIdentifier,
                outcome: entry.outcome.rawValue,
                usedMultimodalImage: entry.usedMultimodalImage,
                redactionCount: entry.redactionCount
            )
            Task.detached(priority: .utility) {
                _ = try? await client.recordPerceptionAuditEvent(request)
            }
        }
    }

    public func currentBehaviourInspectorSnapshot() -> BehaviourInspectorSnapshot {
        let now = Date()
        let arb = behaviorController.arbitrator
        var remainingCooldowns: [BehaviourID: TimeInterval] = [:]
        for (id, until) in arb.cooldownUntilByBehaviour where until > now {
            remainingCooldowns[id] = until.timeIntervalSince(now)
        }
        let memoryDiag = (try? memoryCoordinator.reviewQueueDiagnostics()) ?? MemoryReviewDiagnostics(
            pendingCount: 0,
            maxPendingItems: memoryCoordinator.configuration.maxPendingReviewItems,
            rejectedEnqueueCountSinceLaunch: memoryCoordinator.rejectedReviewEnqueueCountSinceLaunch
        )
        let activeCount = (try? memoryCoordinator.listMemories(includeArchived: false).count) ?? 0
        let isDegradedMemory: Bool
        switch memoryCoordinator.storeStatus {
        case .persistentSQLite:
            isDegradedMemory = false
        case .ephemeralFallback:
            isDegradedMemory = true
        }
        let animCoord = renderer.scene?.animationCoordinator
        let animSummary = animCoord.map { "\($0.state) (\($0.posture.rawValue))" } ?? "detached"

        return BehaviourInspectorSnapshot(
            capturedAt: now,
            presenceMode: behaviorController.mode,
            currentDirective: arb.currentDirective,
            activePostureIntent: behaviorController.activePostureIntent,
            activeExpressionSession: behaviorController.activeExpressionSession,
            isGreetingActive: behaviorController.isGreetingActive,
            lastGreetTimestamp: behaviorController.lastGreetTimestamp,
            cooldownUntil: behaviorController.cooldownUntil,
            effectiveDecisionCadenceHz: behaviorController.effectiveDecisionCadenceHz,
            safetyDecision: behaviorController.currentSafetyGateDecision,
            isQuietModeEnabled: behaviorController.isQuietModeEnabled,
            typingInactivitySeconds: behaviorController.currentTypingInactivitySeconds,
            typingSuppressionWindow: behaviorController.safetyGateConfiguration.typingSuppressionWindow,
            feasibilityResult: behaviorController.lastFeasibilityResult,
            cooldownRemainingByBehaviour: remainingCooldowns,
            internalState: behaviorController.internalState,
            utilityBreakdown: behaviorController.lastUtilityBreakdown,
            hysteresisResult: behaviorController.lastHysteresisResult,
            hysteresisSwitchThreshold: behaviorController.arbitratorConfiguration.hysteresis.switchThreshold,
            interruptionFrames: arb.interruptionStack.frames,
            lastPopOutcome: arb.lastPopOutcome,
            configLoadResult: behaviorController.configLoadResult,
            isTelemetryEnabled: behaviorController.telemetryLogger.configuration.isEnabled,
            telemetryPendingCount: behaviorController.telemetryLogger.pendingCount,
            telemetryWrittenCount: behaviorController.telemetryLogger.writtenRecordCount,
            telemetryLogPath: behaviorController.telemetryLogger.logFileURL?.path,
            lastTelemetryOutcome: behaviorController.lastTelemetryRecord?.outcome,
            desktopContext: behaviorController.currentContext,
            contextRule: behaviorController.activeBehaviorRule,
            activityState: behaviorController.currentActivityState,
            isActivityMonitoringEnabled: activityMonitor.isMonitoring,
            resolvedPolicy: behaviorController.activePresencePolicy,
            personalityName: behaviorController.personalityCoordinator.profile.name,
            personalityTraits: behaviorController.personalityCoordinator.profile.traits,
            emotionalState: behaviorController.personalityCoordinator.currentEmotionalState,
            isAutonomousEnabled: behaviorController.isAutonomousEnabled,
            isWindowVisible: windowController.isVisible,
            windowOrigin: windowController.panel?.frame.origin,
            windowLevel: windowController.configuration.windowLevel,
            windowScale: windowController.configuration.characterScale,
            windowOpacity: windowController.configuration.windowOpacity,
            renderPacingMode: renderer.currentPacingMode,
            preferredFPS: renderer.currentPreferredFramesPerSecond,
            isRendererPaused: renderer.isPaused,
            animationSummary: animSummary,
            activeMemoryCount: activeCount,
            pendingReviewCount: memoryDiag.pendingCount,
            isDegradedMemoryStore: isDegradedMemory,
            backendConnectionState: sidecarSupervisor.connectionState,
            backendChildPID: sidecarSupervisor.childPID,
            backendConsecutiveFailures: sidecarSupervisor.consecutiveRestartFailures,
            backendTotalRestarts: sidecarSupervisor.totalRestartCount,
            backendCircuitBreakerOpen: sidecarSupervisor.isCircuitBreakerOpen,
            backendErrorDescription: sidecarSupervisor.lastErrorDescription,
            backendUptimeSeconds: sidecarSupervisor.lastHealth?.uptimeSeconds,
            nnTelemetry: remoteNNScoreProvider?.currentTelemetrySnapshot()
        )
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
        if !isSyncingPersonalityFromSidecar {
            pushPresetToSidecarIfHealthy(preset)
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
            isGreetingActive: behaviorController.isGreetingActive,
            backendConnectionState: sidecarSupervisor.connectionState,
            backendRestartAttempts: sidecarSupervisor.consecutiveRestartFailures,
            isBackendCircuitBreakerOpen: sidecarSupervisor.isCircuitBreakerOpen,
            isChatPopoverOpen: chatPopoverController.isPopoverOpen,
            isPerceivingActive: isPerceivingActive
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
        speechPlaybackCoordinator.interruptImmediately()
        activeTranscriptionTask?.cancel()
        activeTranscriptionTask = nil
        pushToTalkHotkey.unregister()
        isHotkeyRegistered = false
        routeMonitor?.stopMonitoring()
        audioSessionEngine.cancelSession()
        statusBarController?.shutdown()
        statusBarController = nil
        chatPopoverController.close()
        settingsWindowController.close()
        behaviourInspectorWindowController.close()
        memoryInspectorWindowController.close()
        knowledgeCollectionsWindowController.close()
        learningHistoryWindowController.close()
        personalitySettingsWindowController.close()
        perceptionOnboardingWindowController.close()

        memoryCoordinator.shutdown()
        activityMonitor.shutdown()
        contextMonitor.shutdown()
        behaviorController.shutdown()
        interactionController.shutdown()
        movementController.shutdown()
        renderer.shutdown()
        windowController.close()
        sidecarSupervisor.stopBlocking()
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
            onToggleVoiceMute: { [weak self] in self?.toggleVoiceMute() },
            onOpenSettings: { [weak self] in self?.openSettings(tab: .presence) },
            onOpenMemoryReview: { [weak self] in self?.openSettings(tab: .memory) },
            onOpenMemoryInspector: { [weak self] in self?.openMemoryInspector() },
            onOpenKnowledgeCollections: { [weak self] in self?.openKnowledgeCollections() },
            onOpenLearningHistory: { [weak self] in self?.openLearningHistory() },
            onOpenPersonalitySettings: { [weak self] in self?.openPersonalitySettings() },
            onOpenPerceptionSettings: { [weak self] in self?.openPerceptionSettings() },
            onOpenBehaviourInspector: { [weak self] in self?.openBehaviourInspector() },
            onReconnectBackend: { [weak self] in self?.sidecarSupervisor.resetCircuitBreakerAndRestart() },
            onOpenChatPopover: { [weak self] in self?.toggleChatPopover() },
            onQuit: { [weak self] in self?.performQuit() }
        )
        statusBarController = StatusBarController(
            statusItem: statusItemProviderFactory(),
            handlers: handlers
        )
    }

    private func makeBehaviourInspectorWindowController() -> BehaviourInspectorWindowController {
        let client = sidecarSupervisor.udsClient
        return BehaviourInspectorWindowController(
            viewModelFactory: { [weak self] in
                guard let self else {
                    fatalError("BehaviourInspectorWindowController outlived AppDelegate")
                }
                return BehaviourInspectorViewModel(
                    snapshotProvider: { [weak self] in
                        self?.currentBehaviourInspectorSnapshot() ?? BehaviourInspectorSnapshot()
                    },
                    onSetQuietMode: { [weak self] enabled in
                        self?.behaviorController.setQuietModeEnabled(enabled)
                    },
                    onSetTelemetryEnabled: { [weak self] enabled in
                        self?.behaviorController.setTelemetryEnabled(enabled)
                    },
                    onFlushTelemetry: { [weak self] in
                        self?.behaviorController.flushTelemetry() ?? 0
                    },
                    onEvaluateStepNow: { [weak self] in
                        self?.behaviorController.evaluateNextBehaviorStep()
                    },
                    onReloadConfig: { [weak self] in
                        guard let self else {
                            return BehaviourConfigLoader.loadDefault()
                        }
                        if let customURL = self.behaviourConfigURL {
                            return self.behaviorController.reloadBehaviourConfiguration(fromFileURL: customURL)
                        }
                        return self.behaviorController.reloadBehaviourConfiguration()
                    },
                    onReconnectBackend: { [weak self] in
                        self?.sidecarSupervisor.resetCircuitBreakerAndRestart()
                    },
                    onFetchDLBench: {
                        try await client.fetchDLBenchmark(fast: true)
                    },
                    onRunContinualLearning: {
                        try await client.runContinualLearning(
                            BridgeDLContinualRequest(fineTuneRouter: true, epochs: 2)
                        )
                    },
                    onFetchContinualHistory: {
                        try await client.fetchContinualHistory(limit: 12)
                    },
                    isAutoContinualLearningProvider: { [weak self] in
                        self?.settingsStore.settings.isAutoContinualLearningEnabled ?? false
                    },
                    onSetAutoContinualLearning: { [weak self] enabled in
                        self?.settingsStore.update { $0.isAutoContinualLearningEnabled = enabled }
                    }
                )
            },
            activationHandler: settingsActivationHandler ?? { window in
                NSApp.activate(ignoringOtherApps: true)
                window.makeKeyAndOrderFront(nil)
            }
        )
    }

    private func makeMemoryInspectorWindowController() -> MemoryInspectorWindowController {
        let client = sidecarSupervisor.udsClient
        return MemoryInspectorWindowController(
            viewModelFactory: { [weak self] in
                MemoryInspectorViewModel(
                    client: client,
                    backendStateProvider: { [weak self] in
                        self?.sidecarSupervisor.connectionState ?? .offline
                    }
                )
            },
            activationHandler: settingsActivationHandler ?? { window in
                NSApp.activate(ignoringOtherApps: true)
                window.makeKeyAndOrderFront(nil)
            }
        )
    }

    private func makeKnowledgeCollectionsWindowController() -> KnowledgeCollectionsWindowController {
        let client = sidecarSupervisor.udsClient
        return KnowledgeCollectionsWindowController(
            viewModelFactory: {
                KnowledgeCollectionsViewModel(client: client)
            },
            activationHandler: settingsActivationHandler ?? { window in
                NSApp.activate(ignoringOtherApps: true)
                window.makeKeyAndOrderFront(nil)
            }
        )
    }

    private func makeLearningHistoryWindowController() -> LearningHistoryWindowController {
        let client = sidecarSupervisor.udsClient
        return LearningHistoryWindowController(
            viewModelFactory: { [weak self] in
                LearningHistoryViewModel(
                    client: client,
                    onActiveDeltasUpdated: { [weak self] deltas in
                        self?.behaviorController.applyPolicyDeltas(
                            deltas.map { $0.toBehaviourPolicyDelta() }
                        )
                    }
                )
            },
            activationHandler: settingsActivationHandler ?? { window in
                NSApp.activate(ignoringOtherApps: true)
                window.makeKeyAndOrderFront(nil)
            }
        )
    }

    private func makePersonalitySettingsWindowController() -> PersonalitySettingsWindowController {
        let client = sidecarSupervisor.udsClient
        return PersonalitySettingsWindowController(
            viewModelFactory: { [weak self] in
                PersonalitySettingsViewModel(
                    client: client,
                    internalStateProvider: { [weak self] in
                        self?.behaviorController.internalState ?? InternalState()
                    },
                    onPersonalityApplied: { [weak self] response in
                        self?.applyPersonalityUpdateFromSidecar(
                            presetID: response.profile.preset,
                            priors: response.priors.toDomainPriors()
                        )
                    }
                )
            },
            activationHandler: settingsActivationHandler ?? { window in
                NSApp.activate(ignoringOtherApps: true)
                window.makeKeyAndOrderFront(nil)
            }
        )
    }

    private func makePerceptionOnboardingWindowController() -> PerceptionOnboardingWindowController {
        PerceptionOnboardingWindowController(
            viewModelFactory: { [weak self] in
                guard let self else {
                    fatalError("PerceptionOnboardingWindowController outlived AppDelegate")
                }
                return PerceptionOnboardingViewModel(
                    settingsStore: self.settingsStore,
                    perceptionGate: self.perceptionGate,
                    auditLog: self.perceptionAuditLog
                )
            },
            activationHandler: settingsActivationHandler ?? { window in
                NSApp.activate(ignoringOtherApps: true)
                window.makeKeyAndOrderFront(nil)
            }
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
                    keychainStore: self.keychainStore,
                    launchAtLoginManager: self.launchAtLoginManager,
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
                    },
                    onCognitiveConfigChangedAction: { [weak self] _, clearKey in
                        self?.syncCognitiveConfigToSidecar(clearKey: clearKey)
                    },
                    onOpenPersonalitySettingsAction: { [weak self] in
                        self?.openPersonalitySettings()
                    },
                    onOpenPerceptionSettingsAction: { [weak self] in
                        self?.openPerceptionSettings()
                    }
                )
            },
            activationHandler: settingsActivationHandler ?? { window in
                NSApp.activate(ignoringOtherApps: true)
                window.makeKeyAndOrderFront(nil)
            }
        )
    }

    private func makeApprovalSheetWindowController() -> ApprovalSheetWindowController {
        let client = sidecarSupervisor.udsClient
        let handler = approvalSubmitHandler ?? { request in
            try await client.submitAgentApproval(request)
        }
        return ApprovalSheetWindowController(
            viewModelFactory: { request in
                ApprovalSheetViewModel(
                    initialRequest: request,
                    submitHandler: handler
                )
            },
            activationHandler: settingsActivationHandler ?? { window in
                NSApp.activate(ignoringOtherApps: true)
                window.makeKeyAndOrderFront(nil)
            }
        )
    }

    private func makeChatPopoverController() -> ChatPopoverController {
        let client = sidecarSupervisor.udsClient
        let fallbackStreamHandler: ChatPopoverViewModel.StreamHandler = { request in
            client.streamCognitiveChat(request)
        }
        let fallbackCancelHandler: ChatPopoverViewModel.CancelHandler = { requestId in
            try await client.cancelCognitiveChat(requestId: requestId)
        }
        let resolvedStream = chatStreamHandler ?? fallbackStreamHandler
        let resolvedCancel = chatCancelHandler ?? fallbackCancelHandler
        let resolvedAgentTask: ChatPopoverViewModel.AgentTaskHandler = chatAgentTaskHandler ?? { goal in
            let task = try await client.runAgentTask(
                BridgeAgentRunRequest(goal: goal, waitForCompletion: true),
                timeout: 135.0
            )
            return Self.formatHumanAgentOutcome(task)
        }
        let resolvedIntentClassifier: ChatPopoverViewModel.IntentClassifierHandler?
        if chatAgentTaskHandler == nil {
            resolvedIntentClassifier = { @Sendable (text: String, recentTurns: [ChatConversationTurn]) async -> String? in
                let recentTexts = recentTurns
                    .map(\.content)
                    .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                guard let result = try? await client.classifyIntent(
                    BridgeRouteClassifyRequest(text: text, recentTurns: recentTexts),
                    timeout: 0.25
                ) else {
                    return nil
                }
                guard !result.safetyBlocked,
                      result.isDesktopAction,
                      result.confidence >= 0.72,
                      let goal = result.actionGoal,
                      !goal.isEmpty else {
                    return nil
                }
                return goal
            }
        } else {
            resolvedIntentClassifier = nil
        }
        let resolvedActivation: (NSPanel) -> Void
        if let chatPopoverActivationHandler {
            resolvedActivation = chatPopoverActivationHandler
        } else if let settingsActivationHandler {
            resolvedActivation = { panel in settingsActivationHandler(panel) }
        } else {
            resolvedActivation = { panel in
                NSApp.activate(ignoringOtherApps: true)
                panel.makeKeyAndOrderFront(nil)
            }
        }

        return ChatPopoverController(
            viewModelFactory: { [weak self] initialTurns, onTurnsChanged in
                ChatPopoverViewModel(
                    initialTurns: initialTurns,
                    streamHandler: resolvedStream,
                    cancelHandler: resolvedCancel,
                    agentTaskHandler: resolvedAgentTask,
                    intentClassifier: resolvedIntentClassifier,
                    onPhaseChanged: { [weak self] phase, intensity in
                        self?.syncBehaviorToChatPhase(phase, talkIntensity: intensity)
                    },
                    systemPromptProvider: { [weak self] in
                        let preset = self?.settingsStore.settings.personalityPreset.rawValue ?? "balanced"
                        return "You are ECHO, a friendly, quick-witted macOS desktop companion running locally (style: \(preset)). Talk naturally like a sharp, helpful friend — warm, direct, and concise. Never sound robotic or say 'As an AI'. When Live Web & Wikipedia Research Context is provided, synthesize it clearly with inline citations like [1]. In regular chat without Action mode, never claim you launched an app or modified local files yourself, and never write 'Planning desktop action'."
                    },
                    webResearchEnabledProvider: { [weak self] in
                        self?.settingsStore.settings.isWebResearchEnabled ?? true
                    },
                    emotionAwarenessEnabledProvider: { [weak self] in
                        self?.settingsStore.settings.isEmotionAwarenessEnabled ?? false
                    },
                    onSetEmotionAwarenessEnabled: { [weak self] enabled in
                        _ = self?.settingsStore.update { $0.isEmotionAwarenessEnabled = enabled }
                    },
                    onEmotionToneDetected: { [weak self] tone in
                        self?.handleChatEmotionTone(tone)
                    },
                    onTurnsChanged: onTurnsChanged,
                    openURLHandler: { NSWorkspace.shared.open($0) },
                    onVoiceToggleHandler: { [weak self] in
                        await self?.toggleVoiceCapture()
                    },
                    onSpeakSentence: { [weak self] sentence in
                        guard let self,
                              self.isVoiceOutputEnabled,
                              self.settingsStore.settings.isVoiceEnabled,
                              self.settingsStore.settings.isAutoReadRepliesEnabled,
                              !self.settingsStore.settings.isVoiceMuted else {
                            return
                        }
                        self.speechPlaybackCoordinator.enqueue(sentence: sentence)
                    },
                    onInterruptSpeech: { [weak self] in
                        self?.speechPlaybackCoordinator.interruptImmediately()
                    },
                    saveSnippetHandler: { filename, content in
                        let desktopSnippets = FileManager.default.homeDirectoryForCurrentUser
                            .appendingPathComponent("Desktop/EchoSnippets", isDirectory: true)
                            .appendingPathComponent(filename)
                            .path
                        try await Self.writeWorkspaceFile(
                            client: client,
                            path: desktopSnippets,
                            content: content,
                            goal: "Save snippet \(filename)"
                        )
                        return desktopSnippets
                    },
                    saveWorkspaceFileHandler: { path, content in
                        let filename = URL(fileURLWithPath: path).lastPathComponent
                        try await Self.writeWorkspaceFile(
                            client: client,
                            path: path,
                            content: content,
                            goal: "Save workspace file \(filename)"
                        )
                    },
                    aiEditFileHandler: { path, instruction in
                        let task = try await client.runAgentTask(
                            BridgeAgentRunRequest(
                                goal: "Edit \(path): \(instruction)",
                                waitForCompletion: true
                            ),
                            timeout: 135.0
                        )
                        if task.status.lowercased() != "completed" {
                            throw NSError(
                                domain: "EchoWorkspace",
                                code: 4,
                                userInfo: [NSLocalizedDescriptionKey: task.errorMessage ?? "AI file edit was denied or failed."]
                            )
                        }
                        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
                              let updated = String(data: data.prefix(32 * 1024), encoding: .utf8) else {
                            return ""
                        }
                        return updated
                    },
                    aiEditWorkspaceHandler: { folderPath, instruction in
                        let task = try await client.runAgentTask(
                            BridgeAgentRunRequest(
                                goal: "Workspace edit \(folderPath): \(instruction)",
                                waitForCompletion: true
                            ),
                            timeout: 150.0
                        )
                        if task.status.lowercased() != "completed" {
                            throw NSError(
                                domain: "EchoWorkspace",
                                code: 5,
                                userInfo: [NSLocalizedDescriptionKey: task.errorMessage ?? "Workspace multi-file edit was denied or failed."]
                            )
                        }
                        return task.steps.compactMap { $0.output?["path"]?.stringValue }
                    },
                    proceduralSkillsLoader: {
                        let list = try await client.listMemories(type: .procedural, limit: 20)
                        return list.items
                    },
                    runCodeFileHandler: { path in
                        let filename = URL(fileURLWithPath: path).lastPathComponent
                        let task = try await client.runAgentTask(
                            BridgeAgentRunRequest(
                                goal: "Run \(filename) in ECHO sandbox",
                                steps: [
                                    BridgeAgentPlannedStepInput(
                                        title: "Run \(filename)",
                                        toolName: "code.run",
                                        toolArgs: ["path": .string(path)]
                                    )
                                ],
                                waitForCompletion: true
                            ),
                            timeout: 135.0
                        )
                        if task.status.lowercased() != "completed" {
                            throw NSError(
                                domain: "EchoWorkspace",
                                code: 3,
                                userInfo: [NSLocalizedDescriptionKey: task.errorMessage ?? "Code run was denied or failed."]
                            )
                        }
                        let stepOutput = task.steps.first?.output ?? [:]
                        return WorkspaceExecutionOutput(
                            path: stepOutput["path"]?.stringValue ?? path,
                            interpreter: stepOutput["interpreter"]?.stringValue ?? "code",
                            exitCode: stepOutput["exit_code"]?.intValue ?? 0,
                            stdout: stepOutput["stdout"]?.stringValue ?? "",
                            stderr: stepOutput["stderr"]?.stringValue ?? "",
                            timedOut: stepOutput["timed_out"]?.boolValue ?? false,
                            truncated: stepOutput["truncated"]?.boolValue ?? false,
                            durationMs: stepOutput["duration_ms"]?.doubleValue ?? 0.0
                        )
                    },
                    openInVSCodeHandler: { targetPath in
                        let task = try await client.runAgentTask(
                            BridgeAgentRunRequest(
                                goal: "Open \(targetPath) in Visual Studio Code",
                                steps: [
                                    BridgeAgentPlannedStepInput(
                                        title: "Open in Visual Studio Code",
                                        toolName: "app.open",
                                        toolArgs: [
                                            "app_name": .string("Visual Studio Code"),
                                            "target_path": .string(targetPath),
                                        ]
                                    )
                                ],
                                waitForCompletion: true
                            ),
                            timeout: 135.0
                        )
                        if task.status.lowercased() != "completed" {
                            throw NSError(
                                domain: "EchoWorkspace",
                                code: 2,
                                userInfo: [NSLocalizedDescriptionKey: task.errorMessage ?? "Could not open Visual Studio Code."]
                            )
                        }
                    }
                )
            },
            anchorWindowProvider: { [weak self] in
                self?.windowController.panel
            },
            anchorFrameProvider: { [weak self] in
                self?.windowController.panel?.frame
            },
            activationHandler: resolvedActivation,
            onVisibilityChanged: { [weak self] isVisible in
                if !isVisible {
                    self?.cancelVoiceCapture()
                }
                self?.statusBarController?.refresh()
            },
            installLocalEventMonitors: installPopoverEventMonitors
        )
    }

    private static func writeWorkspaceFile(
        client: UDSClient,
        path: String,
        content: String,
        goal: String
    ) async throws {
        let task = try await client.runAgentTask(
            BridgeAgentRunRequest(
                goal: goal,
                steps: [
                    BridgeAgentPlannedStepInput(
                        title: goal,
                        toolName: "fs.write_file",
                        toolArgs: [
                            "path": .string(path),
                            "content": .string(content),
                            "create_parents": .bool(true),
                            "overwrite": .bool(true),
                            "open_after_write": .bool(false),
                        ]
                    )
                ],
                waitForCompletion: true
            ),
            timeout: 135.0
        )
        if task.status.lowercased() != "completed" {
            throw NSError(
                domain: "EchoWorkspace",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: task.errorMessage ?? "Workspace file save was denied or failed."]
            )
        }
    }

    private func schedulePeriodicMaintenanceTimer() {
        invalidateMaintenanceTimer()
        let interval = memoryCoordinator.configuration.lifecycleMaintenanceInterval
        let timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                _ = try? self?.runMaintenanceNow()
                _ = await self?.triggerAutoContinualLearningIfEligible()
            }
        }
        timer.tolerance = min(interval * 0.2, 60.0)
        maintenanceTimer = timer
    }

    /// Runs an idle/cooldown-gated DL-4 continual replay cycle when enabled in Settings (`V2.6`).
    @discardableResult
    public func triggerAutoContinualLearningIfEligible(
        historyFetcher: (@Sendable () async throws -> BridgeDLContinualHistoryResponse)? = nil,
        cycleRunner: (@Sendable () async throws -> BridgeDLContinualResponse)? = nil
    ) async -> Bool {
        guard settingsStore.settings.isAutoContinualLearningEnabled,
              sidecarSupervisor.connectionState == .healthy,
              !isAutoContinualCycleInFlight,
              chatPopoverController.activeViewModel?.isSending != true else {
            return false
        }
        let activity = activityMonitor.currentState
        guard activity == .idle || activity == .away else {
            return false
        }
        isAutoContinualCycleInFlight = true
        defer { isAutoContinualCycleInFlight = false }
        let client = sidecarSupervisor.udsClient
        do {
            let history = if let historyFetcher {
                try await historyFetcher()
            } else {
                try await client.fetchContinualHistory(limit: 5)
            }
            guard history.readyForAutoCycle else {
                return false
            }
            _ = if let cycleRunner {
                try await cycleRunner()
            } else {
                try await client.runContinualLearning(
                    BridgeDLContinualRequest(fineTuneRouter: true, epochs: 2)
                )
            }
            return true
        } catch {
            return false
        }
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

    nonisolated static func formatHumanAgentOutcome(_ task: BridgeAgentTaskResponse) -> String {
        if let rawSummary = task.resultSummary?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawSummary.isEmpty {
            let lines = rawSummary
                .components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            let bodyLines: [String]
            if let first = lines.first,
               (first.hasPrefix("Completed task ")
                    || first.hasPrefix("Task failed ")
                    || first.hasPrefix("Task did not finish ")),
               lines.count > 1 {
                bodyLines = Array(lines.dropFirst())
            } else {
                bodyLines = lines
            }

            let cleanedLines = bodyLines.map { line -> String in
                if line.hasPrefix("Found 0 file(s)") {
                    return "I didn't find any matching files there."
                }
                if line.hasPrefix("Found 1 file(s):") {
                    let rest = line.dropFirst("Found 1 file(s):".count).trimmingCharacters(in: .whitespacesAndNewlines)
                    return "Found 1 file: \(rest)"
                }
                if line.contains(" file(s):") {
                    return line.replacingOccurrences(of: " file(s):", with: " files:")
                }
                return line
            }
            let joined = cleanedLines.joined(separator: "\n")
            if let last = joined.last, !".!?".contains(last) {
                return "\(joined)."
            }
            return joined
        }
        if let errorMsg = task.errorMessage?.trimmingCharacters(in: .whitespacesAndNewlines),
           !errorMsg.isEmpty {
            if errorMsg.contains("not on ECHO's allowlist") {
                return "That app isn't on my safe launch list yet — try toggling Action mode or launching it via Spotlight."
            }
            return "Couldn't finish that: \(errorMsg)"
        }
        return "Done with \(task.goal)."
    }

    private func performQuit() {
        if let quitHandler {
            quitHandler()
        } else {
            NSApp.terminate(nil)
        }
    }
}
