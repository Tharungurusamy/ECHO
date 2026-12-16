import Foundation
import SpriteKit

/// Coordinates ECHO's modular character animations across independent rig channels and priority tiers.
@MainActor
public final class CharacterAnimationCoordinator {
    public private(set) weak var character: EchoCharacterNode?
    public let configuration: AnimationConfiguration
    public private(set) var state: AnimationLifecycleState = .stopped
    public private(set) var posture: ExpressivePostureState = .neutral
    public private(set) var suspendedPosture: ExpressivePostureState = .neutral
    public private(set) var channelOccupancies: [AnimationChannel: ChannelOccupancy] = [:]
    public private(set) var reactionIntensity: CGFloat = 1.0
    public private(set) var currentListenIntensity: CGFloat = 0.0
    public private(set) var currentTalkIntensity: CGFloat = 0.0
    public private(set) var isPerceivingActive: Bool = false
    public var onTapReactionCompleted: (() -> Void)?
    public var onGreetCompleted: (() -> Void)?

    /// Updates bounded expressive reaction amplitude driven externally by behavior policy.
    public func updateReactionIntensity(_ intensity: CGFloat) {
        let safe = intensity.isFinite ? intensity : 1.0
        reactionIntensity = min(max(safe, 0.70), 1.30)
    }

    private let randomSource: any AnimationRandomSource
    private let clock: @Sendable () -> TimeInterval
    private var isVisible: Bool = true
    private var wasIdleBeforePause: Bool = false
    private var postureBeforePause: ExpressivePostureState = .neutral
    private var transitionGeneration: UInt64 = 0

    internal private(set) var lastAppliedListenIntensity: CGFloat = 0.0
    internal private(set) var lastAppliedTalkIntensity: CGFloat = 0.0
    internal private(set) var lastAppliedTalkBand: TalkActivityBand = .silent
    internal private(set) var pendingTalkIntensity: CGFloat?
    internal private(set) var lastTalkUpdateTimestamp: TimeInterval = -.infinity
    internal private(set) var talkVisualUpdateCount: Int = 0
    internal private(set) var talkBandChangeCount: Int = 0
    private var isTalkingSeated: Bool = false

    public init(
        configuration: AnimationConfiguration = AnimationConfiguration(),
        randomSource: any AnimationRandomSource = SystemAnimationRandomSource(),
        clock: @escaping @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    ) {
        self.configuration = configuration
        self.randomSource = randomSource
        self.clock = clock
    }

    /// Binds the coordinator to a character rig and resets prior channel tracking.
    public func attach(to character: EchoCharacterNode) {
        if self.character !== character {
            stop(immediate: true)
            self.character = character
        }
        CharacterAnimationActions.setPerceivingBadgeActive(isPerceivingActive, on: character)
    }

    /// Shows or hides the unmistakable visor perception indicator while a Tier 1/2 read is active.
    public func setPerceivingActive(_ active: Bool) {
        isPerceivingActive = active
        if let character {
            CharacterAnimationActions.setPerceivingBadgeActive(active, on: character)
        }
    }

    /// Starts ECHO's natural idle animation suite (breathing, blinking, subtle head & body motion).
    public func startIdle() {
        guard configuration.isEnabled, let character else {
            return
        }

        // Prevent duplicate idle coordinators/schedules from stacking.
        transitionGeneration &+= 1
        clearAllActions(on: character)
        channelOccupancies.removeAll()
        posture = .neutral
        suspendedPosture = .neutral
        postureBeforePause = .neutral
        resetTalkingTrackingState()

        state = .idle
        wasIdleBeforePause = true

        guard isVisible else {
            state = .paused
            return
        }

        startIdleLoops(on: character)
    }

    /// Transitions smoothly (or immediately) into ECHO's relaxed seated posture.
    /// Owns `[.body, .legs, .arms, .shadow]` at `.microBehaviour`, leaving `.head` and `.face` free for gaze and blinking.
    @discardableResult
    public func enterSit(immediate: Bool = false) -> Bool {
        guard configuration.isEnabled, isVisible, state != .stopped, state != .paused, let character else {
            return false
        }
        if state == .animating(.postureSit) || state == .transitioning(to: .postureSit) {
            return true
        }
        if state == .animating(.expressiveTalk) {
            if isTalkingSeated {
                return stopTalking(immediate: immediate)
            }
            cancelAnimation(identifier: .expressiveTalk)
        }

        let request = AnimationRequest(
            identifier: .postureSit,
            channels: [.body, .legs, .arms, .shadow],
            priority: .microBehaviour,
            isInterruptible: true
        )
        guard acquireChannels(for: request, actionKey: CharacterAnimationActions.ActionKey.postureTransition) else {
            return false
        }

        transitionGeneration &+= 1
        let generation = transitionGeneration
        cancelScheduledIdleTriggers(on: character)
        CharacterAnimationActions.stopBreathing(on: character)
        CharacterAnimationActions.removeActions(forKey: CharacterAnimationActions.ActionKey.bodyMicroShift, on: character)
        CharacterAnimationActions.removeActions(forKey: CharacterAnimationActions.ActionKey.resetNeutral, on: character)
        CharacterAnimationActions.removeActions(forKey: CharacterAnimationActions.ActionKey.postureTransition, on: character)

        posture = .sitting
        wasIdleBeforePause = true

        if immediate {
            CharacterAnimationActions.runEnterSitTransition(on: character, duration: 0)
            state = .animating(.postureSit)
            CharacterAnimationActions.startSitPostureLoops(on: character, configuration: configuration)
            scheduleNextBlink()
            return true
        }

        state = .transitioning(to: .postureSit)
        CharacterAnimationActions.runEnterSitTransition(
            on: character,
            duration: CharacterAnimationActions.sitEnterDuration
        ) { [weak self] in
            guard let self,
                  self.transitionGeneration == generation,
                  self.isVisible,
                  self.state == .transitioning(to: .postureSit),
                  let character = self.character else {
                return
            }
            self.state = .animating(.postureSit)
            CharacterAnimationActions.startSitPostureLoops(on: character, configuration: self.configuration)
            self.scheduleNextBlink()
        }
        return true
    }

