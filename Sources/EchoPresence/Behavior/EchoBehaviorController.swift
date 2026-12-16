import AppKit
import EchoBehaviour
import Foundation

/// Coordinates ECHO's autonomous desktop presence, idle resting, ambient cues, and occasional wandering,
/// integrating passive desktop context, coarse activity policies, and personality/emotional modulation.
@MainActor
public final class EchoBehaviorController {
    public let configuration: BehaviorConfiguration
    public private(set) var safetyGateConfiguration: SafetyGateConfiguration
    public private(set) var arbitratorConfiguration: BehaviourArbitratorConfiguration
    public private(set) var configLoadResult: BehaviourConfigLoadResult
    public let telemetryLogger: DecisionTelemetryLogger
    public let scoreProvider: any BehaviourScoreProvider
    public private(set) var contextPolicy: ContextBehaviorPolicy
    public private(set) var activityPolicy: ActivityBehaviorPolicy
    public let policyResolver: PresencePolicyResolver
    public let personalityCoordinator: PersonalityCoordinator

    public private(set) var mode: PresenceMode = .paused
    public private(set) var currentContext: DesktopContext = .unavailable
    public private(set) var currentActivityState: ActivityState = .unknown
    public private(set) var activePresencePolicy: ResolvedPresencePolicy
    public private(set) var isAutonomousEnabled: Bool
    public private(set) var isQuietModeEnabled: Bool = false
    public private(set) var currentTypingInactivitySeconds: TimeInterval?
    public private(set) var currentSafetyGateDecision: SafetyGateDecision = .unrestricted
    public private(set) var arbitrator: BehaviourArbitrator
    public private(set) var lastDirective: BehaviourDirective?
    public private(set) var cooldownUntil: Date?
    public private(set) var currentWanderTarget: CGPoint?
    public private(set) var activePostureIntent: BehaviorPostureDirective = .neutral
    public private(set) var activeExpressionSession: BehaviorExpressionSessionState = .none
    public private(set) var activeAgentTaskState: AgentTaskPresenceState = .idle
    public private(set) var isGreetingActive: Bool = false
    public private(set) var lastGreetTimestamp: Date?
    public private(set) var feedbackDetector = ImplicitFeedbackDetector()
    public private(set) var recentFeedbackSignals: [ImplicitDesktopFeedbackSignal] = []
    public private(set) var policyDeltaStore = BehaviourPolicyDeltaStore()
    public private(set) var personalityBehaviourPriors: PersonalityBehaviourPriors = .neutral

    /// Resolved clamped Stage 3 behaviour deltas (`[-0.5, +0.5]`) for the active desktop context (`J2`).
    public var activeBehaviourDeltas: [BehaviourID: Double] {
        policyDeltaStore.resolvedBehaviourDeltas(forContextCategory: currentContext.contextCategory.rawValue)
    }

    /// Indicates whether cursor-following gaze remains permitted by rapid-learning modifiers (`J2`).
    public var allowsCursorGaze: Bool {
        policyDeltaStore.resolvedModifier(
            forKey: "cursor_gaze",
            contextCategoryName: currentContext.contextCategory.rawValue
        ) > -0.35
    }

    public var interruptionStackDepth: Int { arbitrator.interruptionStack.count }
    public var currentBehaviourID: BehaviourID { arbitrator.currentDirective.behaviourID }
    public var lastFeasibilityResult: FeasibilityMaskResult? { arbitrator.lastFeasibilityResult }
    public var lastHysteresisResult: HysteresisTransitionResult? { arbitrator.lastHysteresisResult }
    public var internalState: InternalState { arbitrator.internalState }
    public var lastUtilityBreakdown: UtilityScoreBreakdown? { arbitrator.lastScoreBreakdown }
    public var lastTelemetryRecord: DecisionTelemetryRecord? { telemetryLogger.lastRecord }
    public var effectiveDecisionCadenceHz: Double { arbitratorConfiguration.decisionCadenceHz }

    public var activeBehaviorRule: ContextBehaviorRule {
        contextPolicy.effectiveRule(for: currentContext)
    }
    public var hasScheduledDecisionTimer: Bool { decisionTimer != nil }
    public var onBehaviorEvent: ((BehaviorEvent) -> Void)?
    public var onSystemSleepSuspensionChanged: ((Bool) -> Void)?
    public var onReactionIntensityChanged: ((CGFloat) -> Void)?
    public var onFeedbackSignalCaptured: ((ImplicitDesktopFeedbackSignal) -> Void)?

    private let defaultActivityPolicy: ActivityBehaviorPolicy
    private weak var windowController: DesktopWindowController?
    private weak var movementController: EchoMovementController?
    private weak var interactionController: EchoInteractionController?

    private let screenProvider: @MainActor () -> [ScreenDescriptor]
    private let originProvider: (@MainActor () -> CGPoint?)?
    private let wanderExecutor: (@MainActor (CGPoint) -> Bool)?
    private let nowProvider: @Sendable () -> Date
    private let randomUnit: @Sendable () -> Double
    private let planner: WanderTargetPlanner
    private let checkpointStore: InternalStateCheckpointStore?
    private var lastCheckpointSavedAt: Date?

    private var decisionTimer: Timer?
    private var isStarted = false
    private var isVisible = true
    private var isUserInteracting = false
    private var isPointerDragging = false
    private var isExternalMovementActive = false
    private var isStartingAutonomousWander = false
    private var wasAutonomousWanderActive = false
    private var hasObservedBeforeNextWander = false
    private var postureEnteredAt: Date?
    private var expressionSessionEnteredAt: Date?
    private var pendingSessionRollback: SessionDispatchSnapshot?
    private var pendingGreetArbitratorRollback: BehaviourArbitrator?
    private var hiddenSince: Date?
    private var awaySince: Date?
    private var absenceSince: Date?
    private var previousGreetTimestamp: Date?

    private struct SessionDispatchSnapshot {
        let session: BehaviorExpressionSessionState
        let sessionEnteredAt: Date?
        let postureIntent: BehaviorPostureDirective
        let postureEnteredAt: Date?
        let isGreetingActive: Bool
        let lastGreetTimestamp: Date?
        let previousGreetTimestamp: Date?
        let arbitratorSnapshot: BehaviourArbitrator
    }

    public init(
        configuration: BehaviorConfiguration = BehaviorConfiguration(),
        safetyGateConfiguration: SafetyGateConfiguration = SafetyGateConfiguration(),
        arbitratorConfiguration: BehaviourArbitratorConfiguration? = nil,
        configLoadResult: BehaviourConfigLoadResult? = nil,
        telemetryLogger: DecisionTelemetryLogger = DecisionTelemetryLogger(),
        scoreProvider: any BehaviourScoreProvider = NullBehaviourScoreProvider(),
        contextPolicy: ContextBehaviorPolicy = .default,
        activityPolicy: ActivityBehaviorPolicy = .default,
        policyResolver: PresencePolicyResolver = .default,
        personalityCoordinator: PersonalityCoordinator? = nil,
        windowController: DesktopWindowController? = nil,
        movementController: EchoMovementController? = nil,
        interactionController: EchoInteractionController? = nil,
        screenProvider: @escaping @MainActor () -> [ScreenDescriptor] = { ScreenDescriptor.currentScreens() },
        originProvider: (@MainActor () -> CGPoint?)? = nil,
        wanderExecutor: (@MainActor (CGPoint) -> Bool)? = nil,
        internalStateCheckpointURL: URL? = nil,
        nowProvider: @escaping @Sendable () -> Date = Date.init,
        randomUnit: @escaping @Sendable () -> Double = { Double.random(in: 0.0..<1.0) }
    ) {
        self.configuration = configuration
        self.telemetryLogger = telemetryLogger
        self.scoreProvider = scoreProvider
        let resolvedLoadResult: BehaviourConfigLoadResult
        let resolvedArbitratorConfig: BehaviourArbitratorConfiguration
        if let arbitratorConfiguration {
            resolvedArbitratorConfig = arbitratorConfiguration
            resolvedLoadResult = configLoadResult ?? BehaviourConfigLoadResult(
                configuration: arbitratorConfiguration,
                sourceDescription: "explicit override",
                wasFallback: false
            )
        } else if let configLoadResult {
            resolvedLoadResult = configLoadResult
            resolvedArbitratorConfig = configLoadResult.configuration
        } else {
            resolvedArbitratorConfig = BehaviourArbitratorConfiguration(
                decisionCadenceHz: configuration.decisionCadenceHz ?? 2.5,
                safetyGate: safetyGateConfiguration,
                feasibility: FeasibilityMaskConfiguration(
                    minDwellDurations: [
                        .idle: 0.0,
                        .lookAround: 1.5,
                        .wander: max(0.2, configuration.settlingDuration),
                        .sit: configuration.postureDwellDuration,
                        .sleep: 10.0,
                        .workFocus: 0.0
                    ],
                    cooldownDurations: [
                        .lookAround: 3.0,
                        .wander: max(0.0, configuration.postInteractionCooldown),
                        .sit: 12.0,
                        .sleep: 20.0,
                        .greet: configuration.greetCooldown
                    ]
                ),
                hysteresis: HysteresisConfiguration(),
                utilityScorer: UtilityScorerConfiguration(awaySleepDelay: configuration.awaySleepDelay)
            )
            resolvedLoadResult = BehaviourConfigLoadResult(
                configuration: resolvedArbitratorConfig,
                sourceDescription: "BehaviorConfiguration defaults",
                wasFallback: false
            )
        }
        self.configLoadResult = resolvedLoadResult
        self.safetyGateConfiguration = resolvedArbitratorConfig.safetyGate
        self.arbitratorConfiguration = resolvedArbitratorConfig
        self.checkpointStore = internalStateCheckpointURL.map { InternalStateCheckpointStore(fileURL: $0) }
        let bootNow = nowProvider()
        var initialArbitrator = BehaviourArbitrator(
            configuration: resolvedArbitratorConfig,
            initialTime: bootNow
        )
        if let restored = self.checkpointStore?.loadRestoredState(
            configuration: resolvedArbitratorConfig.internalState,
            now: bootNow
        ) {
            initialArbitrator.restoreInternalState(restored)
        }
        self.arbitrator = initialArbitrator
        self.contextPolicy = contextPolicy
        self.activityPolicy = activityPolicy
        self.defaultActivityPolicy = activityPolicy
        self.policyResolver = policyResolver
        let resolvedPersonality = personalityCoordinator ?? PersonalityCoordinator(
            nowProvider: nowProvider,
            randomUnit: randomUnit
        )
        self.personalityCoordinator = resolvedPersonality
        self.windowController = windowController
        self.movementController = movementController
        self.interactionController = interactionController
        self.screenProvider = screenProvider
        self.originProvider = originProvider
        self.wanderExecutor = wanderExecutor
        self.nowProvider = nowProvider
        self.randomUnit = randomUnit
        self.planner = WanderTargetPlanner(randomUnit: randomUnit)
        self.isAutonomousEnabled = configuration.isAutonomousMovementEnabled
        self.activePresencePolicy = policyResolver.resolve(
            context: .unavailable,
            activityState: .unknown,
            contextPolicy: contextPolicy,
            activityPolicy: activityPolicy,
            personalityAdjustment: resolvedPersonality.currentAdjustment,
            isUserInteracting: false,
            isWindowVisible: true
        )
    }

