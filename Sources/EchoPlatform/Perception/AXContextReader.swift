import ApplicationServices
import Foundation

/// Bounded character limits & timeout parameters for on-trigger Tier 1 Accessibility reading (`PHASE-M M2`).
public struct AXContextConfiguration: Equatable, Sendable {
    public let maxWindowTitleCharacters: Int
    public let maxSelectedTextCharacters: Int
    public let readTimeoutSeconds: TimeInterval

    public init(
        maxWindowTitleCharacters: Int = 160,
        maxSelectedTextCharacters: Int = 2_000,
        readTimeoutSeconds: TimeInterval = 0.35
    ) {
        self.maxWindowTitleCharacters = min(max(maxWindowTitleCharacters, 40), 300)
        self.maxSelectedTextCharacters = min(max(maxSelectedTextCharacters, 200), 8_000)
        let safeTimeout = readTimeoutSeconds.isFinite ? readTimeoutSeconds : 0.35
        self.readTimeoutSeconds = min(max(safeTimeout, 0.05), 2.0)
    }
}

/// Failures surfaced by `AXElementQuerying` adapters without crashing callers (`M2`).
public enum AXContextReadError: Error, Equatable, Sendable {
    case permissionDenied
    case noFocusedWindow
    case attributeUnsupported
    case timedOut
    case apiError(Int32)
}

/// Testable low-level Accessibility attribute reader interface (`PHASE-M M2`).
public protocol AXElementQuerying: Sendable {
    func readFocusedWindowTitle(processIdentifier: pid_t, timeoutSeconds: TimeInterval) async throws -> String?
    func readSelectedText(processIdentifier: pid_t, timeoutSeconds: TimeInterval) async throws -> String?
}

/// Timeout-guarded production `AXUIElement` adapter executed only on explicit on-demand triggers (`PHASE-M M2`).
public final class SystemAXElementQuerier: AXElementQuerying, @unchecked Sendable {
    private let axQueue = DispatchQueue(label: "com.echo.perception.ax", qos: .userInitiated)

    public init() {}

    public func readFocusedWindowTitle(processIdentifier: pid_t, timeoutSeconds: TimeInterval) async throws -> String? {
        try await runOnAXQueue {
            try Self.copyFocusedWindowTitleSync(pid: processIdentifier, timeoutSeconds: timeoutSeconds)
        }
    }

    public func readSelectedText(processIdentifier: pid_t, timeoutSeconds: TimeInterval) async throws -> String? {
        try await runOnAXQueue {
            try Self.copySelectedTextSync(pid: processIdentifier, timeoutSeconds: timeoutSeconds)
        }
    }