    /// Transitions smoothly (or immediately) into ECHO's peaceful sleeping posture.
    /// Owns all rig channels at `.postureSustained` (suppressing idle blinks & head micro-moves) while remaining preemptible by `.responsive`/`.high`.
    @discardableResult
    public func enterSleep(immediate: Bool = false) -> Bool {
        guard configuration.isEnabled, isVisible, state != .stopped, state != .paused, let character else {
            return false
        }
        if state == .animating(.postureSleep) || state == .transitioning(to: .postureSleep) {
            return true
        }
        if state == .animating(.expressiveTalk) {
            cancelAnimation(identifier: .expressiveTalk)
        }

        let request = AnimationRequest(
            identifier: .postureSleep,
            channels: [.body, .head, .face, .arms, .legs, .shadow],
            priority: .postureSustained,
            isInterruptible: true
        )
        guard acquireChannels(for: request, actionKey: CharacterAnimationActions.ActionKey.postureTransition) else {
            return false
        }

        transitionGeneration &+= 1
        let generation = transitionGeneration
        cancelScheduledIdleTriggers(on: character)
        clearBlinkAndMicroActions(on: character)
        CharacterAnimationActions.stopBreathing(on: character)
        CharacterAnimationActions.removeActions(forKey: CharacterAnimationActions.ActionKey.resetNeutral, on: character)
        CharacterAnimationActions.removeActions(forKey: CharacterAnimationActions.ActionKey.postureTransition, on: character)

        posture = .sleeping
        wasIdleBeforePause = true

        if immediate {
            CharacterAnimationActions.runEnterSleepTransition(on: character, duration: 0)
            state = .animating(.postureSleep)
            CharacterAnimationActions.startSleepPostureLoops(on: character, configuration: configuration)
            return true
        }

        state = .transitioning(to: .postureSleep)
        CharacterAnimationActions.runEnterSleepTransition(
            on: character,
            duration: CharacterAnimationActions.sleepEnterDuration
        ) { [weak self] in
            guard let self,
                  self.transitionGeneration == generation,
                  self.isVisible,
                  self.state == .transitioning(to: .postureSleep),
                  let character = self.character else {
                return
            }
            self.state = .animating(.postureSleep)
            CharacterAnimationActions.startSleepPostureLoops(on: character, configuration: self.configuration)
        }
        return true
    }

    /// Exits an active posture smoothly (or immediately) and returns ECHO to calm idle.
    @discardableResult
    public func exitPostureToIdle(immediate: Bool = false) -> Bool {
        guard configuration.isEnabled, state != .stopped, state != .paused, let character else {
            return false
        }
        if posture == .neutral && state == .idle {
            return true
        }

        let exitDuration: TimeInterval = immediate
            ? 0
            : (posture == .sleeping ? CharacterAnimationActions.sleepWakeDuration : CharacterAnimationActions.sitExitDuration)

        releaseChannels(for: .postureSit)
        releaseChannels(for: .postureSleep)
        posture = .neutral

        transitionGeneration &+= 1
        let generation = transitionGeneration
        cancelScheduledIdleTriggers(on: character)
        CharacterAnimationActions.stopBreathing(on: character)
        CharacterAnimationActions.removeActions(forKey: CharacterAnimationActions.ActionKey.postureTransition, on: character)

        guard isVisible else {
            CharacterAnimationActions.resetToNeutral(on: character, duration: 0)
            state = .paused
            return true
        }

        if immediate {
            CharacterAnimationActions.resetToNeutral(on: character, duration: 0)
            startIdle()
            return true
        }

        state = .transitioning(to: .resetToNeutral)
        CharacterAnimationActions.resetToNeutral(on: character, duration: exitDuration) { [weak self] in
            guard let self,
                  self.transitionGeneration == generation,
                  self.configuration.isEnabled,
                  self.isVisible,
                  self.state == .transitioning(to: .resetToNeutral) else {
                return
            }
            self.startIdle()
        }
        return true
    }

    // MARK: - Reactive Expressive States (Greet, Listen, Think)

    /// Plays a warm ~1.04s greeting wave returning cleanly to any previously seated posture (or neutral idle).
    @discardableResult
    public func greet(immediate: Bool = false) -> Bool {
        guard configuration.isEnabled, isVisible, state != .stopped, state != .paused, let character else {
            return false
        }

        let targetSuspended = resolvedSuspendedPostureTarget()
        if state == .animating(.expressiveTalk) {
            preemptTalkForExplicitReactiveTransition(on: character)
        }
        let request = AnimationRequest(
            identifier: .expressiveGreet,
            channels: [.body, .head, .face, .arms, .legs, .shadow],
            priority: .responsive,
            isInterruptible: true
        )
        guard acquireChannels(for: request, actionKey: CharacterAnimationActions.ActionKey.expressiveGreet) else {
            return false
        }

        transitionGeneration &+= 1
        let generation = transitionGeneration
        cancelScheduledIdleTriggers(on: character)
        clearBlinkAndMicroActions(on: character)
        CharacterAnimationActions.stopBreathing(on: character)
        clearExpressiveAndTransitionActions(on: character)

        suspendedPosture = targetSuspended
        wasIdleBeforePause = true
        resetListenTrackingState()
        state = .animating(.expressiveGreet)

        if immediate {
            CharacterAnimationActions.runGreet(
                on: character,
                configuration: configuration,
                intensity: reactionIntensity,
                immediate: true
            ) { [weak self] in
                self?.finishGreet(generation: generation, immediate: true)
            }
            return true
        }

        CharacterAnimationActions.runGreet(
            on: character,
            configuration: configuration,
            intensity: reactionIntensity,
            immediate: false
        ) { [weak self] in
            self?.finishGreet(generation: generation, immediate: false)
        }
        return true
    }

    /// Transitions smoothly (or immediately) into ECHO's calm attentive listening pose while preserving `.face` for blinking.
    @discardableResult
    public func enterListen(immediate: Bool = false) -> Bool {
        guard configuration.isEnabled, isVisible, state != .stopped, state != .paused, let character else {
            return false
        }
        if state == .animating(.expressiveListen) {
            return true
        }
        if !immediate && state == .transitioning(to: .expressiveListen) {
            return true
        }

        let targetSuspended = resolvedSuspendedPostureTarget()
        if state == .animating(.expressiveTalk) {
            preemptTalkForExplicitReactiveTransition(on: character)
        }
        let request = AnimationRequest(
            identifier: .expressiveListen,
            channels: [.body, .head, .arms, .legs, .shadow],
            priority: .responsive,
            isInterruptible: true
        )
        guard acquireChannels(for: request, actionKey: CharacterAnimationActions.ActionKey.expressiveTransition) else {
            return false
        }

        transitionGeneration &+= 1
        let generation = transitionGeneration
        cancelScheduledIdleTriggers(on: character)
        clearMicroMoveAndShiftActions(on: character)
        CharacterAnimationActions.stopBreathing(on: character)
        clearExpressiveAndTransitionActions(on: character)

        suspendedPosture = targetSuspended
        wasIdleBeforePause = true
        resetListenTrackingState()

        if immediate {
            CharacterAnimationActions.runEnterListenTransition(
                on: character,
                duration: 0,
                intensity: reactionIntensity
            )
            state = .animating(.expressiveListen)
            CharacterAnimationActions.startListenLoops(on: character)
            scheduleNextBlink()
            return true
        }

        state = .transitioning(to: .expressiveListen)
        CharacterAnimationActions.runEnterListenTransition(
            on: character,
            duration: configuration.listenTransitionDuration,
            intensity: reactionIntensity
        ) { [weak self] in
            guard let self,
                  self.transitionGeneration == generation,
                  self.isVisible,
                  self.state == .transitioning(to: .expressiveListen),
                  let character = self.character else {
                return
            }
            self.state = .animating(.expressiveListen)
            CharacterAnimationActions.startListenLoops(on: character)
            self.scheduleNextBlink()
        }
        return true
    }

