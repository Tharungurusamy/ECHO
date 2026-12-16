import AppKit
import CoreGraphics
import Foundation

/// Minimal passive foreground application snapshot used cleanly across live NSWorkspace and unit tests.
public struct ForegroundApplicationSnapshot: Sendable, Equatable {
    public let applicationName: String?
    public let bundleIdentifier: String?
    public let isFullscreen: Bool
    public let isAvailable: Bool

    public static let unavailable = ForegroundApplicationSnapshot(
        applicationName: nil,
        bundleIdentifier: nil,
        isFullscreen: false,
        isAvailable: false
    )

    public init(
        applicationName: String?,
        bundleIdentifier: String?,
        isFullscreen: Bool = false,
        isAvailable: Bool = true
    ) {
        self.applicationName = applicationName
        self.bundleIdentifier = bundleIdentifier
        self.isFullscreen = isFullscreen
        self.isAvailable = isAvailable
    }
}

/// Passive, privacy-first observer of foreground application changes via native macOS APIs.
/// Reads only application name, bundle identifier, and coarse display-bounds fullscreen geometry.
@MainActor
public final class EchoContextMonitor {
    public let configuration: ContextConfiguration
    public let classifier: DesktopContextClassifier

    public private(set) var isMonitoring: Bool = false
    public private(set) var currentContext: DesktopContext = .unavailable
    public var onContextEvent: ((ContextEvent) -> Void)?

    private let snapshotProvider: @MainActor () -> ForegroundApplicationSnapshot
    private let workspaceNotificationCenter: NotificationCenter
    private var observers: [NSObjectProtocol] = []
    private var pollingTimer: Timer?

    public init(
        configuration: ContextConfiguration = ContextConfiguration(),
        classifier: DesktopContextClassifier? = nil,
        snapshotProvider: (@MainActor () -> ForegroundApplicationSnapshot)? = nil,
        workspaceNotificationCenter: NotificationCenter = NSWorkspace.shared.notificationCenter
    ) {
        self.configuration = configuration
        self.classifier = classifier ?? DesktopContextClassifier(configuration: configuration)
        self.workspaceNotificationCenter = workspaceNotificationCenter
        if let snapshotProvider {
            self.snapshotProvider = snapshotProvider
        } else {
            let detectFullscreen = configuration.detectFullscreenState
            self.snapshotProvider = {
                Self.captureLiveForegroundSnapshot(detectFullscreen: detectFullscreen)
            }
        }
    }

    isolated deinit {
        removeObserversAndTimers()
    }

    /// Starts passive desktop context observation (event-driven by default).
    public func start() {
        guard configuration.isMonitoringEnabled else {
            stop()
            return
        }
        guard !isMonitoring else {
            refreshContext()
            return
        }

        isMonitoring = true
        registerWorkspaceObserversIfNeeded()
        if !configuration.usesEventDrivenMonitoring {
            startFallbackTimer()
        }
        onContextEvent?(.contextMonitoringStarted)
        refreshContext()
    }

    /// Stops context monitoring while preserving configuration.
    public func stop() {
        let wasMonitoring = isMonitoring
        removeObserversAndTimers()
        isMonitoring = false
        currentContext = .unavailable
        if wasMonitoring {
            onContextEvent?(.contextMonitoringStopped)
        }
    }

    /// Tears down all observers and resets transient context state before termination.
    public func shutdown() {
        stop()
        currentContext = .unavailable
    }

    /// Pulls the current foreground application snapshot and emits events only when meaningful changes occur.
    @discardableResult
    public func refreshContext() -> DesktopContext {
        guard isMonitoring else {
            return currentContext
        }

        let snapshot = snapshotProvider()
        let nextContext = classifier.makeContext(
            applicationName: snapshot.applicationName,
            bundleIdentifier: snapshot.bundleIdentifier,
            isFullscreen: snapshot.isFullscreen,
            isContextAvailable: snapshot.isAvailable
        )

        guard nextContext != currentContext else {
            return currentContext
        }

        let previous = currentContext
        currentContext = nextContext

        if previous.foregroundBundleIdentifier != nextContext.foregroundBundleIdentifier
            || previous.foregroundApplicationName != nextContext.foregroundApplicationName {
            onContextEvent?(.foregroundApplicationChanged(previous: previous, current: nextContext))
        }
        onContextEvent?(.contextUpdated(nextContext))
        return nextContext
    }

    private func registerWorkspaceObserversIfNeeded() {
        guard observers.isEmpty else { return }

        let notificationNames: [Notification.Name] = [
            NSWorkspace.didActivateApplicationNotification,
            NSWorkspace.didHideApplicationNotification,
            NSWorkspace.didUnhideApplicationNotification,
        ]

        for name in notificationNames {
            let observer = workspaceNotificationCenter.addObserver(
                forName: name,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.refreshContext()
                }
            }
            observers.append(observer)
        }
    }

    private func startFallbackTimer() {
        pollingTimer?.invalidate()
        let timer = Timer.scheduledTimer(
            withTimeInterval: configuration.monitoringInterval,
            repeats: true
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshContext()
            }
        }
        timer.tolerance = configuration.monitoringInterval * 0.25
        pollingTimer = timer
    }

    private func removeObserversAndTimers() {
        for observer in observers {
            workspaceNotificationCenter.removeObserver(observer)
        }
        observers.removeAll()
        pollingTimer?.invalidate()
        pollingTimer = nil
    }

    /// Reads strictly foreground app name, bundle identifier, and coarse display-bounds fullscreen geometry
    /// without inspecting window titles/contents, browser tabs/URLs, or Accessibility (`AXUIElement`) hierarchies.
    private static func captureLiveForegroundSnapshot(detectFullscreen: Bool) -> ForegroundApplicationSnapshot {
        guard let frontmost = NSWorkspace.shared.frontmostApplication else {
            return .unavailable
        }

        let fullscreen = detectFullscreen
            ? isApplicationCoveringDisplayFrame(pid: frontmost.processIdentifier)
            : false

        return ForegroundApplicationSnapshot(
            applicationName: frontmost.localizedName,
            bundleIdentifier: frontmost.bundleIdentifier,
            isFullscreen: fullscreen,
            isAvailable: true
        )
    }

    private static func isApplicationCoveringDisplayFrame(pid: pid_t) -> Bool {
        guard let windowList = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else {
            return false
        }

        let screens = NSScreen.screens
        guard !screens.isEmpty else { return false }

        for entry in windowList {
            guard let ownerPID = entry[kCGWindowOwnerPID as String] as? pid_t,
                  ownerPID == pid,
                  let layer = entry[kCGWindowLayer as String] as? Int,
                  layer == 0,
                  let boundsDict = entry[kCGWindowBounds as String] as? NSDictionary,
                  let windowBounds = CGRect(dictionaryRepresentation: boundsDict) else {
                continue
            }

            for screen in screens {
                let tolerance: CGFloat = 2.0
                let matchesSize = abs(windowBounds.width - screen.frame.width) <= tolerance
                    && abs(windowBounds.height - screen.frame.height) <= tolerance
                let hasSystemChromeInsets = screen.visibleFrame != screen.frame
                if matchesSize && hasSystemChromeInsets {
                    return true
                }
            }
        }
        return false
    }
}