    isolated deinit {
        invalidateDecisionTimer()
    }

    /// Attaches collaborating controllers if not provided at initialization time.
    public func attach(
        windowController: DesktopWindowController,
        movementController: EchoMovementController,
        interactionController: EchoInteractionController
    ) {
        self.windowController = windowController
        self.movementController = movementController
        self.interactionController = interactionController
    }

    /// Begins autonomous presence scheduling using a single coalesced decision timer.
    public func start() {
        isStarted = true
        isVisible = windowController?.isVisible ?? true
        reconcilePresencePolicy()

        if !isVisible || activePresencePolicy.behaviorModeOverride == .paused {
            invalidateDecisionTimer()
            transition(to: .paused)
            return
        }
        if isUserInteracting {
            invalidateDecisionTimer()
            transition(to: .observing)
            return
        }
        transition(to: .resting)
        scheduleNextDecisionWithCooldown()
    }

    /// Enables or disables autonomous desktop wandering at runtime without stopping ambient idle presence.
    public func setAutonomousEnabled(_ enabled: Bool) {
        guard isAutonomousEnabled != enabled else { return }
        isAutonomousEnabled = enabled
        if !enabled, mode == .wandering {
            currentWanderTarget = nil
            wasAutonomousWanderActive = false
            movementController?.cancel()
            if isStarted && isVisible && !isUserInteracting && activePresencePolicy.behaviorModeOverride != .paused {
                transition(to: .resting)
                scheduleNextDecisionWithCooldown()
            }
        }
    }

    /// Updates the activity behavior policy and immediately reconciles active presence constraints.
    public func updateActivityPolicy(_ newPolicy: ActivityBehaviorPolicy) {
        activityPolicy = newPolicy
        reconcilePresencePolicy()
    }

    /// Restores the initial activity behavior policy and reconciles active presence constraints.
    public func resetActivityPolicy() {
        activityPolicy = defaultActivityPolicy
        reconcilePresencePolicy()
    }

    /// Programmatically selects a built-in personality preset without triggering disruptive movement.
    public func setPersonalityPreset(_ preset: PersonalityPreset) {
        personalityCoordinator.setPreset(preset)
        reconcilePresencePolicy()
    }

    /// Programmatically applies a custom validated personality profile.
    public func updatePersonalityProfile(_ profile: PersonalityProfile) {
        personalityCoordinator.setProfile(profile)
        reconcilePresencePolicy()
    }

    /// Programmatically updates emotional decay and modulation configuration.
    public func updatePersonalityConfiguration(_ configuration: PersonalityConfiguration) {
        personalityCoordinator.updateConfiguration(configuration)
        reconcilePresencePolicy()
    }

    /// Applies an explicit resolved presence policy and synchronizes behavior lifecycle cleanly.
    public func updatePresencePolicy(_ policy: ResolvedPresencePolicy) {
        applyResolvedPolicy(policy)
    }

    /// Requests a bounded, cooldown-gated greeting if policy, visibility, and interaction state allow it.
    @discardableResult
    public func requestGreeting(
        reason: BehaviorGreetingReason = .explicitRequest,
        bypassCooldown: Bool = false
    ) -> Bool {
        guard isStarted, isVisible, !isUserInteracting, !isExternalMovementActive, !isGreetingActive else {
            return false
        }
        guard activeExpressionSession != .talking else {
            return false
        }
        if reason != .explicitRequest && activeExpressionSession != .none {
            return false
        }
        guard activePresencePolicy.behaviorModeOverride != .paused else {
            return false
        }
        if reason != .explicitRequest {
            guard activeBehaviorRule.allowsAmbientCues else {
                return false
            }
        }
        let now = nowProvider()
        if !bypassCooldown,
           let lastGreetTimestamp,
           now.timeIntervalSince(lastGreetTimestamp) < configuration.greetCooldown {
            return false
        }

        if mode == .wandering || currentWanderTarget != nil {
            arbitrator.transition(
                to: BehaviourDirective(
                    behaviourID: .wander,
                    priority: .autonomousIdle,
                    targetPoint: currentWanderTarget,
                    issuedAt: now
                ),
                at: now,
                recordPreviousCooldown: false
            )
            cancelActiveAutonomousWanderIfNeeded()
            transition(to: .resting)
        } else if mode == .settling {
            transition(to: .resting)
        }

        let greetArbitratorSnapshot = arbitrator
        pendingGreetArbitratorRollback = greetArbitratorSnapshot
        let wasAwaySleepingForWake = (activePostureIntent == .sleeping)

        previousGreetTimestamp = lastGreetTimestamp
        lastGreetTimestamp = now
        isGreetingActive = true
        if activeExpressionSession != .none {
            activeExpressionSession = .none
            expressionSessionEnteredAt = nil
        }
        if wasAwaySleepingForWake {
            activePostureIntent = .neutral
            postureEnteredAt = nil
            arbitrator.transition(
                to: BehaviourDirective(
                    behaviourID: .idle,
                    priority: .autonomousIdle,
                    issuedAt: now
                ),
                at: now,
                recordPreviousCooldown: false
            )
        }
        let greetDirective = BehaviourDirective(
            behaviourID: .greet,
            priority: .expressiveReaction,
            interruptionPolicy: .nonPreemptibleByAutonomous,
            issuedAt: now
        )
        _ = arbitrator.beginInterruption(with: greetDirective, at: now)
        lastDirective = greetDirective
        feedbackDetector.recordAutonomousAction(
            .greet,
            contextCategoryName: currentContext.contextCategory.rawValue,
            at: now
        )
        onBehaviorEvent?(.greetingRequested(reason: reason))
        pendingGreetArbitratorRollback = nil
        return isGreetingActive
    }

    /// Maps sidecar agent task lifecycle status onto physical presence cues (`PHASE-N N3`).
    @discardableResult
    public func updateAgentTaskState(_ taskState: AgentTaskPresenceState) -> Bool {
        activeAgentTaskState = taskState
        guard isStarted, isVisible, activePresencePolicy.behaviorModeOverride != .paused else {
            return false
        }
        let now = nowProvider()

        switch taskState {
        case .planning:
            if !isUserInteracting && activeExpressionSession == .none {
                _ = beginThinking(allowDuringHover: true)
            }
            return true

        case .running, .verifying:
            if activeExpressionSession != .none {
                _ = endExpressiveSession(immediate: false)
            }
            if mode == .wandering || currentWanderTarget != nil {
                cancelActiveAutonomousWanderIfNeeded()
                transition(to: .resting)
            }
            let focusDirective = BehaviourDirective(
                behaviourID: .workFocus,
                priority: .expressiveReaction,
                interruptionPolicy: .nonPreemptibleByAutonomous,
                issuedAt: now
            )
            arbitrator.transition(to: focusDirective, at: now, recordPreviousCooldown: false)
            lastDirective = focusDirective
            return true

        case .awaitingApproval:
            if !isUserInteracting && activePostureIntent != .sleeping {
                onBehaviorEvent?(.ambientCueTriggered(.subtlePerk))
            }
            return true

        case .completed:
            restoreWorkFocusToIdleIfAllowed(at: now)
            if !requestGreeting(reason: .explicitRequest) && !isUserInteracting {
                onBehaviorEvent?(.ambientCueTriggered(.curiousLook))
            }
            return true

        case .failed, .cancelled, .idle:
            restoreWorkFocusToIdleIfAllowed(at: now)
            if taskState == .failed && !isUserInteracting && activePostureIntent != .sleeping {
                onBehaviorEvent?(.ambientCueTriggered(.subtlePerk))
            }
            return true
        }
    }