    /// Modulates attentive listening posture/chest-core intensity from smoothed mic audio envelope (`[0, 1]`) without disturbing `.face` blinking (`PHASE-L L4`).
    @discardableResult
    public func updateListeningIntensity(_ intensity: CGFloat) -> Bool {
        guard (state == .animating(.expressiveListen) || state == .transitioning(to: .expressiveListen)),
              isVisible,
              let character else {
            return false
        }

        let clamped = CharacterAnimationActions.clampTalkIntensity(intensity)
        let enteringSilence = (clamped == 0.0 && lastAppliedListenIntensity > 0.0)
        let wakingFromSilence = (clamped > 0.0 && lastAppliedListenIntensity == 0.0)
        if !enteringSilence && !wakingFromSilence {
            if clamped == 0.0 && lastAppliedListenIntensity == 0.0 {
                return false
            }
            if abs(clamped - lastAppliedListenIntensity) < configuration.talkIntensityDeadband {
                return false
            }
        }

        currentListenIntensity = clamped
        lastAppliedListenIntensity = clamped
        CharacterAnimationActions.applyListeningEnvelope(
            on: character,
            clampedIntensity: clamped,
            personalityIntensity: reactionIntensity,
            duration: configuration.talkTweenDuration
        )
        return true
    }

    /// Transitions smoothly (or immediately) into ECHO's sustained contemplative thinking pose.
    @discardableResult
    public func enterThink(immediate: Bool = false) -> Bool {
        guard configuration.isEnabled, isVisible, state != .stopped, state != .paused, let character else {
            return false
        }
        if state == .animating(.expressiveThink) || state == .transitioning(to: .expressiveThink) {
            return true
        }

        let targetSuspended = resolvedSuspendedPostureTarget()
        if state == .animating(.expressiveTalk) {
            preemptTalkForExplicitReactiveTransition(on: character)
        }
        let request = AnimationRequest(
            identifier: .expressiveThink,
            channels: [.body, .head, .face, .arms, .legs, .shadow],
            priority: .responsive,
            isInterruptible: true
        )
        guard acquireChannels(for: request, actionKey: CharacterAnimationActions.ActionKey.expressiveTransition) else {
            return false
        }

        transitionGeneration &+= 1
        let generation = transitionGeneration
        cancelScheduledIdleTriggers(on: character)
        clearBlinkAndMicroActions(on: character)
        CharacterAnimationActions.stopBreathing(on: character)
        clearExpressiveAndTransitionActions(on: character)

        suspendedPosture = targetSuspended
        wasIdleBeforePause = true
        resetListenTrackingState()

        if immediate {
            CharacterAnimationActions.runEnterThinkTransition(
                on: character,
                duration: 0,
                intensity: reactionIntensity
            )
            state = .animating(.expressiveThink)
            CharacterAnimationActions.startThinkLoops(on: character, intensity: reactionIntensity)
            return true
        }

        state = .transitioning(to: .expressiveThink)
        CharacterAnimationActions.runEnterThinkTransition(
            on: character,
            duration: configuration.thinkTransitionDuration,
            intensity: reactionIntensity
        ) { [weak self] in
            guard let self,
                  self.transitionGeneration == generation,
                  self.isVisible,
                  self.state == .transitioning(to: .expressiveThink),
                  let character = self.character else {
                return
            }
            self.state = .animating(.expressiveThink)
            CharacterAnimationActions.startThinkLoops(on: character, intensity: self.reactionIntensity)
        }
        return true
    }

    /// Starts parameterized speech animation driven cleanly by an externally supplied `[0.0, 1.0]` intensity.
    /// Preserves seated `.body`, `.legs`, and `.shadow` when started from `.sitting`.
    @discardableResult
    public func startTalking(intensity: CGFloat = 0.5) -> Bool {
        guard configuration.isEnabled, isVisible, state != .stopped, state != .paused, let character else {
            return false
        }
        if state == .animating(.expressiveTalk) {
            return updateTalkingIntensity(intensity)
        }

        let clamped = CharacterAnimationActions.clampTalkIntensity(intensity)

        // When initiating from `.sitting`, preserve seated body/legs/shadow without cancelling `.postureSit`.
        if posture == .sitting {
            if state == .transitioning(to: .postureSit) {
                _ = enterSit(immediate: true)
            }
            // Verify `.face`, `.head`, `.arms` can all be acquired cleanly (`postureSit` holds `.arms` interruptibly).
            for channel in [AnimationChannel.face, .head, .arms] {
                if let existing = channelOccupancies[channel] {
                    let canPreempt = AnimationPriority.responsive > existing.priority
                        || (AnimationPriority.responsive == existing.priority && existing.isInterruptible)
                    if !canPreempt {
                        return false
                    }
                }
            }

            var nonSitEvictions = Set<AnimationIdentifier>()
            for channel in [AnimationChannel.face, .head, .arms] {
                if let existing = channelOccupancies[channel], existing.identifier != .postureSit {
                    nonSitEvictions.insert(existing.identifier)
                }
            }
            for evicted in nonSitEvictions {
                cancelAnimation(identifier: evicted)
            }

            let talkOccupancy = ChannelOccupancy(
                identifier: .expressiveTalk,
                priority: .responsive,
                isInterruptible: false,
                actionKey: CharacterAnimationActions.ActionKey.expressiveTalkMouth
            )
            for channel in [AnimationChannel.face, .head, .arms] {
                channelOccupancies[channel] = talkOccupancy
            }

            transitionGeneration &+= 1
            cancelScheduledIdleTriggers(on: character)
            clearBlinkAndMicroActions(on: character)
            // Keep seated breathing on bodyRoot/shell/shadow alive; only pause chestCore breath for talk alpha.
            character.torso.chestCore.removeAction(forKey: CharacterAnimationActions.ActionKey.breathingCore)
            clearExpressiveAndTransitionActions(on: character)

            suspendedPosture = .sitting
            isTalkingSeated = true
            wasIdleBeforePause = true
            CharacterAnimationActions.prepareTalkingBaseline(on: character)
            state = .animating(.expressiveTalk)
            beginTalkEnvelopeSession(clampedIntensity: clamped, on: character)
            return true
        }

        let targetSuspended = resolvedSuspendedPostureTarget()
        if state == .animating(.expressiveTalk) {
            preemptTalkForExplicitReactiveTransition(on: character)
        }
        let request = AnimationRequest(
            identifier: .expressiveTalk,
            channels: [.face, .head, .arms],
            priority: .responsive,
            isInterruptible: false
        )
        guard acquireChannels(for: request, actionKey: CharacterAnimationActions.ActionKey.expressiveTalkMouth) else {
            return false
        }

        transitionGeneration &+= 1
        cancelScheduledIdleTriggers(on: character)
        clearBlinkAndMicroActions(on: character)
        CharacterAnimationActions.stopBreathing(on: character)
        clearExpressiveAndTransitionActions(on: character)

        suspendedPosture = targetSuspended
        isTalkingSeated = false
        wasIdleBeforePause = true
        CharacterAnimationActions.prepareTalkingBaseline(on: character)
        state = .animating(.expressiveTalk)
        beginTalkEnvelopeSession(clampedIntensity: clamped, on: character)
        return true
    }

