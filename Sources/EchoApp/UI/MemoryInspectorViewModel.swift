import EchoBridge
import Foundation
import Observation

/// Manages user inspection, search, provenance review, editing, pinning, deletion,
/// and cognitive recall preview across ECHO's 5-type Memory Engine (`PHASE-H H4`).
@MainActor
@Observable
public final class MemoryInspectorViewModel {
    public typealias SearchHandler = @Sendable (String, BridgeMemoryType?) async throws -> [BridgeMemoryRecord]
    public typealias CreateHandler = @Sendable (BridgeMemoryCreateRequest) async throws -> BridgeMemoryRecord
    public typealias UpdateHandler = @Sendable (BridgeMemoryType, Int, BridgeMemoryUpdateRequest) async throws -> BridgeMemoryRecord
    public typealias DeleteHandler = @Sendable (BridgeMemoryType, Int) async throws -> Bool
    public typealias RecallPreviewHandler = @Sendable (String) async throws -> [BridgeRecalledMemoryItem]
    public typealias BackendStateProvider = @MainActor () -> BackendConnectionState

    public var searchQuery: String = ""
    public var selectedFilterType: BridgeMemoryType?
    public private(set) var records: [BridgeMemoryRecord] = []
    public var selectedRecordKey: String?

    public var draftPrimaryText: String = ""
    public var draftSecondaryText: String = ""
    public var draftTertiaryText: String = ""
    public var draftConfidence: Double = 0.8
    public var draftImportance: Double = 0.6
    public var draftPinned: Bool = false

    public var recallPreviewQuery: String = ""
    public private(set) var recalledPreview: [BridgeRecalledMemoryItem] = []

    public private(set) var isLoading: Bool = false
    public private(set) var errorBanner: String?
    public private(set) var statusBanner: String?
    public private(set) var backendState: BackendConnectionState = .offline

    public var selectedRecord: BridgeMemoryRecord? {
        guard let selectedRecordKey else { return nil }
        return records.first { $0.uniqueKey == selectedRecordKey }
    }

    private let searchHandler: SearchHandler
    private let createHandler: CreateHandler
    private let updateHandler: UpdateHandler
    private let deleteHandler: DeleteHandler
    private let recallPreviewHandler: RecallPreviewHandler
    private let backendStateProvider: BackendStateProvider

    public init(
        searchHandler: @escaping SearchHandler,
        createHandler: @escaping CreateHandler,
        updateHandler: @escaping UpdateHandler,
        deleteHandler: @escaping DeleteHandler,
        recallPreviewHandler: @escaping RecallPreviewHandler = { _ in [] },
        backendStateProvider: @escaping BackendStateProvider = { .healthy }
    ) {
        self.searchHandler = searchHandler
        self.createHandler = createHandler
        self.updateHandler = updateHandler
        self.deleteHandler = deleteHandler
        self.recallPreviewHandler = recallPreviewHandler
        self.backendStateProvider = backendStateProvider
        self.backendState = backendStateProvider()
    }

    public convenience init(
        client: UDSClient,
        backendStateProvider: @escaping BackendStateProvider
    ) {
        self.init(
            searchHandler: { query, type in
                let response = try await client.searchMemories(query: query, type: type, limit: 200)
                return response.items
            },
            createHandler: { request in
                try await client.createMemory(request)
            },
            updateHandler: { type, id, update in
                try await client.updateMemory(type: type, id: id, update: update)
            },
            deleteHandler: { type, id in
                let response = try await client.deleteMemory(type: type, id: id)
                return response.deleted
            },
            recallPreviewHandler: { query in
                let response = try await client.recallMemories(
                    BridgeMemoryRecallRequest(query: query, maxMemories: 6, touchAccessed: false)
                )
                return response.items
            },
            backendStateProvider: backendStateProvider
        )
    }

