import ApplicationServices
import CoreGraphics
import Foundation

/// Graduated desktop Perception tiers (`PHASE-M M1`). All tiers start disabled (`false`) by default.
public enum PerceptionTier: String, CaseIterable, Codable, Identifiable, Sendable {
    case tier0AppMetadata = "tier0"
    case tier1AccessibilityText = "tier1"
    case tier2ScreenCapture = "tier2"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .tier0AppMetadata:
            return "Tier 0 · Active App Category"
        case .tier1AccessibilityText:
            return "Tier 1 · On-Demand Accessibility Reading"
        case .tier2ScreenCapture:
            return "Tier 2 · Single-Shot Screen OCR"
        }
    }

    public var allowedAccessSummary: String {
        switch self {
        case .tier0AppMetadata:
            return "Reads only the frontmost app name, bundle ID, and coarse category (`development`, `browser`, etc.) via `NSWorkspace`."
        case .tier1AccessibilityText:
            return "Reads the focused window title and currently selected text (character-capped & secret-redacted) only when you explicitly ask."
        case .tier2ScreenCapture:
            return "Captures a single still frame on explicit request, runs on-device Apple Vision OCR in volatile RAM, and immediately releases image buffers."
        }
    }

    public var blockedAccessSummary: String {
        switch self {
        case .tier0AppMetadata:
            return "Never reads window titles, URLs, keystrokes, typed text, or screen pixels."
        case .tier1AccessibilityText:
            return "Never polls in background loops, logs keystrokes, or inspects password managers, Keychain, banking, or Private/Incognito windows."
        case .tier2ScreenCapture:
            return "Never records continuous video, writes temporary screenshots to disk, or captures denylisted apps or private browser windows."
        }
    }

    public var requiresSystemTCCPermission: Bool {
        switch self {
        case .tier0AppMetadata:
            return false
        case .tier1AccessibilityText, .tier2ScreenCapture:
            return true
        }
    }
}

/// System TCC authorization status for a `PerceptionTier` (`PHASE-M M1`).
public enum PerceptionPermissionStatus: String, Equatable, Sendable {
    case granted
    case denied
    case notDetermined
}

/// Abstracts macOS Accessibility and Screen Recording TCC checks so tests never trigger OS prompts (`M1`).
public protocol PerceptionTCCProviding: AnyObject, Sendable {
    func status(for tier: PerceptionTier) -> PerceptionPermissionStatus
    @discardableResult
    func requestAccess(for tier: PerceptionTier) -> PerceptionPermissionStatus
    func systemSettingsURL(for tier: PerceptionTier) -> URL?
}

/// Native macOS Accessibility (`AXIsProcessTrusted`) and Screen Recording (`CGPreflightScreenCaptureAccess`) inspector (`M1`).
public final class SystemPerceptionTCCProvider: PerceptionTCCProviding, @unchecked Sendable {
    public static let accessibilitySettingsURL = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
    )
    public static let screenCaptureSettingsURL = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
    )

    public init() {}

    public func status(for tier: PerceptionTier) -> PerceptionPermissionStatus {
        switch tier {
        case .tier0AppMetadata:
            return .granted
        case .tier1AccessibilityText:
            return AXIsProcessTrusted() ? .granted : .denied
        case .tier2ScreenCapture:
            return CGPreflightScreenCaptureAccess() ? .granted : .denied
        }
    }

    @discardableResult
    public func requestAccess(for tier: PerceptionTier) -> PerceptionPermissionStatus {
        switch tier {
        case .tier0AppMetadata:
            return .granted
        case .tier1AccessibilityText:
            let options = ["AXTrustedCheckOptionPrompt" as CFString: true] as CFDictionary
            return AXIsProcessTrustedWithOptions(options) ? .granted : .denied
        case .tier2ScreenCapture:
            return CGRequestScreenCaptureAccess() ? .granted : .denied
        }
    }

    public func systemSettingsURL(for tier: PerceptionTier) -> URL? {
        switch tier {
        case .tier0AppMetadata:
            return nil
        case .tier1AccessibilityText:
            return Self.accessibilitySettingsURL
        case .tier2ScreenCapture:
            return Self.screenCaptureSettingsURL
        }
    }
}