    /// Updates active talking intensity with clamping, deadband filtering, throttling, and latest-value coalescing.
    @discardableResult
    public func updateTalkingIntensity(_ intensity: CGFloat) -> Bool {
        guard state == .animating(.expressiveTalk), isVisible, let character else {
            return false
        }

        let clamped = CharacterAnimationActions.clampTalkIntensity(intensity)
        let enteringSilence = (clamped == 0.0 && lastAppliedTalkIntensity > 0.0)
        let wakingFromSilence = (clamped > 0.0 && lastAppliedTalkIntensity == 0.0)

        if enteringSilence || wakingFromSilence {
            pendingTalkIntensity = nil
            character.removeAction(forKey: CharacterAnimationActions.ActionKey.expressiveTalkCoalesce)
            commitTalkUpdate(clamped, on: character, timestamp: clock())
            return true
        }

        if clamped == 0.0 && lastAppliedTalkIntensity == 0.0 {
            pendingTalkIntensity = nil
            character.removeAction(forKey: CharacterAnimationActions.ActionKey.expressiveTalkCoalesce)
            return false
        }

        if abs(clamped - lastAppliedTalkIntensity) < configuration.talkIntensityDeadband {
            pendingTalkIntensity = nil
            character.removeAction(forKey: CharacterAnimationActions.ActionKey.expressiveTalkCoalesce)
            return false
        }

        let now = clock()
        let elapsed = now - lastTalkUpdateTimestamp
        if elapsed >= configuration.talkMinUpdateInterval {
            pendingTalkIntensity = nil
            character.removeAction(forKey: CharacterAnimationActions.ActionKey.expressiveTalkCoalesce)
            commitTalkUpdate(clamped, on: character, timestamp: now)
            return true
        }

        // Throttled: coalesce latest meaningful sample in O(1) slot without creating timers or queues.
        pendingTalkIntensity = clamped
        currentTalkIntensity = clamped
        if character.action(forKey: CharacterAnimationActions.ActionKey.expressiveTalkCoalesce) == nil {
            let remaining = max(0.005, configuration.talkMinUpdateInterval - elapsed)
            let generation = transitionGeneration
            let action = SKAction.sequence([
                .wait(forDuration: remaining),
                .run { [weak self] in
                    Task { @MainActor [weak self] in
                        self?.flushCoalescedTalkIntensity(generation: generation)
                    }
                }
            ])
            character.run(action, withKey: CharacterAnimationActions.ActionKey.expressiveTalkCoalesce)
        }
        return true
    }

    /// Stops active talking cleanly and restores seated posture (if started sitting) or neutral idle.
    @discardableResult
    public func stopTalking(immediate: Bool = false) -> Bool {
        guard state == .animating(.expressiveTalk), let character else {
            return false
        }

        let restorationTarget = suspendedPosture
        let wasSeated = isTalkingSeated
        releaseChannels(for: .expressiveTalk)
        CharacterAnimationActions.stopTalkingActions(on: character)
        resetTalkingTrackingState()
        suspendedPosture = .neutral

        transitionGeneration &+= 1
        let generation = transitionGeneration

        guard isVisible else {
            posture = .neutral
            CharacterAnimationActions.resetToNeutral(on: character, duration: 0)
            state = .paused
            return true
        }

        if wasSeated {
            let sitOccupancy = ChannelOccupancy(
                identifier: .postureSit,
                priority: .microBehaviour,
                isInterruptible: true,
                actionKey: CharacterAnimationActions.ActionKey.postureTransition
            )
            channelOccupancies[.arms] = sitOccupancy
            if immediate {
                CharacterAnimationActions.restoreTalkingToSeatedRest(on: character, duration: 0)
                CharacterAnimationActions.startSitPostureLoops(on: character, configuration: configuration)
                state = .animating(.postureSit)
                scheduleNextBlink()
                return true
            }

            state = .transitioning(to: .postureSit)
            let settleDuration: TimeInterval = 0.18
            CharacterAnimationActions.restoreTalkingToSeatedRest(on: character, duration: settleDuration)
            character.run(
                .sequence([
                    .wait(forDuration: settleDuration),
                    .run { [weak self] in
                        Task { @MainActor [weak self] in
                            guard let self,
                                  self.transitionGeneration == generation,
                                  self.isVisible,
                                  self.state == .transitioning(to: .postureSit),
                                  let character = self.character else {
                                return
                            }
                            self.state = .animating(.postureSit)
                            CharacterAnimationActions.startSitPostureLoops(on: character, configuration: self.configuration)
                            self.scheduleNextBlink()
                        }
                    }
                ]),
                withKey: CharacterAnimationActions.ActionKey.postureTransition
            )
            return true
        }

        if restorationTarget == .sitting {
            return enterSit(immediate: immediate)
        }

        if immediate {
            CharacterAnimationActions.resetToNeutral(on: character, duration: 0)
            startIdle()
            return true
        }

        state = .transitioning(to: .resetToNeutral)
        CharacterAnimationActions.resetToNeutral(
            on: character,
            duration: configuration.transitionToNeutralDuration
        ) { [weak self] in
            guard let self,
                  self.transitionGeneration == generation,
                  self.configuration.isEnabled,
                  self.isVisible,
                  self.state == .transitioning(to: .resetToNeutral) else {
                return
            }
            self.startIdle()
        }
        return true
    }

