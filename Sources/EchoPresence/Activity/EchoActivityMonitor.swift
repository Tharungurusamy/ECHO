import AppKit
import CoreGraphics
import Foundation

/// Privacy-first coarse activity monitor using native system inactivity duration
/// and documented `NSWorkspace` sleep/wake/session lifecycle notifications.
@MainActor
public final class EchoActivityMonitor {
    public private(set) var configuration: ActivityConfiguration
    public private(set) var isMonitoring: Bool = false
    public private(set) var snapshot: ActivitySnapshot = .unavailable

    public var currentState: ActivityState { snapshot.activityState }
    public var hasScheduledTimer: Bool { pollingTimer != nil }
    public var onActivityEvent: ((ActivityEvent) -> Void)?
    public var onSnapshotUpdated: ((ActivitySnapshot) -> Void)?

    private let inactivityProvider: @Sendable () -> TimeInterval?
    private let typingAgeProvider: @Sendable () -> TimeInterval?
    private let nowProvider: @Sendable () -> Date
    private let workspaceNotificationCenter: NotificationCenter

    private var pollingTimer: Timer?
    private var observers: [NSObjectProtocol] = []
    private var isSystemSleeping = false
    private var isScreenAsleep = false
    private var isSessionLocked = false

    public init(
        configuration: ActivityConfiguration = ActivityConfiguration(),
        inactivityProvider: (@Sendable () -> TimeInterval?)? = nil,
        typingAgeProvider: (@Sendable () -> TimeInterval?)? = nil,
        nowProvider: @escaping @Sendable () -> Date = Date.init,
        workspaceNotificationCenter: NotificationCenter = NSWorkspace.shared.notificationCenter
    ) {
        self.configuration = configuration
        self.inactivityProvider = inactivityProvider ?? { EchoActivityMonitor.systemInactivitySeconds() }
        self.typingAgeProvider = typingAgeProvider ?? { EchoActivityMonitor.systemTypingInactivitySeconds() }
        self.nowProvider = nowProvider
        self.workspaceNotificationCenter = workspaceNotificationCenter
    }

    isolated deinit {
        removeObserversAndTimers()
    }

    /// Starts periodic coarse inactivity sampling and system lifecycle observation.
    public func start() {
        guard configuration.isActivityMonitoringEnabled else {
            stop()
            return
        }
        guard !isMonitoring else {
            refreshActivityState()
            return
        }

        isMonitoring = true
        registerWorkspaceObserversIfNeeded()
        schedulePollingTimer()
        onActivityEvent?(.activityMonitoringStarted)
        refreshActivityState()
    }

    /// Stops periodic sampling and system lifecycle observers cleanly.
    public func stop() {
        let wasMonitoring = isMonitoring
        let previousState = snapshot.activityState
        removeObserversAndTimers()
        isMonitoring = false
        isSystemSleeping = false
        isScreenAsleep = false
        isSessionLocked = false

        snapshot = .unavailable
        onSnapshotUpdated?(snapshot)
        if previousState != .unknown {
            onActivityEvent?(.stateChanged(from: previousState, to: .unknown))
        }
        if wasMonitoring {
            onActivityEvent?(.activityMonitoringStopped)
        }
    }

    /// Releases all timers and observers prior to termination.
    public func shutdown() {
        stop()
    }

    /// Enables or disables activity monitoring at runtime.
    public func setMonitoringEnabled(_ enabled: Bool) {
        updateConfiguration(ActivityConfiguration(
            idleThreshold: configuration.idleThreshold,
            awayThreshold: configuration.awayThreshold,
            monitoringInterval: configuration.monitoringInterval,
            isActivityMonitoringEnabled: enabled
        ))
    }

    /// Applies updated activity thresholds or polling cadence dynamically.
    public func updateConfiguration(_ newConfiguration: ActivityConfiguration) {
        let intervalChanged = configuration.monitoringInterval != newConfiguration.monitoringInterval
        configuration = newConfiguration

        guard newConfiguration.isActivityMonitoringEnabled else {
            stop()
            return
        }

        if isMonitoring {
            if intervalChanged {
                schedulePollingTimer()
            }
            refreshActivityState()
        } else {
            start()
        }
    }