/// Deterministic test double for Perception TCC checks (`M1`), verifying zero silent prompt loops.
public final class InMemoryPerceptionTCCProvider: PerceptionTCCProviding, @unchecked Sendable {
    private let lock = NSLock()
    private var statuses: [PerceptionTier: PerceptionPermissionStatus]
    private var grantOnPromptTiers: Set<PerceptionTier>
    public private(set) var requestCounts: [PerceptionTier: Int] = [:]

    public init(
        accessibilityStatus: PerceptionPermissionStatus = .denied,
        screenCaptureStatus: PerceptionPermissionStatus = .denied,
        grantOnPromptTiers: Set<PerceptionTier> = []
    ) {
        self.statuses = [
            .tier0AppMetadata: .granted,
            .tier1AccessibilityText: accessibilityStatus,
            .tier2ScreenCapture: screenCaptureStatus
        ]
        self.grantOnPromptTiers = grantOnPromptTiers
    }

    public func setStatus(_ status: PerceptionPermissionStatus, for tier: PerceptionTier) {
        lock.lock()
        defer { lock.unlock() }
        statuses[tier] = (tier == .tier0AppMetadata) ? .granted : status
    }

    public func setGrantOnPrompt(_ grant: Bool, for tier: PerceptionTier) {
        lock.lock()
        defer { lock.unlock() }
        if grant {
            grantOnPromptTiers.insert(tier)
        } else {
            grantOnPromptTiers.remove(tier)
        }
    }

    public func status(for tier: PerceptionTier) -> PerceptionPermissionStatus {
        lock.lock()
        defer { lock.unlock() }
        return statuses[tier] ?? .denied
    }

    @discardableResult
    public func requestAccess(for tier: PerceptionTier) -> PerceptionPermissionStatus {
        lock.lock()
        defer { lock.unlock() }
        guard tier != .tier0AppMetadata else { return .granted }
        requestCounts[tier, default: 0] += 1
        if grantOnPromptTiers.contains(tier) {
            statuses[tier] = .granted
        }
        return statuses[tier] ?? .denied
    }

    public func requestCount(for tier: PerceptionTier) -> Int {
        lock.lock()
        defer { lock.unlock() }
        return requestCounts[tier] ?? 0
    }

    public func systemSettingsURL(for tier: PerceptionTier) -> URL? {
        switch tier {
        case .tier0AppMetadata:
            return nil
        case .tier1AccessibilityText:
            return SystemPerceptionTCCProvider.accessibilitySettingsURL
        case .tier2ScreenCapture:
            return SystemPerceptionTCCProvider.screenCaptureSettingsURL
        }
    }
}

/// Per-tier opt-in switches (`PHASE-M M1`): strictly **off (`false`) by default**.
public struct PerceptionTierPolicy: Codable, Equatable, Sendable {
    public var isTier0Enabled: Bool
    public var isTier1AccessibilityEnabled: Bool
    public var isTier2ScreenCaptureEnabled: Bool

    public static let allDisabled = PerceptionTierPolicy()

    public init(
        isTier0Enabled: Bool = false,
        isTier1AccessibilityEnabled: Bool = false,
        isTier2ScreenCaptureEnabled: Bool = false
    ) {
        self.isTier0Enabled = isTier0Enabled
        self.isTier1AccessibilityEnabled = isTier1AccessibilityEnabled
        self.isTier2ScreenCaptureEnabled = isTier2ScreenCaptureEnabled
    }

    public func isEnabled(for tier: PerceptionTier) -> Bool {
        switch tier {
        case .tier0AppMetadata:
            return isTier0Enabled
        case .tier1AccessibilityText:
            return isTier1AccessibilityEnabled
        case .tier2ScreenCapture:
            return isTier2ScreenCaptureEnabled
        }
    }
}

/// Hard-coded sensitive-application and private-browsing denylist (`PHASE-M M1`, 0% leakage guarantee).
public struct PerceptionDenylist: Equatable, Sendable {
    public static let builtInExactBundleIDs: Set<String> = [
        // Apple Keychain & Passwords
        "com.apple.keychainaccess",
        "com.apple.passwords",
        "com.apple.systempreferences",
        "com.apple.securityagent",
        "com.apple.localauthentication.uiagent",
        // Password Managers
        "com.agilebits.onepassword7",
        "com.1password.1password",
        "com.bitwarden.desktop",
        "com.lastpass.lastpass",
        "org.keepassxc.keepassxc",
        "com.dashlane.dashlane",
        "com.enpass.enpass",
        "com.roboform.roboform",
        "com.nordpass.nordpass",
        "com.proton.pass",
        // Financial & Banking Apps / Wallets
        "com.intuit.quicken",
        "com.coinbase.coinbase",
        "com.ledger.live",
        // Privacy / Tor Browsers & Auth Prompts
        "org.torproject.torbrowser",
        "org.mozilla.torbrowser"
    ]

