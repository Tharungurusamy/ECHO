import Foundation

/// Discrete render cadence modes resolved from desktop visibility, sleep, interaction, and motion state.
public enum RenderPacingMode: String, Sendable, Equatable {
    case paused
    case lowPowerIdle
    case responsive
}

/// Snapshot of runtime states determining ECHO's target SpriteKit frame rate.
public struct RenderPacingInputs: Sendable, Equatable {
    public let isWindowVisible: Bool
    public let isSystemSleeping: Bool
    public let isAdaptivePacingEnabled: Bool
    public let isUserInteracting: Bool
    public let isHovering: Bool
    public let isMoving: Bool
    public let behaviorMode: PresenceMode
    public let animationState: AnimationLifecycleState

    public init(
        isWindowVisible: Bool = true,
        isSystemSleeping: Bool = false,
        isAdaptivePacingEnabled: Bool = true,
        isUserInteracting: Bool = false,
        isHovering: Bool = false,
        isMoving: Bool = false,
        behaviorMode: PresenceMode = .resting,
        animationState: AnimationLifecycleState = .idle
    ) {
        self.isWindowVisible = isWindowVisible
        self.isSystemSleeping = isSystemSleeping
        self.isAdaptivePacingEnabled = isAdaptivePacingEnabled
        self.isUserInteracting = isUserInteracting
        self.isHovering = isHovering
        self.isMoving = isMoving
        self.behaviorMode = behaviorMode
        self.animationState = animationState
    }
}

/// Resolved frame-rate and pause directive for `DesktopRenderer`.
public struct RenderPacingDecision: Sendable, Equatable {
    public let mode: RenderPacingMode
    public let isPaused: Bool
    public let targetFramesPerSecond: Int

    public init(mode: RenderPacingMode, isPaused: Bool, targetFramesPerSecond: Int) {
        self.mode = mode
        self.isPaused = isPaused
        self.targetFramesPerSecond = min(max(1, targetFramesPerSecond), 120)
    }
}

/// Pure, side-effect-free resolver computing SpriteKit render cadence cleanly from runtime inputs.
public enum RenderPacingPolicy {
    public static func resolve(
        inputs: RenderPacingInputs,
        configuration: RenderingConfiguration = RenderingConfiguration()
    ) -> RenderPacingDecision {
        // 1. System sleep and hidden-window pause dominate all FPS choices.
        if inputs.isSystemSleeping || !inputs.isWindowVisible {
            let shouldPause = inputs.isSystemSleeping || configuration.pausesWhenHidden
            if shouldPause {
                return RenderPacingDecision(
                    mode: .paused,
                    isPaused: true,
                    targetFramesPerSecond: configuration.preferredFramesPerSecond
                )
            }
        }

        // 2. Adaptive pacing disabled -> run consistently at configured active FPS.
        guard inputs.isAdaptivePacingEnabled, configuration.adaptiveIdlePacingEnabled else {
            return RenderPacingDecision(
                mode: .responsive,
                isPaused: false,
                targetFramesPerSecond: configuration.preferredFramesPerSecond
            )
        }

        // 3. Direct pointer activity, motion, wandering, or transient animations require instant responsive FPS.
        let requiresResponsiveFPS = inputs.isUserInteracting
            || inputs.isHovering
            || inputs.isMoving
            || inputs.behaviorMode == .wandering
            || animationRequiresResponsiveFPS(inputs.animationState)

        if requiresResponsiveFPS {
            return RenderPacingDecision(
                mode: .responsive,
                isPaused: false,
                targetFramesPerSecond: configuration.preferredFramesPerSecond
            )
        }

        // 4. Stationary visible idle -> step down to bounded low-power cadence.
        let idleFPS = min(configuration.idlePreferredFramesPerSecond, configuration.preferredFramesPerSecond)
        return RenderPacingDecision(
            mode: .lowPowerIdle,
            isPaused: false,
            targetFramesPerSecond: idleFPS
        )
    }

    private static func animationRequiresResponsiveFPS(_ state: AnimationLifecycleState) -> Bool {
        switch state {
        case .animating(let identifier):
            switch identifier {
            case .postureSit, .postureSleep, .expressiveListen, .expressiveThink:
                return false
            case .expressiveGreet, .expressiveTalk:
                return true
            default:
                return true
            }
        case .transitioning:
            return true
        case .idle, .paused, .stopped:
            return false
        }
    }
}
