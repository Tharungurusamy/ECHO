import Foundation
import ServiceManagement

/// Manages macOS Launch at Login registration cleanly inside `EchoPlatform` (`V2.3`).
public protocol LaunchAtLoginManaging: AnyObject, Sendable {
    var isEnabled: Bool { get }
    var statusDescription: String { get }
    func setEnabled(_ enabled: Bool) throws
}

public enum LaunchAtLoginError: LocalizedError, Equatable, Sendable {
    case requiresAppBundle
    case serviceError(String)

    public var errorDescription: String? {
        switch self {
        case .requiresAppBundle:
            return "Launch at Login requires running ECHO from Echo.app."
        case .serviceError(let detail):
            return detail
        }
    }
}

/// Real `SMAppService.mainApp` Login Item adapter guarded when running outside a `.app` bundle.
public final class SMAppServiceLaunchAtLoginManager: LaunchAtLoginManaging, @unchecked Sendable {
    private let isBundledAppProvider: @Sendable () -> Bool

    public init(
        isBundledAppProvider: @escaping @Sendable () -> Bool = {
            Bundle.main.bundleURL.pathExtension.lowercased() == "app"
        }
    ) {
        self.isBundledAppProvider = isBundledAppProvider
    }

    public var isEnabled: Bool {
        guard isBundledAppProvider() else { return false }
        return SMAppService.mainApp.status == .enabled
    }

    public var statusDescription: String {
        guard isBundledAppProvider() else {
            return "Requires Echo.app bundle"
        }
        switch SMAppService.mainApp.status {
        case .enabled:
            return "Enabled in System Settings"
        case .requiresApproval:
            return "Requires approval in System Settings -> Login Items"
        case .notRegistered:
            return "Off"
        case .notFound:
            return "Unavailable"
        @unknown default:
            return "Unknown"
        }
    }

    public func setEnabled(_ enabled: Bool) throws {
        guard isBundledAppProvider() else {
            throw LaunchAtLoginError.requiresAppBundle
        }
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            throw LaunchAtLoginError.serviceError(error.localizedDescription)
        }
    }
}

/// Deterministic in-memory Login Item test double preserving zero host side effects.
public final class InMemoryLaunchAtLoginManager: LaunchAtLoginManaging, @unchecked Sendable {
    private let lock = NSLock()
    private var enabledState: Bool

    public init(isEnabled: Bool = false) {
        self.enabledState = isEnabled
    }

    public var isEnabled: Bool {
        lock.lock()
        let value = enabledState
        lock.unlock()
        return value
    }

    public var statusDescription: String {
        isEnabled ? "Enabled (In-Memory)" : "Off"
    }

    public func setEnabled(_ enabled: Bool) throws {
        lock.lock()
        enabledState = enabled
        lock.unlock()
    }
}