    /// Loads matching memories from `echo_core` and preserves or selects the current row.
    public func refresh() async {
        backendState = backendStateProvider()
        guard backendState == .healthy else {
            errorBanner = "AI sidecar is \(backendState.rawValue). Start or reconnect the backend to inspect memories."
            return
        }

        isLoading = true
        errorBanner = nil
        do {
            let fetched = try await searchHandler(searchQuery.trimmingCharacters(in: .whitespacesAndNewlines), selectedFilterType)
            records = fetched
            if let existingKey = selectedRecordKey,
               let matching = fetched.first(where: { $0.uniqueKey == existingKey }) {
                loadDrafts(from: matching)
            } else if let first = fetched.first {
                selectRecord(first)
            } else {
                selectedRecordKey = nil
                clearDrafts()
            }
        } catch {
            errorBanner = "Failed to load memories: \(error.localizedDescription)"
        }
        isLoading = false
    }

    public func selectRecord(_ record: BridgeMemoryRecord?) {
        guard let record else {
            selectedRecordKey = nil
            clearDrafts()
            return
        }
        selectedRecordKey = record.uniqueKey
        loadDrafts(from: record)
    }

    @discardableResult
    public func saveDraftEdits() async -> Bool {
        guard let target = selectedRecord else {
            return false
        }
        let trimmedPrimary = draftPrimaryText.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedSecondary = draftSecondaryText.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedTertiary = draftTertiaryText.trimmingCharacters(in: .whitespacesAndNewlines)

        let update: BridgeMemoryUpdateRequest
        switch target.memoryType {
        case .semantic:
            guard !trimmedPrimary.isEmpty else {
                errorBanner = "Semantic fact cannot be empty."
                return false
            }
            update = BridgeMemoryUpdateRequest(
                confidence: draftConfidence,
                importance: draftImportance,
                userPinned: draftPinned,
                subject: trimmedSecondary.isEmpty ? nil : trimmedSecondary,
                fact: trimmedPrimary,
                category: trimmedTertiary.isEmpty ? nil : trimmedTertiary
            )
        case .episodic:
            guard !trimmedPrimary.isEmpty else {
                errorBanner = "Episodic summary cannot be empty."
                return false
            }
            let tags = trimmedSecondary
                .split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            update = BridgeMemoryUpdateRequest(
                confidence: draftConfidence,
                importance: draftImportance,
                userPinned: draftPinned,
                summary: trimmedPrimary,
                contextTags: tags
            )
        case .preference:
            guard !trimmedPrimary.isEmpty else {
                errorBanner = "Preference value cannot be empty."
                return false
            }
            update = BridgeMemoryUpdateRequest(
                confidence: draftConfidence,
                importance: draftImportance,
                userPinned: draftPinned,
                scope: trimmedTertiary.isEmpty ? nil : trimmedTertiary,
                prefKey: trimmedSecondary.isEmpty ? nil : trimmedSecondary,
                prefValue: trimmedPrimary
            )
        case .procedural:
            let steps = trimmedPrimary
                .split(whereSeparator: \.isNewline)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            guard !steps.isEmpty else {
                errorBanner = "Procedural memory requires at least one non-empty step."
                return false
            }
            update = BridgeMemoryUpdateRequest(
                confidence: draftConfidence,
                importance: draftImportance,
                userPinned: draftPinned,
                title: trimmedSecondary.isEmpty ? nil : trimmedSecondary,
                triggerPattern: trimmedTertiary.isEmpty ? nil : trimmedTertiary,
                steps: steps
            )
        case .sessionTurn:
            guard !trimmedPrimary.isEmpty else {
                errorBanner = "Session turn content cannot be empty."
                return false
            }
            update = BridgeMemoryUpdateRequest(
                confidence: draftConfidence,
                importance: draftImportance,
                userPinned: draftPinned,
                content: trimmedPrimary
            )
        }

        isLoading = true
        errorBanner = nil
        do {
            let updated = try await updateHandler(target.memoryType, target.id, update)
            replaceRecord(updated)
            selectRecord(updated)
            statusBanner = "Saved edits to \(updated.memoryType.displayName) #\(updated.id)."
            isLoading = false
            return true
        } catch {
            errorBanner = "Failed to save memory: \(error.localizedDescription)"
            isLoading = false
            return false
        }
    }