    private func restoreWorkFocusToIdleIfAllowed(at now: Date) {
        let safety = evaluateSafetyGate()
        if safety.allowsAutonomousBehavior && arbitrator.currentDirective.behaviourID == .workFocus {
            let idleDirective = BehaviourDirective(
                behaviourID: .idle,
                priority: .autonomousIdle,
                issuedAt: now
            )
            arbitrator.transition(to: idleDirective, at: now, recordPreviousCooldown: false)
            lastDirective = idleDirective
        }
    }

    /// Triggers an animation state preview through standard behavior and policy gates (`B5.4`).
    @discardableResult
    public func triggerAnimationPreview(
        _ preset: AnimationPreviewPreset,
        talkIntensity: CGFloat? = nil
    ) -> Bool {
        guard isStarted, isVisible, !isUserInteracting, !isExternalMovementActive,
              activePresencePolicy.behaviorModeOverride != .paused else {
            return false
        }

        if mode == .wandering || currentWanderTarget != nil {
            cancelActiveAutonomousWanderIfNeeded()
            transition(to: .resting)
        } else if mode == .settling {
            transition(to: .resting)
        }

        switch preset {
        case .idle:
            clearActiveExpressionOrGreetingForPreview(immediate: activePostureIntent != .neutral)
            return activePostureIntent == .neutral ? true : requestPosture(.neutral)

        case .sit:
            let wasSitting = (activePostureIntent == .sitting)
            clearActiveExpressionOrGreetingForPreview(immediate: !wasSitting)
            return activePostureIntent == .sitting ? true : requestPosture(.sitting)

        case .sleep:
            clearActiveExpressionOrGreetingForPreview(immediate: true)
            return activePostureIntent == .sleeping ? true : requestPosture(.sleeping)

        case .greet:
            clearActiveExpressionOrGreetingForPreview(immediate: true)
            return requestGreeting(reason: .explicitRequest, bypassCooldown: true)

        case .listen:
            return beginListening()

        case .think:
            return beginThinking()

        case .talkCalm:
            return startTalking(intensity: talkIntensity ?? 0.35)

        case .talkEnergetic:
            return startTalking(intensity: talkIntensity ?? 0.85)
        }
    }

    private func clearActiveExpressionOrGreetingForPreview(immediate: Bool) {
        if activeExpressionSession != .none {
            _ = endExpressiveSession(immediate: immediate)
        } else if isGreetingActive {
            isGreetingActive = false
            previousGreetTimestamp = nil
            onBehaviorEvent?(.expressiveSessionEnded(immediate: immediate))
        }
    }

    /// Reconciles behavior greeting lifecycle when the coordinator completes a greeting expression.
    public func handleGreetCompleted() {
        guard isGreetingActive else {
            return
        }
        isGreetingActive = false
        previousGreetTimestamp = nil
        resolveInterruptionAfterCompletion(now: nowProvider())
        if isStarted && isVisible && !isUserInteracting && !isExternalMovementActive
            && activePresencePolicy.behaviorModeOverride != .paused {
            scheduleNextDecisionWithCooldown()
        }
    }

    /// Requests a sustained posture transition (`neutral`, `sitting`, `sleeping`) subject to policy constraints.
    @discardableResult
    public func requestPosture(_ directive: BehaviorPostureDirective) -> Bool {
        guard isStarted, isVisible, !isUserInteracting, !isExternalMovementActive else {
            return false
        }
        guard activeExpressionSession == .none else {
            return false
        }
        guard activePresencePolicy.behaviorModeOverride != .paused else {
            return false
        }
        if directive == .sleeping {
            guard configuration.allowsAutonomousSleeping, currentActivityState != .sleeping else {
                return false
            }
        }
        guard directive != activePostureIntent else {
            return false
        }

        let now = nowProvider()
        activePostureIntent = directive
        postureEnteredAt = (directive == .neutral) ? nil : now
        let mappedID: BehaviourID = switch directive {
        case .neutral: .idle
        case .sitting: .sit
        case .sleeping: .sleep
        }
        let behaviourDirective = BehaviourDirective(
            behaviourID: mappedID,
            priority: .autonomousIdle,
            issuedAt: now
        )
        arbitrator.transition(to: behaviourDirective, at: now)
        lastDirective = behaviourDirective
        onBehaviorEvent?(.postureRequested(directive))
        return activePostureIntent == directive
    }

    /// Starts a policy-gated, timeout-bounded listening behavior session without activating audio capture.
    @discardableResult
    public func beginListening(allowDuringHover: Bool = false) -> Bool {
        guard isStarted, isVisible,
              !isInteractionBlockingExpressiveSession(allowDuringHover: allowDuringHover),
              !isExternalMovementActive,
              activePresencePolicy.behaviorModeOverride != .paused else {
            return false
        }
        if activeExpressionSession == .listening {
            return true
        }
        return startExpressiveSession(
            .listening,
            event: .listeningStarted,
            timeout: configuration.maxListeningDuration,
            allowDuringHover: allowDuringHover
        )
    }

    /// Forwards smoothed microphone RMS intensity (`[0, 1]`) during an active listening session (`PHASE-L L4`).
    @discardableResult
    public func updateListeningIntensity(_ intensity: CGFloat) -> Bool {
        guard isStarted, isVisible, !isExternalMovementActive,
              activePresencePolicy.behaviorModeOverride != .paused,
              activeExpressionSession == .listening else {
            return false
        }
        let clamped = BehaviourValueNormalizer.clampTalkIntensity(intensity)
        onBehaviorEvent?(.listeningIntensityUpdated(intensity: clamped))
        return activeExpressionSession == .listening
    }

    /// Starts a policy-gated, timeout-bounded thinking behavior session.
    @discardableResult
    public func beginThinking(allowDuringHover: Bool = false) -> Bool {
        guard isStarted, isVisible,
              !isInteractionBlockingExpressiveSession(allowDuringHover: allowDuringHover),
              !isExternalMovementActive,
              activePresencePolicy.behaviorModeOverride != .paused else {
            return false
        }
        if activeExpressionSession == .thinking {
            return true
        }
        return startExpressiveSession(
            .thinking,
            event: .thinkingStarted,
            timeout: configuration.maxThinkingDuration,
            allowDuringHover: allowDuringHover
        )
    }

    /// Enables or disables local JSONL decision telemetry logging (`D3`, opt-in/local only).
    public func setTelemetryEnabled(_ enabled: Bool) {
        telemetryLogger.setEnabled(enabled)
    }

    /// Flushes any buffered local decision telemetry records to disk immediately.
    @discardableResult
    public func flushTelemetry() -> Int {
        telemetryLogger.flush()
    }

    /// Reloads external JSON behaviour configuration (`Stage D4`), keeping current `InternalState` and active sessions intact.
    @discardableResult
    public func reloadBehaviourConfiguration(
        fromFileURL fileURL: URL? = nil,
        bundle: Bundle = .main
    ) -> BehaviourConfigLoadResult {
        let result: BehaviourConfigLoadResult
        if let fileURL {
            result = BehaviourConfigLoader.load(fromFileURL: fileURL)
        } else {
            result = BehaviourConfigLoader.loadDefault(bundle: bundle)
        }
        configLoadResult = result
        safetyGateConfiguration = result.configuration.safetyGate
        arbitratorConfiguration = result.configuration
        arbitrator.updateConfiguration(result.configuration)
        _ = evaluateSafetyGate()
        return result
    }

    /// Enables or disables Quiet Mode (`D1` Stage 1 hard gate), suppressing autonomous wandering and cues.
    public func setQuietModeEnabled(_ enabled: Bool) {
        guard isQuietModeEnabled != enabled else { return }
        isQuietModeEnabled = enabled
        let now = nowProvider()
        let safety = evaluateSafetyGate()
        if !safety.allowsAutonomousBehavior {
            if mode == .wandering || currentWanderTarget != nil {
                cancelActiveAutonomousWanderIfNeeded()
                if isStarted && isVisible && !isUserInteracting && activePresencePolicy.behaviorModeOverride != .paused {
                    transition(to: .resting)
                }
            }
            if activePostureIntent != .neutral && activeExpressionSession == .none && !isGreetingActive {
                _ = requestPosture(.neutral)
            }
            let directive = BehaviourDirective(
                behaviourID: safety.overrideBehaviour ?? .workFocus,
                priority: .safetyOverride,
                interruptionPolicy: .nonPreemptibleByAutonomous,
                issuedAt: now
            )
            arbitrator.transition(to: directive, at: now, recordPreviousCooldown: false)
            lastDirective = directive
        } else if arbitrator.currentDirective.behaviourID == .workFocus {
            let idleDirective = BehaviourDirective(
                behaviourID: .idle,
                priority: .autonomousIdle,
                issuedAt: now
            )
            arbitrator.transition(to: idleDirective, at: now, recordPreviousCooldown: false)
            lastDirective = idleDirective
        }
    }

