import AppKit
import Foundation

/// Coordinates ECHO's autonomous desktop presence, idle resting, ambient cues, and occasional wandering,
/// integrating passive desktop context, coarse activity policies, and personality/emotional modulation.
@MainActor
public final class EchoBehaviorController {
    public let configuration: BehaviorConfiguration
    public private(set) var contextPolicy: ContextBehaviorPolicy
    public private(set) var activityPolicy: ActivityBehaviorPolicy
    public let policyResolver: PresencePolicyResolver
    public let personalityCoordinator: PersonalityCoordinator

    public private(set) var mode: PresenceMode = .paused
    public private(set) var currentContext: DesktopContext = .unavailable
    public private(set) var currentActivityState: ActivityState = .unknown
    public private(set) var activePresencePolicy: ResolvedPresencePolicy
    public private(set) var isAutonomousEnabled: Bool
    public private(set) var cooldownUntil: Date?
    public private(set) var currentWanderTarget: CGPoint?
    public private(set) var activePostureIntent: BehaviorPostureDirective = .neutral
    public private(set) var activeExpressionSession: BehaviorExpressionSessionState = .none
    public private(set) var isGreetingActive: Bool = false
    public private(set) var lastGreetTimestamp: Date?

    public var activeBehaviorRule: ContextBehaviorRule {
        contextPolicy.effectiveRule(for: currentContext)
    }
    public var hasScheduledDecisionTimer: Bool { decisionTimer != nil }
    public var onBehaviorEvent: ((BehaviorEvent) -> Void)?
    public var onSystemSleepSuspensionChanged: ((Bool) -> Void)?
    public var onReactionIntensityChanged: ((CGFloat) -> Void)?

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