    private func runOnAXQueue(_ work: @escaping @Sendable () throws -> String?) async throws -> String? {
        try await withCheckedThrowingContinuation { continuation in
            axQueue.async {
                do {
                    continuation.resume(returning: try work())
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private static func copyFocusedWindowTitleSync(pid: pid_t, timeoutSeconds: TimeInterval) throws -> String? {
        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appElement, Float(timeoutSeconds))

        var focusedWindowRef: CFTypeRef?
        let windowStatus = AXUIElementCopyAttributeValue(
            appElement,
            kAXFocusedWindowAttribute as CFString,
            &focusedWindowRef
        )
        if let mappedError = mapFailureStatus(windowStatus, noValueError: .noFocusedWindow) {
            throw mappedError
        }
        guard let windowElement = focusedWindowRef else {
            return nil
        }

        let axWindow = windowElement as! AXUIElement
        AXUIElementSetMessagingTimeout(axWindow, Float(timeoutSeconds))

        var titleRef: CFTypeRef?
        let titleStatus = AXUIElementCopyAttributeValue(
            axWindow,
            kAXTitleAttribute as CFString,
            &titleRef
        )
        if titleStatus == .noValue || titleStatus == .attributeUnsupported {
            return nil
        }
        if let mappedError = mapFailureStatus(titleStatus, noValueError: .attributeUnsupported) {
            throw mappedError
        }
        return titleRef as? String
    }

    private static func copySelectedTextSync(pid: pid_t, timeoutSeconds: TimeInterval) throws -> String? {
        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appElement, Float(timeoutSeconds))

        var focusedElementRef: CFTypeRef?
        let focusStatus = AXUIElementCopyAttributeValue(
            appElement,
            kAXFocusedUIElementAttribute as CFString,
            &focusedElementRef
        )
        if focusStatus == .noValue || focusStatus == .attributeUnsupported {
            return nil
        }
        if let mappedError = mapFailureStatus(focusStatus, noValueError: .attributeUnsupported) {
            throw mappedError
        }
        guard let elementRef = focusedElementRef else {
            return nil
        }

        let axFocused = elementRef as! AXUIElement
        AXUIElementSetMessagingTimeout(axFocused, Float(timeoutSeconds))

        var selectedRef: CFTypeRef?
        let selectedStatus = AXUIElementCopyAttributeValue(
            axFocused,
            kAXSelectedTextAttribute as CFString,
            &selectedRef
        )
        if selectedStatus == .noValue || selectedStatus == .attributeUnsupported {
            return nil
        }
        if let mappedError = mapFailureStatus(selectedStatus, noValueError: .attributeUnsupported) {
            throw mappedError
        }
        return selectedRef as? String
    }

    private static func mapFailureStatus(_ status: AXError, noValueError: AXContextReadError) -> AXContextReadError? {
        switch status {
        case .success:
            return nil
        case .apiDisabled:
            return .permissionDenied
        case .cannotComplete:
            return .timedOut
        case .noValue, .attributeUnsupported:
            return noValueError
        default:
            return .apiError(status.rawValue)
        }
    }
}

/// Deterministic mock for Accessibility title/selection reading, timeouts, and permission denial tests (`M2`).
public final class MockAXElementQuerier: AXElementQuerying, @unchecked Sendable {
    private let lock = NSLock()
    public var windowTitle: String?
    public var selectedText: String?
    public var simulatedError: AXContextReadError?
    public var simulatedDelayNs: UInt64 = 0
    public private(set) var titleReadCount: Int = 0
    public private(set) var selectionReadCount: Int = 0

    public init(
        windowTitle: String? = nil,
        selectedText: String? = nil,
        simulatedError: AXContextReadError? = nil,
        simulatedDelayNs: UInt64 = 0
    ) {
        self.windowTitle = windowTitle
        self.selectedText = selectedText
        self.simulatedError = simulatedError
        self.simulatedDelayNs = simulatedDelayNs
    }

    public func readFocusedWindowTitle(processIdentifier: pid_t, timeoutSeconds: TimeInterval) async throws -> String? {
        let (delay, err, title) = lock.withLock {
            titleReadCount += 1
            return (simulatedDelayNs, simulatedError, windowTitle)
        }
        if delay > 0 {
            try await Task.sleep(nanoseconds: delay)
        }
        if let err { throw err }
        return title
    }

    public func readSelectedText(processIdentifier: pid_t, timeoutSeconds: TimeInterval) async throws -> String? {
        let (delay, err, text) = lock.withLock {
            selectionReadCount += 1
            return (simulatedDelayNs, simulatedError, selectedText)
        }
        if delay > 0 {
            try await Task.sleep(nanoseconds: delay)
        }
        if let err { throw err }
        return text
    }
}

/// Secret-redacted, character-capped Tier 1 Accessibility context snapshot (`PHASE-M M2`).
public struct Tier1AXContextSnapshot: Equatable, Codable, Sendable {
    public let bundleIdentifier: String?
    public let applicationName: String?
    public let appCategory: PerceptionAppCategory
    public let windowTitle: String?
    public let selectedText: String?
    public let redactionCount: Int
    public let capturedAt: Date

    public init(
        bundleIdentifier: String?,
        applicationName: String?,
        appCategory: PerceptionAppCategory,
        windowTitle: String?,
        selectedText: String?,
        redactionCount: Int,
        capturedAt: Date = Date()
    ) {
        self.bundleIdentifier = bundleIdentifier
        self.applicationName = applicationName
        self.appCategory = appCategory
        self.windowTitle = windowTitle
        self.selectedText = selectedText
        self.redactionCount = redactionCount
        self.capturedAt = capturedAt
    }
}

/// On-demand Tier 1 Accessibility reader enforcing `PerceptionGate`, private-window re-checking, timeouts, character caps, and `SecretRedactor` (`M2`).
public final class AXContextReader: @unchecked Sendable {
    public let configuration: AXContextConfiguration
    private let perceptionGate: PerceptionGate
    private let frontmostAppProvider: any FrontmostAppProviding
    private let axQuerier: any AXElementQuerying
    private let nowProvider: @Sendable () -> Date

    public init(
        configuration: AXContextConfiguration = AXContextConfiguration(),
        perceptionGate: PerceptionGate,
        frontmostAppProvider: any FrontmostAppProviding,
        axQuerier: any AXElementQuerying = SystemAXElementQuerier(),
        nowProvider: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.configuration = configuration
        self.perceptionGate = perceptionGate
        self.frontmostAppProvider = frontmostAppProvider
        self.axQuerier = axQuerier
        self.nowProvider = nowProvider
    }

    /// Reads focused window title & selected text strictly on explicit trigger with timeout protection & secret redaction.
    public func captureFocusedContext() async -> PerceptionReadOutcome<Tier1AXContextSnapshot> {
        guard let app = await frontmostAppProvider.currentFrontmostApplication() else {
            return .unavailable("No active foreground application detected.")
        }

        // 1. Check bundle-ID denylist & opt-in/TCC BEFORE any Accessibility query.
        let initialDecision = perceptionGate.evaluate(
            tier: .tier1AccessibilityText,
            bundleIdentifier: app.bundleIdentifier,
            windowTitleHint: nil
        )
        guard initialDecision.isAllowed else {
            return .blocked(initialDecision)
        }

        // 2. Read focused window title under strict timeout.
        let rawTitle: String?
        do {
            rawTitle = try await withReadTimeout(seconds: configuration.readTimeoutSeconds) { [axQuerier] in
                try await axQuerier.readFocusedWindowTitle(
                    processIdentifier: app.processIdentifier,
                    timeoutSeconds: self.configuration.readTimeoutSeconds
                )
            }
        } catch let error as AXContextReadError {
            return mapAXError(error)
        } catch {
            return .unavailable(error.localizedDescription)
        }

        // 3. Re-evaluate denylist with window title BEFORE reading selection (blocks Private/Incognito tabs).
        let windowDecision = perceptionGate.evaluate(
            tier: .tier1AccessibilityText,
            bundleIdentifier: app.bundleIdentifier,
            windowTitleHint: rawTitle
        )
        guard windowDecision.isAllowed else {
            return .blocked(windowDecision)
        }

        // 4. Read selected text under strict timeout.
        let rawSelection: String?
        do {
            rawSelection = try await withReadTimeout(seconds: configuration.readTimeoutSeconds) { [axQuerier] in
                try await axQuerier.readSelectedText(
                    processIdentifier: app.processIdentifier,
                    timeoutSeconds: self.configuration.readTimeoutSeconds
                )
            }
        } catch let error as AXContextReadError {
            if error == .timedOut || error == .permissionDenied {
                return mapAXError(error)
            }
            rawSelection = nil
        } catch {
            rawSelection = nil
        }

        // 5. Truncate & run SecretRedactor before payload leaves EchoPlatform.
        let cappedTitle = Self.sanitizeAndTruncate(rawTitle, maxCharacters: configuration.maxWindowTitleCharacters)
        let cappedSelection = Self.sanitizeAndTruncate(rawSelection, maxCharacters: configuration.maxSelectedTextCharacters)

        let titleRedacted = cappedTitle.map { SecretRedactor.redact($0) }
        let selectionRedacted = cappedSelection.map { SecretRedactor.redact($0) }
        let totalRedactions = (titleRedacted?.redactionCount ?? 0) + (selectionRedacted?.redactionCount ?? 0)

        let category = AppContextProvider.classifyCategory(
            bundleIdentifier: app.bundleIdentifier,
            localizedName: app.localizedName
        )

        return .captured(
            Tier1AXContextSnapshot(
                bundleIdentifier: app.bundleIdentifier?.lowercased(),
                applicationName: app.localizedName,
                appCategory: category,
                windowTitle: titleRedacted?.sanitizedText,
                selectedText: selectionRedacted?.sanitizedText,
                redactionCount: totalRedactions,
                capturedAt: nowProvider()
            )
        )
    }

    private func mapAXError(_ error: AXContextReadError) -> PerceptionReadOutcome<Tier1AXContextSnapshot> {
        switch error {
        case .timedOut:
            return .timedOut
        case .permissionDenied:
            let decision = PerceptionGateDecision(
                isAllowed: false,
                tier: .tier1AccessibilityText,
                blockReason: .permissionDenied(
                    tier: .tier1AccessibilityText,
                    guidance: "macOS Accessibility permission is required. Enable ECHO in System Settings → Privacy & Security → Accessibility.",
                    settingsURL: perceptionGate.systemSettingsURL(for: .tier1AccessibilityText)
                ),
                userGuidance: "macOS Accessibility permission is required.",
                settingsURL: perceptionGate.systemSettingsURL(for: .tier1AccessibilityText)
            )
            return .blocked(decision)
        case .noFocusedWindow:
            return .unavailable("Focused application has no accessible window.")
        case .attributeUnsupported:
            return .unavailable("Focused element does not expose readable text attributes.")
        case .apiError(let code):
            return .unavailable("Accessibility query failed (AXError \(code)).")
        }
    }

    private func withReadTimeout(
        seconds: TimeInterval,
        operation: @escaping @Sendable () async throws -> String?
    ) async throws -> String? {
        try await withThrowingTaskGroup(of: String?.self) { group in
            group.addTask {
                try await operation()
            }
            group.addTask {
                try await Task.sleep(for: .seconds(seconds))
                throw AXContextReadError.timedOut
            }
            let first = try await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }

    private static func sanitizeAndTruncate(_ raw: String?, maxCharacters: Int) -> String? {
        guard let raw else { return nil }
        let cleaned = raw
            .replacingOccurrences(of: "\u{0000}", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }
        if cleaned.count <= maxCharacters {
            return cleaned
        }
        return String(cleaned.prefix(maxCharacters))
    }
}