    /// Updates scalar typing-recency age (`CGEventSource` `.keyDown`) without inspecting keys or text.
    public func handleTypingInactivityUpdated(_ seconds: TimeInterval?) {
        if let seconds, seconds.isFinite {
            currentTypingInactivitySeconds = max(0.0, seconds)
        } else {
            currentTypingInactivitySeconds = nil
        }
        let safety = evaluateSafetyGate()
        if safety.isActivelyTyping && (mode == .wandering || currentWanderTarget != nil) {
            cancelActiveAutonomousWanderIfNeeded()
            if isStarted && isVisible && !isUserInteracting && activePresencePolicy.behaviorModeOverride != .paused {
                transition(to: .resting)
                scheduleNextDecisionWithCooldown()
            }
        }
    }

    /// Starts a policy-gated, intensity-driven talking behavior session (or updates intensity if already talking).
    @discardableResult
    public func startTalking(intensity: CGFloat = 0.5, allowDuringHover: Bool = false) -> Bool {
        let clamped = BehaviourValueNormalizer.clampTalkIntensity(intensity)
        if activeExpressionSession == .talking {
            return updateTalkingIntensity(clamped)
        }
        return startExpressiveSession(
            .talking,
            event: .talkingStarted(intensity: clamped),
            timeout: configuration.maxTalkingDuration,
            allowDuringHover: allowDuringHover
        )
    }

    /// Forwards clamped talking intensity samples to the animation coordinator without audio or pacing churn.
    @discardableResult
    public func updateTalkingIntensity(_ intensity: CGFloat) -> Bool {
        guard isStarted, isVisible, !isExternalMovementActive,
              activePresencePolicy.behaviorModeOverride != .paused,
              activeExpressionSession == .talking else {
            return false
        }
        let clamped = BehaviourValueNormalizer.clampTalkIntensity(intensity)
        onBehaviorEvent?(.talkingIntensityUpdated(intensity: clamped))
        return activeExpressionSession == .talking
    }

    /// Ends an active talking behavior session cleanly.
    @discardableResult
    public func stopTalking(immediate: Bool = false) -> Bool {
        guard activeExpressionSession == .talking else {
            return false
        }
        return endExpressiveSession(immediate: immediate)
    }

    /// Ends any active expressive behavior session (`listening`, `thinking`, `talking`) and restores scheduling.
    @discardableResult
    public func endExpressiveSession(immediate: Bool = false) -> Bool {
        guard activeExpressionSession != .none else {
            return false
        }
        let now = nowProvider()
        activeExpressionSession = .none
        expressionSessionEnteredAt = nil
        if activePostureIntent == .sitting {
            postureEnteredAt = now
        }
        onBehaviorEvent?(.expressiveSessionEnded(immediate: immediate))
        _ = arbitrator.applyInternalStimulus(.voiceSessionEnded, at: now)
        resolveInterruptionAfterCompletion(now: now)

        if isStarted && isVisible && !isUserInteracting && !isExternalMovementActive
            && activePresencePolicy.behaviorModeOverride != .paused {
            scheduleNextDecisionWithCooldown()
        }
        return true
    }

    /// Reconciles behavior intent deterministically when the animation coordinator accepts or rejects a dispatched event.
    public func reconcileEventDispatch(_ event: BehaviorEvent, accepted: Bool) {
        guard !accepted else {
            return
        }
        switch event {
        case .greetingRequested:
            if isGreetingActive {
                isGreetingActive = false
                lastGreetTimestamp = previousGreetTimestamp
                previousGreetTimestamp = nil
                if let snapshot = pendingGreetArbitratorRollback {
                    arbitrator = snapshot
                    lastDirective = snapshot.currentDirective
                    pendingGreetArbitratorRollback = nil
                }
            }
        case .postureRequested(let directive):
            if directive != .neutral, activePostureIntent == directive {
                activePostureIntent = .neutral
                postureEnteredAt = nil
            }
        case .listeningStarted, .thinkingStarted, .talkingStarted:
            if let snapshot = pendingSessionRollback {
                activeExpressionSession = snapshot.session
                expressionSessionEnteredAt = snapshot.sessionEnteredAt
                activePostureIntent = snapshot.postureIntent
                postureEnteredAt = snapshot.postureEnteredAt
                isGreetingActive = snapshot.isGreetingActive
                lastGreetTimestamp = snapshot.lastGreetTimestamp
                previousGreetTimestamp = snapshot.previousGreetTimestamp
                arbitrator = snapshot.arbitratorSnapshot
                lastDirective = snapshot.arbitratorSnapshot.currentDirective
                pendingSessionRollback = nil
            } else {
                activeExpressionSession = .none
                expressionSessionEnteredAt = nil
            }
        case .listeningIntensityUpdated, .talkingIntensityUpdated, .expressiveSessionEnded:
            // Intensity samples may be deadband/rate filtered by coordinator without ending talking;
            // session end clears behavior state even if animation already preempted.
            break
        case .modeChanged, .wanderRequested, .ambientCueTriggered:
            break
        }
    }

