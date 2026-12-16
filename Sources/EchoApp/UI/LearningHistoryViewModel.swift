import EchoBehaviour
import EchoBridge
import Foundation
import Observation

/// Manages Rapid Learning audit inspection and one-click Undo rollback (`PHASE-J J3`).
@MainActor
@Observable
public final class LearningHistoryViewModel {
    public typealias ListEventsHandler = @Sendable (String?, Bool, Int) async throws -> BridgeLearningEventsListResponse
    public typealias ListDeltasHandler = @Sendable (String?, Int) async throws -> BridgePolicyDeltasListResponse
    public typealias RollbackHandler = @Sendable (Int) async throws -> BridgeLearningRollbackResponse

    public private(set) var events: [BridgeLearningEvent] = []
    public private(set) var activeDeltas: [BridgePolicyDelta] = []
    public var selectedDomainFilter: String = ""
    public var includeReverted: Bool = true
    public private(set) var isLoading: Bool = false
    public private(set) var rollingBackEventID: Int?
    public private(set) var statusBanner: String?
    public private(set) var errorBanner: String?

    private let listEventsHandler: ListEventsHandler
    private let listDeltasHandler: ListDeltasHandler
    private let rollbackHandler: RollbackHandler
    private let onActiveDeltasUpdated: (@MainActor ([BridgePolicyDelta]) -> Void)?

    public init(
        listEventsHandler: @escaping ListEventsHandler,
        listDeltasHandler: @escaping ListDeltasHandler,
        rollbackHandler: @escaping RollbackHandler,
        onActiveDeltasUpdated: (@MainActor ([BridgePolicyDelta]) -> Void)? = nil
    ) {
        self.listEventsHandler = listEventsHandler
        self.listDeltasHandler = listDeltasHandler
        self.rollbackHandler = rollbackHandler
        self.onActiveDeltasUpdated = onActiveDeltasUpdated
    }

    public convenience init(
        client: UDSClient,
        onActiveDeltasUpdated: (@MainActor ([BridgePolicyDelta]) -> Void)? = nil
    ) {
        self.init(
            listEventsHandler: { domain, includeReverted, limit in
                try await client.fetchLearningEvents(
                    targetDomain: domain,
                    includeReverted: includeReverted,
                    limit: limit
                )
            },
            listDeltasHandler: { scope, limit in
                try await client.fetchPolicyDeltas(contextScope: scope, limit: limit)
            },
            rollbackHandler: { eventId in
                try await client.rollbackLearningEvent(id: eventId)
            },
            onActiveDeltasUpdated: onActiveDeltasUpdated
        )
    }

    public func canUndo(_ event: BridgeLearningEvent) -> Bool {
        event.id != nil && !event.isReverted
    }

    public func gateBadgeTitle(for event: BridgeLearningEvent) -> String {
        if event.isReverted {
            return "Reverted"
        }
        if event.applied {
            return "Applied"
        }
        if let after = event.afterState,
           case .string(let status) = after["gate_status"],
           status == "pending_repetition" {
            return "Gated (Needs Repetition)"
        }
        if let after = event.afterState,
           case .string(let status) = after["gate_status"],
           status == "rejected_noise" {
            return "Ignored (Low Confidence)"
        }
        return "Logged Only"
    }

    public func refresh() async {
        isLoading = true
        errorBanner = nil
        defer { isLoading = false }

        let domain = selectedDomainFilter.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            async let eventsTask = listEventsHandler(domain.isEmpty ? nil : domain, includeReverted, 200)
            async let deltasTask = listDeltasHandler(nil, 200)
            let (eventsResp, deltasResp) = try await (eventsTask, deltasTask)
            events = eventsResp.items
            activeDeltas = deltasResp.items
        } catch {
            errorBanner = "Could not load learning history: \(error.localizedDescription)"
        }
    }

    @discardableResult
    public func undoEvent(_ event: BridgeLearningEvent) async -> Bool {
        guard let eventId = event.id, !event.isReverted else {
            return false
        }
        rollingBackEventID = eventId
        errorBanner = nil
        statusBanner = nil
        defer { rollingBackEventID = nil }

        do {
            let response = try await rollbackHandler(eventId)
            if let idx = events.firstIndex(where: { $0.id == eventId }) {
                events[idx] = response.event
            } else {
                events.insert(response.event, at: 0)
            }
            activeDeltas = response.activeDeltas
            onActiveDeltasUpdated?(response.activeDeltas)
            statusBanner = response.alreadyReverted
                ? "Event #\(eventId) was already reverted."
                : "Reverted \"\(event.signalSummary)\" cleanly."
            return response.reverted || response.alreadyReverted
        } catch {
            errorBanner = "Rollback failed: \(error.localizedDescription)"
            return false
        }
    }
}