    public static let builtInBundlePrefixes: [String] = [
        "com.agilebits.onepassword",
        "com.1password.",
        "com.bitwarden.",
        "com.dashlane.",
        "com.lastpass.",
        "com.keepersecurity.",
        "com.apple.keychainaccess",
        "com.apple.passwords"
    ]

    public static let privateWindowMarkers: [String] = [
        "private browsing",
        "inprivate",
        "incognito",
        "private window"
    ]

    public private(set) var customBundleIDs: Set<String>

    public init(customBundleIDs: [String] = []) {
        self.customBundleIDs = Set(Self.normalizeBundleIDs(customBundleIDs))
    }

    public static func normalizeBundleIDs(_ rawIDs: [String]) -> [String] {
        var seen: Set<String> = []
        var result: [String] = []
        for raw in rawIDs {
            let normalized = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !normalized.isEmpty, seen.insert(normalized).inserted else { continue }
            result.append(normalized)
        }
        return result
    }

    public mutating func setCustomBundleIDs(_ rawIDs: [String]) {
        customBundleIDs = Set(Self.normalizeBundleIDs(rawIDs))
    }

    /// Evaluates whether the target bundle identifier or window title matches any sensitive/private rule.
    public func blockReason(bundleIdentifier: String?, windowTitleHint: String? = nil) -> PerceptionGateBlockReason? {
        if let rawTitle = windowTitleHint?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawTitle.isEmpty {
            let loweredTitle = rawTitle.lowercased()
            for marker in Self.privateWindowMarkers where loweredTitle.contains(marker) {
                return .privateWindowDetected(indicator: marker)
            }
        }

        guard let rawBundle = bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawBundle.isEmpty else {
            return nil
        }

        let normalized = rawBundle.lowercased()
        if Self.builtInExactBundleIDs.contains(normalized) || customBundleIDs.contains(normalized) {
            return .denylistedApplication(bundleIdentifier: normalized)
        }
        for prefix in Self.builtInBundlePrefixes where normalized.hasPrefix(prefix) {
            return .denylistedApplication(bundleIdentifier: normalized)
        }
        return nil
    }
}

/// Specific reason `PerceptionGate` denied access without reading any desktop content (`M1`).
public enum PerceptionGateBlockReason: Equatable, Sendable {
    case denylistedApplication(bundleIdentifier: String)
    case privateWindowDetected(indicator: String)
    case tierDisabled(PerceptionTier)
    case multimodalConsentRequired
    case permissionDenied(tier: PerceptionTier, guidance: String, settingsURL: URL?)
}

/// Authorization outcome returned by `PerceptionGate` before any Tier 0–2 perception adapter executes (`M1`).
public struct PerceptionGateDecision: Equatable, Sendable {
    public let isAllowed: Bool
    public let tier: PerceptionTier
    public let blockReason: PerceptionGateBlockReason?
    public let userGuidance: String?
    public let settingsURL: URL?

    public init(
        isAllowed: Bool,
        tier: PerceptionTier,
        blockReason: PerceptionGateBlockReason? = nil,
        userGuidance: String? = nil,
        settingsURL: URL? = nil
    ) {
        self.isAllowed = isAllowed
        self.tier = tier
        self.blockReason = blockReason
        self.userGuidance = userGuidance
        self.settingsURL = settingsURL
    }
}

/// Privacy-first authorization gate guarding all Perception tiers, TCC permissions, and sensitive-app exclusions (`M1`).
public final class PerceptionGate: @unchecked Sendable {
    private let lock = NSLock()
    private let tccProvider: any PerceptionTCCProviding
    private var _policy: PerceptionTierPolicy
    private var _denylist: PerceptionDenylist
    private var requestedExplicitlyTiers: Set<PerceptionTier> = []

