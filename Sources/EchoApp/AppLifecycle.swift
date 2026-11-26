import Foundation

/// Discrete phases of the ECHO desktop application lifecycle.
public enum AppLifecyclePhase: String, Sendable, Equatable {
    case notStarted
    case initializing
    case launched
    case active
    case inactive
    case terminating
    case terminated
}

/// Lifecycle events recorded during application execution.
public enum AppLifecycleEvent: String, Sendable, Equatable {
    case willFinishLaunching
    case didFinishLaunching
    case didBecomeActive
    case didResignActive
    case shouldTerminate
    case willTerminate
}

/// Tracks deterministic application lifecycle state transitions and event history.
@MainActor
public final class AppLifecycleTracker {
    public private(set) var phase: AppLifecyclePhase = .notStarted
    public private(set) var history: [AppLifecycleEvent] = []

    public init() {}

    public func record(_ event: AppLifecycleEvent) {
        history.append(event)
        switch event {
        case .willFinishLaunching:
            phase = .initializing
        case .didFinishLaunching:
            phase = .launched
        case .didBecomeActive:
            phase = .active
        case .didResignActive:
            if phase != .terminating && phase != .terminated {
                phase = .inactive
            }
        case .shouldTerminate:
            phase = .terminating
        case .willTerminate:
            phase = .terminated
        }
    }
}
