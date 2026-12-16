import CoreGraphics
import EchoBehaviour
import EchoBridge
import EchoPresence
import Foundation
import Observation

/// Complete read-only runtime snapshot of ECHO's behaviour pipeline, sensors, personality, rendering, and memory
/// surfaced by the Stage `D4` Debug Inspector (`BehaviourInspectorView`).
public struct BehaviourInspectorSnapshot: Equatable, Sendable {
    // Behaviour & Directives
    public let capturedAt: Date
    public let presenceMode: PresenceMode
    public let currentDirective: BehaviourDirective
    public let activePostureIntent: BehaviorPostureDirective
    public let activeExpressionSession: BehaviorExpressionSessionState
    public let isGreetingActive: Bool
    public let lastGreetTimestamp: Date?
    public let cooldownUntil: Date?
    public let effectiveDecisionCadenceHz: Double

    // Stage 1: Hard Safety Gate
    public let safetyDecision: SafetyGateDecision
    public let isQuietModeEnabled: Bool
    public let typingInactivitySeconds: TimeInterval?
    public let typingSuppressionWindow: TimeInterval

    // Stage 2: Feasibility & Cooldowns
    public let feasibilityResult: FeasibilityMaskResult?
    public let cooldownRemainingByBehaviour: [BehaviourID: TimeInterval]

    // Stage 3: Utility Scoring & InternalState
    public let internalState: InternalState
    public let utilityBreakdown: UtilityScoreBreakdown?

    // Stage 4: Hysteresis & Interruption Stack
    public let hysteresisResult: HysteresisTransitionResult?
    public let hysteresisSwitchThreshold: Double
    public let interruptionFrames: [InterruptionFrame]
    public let lastPopOutcome: InterruptionPopOutcome?

    // Config & Opt-In Telemetry
    public let configLoadResult: BehaviourConfigLoadResult
    public let isTelemetryEnabled: Bool
    public let telemetryPendingCount: Int
    public let telemetryWrittenCount: Int
    public let telemetryLogPath: String?
    public let lastTelemetryOutcome: String?

    // Context, Activity, Presence Policy, Personality & Emotion
    public let desktopContext: DesktopContext
    public let contextRule: ContextBehaviorRule
    public let activityState: ActivityState
    public let isActivityMonitoringEnabled: Bool
    public let resolvedPolicy: ResolvedPresencePolicy
    public let personalityName: String
    public let personalityTraits: PersonalityTraits
    public let emotionalState: EmotionalState

    // Window, Renderer, Animation & Memory Health
    public let isAutonomousEnabled: Bool
    public let isWindowVisible: Bool
    public let windowOrigin: CGPoint?
    public let windowLevel: DesktopWindowLevel
    public let windowScale: CGFloat
    public let windowOpacity: CGFloat
    public let renderPacingMode: RenderPacingMode
    public let preferredFPS: Int
    public let isRendererPaused: Bool
    public let animationSummary: String
    public let activeMemoryCount: Int
    public let pendingReviewCount: Int
    public let isDegradedMemoryStore: Bool

    // AI Backend Sidecar (PHASE-F)
    public let backendConnectionState: BackendConnectionState
    public let backendChildPID: Int32?
    public let backendConsecutiveFailures: Int
    public let backendTotalRestarts: Int
    public let backendCircuitBreakerOpen: Bool
    public let backendErrorDescription: String?
    public let backendUptimeSeconds: Double?
    public let nnTelemetry: RemoteNNTelemetrySnapshot?