    /// Evaluates one discrete behavior step (called by the coalesced timer or unit tests).
    public func evaluateNextBehaviorStep() {
        invalidateDecisionTimer()

        guard isStarted, isVisible, !isUserInteracting, !isExternalMovementActive else {
            return
        }
        guard mode != .paused, mode != .wandering, activePresencePolicy.behaviorModeOverride != .paused else {
            return
        }

        if let interactionController, interactionController.state != .idle || interactionController.isHovering {
            isUserInteracting = true
            reconcilePresencePolicy()
            transition(to: .observing)
            return
        }

        if let movementController, isMovementActive(movementController.state) {
            isExternalMovementActive = true
            return
        }

        let now = nowProvider()
        _ = personalityCoordinator.refreshAdjustment(at: now)
        reconcilePolicyValuesOnly()

        if mode == .settling {
            transition(to: .resting)
            scheduleNextDecisionWithCooldown()
            return
        }

        if isGreetingActive {
            scheduleNextDecision(after: max(0.5, configuration.settlingDuration))
            return
        }

        if activeExpressionSession != .none {
            let limit = maxSessionDuration(for: activeExpressionSession)
            let elapsed = expressionSessionEnteredAt.map { now.timeIntervalSince($0) } ?? limit
            if elapsed >= limit {
                _ = endExpressiveSession(immediate: false)
                return
            }
            scheduleNextDecision(after: max(0.05, limit - elapsed))
            return
        }

        if let cooldownUntil, cooldownUntil > now {
            scheduleNextDecision(after: max(0.05, cooldownUntil.timeIntervalSince(now)))
            return
        }

        let updatedInternalState = arbitrator.advanceInternalState(to: now)
        let contextSnapshot = currentScoreContextSnapshot(at: now, updatedState: updatedInternalState)
        let learningDeltas = policyDeltaStore.resolvedBehaviourDeltas(
            forContextCategory: contextSnapshot.contextCategoryName
        )
        let utilityBreakdown = UtilityScorer.score(
            snapshot: contextSnapshot,
            scoreProvider: scoreProvider,
            learningDeltas: learningDeltas,
            personalityPriors: personalityBehaviourPriors,
            configuration: arbitratorConfiguration.utilityScorer
        )
        arbitrator.recordScoreBreakdown(utilityBreakdown)
        saveInternalStateCheckpointIfDue(now: now)

        // Stage 1 Hard Safety Gate (`D1`): active typing or Quiet Mode strictly suppresses autonomous actions.
        let safety = evaluateSafetyGate()
        let safetyInput = currentSafetyGateInput()
        if !safety.allowsAutonomousBehavior {
            if activePostureIntent != .neutral {
                _ = requestPosture(.neutral)
            }
            let overrideID = safety.overrideBehaviour ?? .workFocus
            let step = arbitrator.evaluateTick(
                safetyInput: safetyInput,
                utilityScores: [overrideID: 1.0],
                isAutonomousMovementEnabled: isAutonomousEnabled && activePresencePolicy.allowsWandering,
                isAutonomousSleepingEnabled: configuration.allowsAutonomousSleeping,
                hasValidWanderTarget: true,
                allowsAutonomousCues: activePresencePolicy.allowsAmbientCues,
                now: now
            )
            lastDirective = step.directive
            recordDecisionTelemetry(
                now: now,
                snapshot: contextSnapshot,
                breakdown: utilityBreakdown,
                directive: step.directive,
                outcome: "blocked_safety_gate"
            )
            scheduleNextDecision(after: nextIdleInterval())
            return
        }

        // Conservative visible sleeping when user has been `.away` past `awaySleepDelay`.
        if currentActivityState == .away && configuration.allowsAutonomousSleeping {
            let awayStart = awaySince ?? now
            if awaySince == nil { awaySince = awayStart }
            if activePostureIntent == .sleeping {
                let step = arbitrator.evaluateTick(
                    safetyInput: safetyInput,
                    utilityScores: mergingScore(utilityBreakdown.finalScores, .sleep, 1.0),
                    isAutonomousMovementEnabled: false,
                    isAutonomousSleepingEnabled: true,
                    hasValidWanderTarget: false,
                    allowsAutonomousCues: false,
                    now: now
                )
                recordDecisionTelemetry(
                    now: now,
                    snapshot: contextSnapshot,
                    breakdown: utilityBreakdown,
                    directive: step.directive,
                    outcome: "sleeping_sustained"
                )
                scheduleNextDecision(after: nextIdleInterval())
                return
            }
            if now.timeIntervalSince(awayStart) >= configuration.awaySleepDelay {
                let step = arbitrator.evaluateTick(
                    safetyInput: safetyInput,
                    utilityScores: mergingScore(utilityBreakdown.finalScores, .sleep, 0.95),
                    isAutonomousMovementEnabled: false,
                    isAutonomousSleepingEnabled: true,
                    hasValidWanderTarget: false,
                    allowsAutonomousCues: false,
                    now: now
                )
                if requestPosture(.sleeping) {
                    lastDirective = arbitrator.currentDirective
                    recordDecisionTelemetry(
                        now: now,
                        snapshot: contextSnapshot,
                        breakdown: utilityBreakdown,
                        directive: arbitrator.currentDirective,
                        outcome: "sleep_started"
                    )
                } else {
                    recordDecisionTelemetry(
                        now: now,
                        snapshot: contextSnapshot,
                        breakdown: utilityBreakdown,
                        directive: step.directive,
                        outcome: "sleep_rejected"
                    )
                }
                scheduleNextDecision(after: nextIdleInterval())
                return
            }
        }

        // Respect bounded dwell while sitting to avoid sit/stand oscillation.
        let policy = activePresencePolicy
        if activePostureIntent == .sitting {
            let dwellElapsed = postureEnteredAt.map { now.timeIntervalSince($0) } ?? configuration.postureDwellDuration
            if dwellElapsed < configuration.postureDwellDuration {
                let step = arbitrator.evaluateTick(
                    safetyInput: safetyInput,
                    utilityScores: mergingScore(utilityBreakdown.finalScores, .sit, 0.95),
                    isAutonomousMovementEnabled: isAutonomousEnabled && policy.allowsWandering,
                    isAutonomousSleepingEnabled: false,
                    hasValidWanderTarget: true,
                    allowsAutonomousCues: policy.allowsAmbientCues,
                    now: now
                )
                recordDecisionTelemetry(
                    now: now,
                    snapshot: contextSnapshot,
                    breakdown: utilityBreakdown,
                    directive: step.directive,
                    outcome: "sit_dwell_held"
                )
                let remaining = configuration.postureDwellDuration - dwellElapsed
                scheduleNextDecision(after: max(remaining, 0.05))
                return
            }

            let effectiveWanderProb = min(1.0, max(0.0, configuration.wanderProbability * policy.wanderProbabilityMultiplier))
            if isAutonomousEnabled && policy.allowsWandering && nextUnit() < effectiveWanderProb {
                activePostureIntent = .neutral
                postureEnteredAt = nil
                if attemptWander() {
                    if let current = lastDirective {
                        recordDecisionTelemetry(
                            now: now,
                            snapshot: contextSnapshot,
                            breakdown: utilityBreakdown,
                            directive: current,
                            outcome: "wander_started_from_sit"
                        )
                    }
                    return
                }
            }
            _ = requestPosture(.neutral)
            let step = arbitrator.evaluateTick(
                safetyInput: safetyInput,
                utilityScores: mergingScore(utilityBreakdown.finalScores, .idle, 0.90),
                isAutonomousMovementEnabled: isAutonomousEnabled && policy.allowsWandering,
                isAutonomousSleepingEnabled: false,
                hasValidWanderTarget: true,
                allowsAutonomousCues: policy.allowsAmbientCues,
                now: now
            )
            lastDirective = arbitrator.currentDirective
            recordDecisionTelemetry(
                now: now,
                snapshot: contextSnapshot,
                breakdown: utilityBreakdown,
                directive: step.directive,
                outcome: "sit_exited_to_idle"
            )
            scheduleNextDecision(after: nextIdleInterval())
            return
        }

        let wanderDeltaMultiplier = BehaviourPolicyDeltaStore.probabilityMultiplier(
            forClampedDelta: learningDeltas[.wander] ?? 0.0
        )
        let effectiveWanderProbability = min(
            1.0,
            max(
                0.0,
                configuration.wanderProbability
                    * policy.wanderProbabilityMultiplier
                    * wanderDeltaMultiplier
                    * personalityBehaviourPriors.wanderMultiplier
            )
        )
        let lookDeltaMultiplier = BehaviourPolicyDeltaStore.probabilityMultiplier(
            forClampedDelta: learningDeltas[.lookAround] ?? 0.0
        )
        let effectiveAllowsAmbientCues = policy.allowsAmbientCues
            && lookDeltaMultiplier > 0.1
            && personalityBehaviourPriors.ambientCueMultiplier > 0.1
        let roll = nextUnit()
        if isAutonomousEnabled && policy.allowsWandering && roll < effectiveWanderProbability {
            if !hasObservedBeforeNextWander && effectiveAllowsAmbientCues && personalityCoordinator.shouldObserveBeforeWandering() {
                hasObservedBeforeNextWander = true
                let lookDirective = BehaviourDirective(behaviourID: .lookAround, priority: .autonomousIdle, issuedAt: now)
                arbitrator.transition(to: lookDirective, at: now)
                _ = arbitrator.applyInternalStimulus(.ambientCueTriggered, at: now)
                feedbackDetector.recordAutonomousAction(
                    .lookAround,
                    contextCategoryName: currentContext.contextCategory.rawValue,
                    at: now
                )
                onBehaviorEvent?(.ambientCueTriggered(.curiousLook))
                lastDirective = lookDirective
                recordDecisionTelemetry(
                    now: now,
                    snapshot: contextSnapshot,
                    breakdown: utilityBreakdown,
                    directive: lookDirective,
                    outcome: "observe_before_wander"
                )
                scheduleNextDecision(after: max(0.5, configuration.settlingDuration))
                return
            }
            hasObservedBeforeNextWander = false
            if attemptWander() {
                if let current = lastDirective {
                    recordDecisionTelemetry(
                        now: now,
                        snapshot: contextSnapshot,
                        breakdown: utilityBreakdown,
                        directive: current,
                        outcome: "wander_started"
                    )
                }
                return
            }
        }

        hasObservedBeforeNextWander = false

        // Conservative sit selection modulated gently by calmness (`idleDurationMultiplier`) and Stage 3 delta (`J2`).
        let calmBias = min(max(policy.idleDurationMultiplier, 0.75), 1.35)
        let sitDeltaMultiplier = BehaviourPolicyDeltaStore.probabilityMultiplier(
            forClampedDelta: learningDeltas[.sit] ?? 0.0
        )
        let effectiveSitProbability = (policy.behaviorModeOverride == nil && configuration.sitProbability > 0)
            ? min(
                0.55,
                max(
                    0.0,
                    configuration.sitProbability
                        * calmBias
                        * sitDeltaMultiplier
                        * personalityBehaviourPriors.sitMultiplier
                )
            )
            : 0.0
        if effectiveSitProbability > 0 && nextUnit() >= (1.0 - effectiveSitProbability) {
            if requestPosture(.sitting) {
                lastDirective = arbitrator.currentDirective
                recordDecisionTelemetry(
                    now: now,
                    snapshot: contextSnapshot,
                    breakdown: utilityBreakdown,
                    directive: arbitrator.currentDirective,
                    outcome: "sit_started"
                )
                scheduleNextDecision(after: max(nextIdleInterval(), configuration.postureDwellDuration))
                return
            }
        }

        if effectiveAllowsAmbientCues {
            let cue = personalityCoordinator.selectAmbientCue()
            let lookDirective = BehaviourDirective(behaviourID: .lookAround, priority: .autonomousIdle, issuedAt: now)
            arbitrator.transition(to: lookDirective, at: now)
            _ = arbitrator.applyInternalStimulus(.ambientCueTriggered, at: now)
            feedbackDetector.recordAutonomousAction(
                .lookAround,
                contextCategoryName: currentContext.contextCategory.rawValue,
                at: now
            )
            onBehaviorEvent?(.ambientCueTriggered(cue))
            lastDirective = lookDirective
        } else {
            let idleDirective = BehaviourDirective(behaviourID: .idle, priority: .autonomousIdle, issuedAt: now)
            arbitrator.transition(to: idleDirective, at: now)
            lastDirective = idleDirective
        }
        var stepScores = utilityBreakdown.finalScores
        stepScores[arbitrator.currentDirective.behaviourID] = max(stepScores[arbitrator.currentDirective.behaviourID] ?? 0.0, 0.90)
        let finalStep = arbitrator.evaluateTick(
            safetyInput: safetyInput,
            utilityScores: stepScores,
            isAutonomousMovementEnabled: isAutonomousEnabled && policy.allowsWandering,
            isAutonomousSleepingEnabled: false,
            hasValidWanderTarget: true,
            allowsAutonomousCues: policy.allowsAmbientCues,
            now: now
        )
        recordDecisionTelemetry(
            now: now,
            snapshot: contextSnapshot,
            breakdown: utilityBreakdown,
            directive: finalStep.directive,
            outcome: "evaluated"
        )
        scheduleNextDecision(after: nextIdleInterval())
    }

    /// Updates passive desktop context constraints without overriding user interaction or visibility state.
    public func handleContextEvent(_ event: ContextEvent) {
        switch event {
        case .foregroundApplicationChanged(_, let current), .contextUpdated(let current):
            currentContext = current
        case .contextMonitoringStopped:
            currentContext = .unavailable
        case .contextMonitoringStarted:
            break
        }
        personalityCoordinator.recordContext(event)
        let isFocused = currentContext.isFullscreen
            || currentContext.contextCategory == .development
            || currentContext.contextCategory == .communication
        _ = arbitrator.applyInternalStimulus(.contextChanged(isFocusedContext: isFocused), at: nowProvider())
        reconcilePresencePolicy()
    }

