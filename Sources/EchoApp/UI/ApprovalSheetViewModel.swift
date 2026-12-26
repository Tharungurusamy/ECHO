import EchoBridge
import Foundation
import Observation

/// Coordinates pending Tier 2/3 action approval prompts pushed over `WS /v1/events` (`PHASE-N N2`).
@MainActor
@Observable
public final class ApprovalSheetViewModel {
    public typealias SubmitApprovalHandler = @Sendable (BridgeAgentApproveRequest) async throws -> BridgeAgentApproveResponse

    public private(set) var pendingRequests: [BridgeAgentApprovalRequestPayload] = []
    public var denialReason: String = ""
    public private(set) var isSubmitting: Bool = false
    public var statusMessage: String?
    public var errorMessage: String?
    public private(set) var lastResponse: BridgeAgentApproveResponse?

    private let submitHandler: SubmitApprovalHandler
    public var onAllResolved: (() -> Void)?

    public init(
        initialRequest: BridgeAgentApprovalRequestPayload? = nil,
        submitHandler: @escaping SubmitApprovalHandler
    ) {
        self.submitHandler = submitHandler
        if let initialRequest {
            self.pendingRequests = [initialRequest]
        }
    }

    public var activeRequest: BridgeAgentApprovalRequestPayload? {
        pendingRequests.first
    }

    public var activeDiffPreview: String? {
        guard let raw = activeRequest?.argumentsSummary["diff_preview"]?.stringValue else {
            return nil
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    public var sortedArgumentPairs: [(key: String, value: String)] {
        guard let active = activeRequest else { return [] }
        return active.argumentsSummary.keys
            .filter { $0 != "diff_preview" }
            .sorted()
            .compactMap { key in
                active.argumentsSummary[key].map { (key: key, value: $0.displayString) }
            }
    }

    public func enqueue(_ request: BridgeAgentApprovalRequestPayload) {
        errorMessage = nil
        if let existingIdx = pendingRequests.firstIndex(where: { $0.requestId == request.requestId }) {
            pendingRequests[existingIdx] = request
        } else {
            pendingRequests.append(request)
        }
    }

    public func removeResolved(requestId: String) {
        pendingRequests.removeAll { $0.requestId == requestId }
        if pendingRequests.isEmpty {
            onAllResolved?()
        }
    }

    @discardableResult
    public func submitDecision(approved: Bool) async -> BridgeAgentApproveResponse? {
        guard let active = activeRequest, !isSubmitting else {
            return nil
        }
        isSubmitting = true
        errorMessage = nil
        statusMessage = approved ? "Granting approval…" : "Denying request…"
        defer { isSubmitting = false }

        let trimmedReason = denialReason.trimmingCharacters(in: .whitespacesAndNewlines)
        let request = BridgeAgentApproveRequest(
            requestId: active.requestId,
            approved: approved,
            reason: approved ? nil : (trimmedReason.isEmpty ? "Denied by user" : trimmedReason)
        )

        do {
            let response = try await submitHandler(request)
            lastResponse = response
            denialReason = ""
            statusMessage = approved ? "Approved action \(active.toolName)." : "Denied action \(active.toolName)."
            removeResolved(requestId: active.requestId)
            return response
        } catch {
            errorMessage = "Could not reach ECHO backend: \(error.localizedDescription)"
            statusMessage = nil
            return nil
        }
    }
}