    public init(
        policy: PerceptionTierPolicy = .allDisabled,
        denylist: PerceptionDenylist = PerceptionDenylist(),
        tccProvider: any PerceptionTCCProviding = SystemPerceptionTCCProvider()
    ) {
        self._policy = policy
        self._denylist = denylist
        self.tccProvider = tccProvider
    }

    public var policy: PerceptionTierPolicy {
        lock.lock()
        defer { lock.unlock() }
        return _policy
    }

    public var customDenylistBundleIDs: [String] {
        lock.lock()
        defer { lock.unlock() }
        return _denylist.customBundleIDs.sorted()
    }

    public var builtInDenylistCount: Int {
        PerceptionDenylist.builtInExactBundleIDs.count
    }

    public func updatePolicy(_ newPolicy: PerceptionTierPolicy) {
        lock.lock()
        _policy = newPolicy
        lock.unlock()
    }

    public func updateCustomDenylist(_ bundleIDs: [String]) {
        lock.lock()
        _denylist.setCustomBundleIDs(bundleIDs)
        lock.unlock()
    }

    public func permissionStatus(for tier: PerceptionTier) -> PerceptionPermissionStatus {
        tccProvider.status(for: tier)
    }

    public func systemSettingsURL(for tier: PerceptionTier) -> URL? {
        tccProvider.systemSettingsURL(for: tier)
    }

    /// Evaluates access strictly read-only (`status(for:)`, never prompts OS dialogs automatically).
    public func evaluate(
        tier: PerceptionTier,
        bundleIdentifier: String?,
        windowTitleHint: String? = nil
    ) -> PerceptionGateDecision {
        lock.lock()
        let activePolicy = _policy
        let activeDenylist = _denylist
        lock.unlock()

        // 1. Sensitive apps & private browsing windows are ALWAYS blocked regardless of toggles or TCC.
        if let denylistReason = activeDenylist.blockReason(
            bundleIdentifier: bundleIdentifier,
            windowTitleHint: windowTitleHint
        ) {
            let message: String
            switch denylistReason {
            case .denylistedApplication(let bundleID):
                message = "Blocked for privacy: '\(bundleID)' is on ECHO's sensitive-app denylist."
            case .privateWindowDetected(let indicator):
                message = "Blocked for privacy: private browsing window ('\(indicator)') is never read."
            case .tierDisabled, .multimodalConsentRequired, .permissionDenied:
                message = "Blocked by privacy gate."
            }
            return PerceptionGateDecision(
                isAllowed: false,
                tier: tier,
                blockReason: denylistReason,
                userGuidance: message,
                settingsURL: nil
            )
        }

        // 2. Per-tier explicit user opt-in toggle (off by default).
        guard activePolicy.isEnabled(for: tier) else {
            return PerceptionGateDecision(
                isAllowed: false,
                tier: tier,
                blockReason: .tierDisabled(tier),
                userGuidance: "\(tier.title) is disabled. Enable it in ECHO's Perception & Privacy window to use it.",
                settingsURL: nil
            )
        }

        // 3. System TCC status check without triggering silent prompt loops.
        let tccStatus = tccProvider.status(for: tier)
        guard tccStatus == .granted else {
            let url = tccProvider.systemSettingsURL(for: tier)
            let requirementName = (tier == .tier1AccessibilityText) ? "Accessibility" : "Screen Recording"
            let guidance = "macOS \(requirementName) permission is required for \(tier.title). Authorize access in System Settings."
            return PerceptionGateDecision(
                isAllowed: false,
                tier: tier,
                blockReason: .permissionDenied(tier: tier, guidance: guidance, settingsURL: url),
                userGuidance: guidance,
                settingsURL: url
            )
        }

        return PerceptionGateDecision(isAllowed: true, tier: tier)
    }

    /// Triggers a single user-initiated TCC prompt (guarded against repeated automated prompt loops).
    @discardableResult
    public func requestPermissionIfUserTriggered(for tier: PerceptionTier) -> PerceptionPermissionStatus {
        let current = tccProvider.status(for: tier)
        if current == .granted {
            return .granted
        }

        lock.lock()
        let alreadyPrompted = requestedExplicitlyTiers.contains(tier)
        if !alreadyPrompted {
            requestedExplicitlyTiers.insert(tier)
        }
        lock.unlock()

        if alreadyPrompted {
            return tccProvider.status(for: tier)
        }
        return tccProvider.requestAccess(for: tier)
    }
}