    public init(
        capturedAt: Date = Date(),
        presenceMode: PresenceMode = .paused,
        currentDirective: BehaviourDirective = BehaviourDirective(behaviourID: .idle, priority: .autonomousIdle),
        activePostureIntent: BehaviorPostureDirective = .neutral,
        activeExpressionSession: BehaviorExpressionSessionState = .none,
        isGreetingActive: Bool = false,
        lastGreetTimestamp: Date? = nil,
        cooldownUntil: Date? = nil,
        effectiveDecisionCadenceHz: Double = 2.5,
        safetyDecision: SafetyGateDecision = .unrestricted,
        isQuietModeEnabled: Bool = false,
        typingInactivitySeconds: TimeInterval? = nil,
        typingSuppressionWindow: TimeInterval = 3.0,
        feasibilityResult: FeasibilityMaskResult? = nil,
        cooldownRemainingByBehaviour: [BehaviourID: TimeInterval] = [:],
        internalState: InternalState = InternalState(),
        utilityBreakdown: UtilityScoreBreakdown? = nil,
        hysteresisResult: HysteresisTransitionResult? = nil,
        hysteresisSwitchThreshold: Double = 0.15,
        interruptionFrames: [InterruptionFrame] = [],
        lastPopOutcome: InterruptionPopOutcome? = nil,
        configLoadResult: BehaviourConfigLoadResult = BehaviourConfigLoader.loadDefault(),
        isTelemetryEnabled: Bool = false,
        telemetryPendingCount: Int = 0,
        telemetryWrittenCount: Int = 0,
        telemetryLogPath: String? = nil,
        lastTelemetryOutcome: String? = nil,
        desktopContext: DesktopContext = .unavailable,
        contextRule: ContextBehaviorRule = .neutral,
        activityState: ActivityState = .unknown,
        isActivityMonitoringEnabled: Bool = true,
        resolvedPolicy: ResolvedPresencePolicy = .conservativeDefault,
        personalityName: String = "Balanced",
        personalityTraits: PersonalityTraits = .balanced,
        emotionalState: EmotionalState = EmotionalStateEngine.baseline(for: .balanced),
        isAutonomousEnabled: Bool = true,
        isWindowVisible: Bool = true,
        windowOrigin: CGPoint? = nil,
        windowLevel: DesktopWindowLevel = .floating,
        windowScale: CGFloat = 1.0,
        windowOpacity: CGFloat = 1.0,
        renderPacingMode: RenderPacingMode = .lowPowerIdle,
        preferredFPS: Int = 15,
        isRendererPaused: Bool = false,
        animationSummary: String = "idle",
        activeMemoryCount: Int = 0,
        pendingReviewCount: Int = 0,
        isDegradedMemoryStore: Bool = false,
        backendConnectionState: BackendConnectionState = .offline,
        backendChildPID: Int32? = nil,
        backendConsecutiveFailures: Int = 0,
        backendTotalRestarts: Int = 0,
        backendCircuitBreakerOpen: Bool = false,
        backendErrorDescription: String? = nil,
        backendUptimeSeconds: Double? = nil,
        nnTelemetry: RemoteNNTelemetrySnapshot? = nil
    ) {
        self.capturedAt = capturedAt
        self.presenceMode = presenceMode
        self.currentDirective = currentDirective
        self.activePostureIntent = activePostureIntent
        self.activeExpressionSession = activeExpressionSession
        self.isGreetingActive = isGreetingActive
        self.lastGreetTimestamp = lastGreetTimestamp
        self.cooldownUntil = cooldownUntil
        self.effectiveDecisionCadenceHz = effectiveDecisionCadenceHz
        self.safetyDecision = safetyDecision
        self.isQuietModeEnabled = isQuietModeEnabled
        self.typingInactivitySeconds = typingInactivitySeconds
        self.typingSuppressionWindow = typingSuppressionWindow
        self.feasibilityResult = feasibilityResult
        self.cooldownRemainingByBehaviour = cooldownRemainingByBehaviour
        self.internalState = internalState
        self.utilityBreakdown = utilityBreakdown
        self.hysteresisResult = hysteresisResult
        self.hysteresisSwitchThreshold = hysteresisSwitchThreshold
        self.interruptionFrames = interruptionFrames
        self.lastPopOutcome = lastPopOutcome
        self.configLoadResult = configLoadResult
        self.isTelemetryEnabled = isTelemetryEnabled
        self.telemetryPendingCount = telemetryPendingCount
        self.telemetryWrittenCount = telemetryWrittenCount
        self.telemetryLogPath = telemetryLogPath
        self.lastTelemetryOutcome = lastTelemetryOutcome
        self.desktopContext = desktopContext
        self.contextRule = contextRule
        self.activityState = activityState
        self.isActivityMonitoringEnabled = isActivityMonitoringEnabled
        self.resolvedPolicy = resolvedPolicy
        self.personalityName = personalityName
        self.personalityTraits = personalityTraits
        self.emotionalState = emotionalState
        self.isAutonomousEnabled = isAutonomousEnabled
        self.isWindowVisible = isWindowVisible
        self.windowOrigin = windowOrigin
        self.windowLevel = windowLevel
        self.windowScale = windowScale
        self.windowOpacity = windowOpacity
        self.renderPacingMode = renderPacingMode
        self.preferredFPS = preferredFPS
        self.isRendererPaused = isRendererPaused
        self.animationSummary = animationSummary
        self.activeMemoryCount = activeMemoryCount
        self.pendingReviewCount = pendingReviewCount
        self.isDegradedMemoryStore = isDegradedMemoryStore
        self.backendConnectionState = backendConnectionState
        self.backendChildPID = backendChildPID
        self.backendConsecutiveFailures = backendConsecutiveFailures
        self.backendTotalRestarts = backendTotalRestarts
        self.backendCircuitBreakerOpen = backendCircuitBreakerOpen
        self.backendErrorDescription = backendErrorDescription
        self.backendUptimeSeconds = backendUptimeSeconds
        self.nnTelemetry = nnTelemetry
    }
}

