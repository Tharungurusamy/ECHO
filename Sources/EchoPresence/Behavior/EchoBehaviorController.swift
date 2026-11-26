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

        if let cooldownUntil, cooldownUntil > now {
            scheduleNextDecision(after: max(0.05, cooldownUntil.timeIntervalSince(now)))
            return
        }

        let policy = activePresencePolicy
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
        switch event {
        case .stateChanged(_, let to):
            currentActivityState = to
        case .activityMonitoringStopped:
            currentActivityState = .unknown
        case .activityMonitoringStarted:
            break
        }
        personalityCoordinator.recordActivity(event)
        reconcilePresencePolicy()
    }

    /// Handles movement lifecycle events fanned out from `EchoMovementController`.
    public func handleMovementEvent(_ event: MovementEvent) {
        switch event {
        case .started:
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
        case .tapTriggered, .dragStarted:
            isUserInteracting = true
            invalidateDecisionTimer()
            currentWanderTarget = nil
            wasAutonomousWanderActive = false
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
            isUserInteracting = false
            isExternalMovementActive = false
            hasObservedBeforeNextWander = false
            invalidateDecisionTimer()
            cancelActiveAutonomousWanderIfNeeded()
            reconcilePresencePolicy()
            transition(to: .paused)
        } else {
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
            invalidateDecisionTimer()
            cancelActiveAutonomousWanderIfNeeded()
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
            scheduleNextDecisionWithCooldown()
        } else if mode == .resting && !isExternalMovementActive {
            scheduleNextDecisionWithCooldown()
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
