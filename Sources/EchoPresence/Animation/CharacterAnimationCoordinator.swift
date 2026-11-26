import Foundation
import SpriteKit

/// Coordinates ECHO's modular character animations across independent rig channels and priority tiers.
@MainActor
public final class CharacterAnimationCoordinator {
    public private(set) weak var character: EchoCharacterNode?
    public let configuration: AnimationConfiguration
    public private(set) var state: AnimationLifecycleState = .stopped
    public private(set) var channelOccupancies: [AnimationChannel: ChannelOccupancy] = [:]
    public private(set) var reactionIntensity: CGFloat = 1.0
    public var onTapReactionCompleted: (() -> Void)?

    /// Updates bounded expressive reaction amplitude driven externally by behavior policy.
    public func updateReactionIntensity(_ intensity: CGFloat) {
        let safe = intensity.isFinite ? intensity : 1.0
        reactionIntensity = min(max(safe, 0.70), 1.30)
    }

    private let randomSource: any AnimationRandomSource
    private var isVisible: Bool = true
    private var wasIdleBeforePause: Bool = false

    public init(
        configuration: AnimationConfiguration = AnimationConfiguration(),
        randomSource: any AnimationRandomSource = SystemAnimationRandomSource()
    ) {
        self.configuration = configuration
        self.randomSource = randomSource
    }

    /// Binds the coordinator to a character rig and resets prior channel tracking.
    public func attach(to character: EchoCharacterNode) {
        if self.character !== character {
            stop(immediate: true)
            self.character = character
        }
    }

    /// Starts ECHO's natural idle animation suite (breathing, blinking, subtle head & body motion).
    public func startIdle() {
        guard configuration.isEnabled, let character else {
            return
        }

        // Prevent duplicate idle coordinators/schedules from stacking.
        clearAllActions(on: character)
        channelOccupancies.removeAll()

        state = .idle
        wasIdleBeforePause = true

        guard isVisible else {
            state = .paused
            return
        }

        startIdleLoops(on: character)
    }

    /// Pauses animation activity cleanly when the desktop window hides, cancelling pending one-shot schedules
    /// and transient states so missed blinks or stale actions never pile up upon resume.
    public func pause() {
        isVisible = false
        guard state != .stopped && state != .paused else {
            return
        }
        wasIdleBeforePause = true
        if let character {
            cancelScheduledIdleTriggers(on: character)
            clearBlinkAndMicroActions(on: character)
            CharacterAnimationActions.stopBreathing(on: character)
            CharacterAnimationActions.stopLocomotion(on: character, transitionDuration: 0)
            CharacterAnimationActions.stopPickedUp(on: character, duration: 0)
            character.bodyRoot.removeAction(forKey: CharacterAnimationActions.ActionKey.interactionTapReact)
            character.rightArmPivot.removeAction(forKey: CharacterAnimationActions.ActionKey.interactionTapReact)
            character.leftArmPivot.removeAction(forKey: CharacterAnimationActions.ActionKey.interactionTapReact)
            character.face.leftEye.removeAction(forKey: CharacterAnimationActions.ActionKey.interactionTapReact)
            character.face.rightEye.removeAction(forKey: CharacterAnimationActions.ActionKey.interactionTapReact)
            channelOccupancies.removeAll()
            CharacterAnimationActions.resetToNeutral(on: character, duration: 0)
        }
        state = .paused
    }

    /// Resumes natural idle animation cleanly without replaying missed cycles.
    public func resume() {
        isVisible = true
        guard state == .paused, configuration.isEnabled, let character else {
            return
        }
        if wasIdleBeforePause {
            state = .idle
            startIdleLoops(on: character)
        }
    }

    /// Stops all active and scheduled animations and returns the rig to neutral.
    public func stop(immediate: Bool = false) {
        wasIdleBeforePause = false
        guard let character else {
            channelOccupancies.removeAll()
            state = .stopped
            return
        }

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

        guard let character else {
            return
        }
        for key in matchingKeys {
            removeActions(forKey: key, on: character)
        }
        if identifier == .idleBreathing {
            CharacterAnimationActions.stopBreathing(on: character)
        } else if identifier == .locomotionWalk {
            CharacterAnimationActions.stopLocomotion(on: character)
        } else if identifier == .interactionPickedUp {
            CharacterAnimationActions.stopPickedUp(on: character)
        } else if identifier == .interactionGaze {
            CharacterAnimationActions.applyCursorGaze(normalizedOffset: .zero, on: character)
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
                    self.onTapReactionCompleted?()
                    if self.configuration.isEnabled, self.isVisible, self.state != .paused, self.state != .stopped {
                        self.startIdle()
                    }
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

    /// Responds to low-priority autonomous behavior cues without interrupting active locomotion or interaction.
    @discardableResult
    public func handleBehaviorEvent(_ event: BehaviorEvent) -> Bool {
        guard case .ambientCueTriggered(let cue) = event else {
            return false
        }
        guard state == .idle, isVisible, let character else {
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
    }

    /// Triggers one blink cycle if idle and `.face` channel arbitration allows it.
    @discardableResult
    public func triggerBlinkIfPermitted() -> Bool {
        guard state == .idle, isVisible, let character else {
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
        guard state == .idle, isVisible, let character else {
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
        character.headPivot.removeAction(forKey: CharacterAnimationActions.ActionKey.headMicroMove)
        character.bodyRoot.removeAction(forKey: CharacterAnimationActions.ActionKey.bodyMicroShift)
    }

    private func clearAllActions(on character: EchoCharacterNode) {
        cancelScheduledIdleTriggers(on: character)
        clearBlinkAndMicroActions(on: character)
        CharacterAnimationActions.stopBreathing(on: character)
        removeActions(forKey: CharacterAnimationActions.ActionKey.resetNeutral, on: character)
    }

    private func removeActions(forKey key: String, on character: EchoCharacterNode) {
        let targets: [SKNode] = [
            character,
            character.bodyRoot,
            character.torso.shell,
            character.torso.chestCore,
            character.headPivot,
            character.leftArmPivot,
            character.rightArmPivot,
            character.leftLegPivot,
            character.rightLegPivot,
            character.face.leftEye,
            character.face.rightEye,
            character.shadow.ellipse
        ]
        for node in targets {
            node.removeAction(forKey: key)
        }
    }
}