/// ViewModel connecting `BehaviourInspectorView` directly to ECHO's live behaviour, sensor, and telemetry state (`Stage D4`).
@MainActor
@Observable
public final class BehaviourInspectorViewModel {
    public private(set) var snapshot: BehaviourInspectorSnapshot
    public var statusMessage: String?

    private let snapshotProvider: () -> BehaviourInspectorSnapshot
    private let onSetQuietMode: (Bool) -> Void
    private let onSetTelemetryEnabled: (Bool) -> Void
    private let onFlushTelemetry: () -> Int
    private let onEvaluateStepNow: () -> Void
    private let onReloadConfig: () -> BehaviourConfigLoadResult
    private let onReconnectBackend: () -> Void

    public init(
        snapshotProvider: @escaping () -> BehaviourInspectorSnapshot,
        onSetQuietMode: @escaping (Bool) -> Void = { _ in },
        onSetTelemetryEnabled: @escaping (Bool) -> Void = { _ in },
        onFlushTelemetry: @escaping () -> Int = { 0 },
        onEvaluateStepNow: @escaping () -> Void = {},
        onReloadConfig: @escaping () -> BehaviourConfigLoadResult = { BehaviourConfigLoader.loadDefault() },
        onReconnectBackend: @escaping () -> Void = {}
    ) {
        self.snapshotProvider = snapshotProvider
        self.onSetQuietMode = onSetQuietMode
        self.onSetTelemetryEnabled = onSetTelemetryEnabled
        self.onFlushTelemetry = onFlushTelemetry
        self.onEvaluateStepNow = onEvaluateStepNow
        self.onReloadConfig = onReloadConfig
        self.onReconnectBackend = onReconnectBackend
        self.snapshot = snapshotProvider()
    }

    public func refresh() {
        snapshot = snapshotProvider()
    }

    public func setQuietModeEnabled(_ enabled: Bool) {
        onSetQuietMode(enabled)
        refresh()
    }

    public func setTelemetryEnabled(_ enabled: Bool) {
        onSetTelemetryEnabled(enabled)
        refresh()
    }

    @discardableResult
    public func flushTelemetryNow() -> Int {
        let flushed = onFlushTelemetry()
        refresh()
        statusMessage = "Flushed \(flushed) telemetry record(s)."
        return flushed
    }

    public func evaluateStepNow() {
        onEvaluateStepNow()
        refresh()
        statusMessage = "Evaluated decision step (\(snapshot.currentDirective.behaviourID.rawValue))."
    }

    @discardableResult
    public func reloadConfig() -> BehaviourConfigLoadResult {
        let result = onReloadConfig()
        refresh()
        statusMessage = result.wasFallback
            ? (result.errorDescription ?? "Config fell back to defaults.")
            : "Loaded config v\(result.schemaVersion) from \(result.sourceDescription)."
        return result
    }

    public func reconnectBackend() {
        onReconnectBackend()
        refresh()
        statusMessage = "Requested AI backend sidecar reconnection."
    }
}
