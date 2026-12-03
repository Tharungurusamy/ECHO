import EchoPresence
import Foundation
import Observation

/// Narrow three-tab navigation for the Settings window matching Stage 1 & Stage 2C scope.
public enum SettingsTab: String, CaseIterable, Identifiable, Sendable {
    case presence = "Presence"
    case behavior = "Behavior"
    case memory = "Memory"

    public var id: String { rawValue }
}

/// User-visible operational feedback banner rendered inside the Memory tab.
public struct MemoryOperationBanner: Equatable, Sendable {
    public let message: String
    public let isError: Bool

    public init(message: String, isError: Bool = false) {
        self.message = message
        self.isError = isError
    }
}

/// Snapshot of behavior posture/expression state surfaced to the Settings Behavior tab (`B5.4`).
public struct AnimationPreviewStateSnapshot: Equatable, Sendable {
    public let posture: BehaviorPostureDirective
    public let session: BehaviorExpressionSessionState
    public let isGreetingActive: Bool
    public let isPreviewAvailable: Bool

    public init(
        posture: BehaviorPostureDirective = .neutral,
        session: BehaviorExpressionSessionState = .none,
        isGreetingActive: Bool = false,
        isPreviewAvailable: Bool = true
    ) {
        self.posture = posture
        self.session = session
        self.isGreetingActive = isGreetingActive
        self.isPreviewAvailable = isPreviewAvailable
    }

    public var displayTitle: String {
        if !isPreviewAvailable {
            return "Unavailable (Hidden or Paused)"
        }
        if isGreetingActive {
            return "Greeting"
        }
        switch session {
        case .listening:
            return "Listening"
        case .thinking:
            return "Thinking"
        case .talking:
            return "Talking"
        case .none:
            switch posture {
            case .neutral:
                return "Idle (Neutral)"
            case .sitting:
                return "Sitting"
            case .sleeping:
                return "Sleeping"
            }
        }
    }
}

/// ViewModel connecting SwiftUI Settings & Memory controls to `SettingsStore` and `MemoryCoordinator`
/// without directly mutating SQLite or introducing shadow state.
@MainActor
@Observable
public final class SettingsViewModel {
    public var selectedTab: SettingsTab
    public var settings: EchoSettings
    public var previewTalkIntensity: Double = 0.65

    public private(set) var storeStatus: MemoryStoreStatus
    public private(set) var activeMemoryCount: Int = 0
    public private(set) var totalStoredMemoryCount: Int = 0
    public private(set) var pendingReviewItems: [MemoryReviewItem] = []
    public private(set) var matchedRecordPreviews: [UUID: MemoryRecord] = [:]
    public private(set) var reviewDiagnostics: MemoryReviewDiagnostics
    public private(set) var lastMaintenanceReport: MemoryMaintenanceReport?
    public private(set) var lastMaintenanceAt: Date?
    public private(set) var previewState: AnimationPreviewStateSnapshot
    public var operationBanner: MemoryOperationBanner?

    private let settingsStore: SettingsStore
    private let memoryCoordinator: MemoryCoordinator
    private let onRepositionDefaultAction: () -> Void
    private let onClearSavedOriginAction: () -> Void
    private let onRunMaintenanceAction: () throws -> MemoryMaintenanceReport
    private let onReviewStateMutated: () -> Void
    private let previewStateProvider: () -> AnimationPreviewStateSnapshot
    private let onTriggerPreviewAction: (AnimationPreviewPreset, CGFloat?) -> Bool
    private let onUpdatePreviewTalkIntensityAction: (CGFloat) -> Bool

    public init(
        initialTab: SettingsTab = .presence,
        settingsStore: SettingsStore,
        memoryCoordinator: MemoryCoordinator,
        onRepositionDefaultAction: @escaping () -> Void,
        onClearSavedOriginAction: @escaping () -> Void,
        onRunMaintenanceAction: @escaping () throws -> MemoryMaintenanceReport,
        onReviewStateMutated: @escaping () -> Void,
        previewStateProvider: @escaping () -> AnimationPreviewStateSnapshot = { AnimationPreviewStateSnapshot() },
        onTriggerPreviewAction: @escaping (AnimationPreviewPreset, CGFloat?) -> Bool = { _, _ in false },
        onUpdatePreviewTalkIntensityAction: @escaping (CGFloat) -> Bool = { _ in false }
    ) {
        self.selectedTab = initialTab
        self.settingsStore = settingsStore
        self.settings = settingsStore.settings
        self.memoryCoordinator = memoryCoordinator
        self.storeStatus = memoryCoordinator.storeStatus
        self.reviewDiagnostics = MemoryReviewDiagnostics(
            pendingCount: 0,
            maxPendingItems: memoryCoordinator.configuration.maxPendingReviewItems,
            rejectedEnqueueCountSinceLaunch: memoryCoordinator.rejectedReviewEnqueueCountSinceLaunch
        )
        self.lastMaintenanceReport = memoryCoordinator.lastMaintenanceReport
        self.lastMaintenanceAt = memoryCoordinator.lastMaintenanceAt
        self.onRepositionDefaultAction = onRepositionDefaultAction
        self.onClearSavedOriginAction = onClearSavedOriginAction
        self.onRunMaintenanceAction = onRunMaintenanceAction
        self.onReviewStateMutated = onReviewStateMutated
        self.previewStateProvider = previewStateProvider
        self.onTriggerPreviewAction = onTriggerPreviewAction
        self.onUpdatePreviewTalkIntensityAction = onUpdatePreviewTalkIntensityAction
        self.previewState = previewStateProvider()
        refreshAllState()
    }

