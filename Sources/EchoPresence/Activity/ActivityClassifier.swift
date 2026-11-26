import Foundation

/// Pure, deterministic classifier mapping coarse inactivity and session/sleep signals to `ActivityState`.
public enum ActivityClassifier {
    /// Classifies system activity deterministically with strict precedence:
    /// sleeping > locked > away > idle > active > unknown.
    public static func classify(
        inactivityDuration: TimeInterval?,
        isLocked: Bool,
        isSleeping: Bool,
        configuration: ActivityConfiguration
    ) -> ActivityState {
        if isSleeping {
            return .sleeping
        }
        if isLocked {
            return .locked
        }

        guard let duration = inactivityDuration, duration.isFinite, duration >= 0 else {
            return .unknown
        }

        let validatedConfig = ActivityConfiguration(
            idleThreshold: configuration.idleThreshold,
            awayThreshold: configuration.awayThreshold,
            monitoringInterval: configuration.monitoringInterval,
            isActivityMonitoringEnabled: configuration.isActivityMonitoringEnabled
        )

        if duration >= validatedConfig.awayThreshold {
            return .away
        }
        if duration >= validatedConfig.idleThreshold {
            return .idle
        }
        return .active
    }
}