    /// Exits an active reactive expression cleanly, restoring a previously sitting posture when appropriate or returning to neutral idle.
    @discardableResult
    public func exitExpressiveToIdle(immediate: Bool = false) -> Bool {
        if state == .animating(.expressiveTalk) {
            return stopTalking(immediate: immediate)
        }
        guard configuration.isEnabled, state != .stopped, state != .paused, let character else {
            return false
        }
        if !isReactiveExpressionActive && posture == .neutral && state == .idle {
            return true
        }

        let restorationTarget = suspendedPosture
        releaseChannels(for: .expressiveGreet)
        releaseChannels(for: .expressiveListen)
        releaseChannels(for: .expressiveThink)
        releaseChannels(for: .idleBlink)
        suspendedPosture = .neutral
        resetListenTrackingState()

        transitionGeneration &+= 1
        let generation = transitionGeneration
        cancelScheduledIdleTriggers(on: character)
        clearBlinkAndMicroActions(on: character)
        CharacterAnimationActions.stopBreathing(on: character)
        clearExpressiveAndTransitionActions(on: character)

        guard isVisible else {
            CharacterAnimationActions.resetToNeutral(on: character, duration: 0)
            state = .paused
            return true
        }

        if restorationTarget == .sitting {
            return enterSit(immediate: immediate)
        }

        if immediate {
            CharacterAnimationActions.resetToNeutral(on: character, duration: 0)
            startIdle()
            return true
        }

        state = .transitioning(to: .resetToNeutral)
        CharacterAnimationActions.resetToNeutral(
            on: character,
            duration: configuration.transitionToNeutralDuration
        ) { [weak self] in
            guard let self,
                  self.transitionGeneration == generation,
                  self.configuration.isEnabled,
                  self.isVisible,
                  self.state == .transitioning(to: .resetToNeutral) else {
                return
            }
            self.startIdle()
        }
        return true
    }

    /// Pauses animation activity cleanly when the desktop window hides, cancelling pending one-shot schedules
    /// and transient states so missed blinks or stale actions never pile up upon resume.
    public func pause() {
        isVisible = false
        guard state != .stopped && state != .paused else {
            return
        }
        transitionGeneration &+= 1
        wasIdleBeforePause = true
        postureBeforePause = isReactiveExpressionActive ? .neutral : posture
        posture = .neutral
        suspendedPosture = .neutral
        resetTalkingTrackingState()
        if let character {
            CharacterAnimationActions.removeAllManagedActions(on: character)
            channelOccupancies.removeAll()
            CharacterAnimationActions.resetToNeutral(on: character, duration: 0)
        } else {
            channelOccupancies.removeAll()
        }
        state = .paused
    }

    /// Resumes natural idle animation (or suspended posture) cleanly without replaying missed cycles.
    public func resume() {
        isVisible = true
        guard state == .paused, configuration.isEnabled, let character else {
            return
        }
        let targetPosture = postureBeforePause
        postureBeforePause = .neutral
        switch targetPosture {
        case .sitting:
            state = .idle
            _ = enterSit()
        case .sleeping:
            state = .idle
            _ = enterSleep()
        case .neutral:
            if wasIdleBeforePause {
                state = .idle
                startIdleLoops(on: character)
            }
        }
    }

    /// Stops all active and scheduled animations and returns the rig to neutral.
    public func stop(immediate: Bool = false) {
        transitionGeneration &+= 1
        wasIdleBeforePause = false
        postureBeforePause = .neutral
        posture = .neutral
        suspendedPosture = .neutral
        resetTalkingTrackingState()
        guard let character else {
            isPerceivingActive = false
            channelOccupancies.removeAll()
            state = .stopped
            return
        }

        isPerceivingActive = false
        CharacterAnimationActions.setPerceivingBadgeActive(false, on: character)
        clearAllActions(on: character)
        channelOccupancies.removeAll()

        if immediate {
            CharacterAnimationActions.resetToNeutral(on: character, duration: 0)
            state = .stopped
        } else {
            state = .transitioning(to: .resetToNeutral)
            CharacterAnimationActions.resetToNeutral(
                on: character,
                duration: configuration.transitionToNeutralDuration
            )
            state = .stopped
        }
    }

    /// Requests channel ownership for an animation, resolving conflicts against active priorities.
    /// Returns `true` if the request wins all required channels and preempts any lower-priority occupants.
    @discardableResult
    public func acquireChannels(for request: AnimationRequest, actionKey: String) -> Bool {
        guard !request.channels.isEmpty else {
            return false
        }

        // 1. Verify all target channels can be claimed before mutating any state.
        for channel in request.channels {
            if let existing = channelOccupancies[channel] {
                let canPreempt = request.priority > existing.priority
                    || (request.priority == existing.priority && existing.isInterruptible)
                if !canPreempt {
                    return false
                }
            }
        }

        // 2. Evict preempted occupants across their claimed channels and cancel keyed SpriteKit actions.
        var evictedIdentifiers = Set<AnimationIdentifier>()
        for channel in request.channels {
            if let existing = channelOccupancies[channel] {
                evictedIdentifiers.insert(existing.identifier)
            }
        }

        for evicted in evictedIdentifiers {
            cancelAnimation(identifier: evicted)
        }

        // 3. Assign occupancy for all requested channels.
        let occupancy = ChannelOccupancy(
            identifier: request.identifier,
            priority: request.priority,
            isInterruptible: request.isInterruptible,
            actionKey: actionKey
        )
        for channel in request.channels {
            channelOccupancies[channel] = occupancy
        }

        return true
    }

    /// Releases channels owned by the specified animation identifier.
    public func releaseChannels(for identifier: AnimationIdentifier) {
        channelOccupancies = channelOccupancies.filter { $0.value.identifier != identifier }
    }