    public func refreshAllState() {
        settings = settingsStore.settings
        refreshMemoryState()
        refreshExpressionPreviewState()
    }

    public func refreshExpressionPreviewState() {
        previewState = previewStateProvider()
    }

    public func refreshMemoryState() {
        storeStatus = memoryCoordinator.storeStatus
        lastMaintenanceReport = memoryCoordinator.lastMaintenanceReport
        lastMaintenanceAt = memoryCoordinator.lastMaintenanceAt

        do {
            activeMemoryCount = try memoryCoordinator.listMemories(includeArchived: false).count
            totalStoredMemoryCount = try memoryCoordinator.listMemories(includeArchived: true).count
            let pending = try memoryCoordinator.listPendingReviewItems()
            pendingReviewItems = pending
            var matched: [UUID: MemoryRecord] = [:]
            for item in pending {
                if let matchedID = item.matchedRecordID,
                   let record = try? memoryCoordinator.readMemory(id: matchedID, recordAccess: false) {
                    matched[matchedID] = record
                }
            }
            matchedRecordPreviews = matched
            reviewDiagnostics = try memoryCoordinator.reviewQueueDiagnostics()
        } catch {
            operationBanner = MemoryOperationBanner(
                message: "Unable to read memory diagnostics: \(error.localizedDescription)",
                isError: true
            )
        }
    }

    // MARK: - Settings Bindings

    public func updateSettings(_ transform: (inout EchoSettings) -> Void) {
        settingsStore.update(transform)
        settings = settingsStore.settings
    }

    public func repositionToDefault() {
        onRepositionDefaultAction()
        settings = settingsStore.settings
    }

    public func clearSavedWindowOrigin() {
        onClearSavedOriginAction()
        settings = settingsStore.settings
    }

    public func resetSettingsToDefaults() {
        settingsStore.resetToDefaults()
        settings = settingsStore.settings
    }

    // MARK: - Expressive Animation Preview Controls (B5.4)

    @discardableResult
    public func triggerAnimationPreview(_ preset: AnimationPreviewPreset, useSliderIntensity: Bool = false) -> Bool {
        let intensity: CGFloat? = useSliderIntensity ? CGFloat(previewTalkIntensity) : nil
        let accepted = onTriggerPreviewAction(preset, intensity)
        refreshExpressionPreviewState()
        return accepted
    }

    @discardableResult
    public func updatePreviewTalkIntensity(_ intensity: Double) -> Bool {
        let clamped = min(max(intensity.isFinite ? intensity : 0.0, 0.0), 1.0)
        previewTalkIntensity = clamped
        guard previewState.session == .talking else {
            return false
        }
        let accepted = onUpdatePreviewTalkIntensityAction(CGFloat(clamped))
        refreshExpressionPreviewState()
        return accepted
    }

    // MARK: - Memory Review & Maintenance Operations

    @discardableResult
    public func runMaintenanceNow() -> MemoryMaintenanceReport? {
        do {
            let report = try onRunMaintenanceAction()
            refreshMemoryState()
            onReviewStateMutated()
            operationBanner = MemoryOperationBanner(
                message: "Maintenance complete: \(report.archivedExpiredCount) expired archived, \(report.purgedDeletedCount) tombstones purged, \(report.purgedResolvedReviewCount) old reviews pruned."
            )
            return report
        } catch {
            operationBanner = MemoryOperationBanner(
                message: "Maintenance failed: \(error.localizedDescription)",
                isError: true
            )
            return nil
        }
    }

    @discardableResult
    public func approveReviewItem(id: UUID) -> Bool {
        do {
            _ = try memoryCoordinator.resolveReviewItem(id: id, action: .approveAsNew)
            refreshMemoryState()
            onReviewStateMutated()
            operationBanner = MemoryOperationBanner(message: "Memory approved and stored.")
            return true
        } catch {
            refreshMemoryState()
            operationBanner = MemoryOperationBanner(
                message: describeMemoryError(error),
                isError: true
            )
            return false
        }
    }