    private var decisionTimer: Timer?
    private var isStarted = false
    private var isVisible = true
    private var isUserInteracting = false
    private var isExternalMovementActive = false
    private var isStartingAutonomousWander = false
    private var wasAutonomousWanderActive = false
    private var hasObservedBeforeNextWander = false
    private var postureEnteredAt: Date?
    private var expressionSessionEnteredAt: Date?
    private var pendingSessionRollback: SessionDispatchSnapshot?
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
    }

    public init(
        configuration: BehaviorConfiguration = BehaviorConfiguration(),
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
        nowProvider: @escaping @Sendable () -> Date = Date.init,
        randomUnit: @escaping @Sendable () -> Double = { Double.random(in: 0.0..<1.0) }
    ) {
        self.configuration = configuration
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
            cancelActiveAutonomousWanderIfNeeded()
            transition(to: .resting)
        } else if mode == .settling {
            transition(to: .resting)
        }

        previousGreetTimestamp = lastGreetTimestamp
        lastGreetTimestamp = now
        isGreetingActive = true
        if activeExpressionSession != .none {
            activeExpressionSession = .none
            expressionSessionEnteredAt = nil
        }
        if activePostureIntent == .sleeping {
            activePostureIntent = .neutral
            postureEnteredAt = nil
        }
        onBehaviorEvent?(.greetingRequested(reason: reason))
        return isGreetingActive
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

        activePostureIntent = directive
        postureEnteredAt = (directive == .neutral) ? nil : nowProvider()
        onBehaviorEvent?(.postureRequested(directive))
        return activePostureIntent == directive
    }

    /// Starts a policy-gated, timeout-bounded listening behavior session without activating audio capture.
    @discardableResult
    public func beginListening() -> Bool {
        guard isStarted, isVisible, !isUserInteracting, !isExternalMovementActive,
              activePresencePolicy.behaviorModeOverride != .paused else {
            return false
        }
        if activeExpressionSession == .listening {
            return true
        }
        return startExpressiveSession(
            .listening,
            event: .listeningStarted,
            timeout: configuration.maxListeningDuration
        )
    }

    /// Starts a policy-gated, timeout-bounded thinking behavior session.
    @discardableResult
    public func beginThinking() -> Bool {
        guard isStarted, isVisible, !isUserInteracting, !isExternalMovementActive,
              activePresencePolicy.behaviorModeOverride != .paused else {
            return false
        }
        if activeExpressionSession == .thinking {
            return true
        }
        return startExpressiveSession(
            .thinking,
            event: .thinkingStarted,
            timeout: configuration.maxThinkingDuration
        )
    }

    /// Starts a policy-gated, intensity-driven talking behavior session (or updates intensity if already talking).
    @discardableResult
    public func startTalking(intensity: CGFloat = 0.5) -> Bool {
        let clamped = CharacterAnimationActions.clampTalkIntensity(intensity)
        if activeExpressionSession == .talking {
            return updateTalkingIntensity(clamped)
        }
        return startExpressiveSession(
            .talking,
            event: .talkingStarted(intensity: clamped),
            timeout: configuration.maxTalkingDuration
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
        let clamped = CharacterAnimationActions.clampTalkIntensity(intensity)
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
        activeExpressionSession = .none
        expressionSessionEnteredAt = nil
        if activePostureIntent == .sitting {
            postureEnteredAt = nowProvider()
        }
        onBehaviorEvent?(.expressiveSessionEnded(immediate: immediate))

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
                pendingSessionRollback = nil
            } else {
                activeExpressionSession = .none
                expressionSessionEnteredAt = nil
            }
        case .talkingIntensityUpdated, .expressiveSessionEnded:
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

        // Conservative visible sleeping when user has been `.away` past `awaySleepDelay`.
        if currentActivityState == .away && configuration.allowsAutonomousSleeping {
            let awayStart = awaySince ?? now
            if awaySince == nil { awaySince = awayStart }
            if activePostureIntent == .sleeping {
                scheduleNextDecision(after: nextIdleInterval())
                return
            }
            if now.timeIntervalSince(awayStart) >= configuration.awaySleepDelay {
                _ = requestPosture(.sleeping)
                scheduleNextDecision(after: nextIdleInterval())
                return
            }
        }

        // Respect bounded dwell while sitting to avoid sit/stand oscillation.
        let policy = activePresencePolicy
        if activePostureIntent == .sitting {
            let dwellElapsed = postureEnteredAt.map { now.timeIntervalSince($0) } ?? configuration.postureDwellDuration
            if dwellElapsed < configuration.postureDwellDuration {
                let remaining = configuration.postureDwellDuration - dwellElapsed
                scheduleNextDecision(after: max(remaining, 0.05))
                return
            }

            let effectiveWanderProb = min(1.0, max(0.0, configuration.wanderProbability * policy.wanderProbabilityMultiplier))
            if isAutonomousEnabled && policy.allowsWandering && nextUnit() < effectiveWanderProb {
                activePostureIntent = .neutral
                postureEnteredAt = nil
                if attemptWander() {
                    return
                }
            }
            _ = requestPosture(.neutral)
            scheduleNextDecision(after: nextIdleInterval())
            return
        }

        let effectiveWanderProbability = min(
            1.0,
            max(0.0, configuration.wanderProbability * policy.wanderProbabilityMultiplier)
        )
        let roll = nextUnit()
        if isAutonomousEnabled && policy.allowsWandering && roll < effectiveWanderProbability {
            if !hasObservedBeforeNextWander && policy.allowsAmbientCues && personalityCoordinator.shouldObserveBeforeWandering() {
                hasObservedBeforeNextWander = true
                onBehaviorEvent?(.ambientCueTriggered(.curiousLook))
                scheduleNextDecision(after: max(0.5, configuration.settlingDuration))
                return
            }
            hasObservedBeforeNextWander = false
            if attemptWander() {
                return
            }
        }

        hasObservedBeforeNextWander = false

        // Conservative sit selection modulated gently by calmness (`idleDurationMultiplier`).
        let calmBias = min(max(policy.idleDurationMultiplier, 0.75), 1.35)
        let effectiveSitProbability = (policy.behaviorModeOverride == nil && configuration.sitProbability > 0)
            ? min(0.55, max(0.0, configuration.sitProbability * calmBias))
            : 0.0
        if effectiveSitProbability > 0 && nextUnit() >= (1.0 - effectiveSitProbability) {
            if requestPosture(.sitting) {
                scheduleNextDecision(after: max(nextIdleInterval(), configuration.postureDwellDuration))
                return
            }
        }

        if policy.allowsAmbientCues {
            let cue = personalityCoordinator.selectAmbientCue()
            onBehaviorEvent?(.ambientCueTriggered(cue))
        }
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
                switch outcome {
                case .arrived:
                    personalityCoordinator.recordWanderCompleted()
                case .interrupted, .cancelled:
                    personalityCoordinator.recordWanderInterrupted()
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
            reconcilePresencePolicy()
            transition(to: .observing)
        case .dragStarted:
            isUserInteracting = true
            invalidateDecisionTimer()
            currentWanderTarget = nil
            wasAutonomousWanderActive = false
            clearPostureAndGreetingIntentsForInterruption()
            reconcilePresencePolicy()
            transition(to: .observing)
        case .dragEnded:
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
        isExternalMovementActive = false
        isStartingAutonomousWander = false
        clearPostureAndGreetingIntentsForInterruption()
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

        wasAutonomousWanderActive = true
        transition(to: .wandering)
        onBehaviorEvent?(.wanderRequested(target: target))
        return true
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
        timeout: TimeInterval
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

        let now = nowProvider()
        let hadPriorTimer = (decisionTimer != nil)
        pendingSessionRollback = SessionDispatchSnapshot(
            session: activeExpressionSession,
            sessionEnteredAt: expressionSessionEnteredAt,
            postureIntent: activePostureIntent,
            postureEnteredAt: postureEnteredAt,
            isGreetingActive: isGreetingActive,
            lastGreetTimestamp: lastGreetTimestamp,
            previousGreetTimestamp: previousGreetTimestamp
        )

        activeExpressionSession = targetSession
        expressionSessionEnteredAt = now
        isGreetingActive = false
        previousGreetTimestamp = nil
        if activePostureIntent == .sleeping {
            activePostureIntent = .neutral
            postureEnteredAt = nil
        }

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

    private func clearPostureAndGreetingIntentsForInterruption() {
        activePostureIntent = .neutral
        postureEnteredAt = nil
        activeExpressionSession = .none
        expressionSessionEnteredAt = nil
        pendingSessionRollback = nil
        isGreetingActive = false
        previousGreetTimestamp = nil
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