    /// Cancels an active animation by identifier, removing its SpriteKit actions and releasing its channels.
    public func cancelAnimation(identifier: AnimationIdentifier) {
        let matchingKeys = Set(
            channelOccupancies.values
                .filter { $0.identifier == identifier }
                .map(\.actionKey)
        )
        releaseChannels(for: identifier)

        if identifier == .postureSit || identifier == .postureSleep {
            transitionGeneration &+= 1
            if (identifier == .postureSit && posture == .sitting)
                || (identifier == .postureSleep && posture == .sleeping) {
                posture = .neutral
            }
        } else if identifier == .expressiveGreet || identifier == .expressiveListen || identifier == .expressiveThink {
            transitionGeneration &+= 1
            suspendedPosture = .neutral
        } else if identifier == .expressiveTalk {
            transitionGeneration &+= 1
            suspendedPosture = .neutral
            resetTalkingTrackingState()
        }

        guard let character else {
            return
        }
        for key in matchingKeys {
            CharacterAnimationActions.removeActions(forKey: key, on: character)
        }
        if identifier == .idleBreathing {
            CharacterAnimationActions.stopBreathing(on: character)
        } else if identifier == .locomotionWalk {
            CharacterAnimationActions.stopLocomotion(on: character)
        } else if identifier == .interactionPickedUp {
            CharacterAnimationActions.stopPickedUp(on: character)
        } else if identifier == .interactionGaze {
            CharacterAnimationActions.applyCursorGaze(normalizedOffset: .zero, on: character)
        } else if identifier == .postureSit {
            CharacterAnimationActions.stopBreathing(on: character)
            CharacterAnimationActions.removeActions(forKey: CharacterAnimationActions.ActionKey.postureTransition, on: character)
            CharacterAnimationActions.removeActions(forKey: CharacterAnimationActions.ActionKey.postureSit, on: character)
            character.shadow.ellipse.xScale = 1.0
            character.shadow.ellipse.yScale = 1.0
        } else if identifier == .postureSleep {
            CharacterAnimationActions.stopBreathing(on: character)
            CharacterAnimationActions.removeActions(forKey: CharacterAnimationActions.ActionKey.postureTransition, on: character)
            CharacterAnimationActions.removeActions(forKey: CharacterAnimationActions.ActionKey.postureSleep, on: character)
            CharacterAnimationActions.restoreWakeVisuals(on: character, duration: 0, includeShadow: true)
        } else if identifier == .expressiveGreet || identifier == .expressiveListen || identifier == .expressiveThink {
            clearExpressiveAndTransitionActions(on: character)
            character.bodyRoot.zRotation = 0
            CharacterAnimationActions.restoreWakeVisuals(on: character, duration: 0, includeShadow: true)
        } else if identifier == .expressiveTalk {
            CharacterAnimationActions.stopTalkingActions(on: character)
            character.leftArmPivot.zRotation = 0
            character.rightArmPivot.zRotation = 0
            CharacterAnimationActions.restoreWakeVisuals(on: character, duration: 0, includeShadow: false)
        }
    }

    /// Responds to direct pointer interaction signals without coupling animation to NSEvent or windows.
    public func handleInteractionEvent(_ event: InteractionEvent) {
        guard let character, state != .stopped && state != .paused else {
            return
        }

        switch event {
        case .hoverChanged:
            break

        case .cursorGazeUpdated(let normalizedOffset):
            if normalizedOffset == .zero {
                releaseChannels(for: .interactionGaze)
                CharacterAnimationActions.applyCursorGaze(normalizedOffset: .zero, on: character)
                if state == .idle {
                    scheduleNextHeadMicroMove()
                }
            } else {
                let request = AnimationRequest(
                    identifier: .interactionGaze,
                    channels: [.head],
                    priority: .microBehaviour,
                    isInterruptible: true
                )
                if acquireChannels(for: request, actionKey: CharacterAnimationActions.ActionKey.interactionGazeHead) {
                    CharacterAnimationActions.applyCursorGaze(normalizedOffset: normalizedOffset, on: character)
                }
            }

        case .dragStarted:
            let request = AnimationRequest(
                identifier: .interactionPickedUp,
                channels: [.body, .arms, .legs],
                priority: .high,
                isInterruptible: false
            )
            if acquireChannels(for: request, actionKey: CharacterAnimationActions.ActionKey.interactionPickedUp) {
                state = .animating(.interactionPickedUp)
                CharacterAnimationActions.startPickedUp(on: character)
            }

        case .dragEnded:
            cancelAnimation(identifier: .interactionPickedUp)
            if configuration.isEnabled, isVisible {
                startIdle()
            }

        case .tapTriggered:
            let request = AnimationRequest(
                identifier: .interactionTapReact,
                channels: [.body, .arms, .face],
                priority: .responsive,
                isInterruptible: true
            )
            if acquireChannels(for: request, actionKey: CharacterAnimationActions.ActionKey.interactionTapReact) {
                state = .animating(.interactionTapReact)
                CharacterAnimationActions.runTapReaction(on: character, intensity: reactionIntensity) { [weak self] in
                    guard let self else { return }
                    self.releaseChannels(for: .interactionTapReact)
                    if self.configuration.isEnabled, self.isVisible, self.state != .paused, self.state != .stopped {
                        self.startIdle()
                    } else if self.state == .animating(.interactionTapReact) {
                        self.state = .idle
                    }
                    self.onTapReactionCompleted?()
                }
            }
        }
    }

    /// Responds to movement lifecycle signals without embedding window-positioning logic in animation.
    public func handleMovementEvent(_ event: MovementEvent) {
        guard let character, state != .stopped && state != .paused else {
            return
        }

        switch event {
        case .started(let direction, let speed):
            let request = AnimationRequest(
                identifier: .locomotionWalk,
                channels: [.arms, .legs],
                priority: .responsive,
                isInterruptible: true
            )
            if acquireChannels(for: request, actionKey: CharacterAnimationActions.ActionKey.locomotionLeftLeg) {
                state = .animating(.locomotionWalk)
                CharacterAnimationActions.startLocomotion(on: character, speed: speed)
                CharacterAnimationActions.setFacingDirection(direction, on: character)
            }
        case .updated(_, let direction):
            CharacterAnimationActions.setFacingDirection(direction, on: character)
        case .ended:
            cancelAnimation(identifier: .locomotionWalk)
            CharacterAnimationActions.setFacingDirection(.neutral, on: character)
            if configuration.isEnabled, isVisible {
                startIdle()
            }
        }
    }

    /// Responds to autonomous behavior signals without bypassing channel ownership, priority, or lifecycle state.
    @discardableResult
    public func handleBehaviorEvent(_ event: BehaviorEvent) -> Bool {
        guard configuration.isEnabled, isVisible, state != .stopped, state != .paused, let character else {
            return false
        }

        switch event {
        case .ambientCueTriggered(let cue):
            guard state == .idle else {
                return false
            }
            guard channelOccupancies[.head]?.identifier != .interactionGaze else {
                return false
            }

            let request = AnimationRequest(
                identifier: .behaviorAmbientCue,
                channels: [.head],
                priority: .microBehaviour,
                isInterruptible: true
            )
            guard acquireChannels(for: request, actionKey: CharacterAnimationActions.ActionKey.headMicroMove) else {
                return false
            }

            let tiltSign: CGFloat = cue == .curiousLook ? 1.0 : -0.6
            let tilt = tiltSign * configuration.headMaxTiltRadians
            let offset = CGPoint(
                x: tiltSign * configuration.headMaxOffset.x * 0.75,
                y: cue == .subtlePerk ? configuration.headMaxOffset.y : 0
            )

            CharacterAnimationActions.runHeadMicroMove(
                on: character,
                configuration: configuration,
                tiltRadians: tilt,
                offset: offset
            ) { [weak self] in
                self?.releaseChannels(for: .behaviorAmbientCue)
                if self?.state == .idle {
                    self?.scheduleNextHeadMicroMove()
                }
            }
            return true

        case .postureRequested(let directive):
            guard state != .animating(.expressiveTalk) else {
                return false
            }
            switch directive {
            case .sitting:
                return enterSit(immediate: false)
            case .sleeping:
                return enterSleep(immediate: false)
            case .neutral:
                if posture != .neutral {
                    return exitPostureToIdle(immediate: false)
                }
                return state == .idle
            }

        case .greetingRequested:
            guard state != .animating(.expressiveTalk) else {
                return false
            }
            return greet(immediate: false)

        case .listeningStarted:
            return enterListen(immediate: false)

        case .listeningIntensityUpdated(let intensity):
            return updateListeningIntensity(intensity)

        case .thinkingStarted:
            return enterThink(immediate: false)

        case .talkingStarted(let intensity):
            return startTalking(intensity: intensity)

        case .talkingIntensityUpdated(let intensity):
            return updateTalkingIntensity(intensity)

        case .expressiveSessionEnded(let immediate):
            guard isReactiveExpressionActive else {
                return false
            }
            return exitExpressiveToIdle(immediate: immediate)

        case .modeChanged, .wanderRequested:
            return false
        }
    }

