import Foundation

/// Categorized Rapid Learning feedback types matching `echo_core/learning` (`PHASE-J J1`).
public enum BehaviourFeedbackType: String, Codable, Equatable, Sendable {
    case explicitCorrection = "explicit_correction"
    case explicitPreference = "explicit_preference"
    case implicitDismissal = "implicit_dismissal"
    case taskOutcome = "task_outcome"
}

/// Implicit desktop user feedback cues observed in pure-Swift behaviour arbitration (`J1`).
public enum ImplicitDesktopCueKind: String, Codable, Equatable, Sendable {
    case draggedShortlyAfterAutonomousAction = "dragged_shortly_after_autonomous_action"
    case wanderInterruptedByUser = "wander_interrupted_by_user"
    case cancelledProactivePrompt = "cancelled_proactive_prompt"
}

/// Structured implicit feedback signal captured from desktop behaviour without mutating NN weights (`J1`).
public struct ImplicitDesktopFeedbackSignal: Equatable, Codable, Sendable {
    public let feedbackType: BehaviourFeedbackType
    public let cueKind: ImplicitDesktopCueKind
    public let relatedBehaviour: BehaviourID
    public let elapsedSecondsSinceAction: TimeInterval
    public let contextCategoryName: String
    public let confidence: Double
    public let polarity: Double
    public let timestamp: Date

    public init(
        feedbackType: BehaviourFeedbackType = .implicitDismissal,
        cueKind: ImplicitDesktopCueKind,
        relatedBehaviour: BehaviourID,
        elapsedSecondsSinceAction: TimeInterval,
        contextCategoryName: String = "unknown",
        confidence: Double,
        polarity: Double,
        timestamp: Date = Date()
    ) {
        self.feedbackType = feedbackType
        self.cueKind = cueKind
        self.relatedBehaviour = relatedBehaviour
        self.elapsedSecondsSinceAction = elapsedSecondsSinceAction.isFinite
            ? max(0.0, elapsedSecondsSinceAction)
            : 0.0
        self.contextCategoryName = contextCategoryName
        self.confidence = confidence.isFinite ? min(max(0.0, confidence), 1.0) : 0.5
        self.polarity = polarity.isFinite ? min(max(-1.0, polarity), 1.0) : -0.7
        self.timestamp = timestamp
    }
}

/// Pure-Swift detector translating short-window desktop interruptions into normalized feedback signals (`J1`).
public struct ImplicitFeedbackDetector: Equatable, Sendable {
    public struct TrackedAutonomousAction: Equatable, Sendable {
        public let behaviourID: BehaviourID
        public let contextCategoryName: String
        public let startedAt: Date
    }

    public let dismissalWindowSeconds: TimeInterval
    public private(set) var lastAutonomousAction: TrackedAutonomousAction?

    public init(dismissalWindowSeconds: TimeInterval = 4.0) {
        self.dismissalWindowSeconds = dismissalWindowSeconds.isFinite
            ? min(max(0.5, dismissalWindowSeconds), 15.0)
            : 4.0
    }

    /// Records the start of a non-passive autonomous action (e.g., `.wander`, `.ambientCue`, `.greet`).
    public mutating func recordAutonomousAction(
        _ behaviourID: BehaviourID,
        contextCategoryName: String,
        at timestamp: Date
    ) {
        guard Self.isProactiveOrMobile(behaviourID) else {
            return
        }
        lastAutonomousAction = TrackedAutonomousAction(
            behaviourID: behaviourID,
            contextCategoryName: contextCategoryName,
            startedAt: timestamp
        )
    }

    /// Clears the tracked action when an action finishes naturally without dismissal.
    public mutating func clearTrackedAction() {
        lastAutonomousAction = nil
    }

    /// Emits an `.implicitDismissal` signal when the user drags ECHO shortly after an autonomous action.
    public mutating func evaluateDragStarted(at timestamp: Date) -> ImplicitDesktopFeedbackSignal? {
        guard let tracked = lastAutonomousAction else {
            return nil
        }
        let elapsed = timestamp.timeIntervalSince(tracked.startedAt)
        lastAutonomousAction = nil
        guard elapsed >= 0.0 && elapsed <= dismissalWindowSeconds else {
            return nil
        }
        let proximity = 1.0 - (elapsed / dismissalWindowSeconds)
        let confidence = min(0.90, max(0.45, 0.50 + 0.35 * proximity))
        return ImplicitDesktopFeedbackSignal(
            feedbackType: .implicitDismissal,
            cueKind: .draggedShortlyAfterAutonomousAction,
            relatedBehaviour: tracked.behaviourID,
            elapsedSecondsSinceAction: elapsed,
            contextCategoryName: tracked.contextCategoryName,
            confidence: confidence,
            polarity: -0.75,
            timestamp: timestamp
        )
    }

    /// Emits an `.implicitDismissal` signal when an autonomous wander is interrupted by user interaction.
    public mutating func evaluateWanderInterrupted(
        contextCategoryName: String,
        at timestamp: Date
    ) -> ImplicitDesktopFeedbackSignal? {
        let elapsed: TimeInterval
        let category: String
        if let tracked = lastAutonomousAction, tracked.behaviourID == .wander {
            elapsed = max(0.0, timestamp.timeIntervalSince(tracked.startedAt))
            category = tracked.contextCategoryName
            lastAutonomousAction = nil
        } else {
            elapsed = 0.0
            category = contextCategoryName
        }
        guard elapsed <= max(dismissalWindowSeconds * 2.0, 8.0) else {
            return nil
        }
        let confidence = elapsed <= dismissalWindowSeconds ? 0.72 : 0.55
        return ImplicitDesktopFeedbackSignal(
            feedbackType: .implicitDismissal,
            cueKind: .wanderInterruptedByUser,
            relatedBehaviour: .wander,
            elapsedSecondsSinceAction: elapsed,
            contextCategoryName: category,
            confidence: confidence,
            polarity: -0.65,
            timestamp: timestamp
        )
    }

    /// Emits an `.implicitDismissal` signal when the user dismisses/cancels a proactive prompt.
    public func evaluateProactivePromptCancelled(
        relatedBehaviour: BehaviourID = .greet,
        elapsedSeconds: TimeInterval = 0.5,
        contextCategoryName: String = "unknown",
        at timestamp: Date = Date()
    ) -> ImplicitDesktopFeedbackSignal {
        let clampedElapsed = elapsedSeconds.isFinite ? max(0.0, elapsedSeconds) : 0.5
        let confidence = clampedElapsed <= dismissalWindowSeconds ? 0.78 : 0.55
        return ImplicitDesktopFeedbackSignal(
            feedbackType: .implicitDismissal,
            cueKind: .cancelledProactivePrompt,
            relatedBehaviour: relatedBehaviour,
            elapsedSecondsSinceAction: clampedElapsed,
            contextCategoryName: contextCategoryName,
            confidence: confidence,
            polarity: -0.80,
            timestamp: timestamp
        )
    }

    private static func isProactiveOrMobile(_ behaviourID: BehaviourID) -> Bool {
        switch behaviourID {
        case .wander, .lookAround, .greet:
            return true
        case .idle, .sit, .sleep, .listen, .think, .talk, .workFocus:
            return false
        }
    }
}
