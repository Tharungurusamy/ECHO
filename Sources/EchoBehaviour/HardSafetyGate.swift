import Foundation

/// Configuration bounds for Stage 1 hard unobtrusiveness and safety gates (`PHASE-D D1`).
public struct SafetyGateConfiguration: Equatable, Sendable {
    /// Window after a user keystroke (`CGEventSource` `.keyDown`) during which autonomous wandering/cues are suppressed.
    public let typingSuppressionWindow: TimeInterval

    /// Controls whether recent typing suppresses cursor-following hover gaze reactions as well as autonomous wandering.
    public let suppressesCursorReactionWhileTyping: Bool

    public init(
        typingSuppressionWindow: TimeInterval = 3.0,
        suppressesCursorReactionWhileTyping: Bool = true
    ) {
        self.typingSuppressionWindow = typingSuppressionWindow.isFinite
            ? min(max(0.0, typingSuppressionWindow), 60.0)
            : 3.0
        self.suppressesCursorReactionWhileTyping = suppressesCursorReactionWhileTyping
    }
}

/// Pure snapshot of all external/internal signals evaluated by `HardSafetyGate`.
public struct SafetyGateInput: Equatable, Sendable {
    public let isWindowVisible: Bool
    public let isSystemSleeping: Bool
    public let isSessionLocked: Bool
    public let isUserInteracting: Bool
    public let isVoiceActive: Bool
    public let isQuietModeEnabled: Bool
    public let typingInactivitySeconds: TimeInterval?

    public init(
        isWindowVisible: Bool = true,
        isSystemSleeping: Bool = false,
        isSessionLocked: Bool = false,
        isUserInteracting: Bool = false,
        isVoiceActive: Bool = false,
        isQuietModeEnabled: Bool = false,
        typingInactivitySeconds: TimeInterval? = nil
    ) {
        self.isWindowVisible = isWindowVisible
        self.isSystemSleeping = isSystemSleeping
        self.isSessionLocked = isSessionLocked
        self.isUserInteracting = isUserInteracting
        self.isVoiceActive = isVoiceActive
        self.isQuietModeEnabled = isQuietModeEnabled
        if let typingInactivitySeconds, typingInactivitySeconds.isFinite {
            self.typingInactivitySeconds = max(0.0, typingInactivitySeconds)
        } else {
            self.typingInactivitySeconds = nil
        }
    }
}

/// Reasons a Stage 1 hard safety gate suppressed autonomous behaviour or cursor reactions.
public enum SafetyGateBlockReason: String, CaseIterable, Equatable, Sendable {
    case windowHidden
    case systemSleeping
    case sessionLocked
    case userInteracting
    case voiceActive
    case quietMode
    case activeTyping
}

/// Result of Stage 1 hard safety gate evaluation (`PHASE-D D1`).
public struct SafetyGateDecision: Equatable, Sendable {
    public let overrideBehaviour: BehaviourID?
    public let allowsAutonomousBehavior: Bool
    public let allowsWandering: Bool
    public let allowsAmbientCues: Bool
    public let allowsCursorReaction: Bool
    public let isActivelyTyping: Bool
    public let blockReasons: [SafetyGateBlockReason]

    public static let unrestricted = SafetyGateDecision(
        overrideBehaviour: nil,
        allowsAutonomousBehavior: true,
        allowsWandering: true,
        allowsAmbientCues: true,
        allowsCursorReaction: true,
        isActivelyTyping: false,
        blockReasons: []
    )
}

/// Deterministic Stage 1 hard unobtrusiveness gate (`EchoBehaviour`), independent of AppKit/SpriteKit.
/// No autonomous behaviour or advisory NN score may bypass `HardSafetyGate.evaluate(...)`.
public enum HardSafetyGate {
    public static func evaluate(
        input: SafetyGateInput,
        configuration: SafetyGateConfiguration = SafetyGateConfiguration()
    ) -> SafetyGateDecision {
        var reasons: [SafetyGateBlockReason] = []

        if !input.isWindowVisible {
            reasons.append(.windowHidden)
        }
        if input.isSystemSleeping {
            reasons.append(.systemSleeping)
        }
        if input.isSessionLocked {
            reasons.append(.sessionLocked)
        }
        if input.isUserInteracting {
            reasons.append(.userInteracting)
        }
        if input.isVoiceActive {
            reasons.append(.voiceActive)
        }
        if input.isQuietModeEnabled {
            reasons.append(.quietMode)
        }

        let isActivelyTyping: Bool
        if configuration.typingSuppressionWindow > 0,
           let typingAge = input.typingInactivitySeconds {
            isActivelyTyping = typingAge < configuration.typingSuppressionWindow
        } else {
            isActivelyTyping = false
        }
        if isActivelyTyping {
            reasons.append(.activeTyping)
        }

        if !input.isWindowVisible || input.isSystemSleeping || input.isSessionLocked {
            return SafetyGateDecision(
                overrideBehaviour: .sleep,
                allowsAutonomousBehavior: false,
                allowsWandering: false,
                allowsAmbientCues: false,
                allowsCursorReaction: false,
                isActivelyTyping: isActivelyTyping,
                blockReasons: reasons
            )
        }

        if input.isUserInteracting {
            return SafetyGateDecision(
                overrideBehaviour: .lookAround,
                allowsAutonomousBehavior: false,
                allowsWandering: false,
                allowsAmbientCues: false,
                allowsCursorReaction: true,
                isActivelyTyping: isActivelyTyping,
                blockReasons: reasons
            )
        }

        if input.isVoiceActive {
            return SafetyGateDecision(
                overrideBehaviour: .listen,
                allowsAutonomousBehavior: false,
                allowsWandering: false,
                allowsAmbientCues: false,
                allowsCursorReaction: false,
                isActivelyTyping: isActivelyTyping,
                blockReasons: reasons
            )
        }

        if input.isQuietModeEnabled {
            return SafetyGateDecision(
                overrideBehaviour: .workFocus,
                allowsAutonomousBehavior: false,
                allowsWandering: false,
                allowsAmbientCues: false,
                allowsCursorReaction: false,
                isActivelyTyping: isActivelyTyping,
                blockReasons: reasons
            )
        }

        if isActivelyTyping {
            return SafetyGateDecision(
                overrideBehaviour: .workFocus,
                allowsAutonomousBehavior: false,
                allowsWandering: false,
                allowsAmbientCues: false,
                allowsCursorReaction: !configuration.suppressesCursorReactionWhileTyping,
                isActivelyTyping: true,
                blockReasons: reasons
            )
        }

        return SafetyGateDecision(
            overrideBehaviour: nil,
            allowsAutonomousBehavior: true,
            allowsWandering: true,
            allowsAmbientCues: true,
            allowsCursorReaction: true,
            isActivelyTyping: false,
            blockReasons: reasons
        )
    }
}