    /// Triggers one blink cycle if idle, sitting, or listening and `.face` channel arbitration allows it.
    @discardableResult
    public func triggerBlinkIfPermitted() -> Bool {
        guard canBlinkInCurrentState, isVisible, let character else {
            return false
        }
        let request = AnimationRequest(
            identifier: .idleBlink,
            channels: [.face],
            priority: .microBehaviour,
            isInterruptible: true
        )
        guard acquireChannels(for: request, actionKey: CharacterAnimationActions.ActionKey.blinkLeftEye) else {
            return false
        }
        let isDouble = randomSource.nextUnit() < configuration.doubleBlinkProbability
        CharacterAnimationActions.runBlink(
            on: character,
            configuration: configuration,
            isDoubleBlink: isDouble
        ) { [weak self] in
            self?.releaseChannels(for: .idleBlink)
            self?.scheduleNextBlink()
        }
        return true
    }

    /// Triggers one subtle head tilt/offset cycle if idle and `.head` channel arbitration allows it.
    @discardableResult
    public func triggerHeadMicroMoveIfPermitted() -> Bool {
        guard state == .idle, isVisible, let character else {
            return false
        }
        let request = AnimationRequest(
            identifier: .idleHeadMicroMove,
            channels: [.head],
            priority: .ambientIdle,
            isInterruptible: true
        )
        guard acquireChannels(for: request, actionKey: CharacterAnimationActions.ActionKey.headMicroMove) else {
            return false
        }

        let tilt = CGFloat(randomSource.nextInRange(-1.0, 1.0)) * configuration.headMaxTiltRadians
        let offset = CGPoint(
            x: CGFloat(randomSource.nextInRange(-1.0, 1.0)) * configuration.headMaxOffset.x,
            y: CGFloat(randomSource.nextInRange(-1.0, 1.0)) * configuration.headMaxOffset.y
        )

        CharacterAnimationActions.runHeadMicroMove(
            on: character,
            configuration: configuration,
            tiltRadians: tilt,
            offset: offset
        ) { [weak self] in
            self?.releaseChannels(for: .idleHeadMicroMove)
            self?.scheduleNextHeadMicroMove()
        }
        return true
    }

    /// Triggers one subtle horizontal weight shift if idle and `.body` channel allows it.
    @discardableResult
    public func triggerBodyMicroShiftIfPermitted() -> Bool {
        guard state == .idle, isVisible, let character else {
            return false
        }
        let request = AnimationRequest(
            identifier: .idleBodyMicroShift,
            channels: [.body],
            priority: .ambientIdle,
            isInterruptible: true
        )
        guard acquireChannels(for: request, actionKey: CharacterAnimationActions.ActionKey.bodyMicroShift) else {
            return false
        }

        let shiftX = CGFloat(randomSource.nextInRange(-1.0, 1.0)) * configuration.bodyMaxShiftX
        let sway = CGFloat(randomSource.nextInRange(-1.0, 1.0)) * configuration.bodyMaxSwayRadians

        CharacterAnimationActions.runBodyMicroShift(
            on: character,
            configuration: configuration,
            shiftX: shiftX,
            swayRadians: sway
        ) { [weak self] in
            self?.releaseChannels(for: .idleBodyMicroShift)
            self?.scheduleNextBodyMicroShift()
        }
        return true
    }

    // MARK: - Private Scheduling

    private func startIdleLoops(on character: EchoCharacterNode) {
        let breathRequest = AnimationRequest(
            identifier: .idleBreathing,
            channels: [.arms, .shadow],
            priority: .ambientIdle,
            isInterruptible: true
        )
        if acquireChannels(for: breathRequest, actionKey: CharacterAnimationActions.ActionKey.breathingTorso) {
            CharacterAnimationActions.startBreathing(on: character, configuration: configuration)
        }

        scheduleNextBlink()
        scheduleNextHeadMicroMove()
        scheduleNextBodyMicroShift()
    }

    private func scheduleNextBlink() {
        guard canBlinkInCurrentState, isVisible, let character else {
            return
        }
        let interval = randomSource.nextInRange(
            configuration.blinkMinInterval,
            configuration.blinkMaxInterval
        )
        let action = SKAction.sequence([
            .wait(forDuration: interval),
            .run { [weak self] in
                Task { @MainActor [weak self] in
                    _ = self?.triggerBlinkIfPermitted()
                }
            }
        ])
        character.run(action, withKey: CharacterAnimationActions.ActionKey.blinkSchedule)
    }

    private func scheduleNextHeadMicroMove() {
        guard state == .idle, isVisible, let character else {
            return
        }
        let interval = randomSource.nextInRange(
            configuration.headMicroMinInterval,
            configuration.headMicroMaxInterval
        )
        let action = SKAction.sequence([
            .wait(forDuration: interval),
            .run { [weak self] in
                Task { @MainActor [weak self] in
                    _ = self?.triggerHeadMicroMoveIfPermitted()
                }
            }
        ])
        character.run(action, withKey: CharacterAnimationActions.ActionKey.headMicroSchedule)
    }

    private func scheduleNextBodyMicroShift() {
        guard state == .idle, isVisible, let character else {
            return
        }
        let interval = randomSource.nextInRange(
            configuration.bodyShiftMinInterval,
            configuration.bodyShiftMaxInterval
        )
        let action = SKAction.sequence([
            .wait(forDuration: interval),
            .run { [weak self] in
                Task { @MainActor [weak self] in
                    _ = self?.triggerBodyMicroShiftIfPermitted()
                }
            }
        ])
        character.run(action, withKey: CharacterAnimationActions.ActionKey.bodyMicroSchedule)
    }