    /// Updates coarse system activity state and reconciles sleep/lock/idle constraints safely.
    public func handleActivityEvent(_ event: ActivityEvent) {
        let oldState = currentActivityState
        switch event {
        case .stateChanged(_, let to):
            currentActivityState = to
        case .activityMonitoringStopped:
            currentActivityState = .unknown
        case .activityMonitoringStarted:
            break
        }

        if currentActivityState == .away {
            if awaySince == nil {
                awaySince = nowProvider()
            }
        } else {
            awaySince = nil
        }

        if currentActivityState == .away || currentActivityState == .sleeping || currentActivityState == .locked {
            if absenceSince == nil {
                absenceSince = nowProvider()
            }
        }

        let wasAwaySleeping = (oldState == .away && activePostureIntent == .sleeping)
        personalityCoordinator.recordActivity(event)
        reconcilePresencePolicy()

        guard isStarted, isVisible, !isUserInteracting, !isExternalMovementActive,
              activePresencePolicy.behaviorModeOverride != .paused else {
            return
        }

        let returnedFromAbsence = (oldState == .sleeping || oldState == .locked || oldState == .away)
        if returnedFromAbsence && currentActivityState == .active {
            let absentDuration = absenceSince.map { nowProvider().timeIntervalSince($0) } ?? 0.0
            absenceSince = nil
            var greeted = false
            if absentDuration >= configuration.greetReturnAbsenceDuration {
                greeted = requestGreeting(reason: .workstationWakeOrUnlock)
            }
            if !greeted && wasAwaySleeping {
                _ = requestPosture(.neutral)
            }
        } else {
            if currentActivityState == .active || currentActivityState == .idle || currentActivityState == .unknown {
                absenceSince = nil
            }
            if wasAwaySleeping && currentActivityState != .away {
                _ = requestPosture(.neutral)
            }
        }
    }

    /// Handles movement lifecycle events fanned out from `EchoMovementController`.
    public func handleMovementEvent(_ event: MovementEvent) {
        switch event {
        case .started:
            clearPostureAndGreetingIntentsForInterruption()
            if isStartingAutonomousWander {
                isStartingAutonomousWander = false
            } else {
                isExternalMovementActive = true
                currentWanderTarget = nil
                wasAutonomousWanderActive = false
                invalidateDecisionTimer()
            }
        case .updated:
            break
        case .ended(let outcome):
            isStartingAutonomousWander = false
            isExternalMovementActive = false
            currentWanderTarget = nil
            if wasAutonomousWanderActive {
                wasAutonomousWanderActive = false
                let now = nowProvider()
                switch outcome {
                case .arrived:
                    personalityCoordinator.recordWanderCompleted()
                    _ = arbitrator.applyInternalStimulus(.wanderCompleted, at: now)
                case .interrupted, .cancelled:
                    personalityCoordinator.recordWanderInterrupted()
                    _ = arbitrator.applyInternalStimulus(.wanderInterrupted, at: now)
                    if let signal = feedbackDetector.evaluateWanderInterrupted(
                        contextCategoryName: currentContext.contextCategory.rawValue,
                        at: now
                    ) {
                        recordCapturedFeedbackSignal(signal)
                    }
                case .failed:
                    break
                }
                reconcilePolicyValuesOnly()
            }
            enterSettlingIfPermitted()
        }
    }

    /// Handles pointer interaction events fanned out from `EchoInteractionController`.
    public func handleInteractionEvent(_ event: InteractionEvent) {
        personalityCoordinator.recordInteraction(event)
        switch event {
        case .hoverChanged(let isHovering):
            if isHovering {
                isUserInteracting = true
                invalidateDecisionTimer()
                cancelActiveAutonomousWanderIfNeeded()
                reconcilePresencePolicy()
                transition(to: .observing)
            } else {
                let stillActive = (interactionController?.state ?? .idle) != .idle
                isUserInteracting = stillActive
                reconcilePresencePolicy()
                if !stillActive {
                    recordPostInteractionCooldown()
                    enterSettlingIfPermitted()
                }
            }
        case .cursorGazeUpdated:
            break
        case .tapTriggered:
            if activeExpressionSession == .talking {
                // Non-interruptible speech resists tap reactions (`B5.2B` / A5 contract).
                let stillHovering = interactionController?.isHovering ?? false
                isUserInteracting = stillHovering
                reconcilePresencePolicy()
                if stillHovering {
                    transition(to: .observing)
                }
                return
            }
            isUserInteracting = true
            invalidateDecisionTimer()
            currentWanderTarget = nil
            wasAutonomousWanderActive = false
            clearPostureAndGreetingIntentsForInterruption()
            _ = arbitrator.applyInternalStimulus(.userInteraction, at: nowProvider())
            reconcilePresencePolicy()
            transition(to: .observing)
        case .dragStarted:
            let dragNow = nowProvider()
            isPointerDragging = true
            isUserInteracting = true
            invalidateDecisionTimer()
            currentWanderTarget = nil
            wasAutonomousWanderActive = false
            clearPostureAndGreetingIntentsForInterruption()
            if let dismissal = feedbackDetector.evaluateDragStarted(at: dragNow) {
                recordCapturedFeedbackSignal(dismissal)
            }
            _ = arbitrator.applyInternalStimulus(.userInteraction, at: dragNow)
            reconcilePresencePolicy()
            transition(to: .observing)
        case .dragEnded:
            isPointerDragging = false
            let stillHovering = interactionController?.isHovering ?? false
            isUserInteracting = stillHovering
            recordPostInteractionCooldown()
            reconcilePresencePolicy()
            if stillHovering {
                transition(to: .observing)
            } else {
                enterSettlingIfPermitted()
            }
        }
    }

    /// Resumes settling once an expressive tap reaction animation finishes.
    public func handleTapReactionCompleted() {
        let stillHovering = interactionController?.isHovering ?? false
        isUserInteracting = stillHovering
        recordPostInteractionCooldown()
        reconcilePresencePolicy()
        if stillHovering {
            transition(to: .observing)
        } else {
            enterSettlingIfPermitted()
        }
    }

    /// Pauses autonomous scheduling and cancels active autonomous wandering when hidden.
    public func handleVisibilityChanged(_ visible: Bool) {
        isVisible = visible
        if !visible {
            if hiddenSince == nil {
                hiddenSince = nowProvider()
            }
            awaySince = nil
            isUserInteracting = false
            isPointerDragging = false
            isExternalMovementActive = false
            hasObservedBeforeNextWander = false
            clearPostureAndGreetingIntentsForInterruption()
            invalidateDecisionTimer()
            cancelActiveAutonomousWanderIfNeeded()
            reconcilePresencePolicy()
            transition(to: .paused)
        } else {
            let hiddenElapsed = hiddenSince.map { nowProvider().timeIntervalSince($0) } ?? 0.0
            hiddenSince = nil
            let activeInteraction = interactionController.map { $0.state != .idle || $0.isHovering } ?? false
            isUserInteracting = activeInteraction
            reconcilePresencePolicy()
            if isStarted && mode == .paused {
                if activePresencePolicy.behaviorModeOverride == .paused {
                    return
                }
                if activeInteraction {
                    transition(to: .observing)
                } else {
                    transition(to: .resting)
                    if hiddenElapsed >= configuration.greetReturnAbsenceDuration {
                        _ = requestGreeting(reason: .visibilityReturn)
                    }
                    scheduleNextDecisionWithCooldown()
                }
            }
        }
    }

    /// Stops timers and releases transient behavior state prior to termination.
    public func shutdown() {
        isStarted = false
        invalidateDecisionTimer()
        currentWanderTarget = nil
        wasAutonomousWanderActive = false
        hasObservedBeforeNextWander = false
        isUserInteracting = false
        isPointerDragging = false
        isExternalMovementActive = false
        isStartingAutonomousWander = false
        clearPostureAndGreetingIntentsForInterruption()
        _ = flushTelemetry()
        saveInternalStateCheckpoint()
        arbitrator.reset(at: nowProvider())
        lastDirective = nil
        hiddenSince = nil
        awaySince = nil
        absenceSince = nil
        currentActivityState = .unknown
        reconcilePresencePolicy()
        transition(to: .paused)
    }

    private func reconcilePolicyValuesOnly() {
        let resolved = policyResolver.resolve(
            context: currentContext,
            activityState: currentActivityState,
            contextPolicy: contextPolicy,
            activityPolicy: activityPolicy,
            personalityAdjustment: personalityCoordinator.currentAdjustment,
            isUserInteracting: isUserInteracting,
            isWindowVisible: isVisible
        )
        let previousIntensity = activePresencePolicy.reactionIntensity
        activePresencePolicy = resolved
        if previousIntensity != resolved.reactionIntensity {
            onReactionIntensityChanged?(resolved.reactionIntensity)
        }
    }

    private func reconcilePresencePolicy() {
        let resolved = policyResolver.resolve(
            context: currentContext,
            activityState: currentActivityState,
            contextPolicy: contextPolicy,
            activityPolicy: activityPolicy,
            personalityAdjustment: personalityCoordinator.currentAdjustment,
            isUserInteracting: isUserInteracting,
            isWindowVisible: isVisible
        )
        applyResolvedPolicy(resolved)
    }

