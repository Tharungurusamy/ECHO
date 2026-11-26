import Foundation

/// Coordinates ECHO's personality profile, gradual emotional state simulation, and subtle behavioral variation.
/// Completely decoupled from SpriteKit, AppKit windowing, timers, and raw input capture.
@MainActor
public final class PersonalityCoordinator {
    public private(set) var profile: PersonalityProfile
    public private(set) var configuration: PersonalityConfiguration
    public let behaviorPolicy: PersonalityBehaviorPolicy
    public let emotionalEngine: EmotionalStateEngine

    public private(set) var currentAdjustment: PersonalityBehaviorAdjustment
    public var currentEmotionalState: EmotionalState { emotionalEngine.state }

    public var onProfileChanged: ((PersonalityProfile) -> Void)?
    public var onEmotionalStateChanged: ((EmotionalState) -> Void)?

    private let randomUnit: @Sendable () -> Double

    public init(
        profile: PersonalityProfile = .balanced,
        configuration: PersonalityConfiguration = PersonalityConfiguration(),
        behaviorPolicy: PersonalityBehaviorPolicy = .default,
        initialEmotionalState: EmotionalState? = nil,
        nowProvider: @escaping @Sendable () -> Date = Date.init,
        randomUnit: @escaping @Sendable () -> Double = { Double.random(in: 0.0..<1.0) }
    ) {
        self.profile = profile
        self.configuration = configuration
        self.behaviorPolicy = behaviorPolicy
        self.randomUnit = randomUnit
        let engine = EmotionalStateEngine(
            profile: profile,
            configuration: configuration,
            initialState: initialEmotionalState,
            nowProvider: nowProvider
        )
        self.emotionalEngine = engine
        self.currentAdjustment = behaviorPolicy.evaluate(
            profile: profile,
            emotionalState: engine.state,
            configuration: configuration
        )
    }

    /// Switches personality preset programmatically without causing abrupt behavioral jumps.
    public func setPreset(_ preset: PersonalityPreset) {
        setProfile(preset.profile)
    }

    /// Updates active personality profile and smoothly shifts emotional baseline.
    public func setProfile(_ newProfile: PersonalityProfile) {
        profile = newProfile
        emotionalEngine.updateProfile(newProfile)
        recomputeAdjustment(emitEmotionIfChangedFrom: nil)
        onProfileChanged?(newProfile)
    }

    /// Updates sensitivity, half-life, and modulation strength dynamically.
    public func updateConfiguration(_ newConfiguration: PersonalityConfiguration) {
        configuration = newConfiguration
        emotionalEngine.updateConfiguration(newConfiguration)
        recomputeAdjustment(emitEmotionIfChangedFrom: nil)
    }

    /// Maps coarse pointer interactions into bounded emotional stimuli (never consumes raw cursor coordinates).
    public func recordInteraction(_ event: InteractionEvent) {
        let stimulus: EmotionalStimulus?
        switch event {
        case .hoverChanged(let isHovering):
            stimulus = .hovered(isHovering: isHovering)
        case .cursorGazeUpdated:
            // Explicit: never trigger emotion loops or record raw pointer coordinates on hover motion.
            stimulus = nil
        case .dragStarted:
            stimulus = .dragStarted
        case .dragEnded:
            stimulus = .dragReleased
        case .tapTriggered:
            stimulus = .tapped
        }
        guard let stimulus else { return }
        applyStimulus(stimulus)
    }

    public func recordContext(_ event: ContextEvent) {
        switch event {
        case .foregroundApplicationChanged(_, let current), .contextUpdated(let current):
            applyStimulus(.contextChanged(current.contextCategory))
        case .contextMonitoringStarted, .contextMonitoringStopped:
            break
        }
    }

    public func recordActivity(_ event: ActivityEvent) {
        switch event {
        case .stateChanged(_, let to):
            applyStimulus(.activityChanged(to))
        case .activityMonitoringStarted, .activityMonitoringStopped:
            break
        }
    }

    public func recordWanderInterrupted() {
        applyStimulus(.autonomousWanderInterrupted)
    }

    public func recordWanderCompleted() {
        applyStimulus(.autonomousWanderCompleted)
    }

    /// Advances time-based homeostatic decay and refreshes bounded behavioral modulation.
    @discardableResult
    public func refreshAdjustment(at timestamp: Date? = nil) -> PersonalityBehaviorAdjustment {
        let previous = emotionalEngine.state
        _ = emotionalEngine.advanceDecay(to: timestamp)
        recomputeAdjustment(emitEmotionIfChangedFrom: previous)
        return currentAdjustment
    }

    /// Deterministically chooses whether curious observation precedes wandering using injected randomness.
    public func shouldObserveBeforeWandering() -> Bool {
        let probability = currentAdjustment.observesBeforeWanderProbability
        guard probability > 0 else { return false }
        return nextUnit() < probability
    }

    /// Chooses an ambient cue reproducibly, gently weighting curiosity vs playfulness.
    public func selectAmbientCue() -> BehaviorAmbientCue {
        let cues = BehaviorAmbientCue.allCases
        guard !cues.isEmpty else { return .curiousLook }
        let curiosityWeight = 0.5 + (profile.traits.curiosity - profile.traits.playfulness) * 0.35
        let threshold = min(0.85, max(0.15, curiosityWeight))
        return nextUnit() < threshold ? .curiousLook : .subtlePerk
    }

    private func applyStimulus(_ stimulus: EmotionalStimulus) {
        let previous = emotionalEngine.state
        _ = emotionalEngine.apply(stimulus: stimulus)
        recomputeAdjustment(emitEmotionIfChangedFrom: previous)
    }

    private func recomputeAdjustment(emitEmotionIfChangedFrom previousEmotion: EmotionalState?) {
        currentAdjustment = behaviorPolicy.evaluate(
            profile: profile,
            emotionalState: emotionalEngine.state,
            configuration: configuration
        )
        if let previousEmotion, previousEmotion != emotionalEngine.state {
            onEmotionalStateChanged?(emotionalEngine.state)
        }
    }

    private func nextUnit() -> Double {
        let value = randomUnit()
        guard value.isFinite else { return 0.0 }
        return min(0.999999999999, max(0.0, value))
    }
}