    private func cancelScheduledIdleTriggers(on character: EchoCharacterNode) {
        character.removeAction(forKey: CharacterAnimationActions.ActionKey.blinkSchedule)
        character.removeAction(forKey: CharacterAnimationActions.ActionKey.headMicroSchedule)
        character.removeAction(forKey: CharacterAnimationActions.ActionKey.bodyMicroSchedule)
    }

    private func clearBlinkAndMicroActions(on character: EchoCharacterNode) {
        character.face.leftEye.removeAction(forKey: CharacterAnimationActions.ActionKey.blinkLeftEye)
        character.face.rightEye.removeAction(forKey: CharacterAnimationActions.ActionKey.blinkRightEye)
        clearMicroMoveAndShiftActions(on: character)
    }

    private func clearMicroMoveAndShiftActions(on character: EchoCharacterNode) {
        character.headPivot.removeAction(forKey: CharacterAnimationActions.ActionKey.headMicroMove)
        character.bodyRoot.removeAction(forKey: CharacterAnimationActions.ActionKey.bodyMicroShift)
    }

    private func clearExpressiveAndTransitionActions(on character: EchoCharacterNode) {
        let keys = [
            CharacterAnimationActions.ActionKey.expressiveGreet,
            CharacterAnimationActions.ActionKey.expressiveListen,
            CharacterAnimationActions.ActionKey.expressiveListenCore,
            CharacterAnimationActions.ActionKey.expressiveThink,
            CharacterAnimationActions.ActionKey.expressiveThinkLoop,
            CharacterAnimationActions.ActionKey.expressiveTalkMouth,
            CharacterAnimationActions.ActionKey.expressiveTalkCore,
            CharacterAnimationActions.ActionKey.expressiveTalkHeadLoop,
            CharacterAnimationActions.ActionKey.expressiveTalkArmLoop,
            CharacterAnimationActions.ActionKey.expressiveTalkCoalesce,
            CharacterAnimationActions.ActionKey.expressiveTransition,
            CharacterAnimationActions.ActionKey.postureTransition,
            CharacterAnimationActions.ActionKey.resetNeutral
        ]
        for key in keys {
            CharacterAnimationActions.removeActions(forKey: key, on: character)
        }
    }

    private var canBlinkInCurrentState: Bool {
        state == .idle
            || state == .animating(.postureSit)
            || state == .animating(.expressiveListen)
    }

    private var isReactiveExpressionActive: Bool {
        switch state {
        case .animating(let identifier), .transitioning(let identifier):
            return identifier == .expressiveGreet
                || identifier == .expressiveListen
                || identifier == .expressiveThink
                || identifier == .expressiveTalk
        default:
            return false
        }
    }

    private func beginTalkEnvelopeSession(clampedIntensity: CGFloat, on character: EchoCharacterNode) {
        currentTalkIntensity = clampedIntensity
        lastAppliedTalkIntensity = clampedIntensity
        pendingTalkIntensity = nil
        lastTalkUpdateTimestamp = clock()
        talkVisualUpdateCount += 1

        CharacterAnimationActions.applyTalkingEnvelope(
            on: character,
            clampedIntensity: clampedIntensity,
            personalityIntensity: reactionIntensity,
            duration: configuration.talkTweenDuration
        )

        let band = CharacterAnimationActions.talkActivityBand(for: clampedIntensity)
        lastAppliedTalkBand = band
        if band != .silent {
            talkBandChangeCount += 1
        }
        CharacterAnimationActions.applyTalkingGestureBand(
            band,
            on: character,
            personalityIntensity: reactionIntensity,
            isSeated: isTalkingSeated
        )
    }

    private func commitTalkUpdate(_ clamped: CGFloat, on character: EchoCharacterNode, timestamp: TimeInterval) {
        currentTalkIntensity = clamped
        lastAppliedTalkIntensity = clamped
        lastTalkUpdateTimestamp = timestamp
        talkVisualUpdateCount += 1

        CharacterAnimationActions.applyTalkingEnvelope(
            on: character,
            clampedIntensity: clamped,
            personalityIntensity: reactionIntensity,
            duration: configuration.talkTweenDuration
        )

        let band = CharacterAnimationActions.talkActivityBand(for: clamped)
        if band != lastAppliedTalkBand {
            lastAppliedTalkBand = band
            talkBandChangeCount += 1
            CharacterAnimationActions.applyTalkingGestureBand(
                band,
                on: character,
                personalityIntensity: reactionIntensity,
                isSeated: isTalkingSeated
            )
        }
    }

    private func flushCoalescedTalkIntensity(generation: UInt64) {
        guard transitionGeneration == generation,
              state == .animating(.expressiveTalk),
              isVisible,
              let character,
              let pending = pendingTalkIntensity else {
            return
        }
        pendingTalkIntensity = nil
        commitTalkUpdate(pending, on: character, timestamp: clock())
    }

    private func resetListenTrackingState() {
        currentListenIntensity = 0.0
        lastAppliedListenIntensity = 0.0
    }

    private func resetTalkingTrackingState() {
        resetListenTrackingState()
        currentTalkIntensity = 0.0
        lastAppliedTalkIntensity = 0.0
        lastAppliedTalkBand = .silent
        pendingTalkIntensity = nil
        lastTalkUpdateTimestamp = -.infinity
        isTalkingSeated = false
    }

    private func preemptTalkForExplicitReactiveTransition(on character: EchoCharacterNode) {
        releaseChannels(for: .expressiveTalk)
        CharacterAnimationActions.stopTalkingActions(on: character)
        CharacterAnimationActions.restoreWakeVisuals(on: character, duration: 0, includeShadow: false)
        resetTalkingTrackingState()
    }

    private func resolvedSuspendedPostureTarget() -> ExpressivePostureState {
        if isReactiveExpressionActive {
            return suspendedPosture
        }
        return posture == .sitting ? .sitting : .neutral
    }

    private func finishGreet(generation: UInt64, immediate: Bool) {
        guard transitionGeneration == generation,
              isVisible,
              state == .animating(.expressiveGreet) else {
            return
        }
        let targetPosture = suspendedPosture
        releaseChannels(for: .expressiveGreet)
        suspendedPosture = .neutral
        if immediate, let character {
            CharacterAnimationActions.resetToNeutral(on: character, duration: 0)
        }
        if targetPosture == .sitting {
            _ = enterSit(immediate: immediate)
        } else if configuration.isEnabled {
            startIdle()
        } else {
            state = .idle
        }
        onGreetCompleted?()
    }

    private func clearAllActions(on character: EchoCharacterNode) {
        CharacterAnimationActions.removeAllManagedActions(on: character)
    }

    private func removeActions(forKey key: String, on character: EchoCharacterNode) {
        CharacterAnimationActions.removeActions(forKey: key, on: character)
    }
}