    private func applyResolvedPolicy(_ resolved: ResolvedPresencePolicy) {
        let previousSleepSuspension = activePresencePolicy.suspendsAnimationLoops
        let previousIntensity = activePresencePolicy.reactionIntensity
        activePresencePolicy = resolved

        if previousIntensity != resolved.reactionIntensity {
            onReactionIntensityChanged?(resolved.reactionIntensity)
        }

        if isVisible && previousSleepSuspension != resolved.suspendsAnimationLoops {
            onSystemSleepSuspensionChanged?(resolved.suspendsAnimationLoops)
        }

        guard isStarted else {
            return
        }

        if !isVisible || resolved.behaviorModeOverride == .paused {
            let hadActiveSession = (activeExpressionSession != .none)
            clearPostureAndGreetingIntentsForInterruption()
            awaySince = nil
            invalidateDecisionTimer()
            cancelActiveAutonomousWanderIfNeeded()
            if hadActiveSession && isVisible {
                onBehaviorEvent?(.expressiveSessionEnded(immediate: true))
            }
            transition(to: .paused)
            return
        }

        if isUserInteracting || resolved.behaviorModeOverride == .observing {
            invalidateDecisionTimer()
            cancelActiveAutonomousWanderIfNeeded()
            transition(to: .observing)
            return
        }

        if mode == .paused {
            transition(to: .resting)
            if activeExpressionSession != .none {
                scheduleRemainingSessionTimeout()
            } else {
                scheduleNextDecisionWithCooldown()
            }
        } else if mode == .resting && !isExternalMovementActive {
            if activeExpressionSession != .none {
                scheduleRemainingSessionTimeout()
            } else {
                scheduleNextDecisionWithCooldown()
            }
        }
    }

    private func attemptWander() -> Bool {
        guard let origin = currentWindowOrigin() else {
            return false
        }
        let size = currentWindowSize()
        let screens = screenProvider()
        guard let target = planner.planTarget(
            from: origin,
            windowSize: size,
            screens: screens,
            configuration: configuration
        ) else {
            return false
        }

        isStartingAutonomousWander = true
        currentWanderTarget = target
        let accepted: Bool
        if let wanderExecutor {
            accepted = wanderExecutor(target)
        } else {
            let request = MovementRequest(
                destination: target,
                preferredSpeed: configuration.wanderSpeedPointsPerSecond
            )
            accepted = movementController?.move(to: request) ?? false
        }
        isStartingAutonomousWander = false

        guard accepted else {
            currentWanderTarget = nil
            return false
        }

        let now = nowProvider()
        wasAutonomousWanderActive = true
        transition(to: .wandering)
        let wanderDirective = BehaviourDirective(
            behaviourID: .wander,
            priority: .autonomousIdle,
            targetPoint: target,
            issuedAt: now
        )
        arbitrator.transition(to: wanderDirective, at: now)
        lastDirective = wanderDirective
        feedbackDetector.recordAutonomousAction(
            .wander,
            contextCategoryName: currentContext.contextCategory.rawValue,
            at: now
        )
        onBehaviorEvent?(.wanderRequested(target: target))
        return true
    }

    /// Explicitly records a user dismissal of a proactive prompt or greeting (`PHASE-J J1`).
    @discardableResult
    public func recordProactivePromptDismissal(
        relatedBehaviour: BehaviourID = .greet,
        elapsedSeconds: TimeInterval = 0.5
    ) -> ImplicitDesktopFeedbackSignal {
        let signal = feedbackDetector.evaluateProactivePromptCancelled(
            relatedBehaviour: relatedBehaviour,
            elapsedSeconds: elapsedSeconds,
            contextCategoryName: currentContext.contextCategory.rawValue,
            at: nowProvider()
        )
        recordCapturedFeedbackSignal(signal)
        return signal
    }

    private func recordCapturedFeedbackSignal(_ signal: ImplicitDesktopFeedbackSignal) {
        recentFeedbackSignals.append(signal)
        if recentFeedbackSignals.count > 64 {
            recentFeedbackSignals.removeFirst(recentFeedbackSignals.count - 64)
        }
        onFeedbackSignalCaptured?(signal)
    }

    private func currentSafetyGateInput() -> SafetyGateInput {
        SafetyGateInput(
            isWindowVisible: isVisible,
            isSystemSleeping: currentActivityState == .sleeping,
            isSessionLocked: currentActivityState == .locked,
            isUserInteracting: isUserInteracting,
            isVoiceActive: activeExpressionSession != .none,
            isQuietModeEnabled: isQuietModeEnabled,
            typingInactivitySeconds: currentTypingInactivitySeconds
        )
    }

    private func currentScoreContextSnapshot(
        at now: Date,
        updatedState: InternalState
    ) -> BehaviourScoreContextSnapshot {
        let awayDuration = (currentActivityState == .away)
            ? (awaySince.map { max(0.0, now.timeIntervalSince($0)) } ?? 0.0)
            : 0.0
        return BehaviourScoreContextSnapshot(
            timestamp: now,
            contextCategoryName: currentContext.contextCategory.rawValue,
            isFullscreen: currentContext.isFullscreen,
            activityStateName: currentActivityState.rawValue,
            awayDurationSeconds: awayDuration,
            typingInactivitySeconds: currentTypingInactivitySeconds,
            isQuietModeEnabled: isQuietModeEnabled,
            isAutonomousMovementEnabled: isAutonomousEnabled,
            wanderProbabilityMultiplier: activePresencePolicy.wanderProbabilityMultiplier,
            idleDurationMultiplier: activePresencePolicy.idleDurationMultiplier,
            ambientCueFrequencyMultiplier: personalityCoordinator.currentAdjustment.ambientCueFrequencyMultiplier,
            allowsWanderingByPolicy: activePresencePolicy.allowsWandering,
            allowsAmbientCuesByPolicy: activePresencePolicy.allowsAmbientCues,
            internalState: updatedState
        )
    }

    private func mergingScore(
        _ base: [BehaviourID: Double],
        _ key: BehaviourID,
        _ value: Double
    ) -> [BehaviourID: Double] {
        var copy = base
        copy[key] = value
        return copy
    }

    private func recordDecisionTelemetry(
        now: Date,
        snapshot: BehaviourScoreContextSnapshot,
        breakdown: UtilityScoreBreakdown,
        directive: BehaviourDirective,
        outcome: String
    ) {
        let hysteresis = arbitrator.lastHysteresisResult
        telemetryLogger.record(
            DecisionTelemetryRecord(
                traceID: directive.decisionTraceID,
                timestamp: now,
                contextSnapshot: snapshot,
                candidateScores: breakdown.finalScores,
                maskedReasons: arbitrator.lastFeasibilityResult?.maskedReasons ?? [:],
                chosenBehaviour: directive.behaviourID,
                priorityTier: directive.priority,
                hysteresisReason: hysteresis?.reason ?? .heldCurrentAsTopCandidate,
                didSwitch: hysteresis?.didSwitch ?? false,
                outcome: outcome
            )
        )
    }

    @discardableResult
    private func evaluateSafetyGate() -> SafetyGateDecision {
        let decision = HardSafetyGate.evaluate(
            input: currentSafetyGateInput(),
            configuration: safetyGateConfiguration
        )
        currentSafetyGateDecision = decision
        return decision
    }

    private func enterSettlingIfPermitted() {
        guard isStarted, isVisible, !isUserInteracting, !isExternalMovementActive,
              activePresencePolicy.behaviorModeOverride != .paused else {
            if !isVisible || activePresencePolicy.behaviorModeOverride == .paused {
                invalidateDecisionTimer()
                transition(to: .paused)
            }
            return
        }
        if activeExpressionSession != .none {
            transition(to: .resting)
            scheduleRemainingSessionTimeout()
            return
        }
        transition(to: .settling)
        scheduleNextDecision(after: effectiveSettlingDuration)
    }

    private func cancelActiveAutonomousWanderIfNeeded() {
        guard currentWanderTarget != nil || mode == .wandering else { return }
        currentWanderTarget = nil
        if wasAutonomousWanderActive {
            wasAutonomousWanderActive = false
            personalityCoordinator.recordWanderInterrupted()
        }
        movementController?.cancel()
    }

    private func recordPostInteractionCooldown() {
        guard configuration.postInteractionCooldown > 0 else { return }
        let targetCooldown = nowProvider().addingTimeInterval(configuration.postInteractionCooldown)
        if let existing = cooldownUntil, existing > targetCooldown {
            return
        }
        cooldownUntil = targetCooldown
    }

    private func scheduleNextDecisionWithCooldown() {
        let idleDelay = nextIdleInterval()
        let cooldownRemaining = cooldownUntil.map { max(0.0, $0.timeIntervalSince(nowProvider())) } ?? 0.0
        scheduleNextDecision(after: max(idleDelay, cooldownRemaining))
    }

