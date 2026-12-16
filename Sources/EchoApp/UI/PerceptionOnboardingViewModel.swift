import AppKit
import EchoPlatform
import EchoPresence
import Foundation
import Observation

/// Coordinates per-tier Perception opt-in switches, macOS TCC status/requests, and sensitive-app denylist configuration (`PHASE-M M1`).
@MainActor
@Observable
public final class PerceptionOnboardingViewModel {
    public private(set) var settings: EchoSettings
    public private(set) var tierStatuses: [PerceptionTier: PerceptionPermissionStatus] = [:]
    public private(set) var auditEntries: [PerceptionAuditEntry] = []
    public var customDenylistDraft: String = ""
    public var statusBanner: MemoryOperationBanner?

    public let builtInDenylistCount: Int
    private let settingsStore: SettingsStore
    private let perceptionGate: PerceptionGate
    private let auditLog: PerceptionPrivacyAuditLog?
    private let openURLHandler: (URL) -> Bool

    public init(
        settingsStore: SettingsStore,
        perceptionGate: PerceptionGate,
        auditLog: PerceptionPrivacyAuditLog? = nil,
        openURLHandler: @escaping (URL) -> Bool = { NSWorkspace.shared.open($0) }
    ) {
        self.settingsStore = settingsStore
        self.perceptionGate = perceptionGate
        self.auditLog = auditLog
        self.settings = settingsStore.settings
        self.builtInDenylistCount = perceptionGate.builtInDenylistCount
        self.openURLHandler = openURLHandler
        refresh()
    }

    public func refresh() {
        settings = settingsStore.settings
        var updated: [PerceptionTier: PerceptionPermissionStatus] = [:]
        for tier in PerceptionTier.allCases {
            updated[tier] = perceptionGate.permissionStatus(for: tier)
        }
        tierStatuses = updated
        auditEntries = auditLog?.recentEntries(limit: 50) ?? []
    }

    public var isMultimodalConsentEnabled: Bool {
        settings.isPerceptionMultimodalConsentEnabled
    }

    public func setMultimodalConsentEnabled(_ enabled: Bool) {
        settingsStore.update { draft in
            draft.isPerceptionMultimodalConsentEnabled = enabled
        }
        settings = settingsStore.settings
        statusBanner = MemoryOperationBanner(
            message: enabled
                ? "Multimodal Tier 2 image queries enabled (still requires per-request confirmation)."
                : "Multimodal Tier 2 image queries disabled."
        )
        refresh()
    }

    public func clearAuditLog() {
        auditLog?.clear()
        refresh()
        statusBanner = MemoryOperationBanner(message: "Cleared local perception privacy audit log.")
    }

    public func isEnabled(for tier: PerceptionTier) -> Bool {
        switch tier {
        case .tier0AppMetadata:
            return settings.isPerceptionTier0Enabled
        case .tier1AccessibilityText:
            return settings.isPerceptionTier1Enabled
        case .tier2ScreenCapture:
            return settings.isPerceptionTier2Enabled
        }
    }

    public func setTierEnabled(_ enabled: Bool, for tier: PerceptionTier) {
        settingsStore.update { draft in
            switch tier {
            case .tier0AppMetadata:
                draft.isPerceptionTier0Enabled = enabled
            case .tier1AccessibilityText:
                draft.isPerceptionTier1Enabled = enabled
            case .tier2ScreenCapture:
                draft.isPerceptionTier2Enabled = enabled
            }
        }
        settings = settingsStore.settings
        perceptionGate.updatePolicy(
            PerceptionTierPolicy(
                isTier0Enabled: settings.isPerceptionTier0Enabled,
                isTier1AccessibilityEnabled: settings.isPerceptionTier1Enabled,
                isTier2ScreenCaptureEnabled: settings.isPerceptionTier2Enabled
            )
        )
        refresh()
    }

    public func permissionStatus(for tier: PerceptionTier) -> PerceptionPermissionStatus {
        tierStatuses[tier] ?? perceptionGate.permissionStatus(for: tier)
    }

    @discardableResult
    public func requestAccess(for tier: PerceptionTier) -> PerceptionPermissionStatus {
        let status = perceptionGate.requestPermissionIfUserTriggered(for: tier)
        refresh()
        if status == .granted {
            statusBanner = MemoryOperationBanner(message: "\(tier.title): system access granted.")
        } else {
            statusBanner = MemoryOperationBanner(
                message: "Open System Settings → Privacy & Security to grant permission for \(tier.title).",
                isError: true
            )
        }
        return status
    }

    @discardableResult
    public func openSystemSettings(for tier: PerceptionTier) -> Bool {
        guard let url = perceptionGate.systemSettingsURL(for: tier) else {
            return false
        }
        return openURLHandler(url)
    }

    @discardableResult
    public func addCustomDenylistBundleID() -> Bool {
        let normalized = customDenylistDraft.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalized.isEmpty else {
            statusBanner = MemoryOperationBanner(
                message: "Enter a bundle identifier such as com.example.bankapp.",
                isError: true
            )
            return false
        }
        settingsStore.update { draft in
            draft.perceptionCustomDenylistBundleIDs = PerceptionDenylist.normalizeBundleIDs(
                draft.perceptionCustomDenylistBundleIDs + [normalized]
            )
        }
        settings = settingsStore.settings
        perceptionGate.updateCustomDenylist(settings.perceptionCustomDenylistBundleIDs)
        customDenylistDraft = ""
        statusBanner = MemoryOperationBanner(message: "Added '\(normalized)' to sensitive-app denylist.")
        return true
    }

    public func removeCustomDenylistBundleID(_ bundleID: String) {
        let target = bundleID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        settingsStore.update { draft in
            draft.perceptionCustomDenylistBundleIDs.removeAll { $0 == target }
        }
        settings = settingsStore.settings
        perceptionGate.updateCustomDenylist(settings.perceptionCustomDenylistBundleIDs)
        statusBanner = MemoryOperationBanner(message: "Removed '\(target)' from custom denylist.")
    }
}
