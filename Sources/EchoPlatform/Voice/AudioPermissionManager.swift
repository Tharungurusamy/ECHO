import AVFoundation
import Foundation

/// Normalized macOS microphone TCC authorization state (`PHASE-L L1`).
public enum MicrophonePermissionStatus: String, Equatable, Codable, Sendable {
    case notDetermined
    case authorized
    case denied
    case restricted
}

/// Result returned when inspecting or requesting microphone access, including safe System Settings recovery (`L1`).
public struct MicrophonePermissionOutcome: Equatable, Sendable {
    public static let microphoneSettingsURL = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"
    )!

    public let status: MicrophonePermissionStatus
    public let isGranted: Bool
    public let recoveryMessage: String?
    public let systemSettingsURL: URL?

    public init(
        status: MicrophonePermissionStatus,
        isGranted: Bool,
        recoveryMessage: String? = nil,
        systemSettingsURL: URL? = nil
    ) {
        self.status = status
        self.isGranted = isGranted
        self.recoveryMessage = recoveryMessage
        self.systemSettingsURL = systemSettingsURL
    }
}

/// Testable OS abstraction over `AVCaptureDevice` microphone authorization (`EchoPlatform`).
public protocol MicrophonePermissionProviding: Sendable {
    func currentStatus() -> MicrophonePermissionStatus
    func requestAccess() async -> Bool
}

/// Live macOS microphone TCC adapter using `AVFoundation`.
public struct SystemMicrophonePermissionProvider: MicrophonePermissionProviding {
    public init() {}

    public func currentStatus() -> MicrophonePermissionStatus {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .notDetermined:
            return .notDetermined
        case .authorized:
            return .authorized
        case .denied:
            return .denied
        case .restricted:
            return .restricted
        @unknown default:
            return .denied
        }
    }

    public func requestAccess() async -> Bool {
        await AVCaptureDevice.requestAccess(for: .audio)
    }
}

/// Deterministic in-memory fake for testing grant, deny, and restricted permission flows without OS TCC dialogs.
public final class InMemoryMicrophonePermissionProvider: MicrophonePermissionProviding, @unchecked Sendable {
    private let lock = NSLock()
    private var status: MicrophonePermissionStatus
    private var grantOnPrompt: Bool
    public private(set) var requestCount: Int = 0

    public init(status: MicrophonePermissionStatus = .notDetermined, grantOnPrompt: Bool = true) {
        self.status = status
        self.grantOnPrompt = grantOnPrompt
    }

    public func setStatus(_ newStatus: MicrophonePermissionStatus, grantOnPrompt: Bool? = nil) {
        lock.lock()
        defer { lock.unlock() }
        status = newStatus
        if let grantOnPrompt {
            self.grantOnPrompt = grantOnPrompt
        }
    }

    public func currentStatus() -> MicrophonePermissionStatus {
        lock.lock()
        defer { lock.unlock() }
        return status
    }

    public func requestAccess() async -> Bool {
        evaluateRequestAccessSync()
    }

    private func evaluateRequestAccessSync() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        requestCount += 1
        switch status {
        case .authorized:
            return true
        case .notDetermined:
            status = grantOnPrompt ? .authorized : .denied
            return grantOnPrompt
        case .denied, .restricted:
            return false
        }
    }
}

/// Coordinates macOS microphone TCC permission requests and non-crashing recovery guidance (`PHASE-L L1`).
public final class AudioPermissionManager: @unchecked Sendable {
    private let provider: any MicrophonePermissionProviding

    public init(provider: any MicrophonePermissionProviding = SystemMicrophonePermissionProvider()) {
        self.provider = provider
    }

    public func currentOutcome() -> MicrophonePermissionOutcome {
        outcome(for: provider.currentStatus())
    }

    public func ensurePermission() async -> MicrophonePermissionOutcome {
        let initial = provider.currentStatus()
        switch initial {
        case .authorized:
            return outcome(for: .authorized)
        case .denied, .restricted:
            return outcome(for: initial)
        case .notDetermined:
            let granted = await provider.requestAccess()
            return outcome(for: granted ? .authorized : provider.currentStatus())
        }
    }

    private func outcome(for status: MicrophonePermissionStatus) -> MicrophonePermissionOutcome {
        switch status {
        case .authorized:
            return MicrophonePermissionOutcome(status: .authorized, isGranted: true)
        case .notDetermined:
            return MicrophonePermissionOutcome(
                status: .notDetermined,
                isGranted: false,
                recoveryMessage: "Microphone permission has not been granted yet.",
                systemSettingsURL: MicrophonePermissionOutcome.microphoneSettingsURL
            )
        case .denied:
            return MicrophonePermissionOutcome(
                status: .denied,
                isGranted: false,
                recoveryMessage: "Microphone access is denied. Enable ECHO under Privacy & Security > Microphone in System Settings.",
                systemSettingsURL: MicrophonePermissionOutcome.microphoneSettingsURL
            )
        case .restricted:
            return MicrophonePermissionOutcome(
                status: .restricted,
                isGranted: false,
                recoveryMessage: "Microphone access is restricted on this Mac. Check Screen Time or MDM Privacy Settings.",
                systemSettingsURL: MicrophonePermissionOutcome.microphoneSettingsURL
            )
        }
    }
}