    @discardableResult
    public func supersedeReviewItem(id: UUID, explicitUserConfirmed: Bool) -> Bool {
        do {
            _ = try memoryCoordinator.resolveReviewItem(
                id: id,
                action: .supersedeMatched(explicitUserConfirmed: explicitUserConfirmed)
            )
            refreshMemoryState()
            onReviewStateMutated()
            operationBanner = MemoryOperationBanner(message: "Existing memory superseded cleanly.")
            return true
        } catch {
            refreshMemoryState()
            onReviewStateMutated()
            operationBanner = MemoryOperationBanner(
                message: describeMemoryError(error),
                isError: true
            )
            return false
        }
    }

    @discardableResult
    public func dismissReviewItem(id: UUID) -> Bool {
        do {
            _ = try memoryCoordinator.resolveReviewItem(id: id, action: .dismiss)
            refreshMemoryState()
            onReviewStateMutated()
            operationBanner = MemoryOperationBanner(message: "Review candidate dismissed.")
            return true
        } catch {
            refreshMemoryState()
            operationBanner = MemoryOperationBanner(
                message: describeMemoryError(error),
                isError: true
            )
            return false
        }
    }

    // MARK: - A12 Export / Import / Clear

    public func exportMemoriesPayload() throws -> Data {
        try memoryCoordinator.exportMemories(includeArchived: true)
    }

    public func writeExport(to url: URL) -> Bool {
        do {
            let data = try exportMemoriesPayload()
            try data.write(to: url, options: .atomic)
            operationBanner = MemoryOperationBanner(message: "Exported memories to \(url.lastPathComponent).")
            return true
        } catch {
            operationBanner = MemoryOperationBanner(
                message: "Export failed: \(error.localizedDescription)",
                isError: true
            )
            return false
        }
    }

    @discardableResult
    public func importMemories(
        from data: Data,
        mergePolicy: MemoryImportPolicy = .skipExisting
    ) -> MemoryImportReport? {
        do {
            let report = try memoryCoordinator.importMemories(from: data, mergePolicy: mergePolicy)
            refreshMemoryState()
            onReviewStateMutated()
            operationBanner = MemoryOperationBanner(
                message: "Imported \(report.importedCount) records (\(report.skippedCount) skipped, \(report.relationshipsImportedCount) links)."
            )
            return report
        } catch {
            operationBanner = MemoryOperationBanner(
                message: describeMemoryError(error),
                isError: true
            )
            return nil
        }
    }

    @discardableResult
    public func importMemories(from url: URL, mergePolicy: MemoryImportPolicy = .skipExisting) -> MemoryImportReport? {
        do {
            let data = try Data(contentsOf: url)
            return importMemories(from: data, mergePolicy: mergePolicy)
        } catch {
            operationBanner = MemoryOperationBanner(
                message: "Unable to read import file: \(error.localizedDescription)",
                isError: true
            )
            return nil
        }
    }

    @discardableResult
    public func clearAllMemoriesConfirmed() -> Bool {
        do {
            try memoryCoordinator.clearAllMemories()
            refreshMemoryState()
            onReviewStateMutated()
            operationBanner = MemoryOperationBanner(message: "Cleared all local memories and review items.")
            return true
        } catch {
            operationBanner = MemoryOperationBanner(
                message: "Clear failed: \(error.localizedDescription)",
                isError: true
            )
            return false
        }
    }

    private func describeMemoryError(_ error: Error) -> String {
        guard let memoryError = error as? MemoryError else {
            return error.localizedDescription
        }
        switch memoryError {
        case .explicitConfirmationRequired:
            return "Superseding an existing memory requires explicit confirmation."
        case .staleReviewTarget(_, let reason):
            return "Cannot supersede stale target: \(reason) Approve as new or dismiss instead."
        case .reviewItemNotFound:
            return "Review item no longer exists."
        case .reviewItemAlreadyResolved:
            return "This review item has already been resolved."
        case .relationshipLimitExceeded:
            return "Relationship limit reached on the target memory; transaction rolled back."
        case .validationFailed(let message), .importValidationFailed(let message), .databaseFailure(let message), .corruptStorage(let message):
            return message
        case .automaticProcessingDisabled:
            return "Memory creation is currently disabled."
        case .storageLimitExceeded(let limit):
            return "Memory storage limit (\(limit)) reached."
        case .exportSizeExceeded(let limit):
            return "Export payload exceeds \(limit) bytes."
        case .conflictWithExplicitMemory:
            return "Cannot overwrite an explicit user memory."
        case .relationshipSelfReference:
            return "Invalid self-referential memory link."
        case .notFound:
            return "Referenced memory record was not found."
        }
    }
}