    @discardableResult
    public func togglePin(_ record: BridgeMemoryRecord) async -> Bool {
        isLoading = true
        errorBanner = nil
        do {
            let updated = try await updateHandler(
                record.memoryType,
                record.id,
                BridgeMemoryUpdateRequest(userPinned: !record.userPinned)
            )
            replaceRecord(updated)
            if selectedRecordKey == updated.uniqueKey {
                loadDrafts(from: updated)
            }
            statusBanner = updated.userPinned ? "Pinned memory #\(updated.id)." : "Unpinned memory #\(updated.id)."
            isLoading = false
            return true
        } catch {
            errorBanner = "Failed to update pin: \(error.localizedDescription)"
            isLoading = false
            return false
        }
    }

    @discardableResult
    public func deleteRecord(_ record: BridgeMemoryRecord) async -> Bool {
        isLoading = true
        errorBanner = nil
        do {
            let removed = try await deleteHandler(record.memoryType, record.id)
            if removed {
                records.removeAll { $0.uniqueKey == record.uniqueKey }
                if selectedRecordKey == record.uniqueKey {
                    selectRecord(records.first)
                }
                statusBanner = "Deleted \(record.memoryType.displayName) #\(record.id)."
            }
            isLoading = false
            return removed
        } catch {
            errorBanner = "Failed to delete memory: \(error.localizedDescription)"
            isLoading = false
            return false
        }
    }

    @discardableResult
    public func createMemory(_ request: BridgeMemoryCreateRequest) async -> BridgeMemoryRecord? {
        isLoading = true
        errorBanner = nil
        do {
            let created = try await createHandler(request)
            records.insert(created, at: 0)
            selectRecord(created)
            statusBanner = "Created \(created.memoryType.displayName) #\(created.id)."
            isLoading = false
            return created
        } catch {
            errorBanner = "Failed to create memory: \(error.localizedDescription)"
            isLoading = false
            return false ? nil : nil
        }
    }

    public func runRecallPreview() async {
        let query = recallPreviewQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            recalledPreview = []
            return
        }
        errorBanner = nil
        do {
            recalledPreview = try await recallPreviewHandler(query)
        } catch {
            errorBanner = "Recall preview failed: \(error.localizedDescription)"
        }
    }

    public func dismissBanners() {
        errorBanner = nil
        statusBanner = nil
    }

    // MARK: - Helpers

    private func replaceRecord(_ updated: BridgeMemoryRecord) {
        if let idx = records.firstIndex(where: { $0.uniqueKey == updated.uniqueKey }) {
            records[idx] = updated
        } else {
            records.insert(updated, at: 0)
        }
    }

    private func loadDrafts(from record: BridgeMemoryRecord) {
        draftConfidence = record.confidence
        draftImportance = record.importance
        draftPinned = record.userPinned

        switch record.memoryType {
        case .semantic:
            draftPrimaryText = record.fact ?? ""
            draftSecondaryText = record.subject ?? ""
            draftTertiaryText = record.category ?? "general"
        case .episodic:
            draftPrimaryText = record.summary ?? ""
            draftSecondaryText = (record.contextTags ?? []).joined(separator: ", ")
            draftTertiaryText = ""
        case .preference:
            draftPrimaryText = record.prefValue ?? ""
            draftSecondaryText = record.prefKey ?? ""
            draftTertiaryText = record.scope ?? "global"
        case .procedural:
            draftPrimaryText = (record.steps ?? []).joined(separator: "\n")
            draftSecondaryText = record.title ?? ""
            draftTertiaryText = record.triggerPattern ?? ""
        case .sessionTurn:
            draftPrimaryText = record.content ?? ""
            draftSecondaryText = record.sessionId ?? ""
            draftTertiaryText = record.role ?? "user"
        }
    }

    private func clearDrafts() {
        draftPrimaryText = ""
        draftSecondaryText = ""
        draftTertiaryText = ""
        draftConfidence = 0.8
        draftImportance = 0.6
        draftPinned = false
    }
}