    private func scheduleNextDecision(after delay: TimeInterval) {
        invalidateDecisionTimer()
        guard isStarted, isVisible, !isUserInteracting, !isExternalMovementActive,
              activePresencePolicy.behaviorModeOverride != .paused else {
            return
        }
        let safeDelay = max(0.05, delay)
        let timer = Timer.scheduledTimer(withTimeInterval: safeDelay, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.evaluateNextBehaviorStep()
            }
        }
        decisionTimer = timer
    }

    private func startExpressiveSession(
        _ targetSession: BehaviorExpressionSessionState,
        event: BehaviorEvent,
        timeout: TimeInterval,
        allowDuringHover: Bool = false
    ) -> Bool {
        guard isStarted, isVisible,
              !isInteractionBlockingExpressiveSession(allowDuringHover: allowDuringHover),
              !isExternalMovementActive,
              activePresencePolicy.behaviorModeOverride != .paused else {
            return false
        }

        let now = nowProvider()
        if mode == .wandering || currentWanderTarget != nil {
            arbitrator.transition(
                to: BehaviourDirective(
                    behaviourID: .wander,
                    priority: .autonomousIdle,
                    targetPoint: currentWanderTarget,
                    issuedAt: now
                ),
                at: now,
                recordPreviousCooldown: false
            )
            cancelActiveAutonomousWanderIfNeeded()
            transition(to: .resting)
        } else if mode == .settling {
            transition(to: .resting)
        }

        let hadPriorTimer = (decisionTimer != nil)
        pendingSessionRollback = SessionDispatchSnapshot(
            session: activeExpressionSession,
            sessionEnteredAt: expressionSessionEnteredAt,
            postureIntent: activePostureIntent,
            postureEnteredAt: postureEnteredAt,
            isGreetingActive: isGreetingActive,
            lastGreetTimestamp: lastGreetTimestamp,
            previousGreetTimestamp: previousGreetTimestamp,
            arbitratorSnapshot: arbitrator
        )

        let wasIdleSession = (activeExpressionSession == .none)
        activeExpressionSession = targetSession
        expressionSessionEnteredAt = now
        isGreetingActive = false
        previousGreetTimestamp = nil
        if activePostureIntent == .sleeping {
            activePostureIntent = .neutral
            postureEnteredAt = nil
        }

        let mappedID: BehaviourID = switch targetSession {
        case .listening: .listen
        case .thinking: .think
        case .talking: .talk
        case .none: .idle
        }
        let sessionDirective = BehaviourDirective(
            behaviourID: mappedID,
            priority: .voiceOrChat,
            interruptionPolicy: .nonPreemptibleByAutonomous,
            issuedAt: now
        )
        if wasIdleSession {
            _ = arbitrator.beginInterruption(with: sessionDirective, at: now)
        } else {
            arbitrator.transition(to: sessionDirective, at: now, recordPreviousCooldown: false)
        }
        lastDirective = sessionDirective

        onBehaviorEvent?(event)
        pendingSessionRollback = nil

        guard activeExpressionSession == targetSession else {
            if activeExpressionSession == .none && hadPriorTimer && decisionTimer == nil {
                scheduleNextDecisionWithCooldown()
            } else if activeExpressionSession != .none {
                scheduleRemainingSessionTimeout()
            }
            return false
        }

        scheduleNextDecision(after: timeout)
        return true
    }

    /// Replaces the full active Stage 3 policy delta set (`PHASE-J J2`, synced from `echo_core`).
    public func applyPolicyDeltas(_ deltas: [BehaviourPolicyDelta]) {
        policyDeltaStore.replaceAll(deltas)
    }

    /// Inserts or updates one clamped Stage 3 policy delta immediately (`PHASE-J J2`, live `WS` push).
    public func upsertPolicyDelta(_ delta: BehaviourPolicyDelta) {
        policyDeltaStore.upsert(delta)
    }

    /// Returns the resolved clamped modifier (`[-0.5, +0.5]`) for a named key in the active context (`J2`).
    public func resolvedPolicyModifier(forKey key: String) -> Double {
        policyDeltaStore.resolvedModifier(
            forKey: key,
            contextCategoryName: currentContext.contextCategory.rawValue
        )
    }

    /// Applies bounded personality behaviour priors synced from Python `PersonalityEngine` (`K1`/`K2`).
    public func applyPersonalityPriors(_ priors: PersonalityBehaviourPriors) {
        personalityBehaviourPriors = priors
        let updatedInternal = arbitrator.internalStateEngine.configuration.updatingBaselines(from: priors)
        arbitrator.updateInternalStateConfiguration(updatedInternal)
    }

    /// Saves current 6-variable `InternalState` checkpoint atomically to disk (`K2`).
    public func saveInternalStateCheckpoint() {
        guard let checkpointStore else { return }
        let now = nowProvider()
        try? checkpointStore.save(
            state: arbitrator.internalState,
            lastBehaviourID: arbitrator.currentDirective.behaviourID,
            at: now
        )
        lastCheckpointSavedAt = now
    }

    private func saveInternalStateCheckpointIfDue(now: Date) {
        guard checkpointStore != nil else { return }
        if let lastSaved = lastCheckpointSavedAt, now.timeIntervalSince(lastSaved) < 15.0 {
            return
        }
        saveInternalStateCheckpoint()
    }

    private func maxSessionDuration(for session: BehaviorExpressionSessionState) -> TimeInterval {
        switch session {
        case .listening:
            return configuration.maxListeningDuration
        case .thinking:
            return configuration.maxThinkingDuration
        case .talking:
            return configuration.maxTalkingDuration
        case .none:
            return configuration.maxIdleDuration
        }
    }

    private func scheduleRemainingSessionTimeout() {
        guard activeExpressionSession != .none else {
            return
        }
        let limit = maxSessionDuration(for: activeExpressionSession)
        let elapsed = expressionSessionEnteredAt.map { nowProvider().timeIntervalSince($0) } ?? limit
        if elapsed >= limit {
            _ = endExpressiveSession(immediate: false)
            return
        }
        scheduleNextDecision(after: max(0.05, limit - elapsed))
    }

    private func resolveInterruptionAfterCompletion(now: Date) {
        let outcome = arbitrator.endInterruption(at: now, allowResume: activePostureIntent != .sleeping)
        lastDirective = arbitrator.currentDirective
        switch outcome {
        case .resume(let frame):
            if frame.directive.behaviourID == .sit && activePostureIntent == .sitting {
                postureEnteredAt = arbitrator.currentBehaviourEnteredAt
            }
        case .expired:
            if activePostureIntent == .sitting && activeExpressionSession == .none && !isGreetingActive {
                _ = requestPosture(.neutral)
            }
        case .reevaluate, .empty:
            break
        }
    }

    private func clearPostureAndGreetingIntentsForInterruption() {
        activePostureIntent = .neutral
        postureEnteredAt = nil
        activeExpressionSession = .none
        expressionSessionEnteredAt = nil
        pendingSessionRollback = nil
        pendingGreetArbitratorRollback = nil
        isGreetingActive = false
        previousGreetTimestamp = nil
        arbitrator.clearInterruptions()
        let idleDirective = BehaviourDirective(
            behaviourID: .idle,
            priority: .autonomousIdle,
            issuedAt: nowProvider()
        )
        arbitrator.transition(to: idleDirective, at: nowProvider(), recordPreviousCooldown: false)
        lastDirective = idleDirective
    }

    private func isInteractionBlockingExpressiveSession(allowDuringHover: Bool) -> Bool {
        guard isUserInteracting else { return false }
        guard allowDuringHover else { return true }
        if isPointerDragging { return true }
        if let state = interactionController?.state, state == .dragging || state == .pressed {
            return true
        }
        return false
    }

    private func invalidateDecisionTimer() {
        decisionTimer?.invalidate()
        decisionTimer = nil
    }

    private func transition(to newMode: PresenceMode) {
        let oldMode = mode
        guard oldMode != newMode else { return }
        mode = newMode
        onBehaviorEvent?(.modeChanged(from: oldMode, to: newMode))
    }

    private func isMovementActive(_ state: MovementState) -> Bool {
        switch state {
        case .preparing, .moving, .decelerating:
            return true
        case .idle, .arrived, .interrupted, .cancelled, .failed:
            return false
        }
    }

    private func currentWindowOrigin() -> CGPoint? {
        if let originProvider {
            return originProvider()
        }
        return windowController?.panel?.frame.origin
    }

    private func currentWindowSize() -> CGSize {
        if let frameSize = windowController?.panel?.frame.size {
            return frameSize
        }
        return windowController?.configuration.size ?? CGSize(width: 240, height: 240)
    }

    /// Exposes the resolved context+activity+personality settling duration for inspection and testing.
    public var effectiveSettlingDuration: TimeInterval {
        max(0.05, configuration.settlingDuration * activePresencePolicy.settlingDurationMultiplier)
    }

    /// Exposes the resolved context+activity+personality resting interval range for inspection and testing.
    public var effectiveIdleIntervalRange: ClosedRange<TimeInterval> {
        let multiplier = activePresencePolicy.idleDurationMultiplier
        let minDelay = configuration.minIdleDuration * multiplier
        let maxDelay = max(minDelay, configuration.maxIdleDuration * multiplier)
        return minDelay...maxDelay
    }

    private func nextIdleInterval() -> TimeInterval {
        if let cadenceHz = configuration.decisionCadenceHz {
            return max(0.05, 1.0 / cadenceHz)
        }
        let range = effectiveIdleIntervalRange
        let span = range.upperBound - range.lowerBound
        return range.lowerBound + nextUnit() * span
    }

    private func nextUnit() -> Double {
        let value = randomUnit()
        if !value.isFinite { return 0.0 }
        return min(0.999999999999, max(0.0, value))
    }
}