    /// Updates confirmed sleep/lock lifecycle flags and evaluates state transitions immediately.
    @discardableResult
    public func updateSystemLifecycleState(isLocked: Bool? = nil, isSleeping: Bool? = nil) -> ActivitySnapshot {
        if let isLocked {
            isSessionLocked = isLocked
        }
        if let isSleeping {
            isSystemSleeping = isSleeping
            if !isSleeping {
                isScreenAsleep = false
            }
        }
        return refreshActivityState()
    }

    /// Samples current inactivity duration and emits `.stateChanged` only on real transitions.
    @discardableResult
    public func refreshActivityState() -> ActivitySnapshot {
        guard isMonitoring, configuration.isActivityMonitoringEnabled else {
            return snapshot
        }

        let sleeping = isSystemSleeping || isScreenAsleep
        let rawInactivity = (sleeping || isSessionLocked) ? nil : inactivityProvider()
        let rawTypingAge = (sleeping || isSessionLocked) ? nil : typingAgeProvider()
        let nextState = ActivityClassifier.classify(
            inactivityDuration: rawInactivity,
            isLocked: isSessionLocked,
            isSleeping: sleeping,
            configuration: configuration
        )

        let previousState = snapshot.activityState
        let transitionTimestamp = nextState != previousState
            ? nowProvider()
            : snapshot.lastStateTransitionTimestamp

        snapshot = ActivitySnapshot(
            activityState: nextState,
            inactivityDuration: rawInactivity,
            typingInactivityDuration: rawTypingAge,
            lastStateTransitionTimestamp: transitionTimestamp,
            isActivityAvailable: nextState != .unknown
        )
        onSnapshotUpdated?(snapshot)

        if nextState != previousState {
            onActivityEvent?(.stateChanged(from: previousState, to: nextState))
        }
        return snapshot
    }

    private func registerWorkspaceObserversIfNeeded() {
        guard observers.isEmpty else { return }

        let entries: [(Notification.Name, @MainActor (EchoActivityMonitor) -> Void)] = [
            (NSWorkspace.willSleepNotification, { monitor in
                monitor.isSystemSleeping = true
                _ = monitor.refreshActivityState()
            }),
            (NSWorkspace.didWakeNotification, { monitor in
                monitor.isSystemSleeping = false
                monitor.isScreenAsleep = false
                _ = monitor.refreshActivityState()
            }),
            (NSWorkspace.screensDidSleepNotification, { monitor in
                monitor.isScreenAsleep = true
                _ = monitor.refreshActivityState()
            }),
            (NSWorkspace.screensDidWakeNotification, { monitor in
                monitor.isScreenAsleep = false
                _ = monitor.refreshActivityState()
            }),
            (NSWorkspace.sessionDidResignActiveNotification, { monitor in
                monitor.isSessionLocked = true
                _ = monitor.refreshActivityState()
            }),
            (NSWorkspace.sessionDidBecomeActiveNotification, { monitor in
                monitor.isSessionLocked = false
                _ = monitor.refreshActivityState()
            }),
        ]

        for (name, handler) in entries {
            let observer = workspaceNotificationCenter.addObserver(
                forName: name,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    handler(self)
                }
            }
            observers.append(observer)
        }
    }

    private func schedulePollingTimer() {
        pollingTimer?.invalidate()
        guard isMonitoring, configuration.isActivityMonitoringEnabled else {
            pollingTimer = nil
            return
        }

        let timer = Timer.scheduledTimer(
            withTimeInterval: configuration.monitoringInterval,
            repeats: true
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                _ = self?.refreshActivityState()
            }
        }
        timer.tolerance = configuration.monitoringInterval * 0.25
        pollingTimer = timer
    }

    private func removeObserversAndTimers() {
        pollingTimer?.invalidate()
        pollingTimer = nil
        for observer in observers {
            workspaceNotificationCenter.removeObserver(observer)
        }
        observers.removeAll()
    }

    /// Queries coarse session inactivity without recording input events or requiring Accessibility permissions.
    public nonisolated static func systemInactivitySeconds() -> TimeInterval? {
        let anyEventType = CGEventType(rawValue: ~0) ?? .null
        let elapsed = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyEventType)
        guard elapsed.isFinite, elapsed >= 0 else {
            return nil
        }
        return elapsed
    }

    /// Queries scalar seconds since the most recent keyboard key-down event without inspecting keys or text.
    public nonisolated static func systemTypingInactivitySeconds() -> TimeInterval? {
        let elapsed = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown)
        guard elapsed.isFinite, elapsed >= 0 else {
            return nil
        }
        return elapsed
    }
}
