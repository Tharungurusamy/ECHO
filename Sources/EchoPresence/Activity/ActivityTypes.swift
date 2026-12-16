import Foundation

/// Coarse, privacy-preserving system activity classification.
public enum ActivityState: String, Sendable, Equatable, Hashable, CaseIterable {
    case active
    case idle
    case away
    case locked
    case sleeping
    case unknown
}

/// Lifecycle and state-transition events emitted by `EchoActivityMonitor`.
public enum ActivityEvent: Sendable, Equatable {
    case stateChanged(from: ActivityState, to: ActivityState)
    case activityMonitoringStarted
    case activityMonitoringStopped
}

/// Bounded configuration controlling coarse system inactivity thresholds and polling cadence.
public struct ActivityConfiguration: Sendable, Equatable {
    public let idleThreshold: TimeInterval
    public let awayThreshold: TimeInterval
    public let monitoringInterval: TimeInterval
    public let isActivityMonitoringEnabled: Bool

    public init(
        idleThreshold: TimeInterval = 60.0,
        awayThreshold: TimeInterval = 300.0,
        monitoringInterval: TimeInterval = 5.0,
        isActivityMonitoringEnabled: Bool = true
    ) {
        let boundedIdle = min(max(5.0, idleThreshold), 3_600.0)
        let boundedAway = min(max(boundedIdle + 5.0, awayThreshold), 86_400.0)
        self.idleThreshold = boundedIdle
        self.awayThreshold = boundedAway
        self.monitoringInterval = min(max(1.0, monitoringInterval), 300.0)
        self.isActivityMonitoringEnabled = isActivityMonitoringEnabled
    }
}

/// Privacy-safe summary of current coarse activity state without raw input logs or coordinates.
public struct ActivitySnapshot: Sendable, Equatable {
    public let activityState: ActivityState
    public let inactivityDuration: TimeInterval?
    public let typingInactivityDuration: TimeInterval?
    public let lastStateTransitionTimestamp: Date?
    public let isActivityAvailable: Bool

    public static let unavailable = ActivitySnapshot(
        activityState: .unknown,
        inactivityDuration: nil,
        typingInactivityDuration: nil,
        lastStateTransitionTimestamp: nil,
        isActivityAvailable: false
    )

    public init(
        activityState: ActivityState,
        inactivityDuration: TimeInterval?,
        typingInactivityDuration: TimeInterval? = nil,
        lastStateTransitionTimestamp: Date?,
        isActivityAvailable: Bool
    ) {
        self.activityState = activityState
        if let duration = inactivityDuration, duration.isFinite {
            self.inactivityDuration = max(0.0, duration)
        } else {
            self.inactivityDuration = nil
        }
        if let typingDuration = typingInactivityDuration, typingDuration.isFinite {
            self.typingInactivityDuration = max(0.0, typingDuration)
        } else {
            self.typingInactivityDuration = nil
        }
        self.lastStateTransitionTimestamp = lastStateTransitionTimestamp
        self.isActivityAvailable = isActivityAvailable
    }
}
