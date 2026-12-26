import Darwin
import Foundation

/// Errors emitted by `UDSClient` during Unix Domain Socket HTTP/WS IPC with `echo_core` (`PHASE-F F3`).
public enum UDSClientError: Error, Equatable, Sendable, LocalizedError {
    case invalidSocketPath(String)
    case connectionFailed(String)
    case timeout
    case malformedResponse(String)
    case serverError(statusCode: Int, envelope: BridgeErrorEnvelope?)
    case decodingFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidSocketPath(let msg): return "Invalid UDS path: \(msg)"
        case .connectionFailed(let msg): return "UDS connection failed: \(msg)"
        case .timeout: return "UDS request timed out"
        case .malformedResponse(let msg): return "Malformed HTTP/WS response: \(msg)"
        case .serverError(let status, let env):
            return "HTTP \(status): \(env?.error.message ?? "server error")"
        case .decodingFailed(let msg): return "JSON decoding failed: \(msg)"
        }
    }
}

/// Configuration for `UDSClient`.
public struct UDSClientConfiguration: Equatable, Sendable {
    public let socketPath: URL
    public let defaultTimeout: TimeInterval

    public init(socketPath: URL, defaultTimeout: TimeInterval = 2.0) {
        self.socketPath = socketPath
        self.defaultTimeout = defaultTimeout.isFinite ? min(max(0.05, defaultTimeout), 60.0) : 2.0
    }
}

/// Active WebSocket `/v1/events` stream over UDS (`F3`).
public final class UDSEventStreamTask: @unchecked Sendable {
    private let stateLock = NSLock()
    private var fd: Int32
    private var isCancelledFlag = false

    fileprivate init(
        fd: Int32,
        initialBuffer: Data,
        onEvent: @escaping @Sendable (BridgeEventMessage) -> Void,
        onDisconnect: (@Sendable (Error?) -> Void)?
    ) {
        self.fd = fd

        let worker = Thread { [weak self] in
            self?.runReadLoop(
                initialBuffer: initialBuffer,
                onEvent: onEvent,
                onDisconnect: onDisconnect
            )
        }
        worker.name = "com.echo.bridge.ws-events"
        worker.qualityOfService = .utility
        worker.start()
    }

    public func sendPing() {
        let payload = Data("ping".utf8)
        var frame = Data([0x81]) // FIN + text frame
        frame.append(0x80 | UInt8(payload.count)) // masked + length
        let mask: [UInt8] = [0x12, 0x34, 0x56, 0x78]
        frame.append(contentsOf: mask)
        for (i, byte) in payload.enumerated() {
            frame.append(byte ^ mask[i % 4])
        }
        stateLock.withLock {
            guard fd >= 0, !isCancelledFlag else { return }
            _ = frame.withUnsafeBytes { ptr in
                Darwin.send(fd, ptr.baseAddress, frame.count, 0)
            }
        }
    }

    public func cancel() {
        let fdToClose: Int32 = stateLock.withLock {
            isCancelledFlag = true
            let current = fd
            fd = -1
            return current
        }
        if fdToClose >= 0 {
            // Send close opcode 0x88 masked best-effort before shutting down socket.
            let closeFrame = Data([0x88, 0x80, 0x00, 0x00, 0x00, 0x00])
            _ = closeFrame.withUnsafeBytes { ptr in
                Darwin.send(fdToClose, ptr.baseAddress, closeFrame.count, 0)
            }
            Darwin.shutdown(fdToClose, SHUT_RDWR)
            Darwin.close(fdToClose)
        }
    }

    private func runReadLoop(
        initialBuffer: Data,
        onEvent: @escaping @Sendable (BridgeEventMessage) -> Void,
        onDisconnect: (@Sendable (Error?) -> Void)?
    ) {
        var buffer = initialBuffer
        let decoder = JSONDecoder()
        var disconnectError: Error?

        readLoop: while true {
            let currentFD: Int32 = stateLock.withLock { isCancelledFlag ? -1 : fd }
            guard currentFD >= 0 else { break }

            while let (opcode, payload, consumed) = Self.parseNextFrame(from: buffer) {
                buffer.removeSubrange(0..<consumed)
                switch opcode {
                case 0x1: // text
                    if let message = try? decoder.decode(BridgeEventMessage.self, from: payload) {
                        onEvent(message)
                    }
                case 0x8: // close
                    break readLoop
                case 0x9: // ping -> send masked pong (0x8A)
                    let pong = Data([0x8A, 0x80, 0x00, 0x00, 0x00, 0x00])
                    _ = pong.withUnsafeBytes { ptr in
                        Darwin.send(currentFD, ptr.baseAddress, pong.count, 0)
                    }
                default:
                    break
                }
            }

            var pollDescriptor = pollfd(fd: currentFD, events: Int16(POLLIN), revents: 0)
            let pollResult = Darwin.poll(&pollDescriptor, 1, 500)
            if pollResult < 0 {
                if errno == EINTR { continue }
                disconnectError = UDSClientError.connectionFailed(String(cString: strerror(errno)))
                break
            }
            if pollResult == 0 {
                continue
            }

            var chunk = [UInt8](repeating: 0, count: 4096)
            let bytesRead = Darwin.recv(currentFD, &chunk, chunk.count, 0)
            if bytesRead <= 0 {
                if bytesRead < 0 && errno != ECONNRESET {
                    disconnectError = UDSClientError.connectionFailed(String(cString: strerror(errno)))
                }
                break
            }
            buffer.append(contentsOf: chunk[0..<bytesRead])
        }

        cancel()
        onDisconnect?(disconnectError)
    }

    private static func parseNextFrame(from buffer: Data) -> (opcode: UInt8, payload: Data, consumed: Int)? {
        guard buffer.count >= 2 else { return nil }
        let b0 = buffer[buffer.startIndex]
        let b1 = buffer[buffer.startIndex + 1]
        let opcode = b0 & 0x0F
        let isMasked = (b1 & 0x80) != 0
        var length = Int(b1 & 0x7F)
        var offset = 2

        if length == 126 {
            guard buffer.count >= offset + 2 else { return nil }
            length = (Int(buffer[buffer.startIndex + offset]) << 8)
                | Int(buffer[buffer.startIndex + offset + 1])
            offset += 2
        } else if length == 127 {
            guard buffer.count >= offset + 8 else { return nil }
            var acc: UInt64 = 0
            for idx in 0..<8 {
                acc = (acc << 8) | UInt64(buffer[buffer.startIndex + offset + idx])
            }
            guard acc <= UInt64(Int.max / 2) else { return nil }
            length = Int(acc)
            offset += 8
        }

        let maskCount = isMasked ? 4 : 0
        guard buffer.count >= offset + maskCount + length else { return nil }

        let payloadStart = buffer.startIndex + offset + maskCount
        var payload = Data(buffer[payloadStart..<(payloadStart + length)])
        if isMasked {
            let maskBytes = Array(buffer[(buffer.startIndex + offset)..<(buffer.startIndex + offset + 4)])
            for i in 0..<payload.count {
                payload[i] ^= maskBytes[i % 4]
            }
        }
        return (opcode, payload, offset + maskCount + length)
    }
}

/// Asynchronous HTTP/1.1 + WebSocket Unix Domain Socket client for Swift <-> Python `echo_core` (`PHASE-F F3`).
public final class UDSClient: Sendable {
    public let configuration: UDSClientConfiguration

    public init(configuration: UDSClientConfiguration) {
        self.configuration = configuration
    }

    public convenience init(socketPath: URL, defaultTimeout: TimeInterval = 2.0) {
        self.init(configuration: UDSClientConfiguration(socketPath: socketPath, defaultTimeout: defaultTimeout))
    }

    /// Performs `GET /v1/health` over UDS.
    public func getHealth(timeout: TimeInterval? = nil) async throws -> BridgeHealthResponse {
        try await sendJSON(method: "GET", path: "/v1/health", body: Optional<BridgeShutdownRequest>.none, timeout: timeout)
    }

    /// Synchronous bounded `GET /v1/health` helper for preflight handshake checks.
    public func getHealthBlocking(timeout: TimeInterval = 0.05) throws -> BridgeHealthResponse {
        try Self.performBlockingHTTP(
            socketURL: configuration.socketPath,
            method: "GET",
            path: "/v1/health",
            body: Optional<BridgeShutdownRequest>.none,
            timeout: timeout
        )
    }

    /// Asynchronous `POST /v1/behaviour/score` over UDS (`PHASE-E E4`).
    public func scoreBehaviour(
        _ request: BridgeBehaviourScoreRequest,
        timeout: TimeInterval? = 0.025
    ) async throws -> BridgeBehaviourScoreResponse {
        try await sendJSON(method: "POST", path: "/v1/behaviour/score", body: request, timeout: timeout)
    }

    /// Tight-timeout synchronous `POST /v1/behaviour/score` over UDS (`<= 25 ms` default).
    public func scoreBehaviourBlocking(
        _ request: BridgeBehaviourScoreRequest,
        timeout: TimeInterval = 0.025
    ) throws -> BridgeBehaviourScoreResponse {
        try Self.performBlockingHTTP(
            socketURL: configuration.socketPath,
            method: "POST",
            path: "/v1/behaviour/score",
            body: request,
            timeout: timeout
        )
    }

    /// Sends `POST /v1/cognitive/config` over UDS to synchronize routing and RAM-only API keys (`G1`).
    public func configureCognitive(
        _ request: BridgeCognitiveConfigRequest,
        timeout: TimeInterval? = nil
    ) async throws -> BridgeCognitiveHealthResponse {
        try await sendJSON(method: "POST", path: "/v1/cognitive/config", body: request, timeout: timeout)
    }

    /// Queries `GET /v1/cognitive/health` over UDS without making unsolicited cloud calls unless requested.
    public func cognitiveHealth(
        verifyNetwork: Bool = false,
        timeout: TimeInterval? = nil
    ) async throws -> BridgeCognitiveHealthResponse {
        let query = verifyNetwork ? "?verify_network=true" : ""
        return try await sendJSON(
            method: "GET",
            path: "/v1/cognitive/health\(query)",
            body: Optional<BridgeShutdownRequest>.none,
            timeout: timeout
        )
    }

    /// Requests cooperative cancellation of an active cognitive chat stream (`G3`).
    public func cancelCognitiveChat(
        requestId: String,
        timeout: TimeInterval? = 1.0
    ) async throws -> BridgeCognitiveCancelResponse {
        let encodedId = requestId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? requestId
        return try await sendJSON(
            method: "POST",
            path: "/v1/cognitive/chat/\(encodedId)/cancel",
            body: Optional<BridgeShutdownRequest>.none,
            timeout: timeout
        )
    }

    /// Streams `POST /v1/cognitive/chat` Server-Sent Events incrementally over UDS (`G2`–`G3`).
    public func streamCognitiveChat(
        _ request: BridgeCognitiveChatRequest,
        timeout: TimeInterval? = 120.0
    ) -> AsyncThrowingStream<BridgeCognitiveSSEEvent, Error> {
        let socketURL = configuration.socketPath
        let effectiveTimeout = Self.sanitizedTimeout(timeout ?? request.timeoutSeconds ?? configuration.defaultTimeout)
        let resolvedRequest: BridgeCognitiveChatRequest
        let cancelId: String
        if let provided = request.requestId?.trimmingCharacters(in: .whitespacesAndNewlines),
           !provided.isEmpty {
            resolvedRequest = request
            cancelId = provided
        } else {
            let generated = UUID().uuidString.lowercased()
            resolvedRequest = BridgeCognitiveChatRequest(
                messages: request.messages,
                requestId: generated,
                sessionId: request.sessionId,
                includeMemoryContext: request.includeMemoryContext,
                includeEmotionContext: request.includeEmotionContext,
                includeRagContext: request.includeRagContext,
                ragCollections: request.ragCollections,
                includeWebContext: request.includeWebContext,
                webResearchMode: request.webResearchMode,
                tier: request.tier,
                systemPrompt: request.systemPrompt,
                contextBlocks: request.contextBlocks,
                temperature: request.temperature,
                maxOutputTokens: request.maxOutputTokens,
                maxContextTokens: request.maxContextTokens,
                modelOverride: request.modelOverride,
                timeoutSeconds: request.timeoutSeconds,
                maxRetries: request.maxRetries,
                images: request.images,
                multimodalConsented: request.multimodalConsented
            )
            cancelId = generated
        }

        return AsyncThrowingStream { continuation in
            let streamState = SSEStreamState()
            continuation.onTermination = { @Sendable termination in
                streamState.cancel()
                if case .cancelled = termination {
                    DispatchQueue.global(qos: .userInitiated).async {
                        let encoded = cancelId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? cancelId
                        let _: BridgeCognitiveCancelResponse? = try? Self.performBlockingHTTP(
                            socketURL: socketURL,
                            method: "POST",
                            path: "/v1/cognitive/chat/\(encoded)/cancel",
                            body: Optional<BridgeShutdownRequest>.none,
                            timeout: 0.5
                        )
                    }
                }
            }

            DispatchQueue.global(qos: .userInitiated).async {
                defer { streamState.closeIfOpen() }
                Self.runCognitiveChatSSEStream(
                    socketURL: socketURL,
                    request: resolvedRequest,
                    timeout: effectiveTimeout,
                    streamState: streamState,
                    continuation: continuation
                )
            }
        }
    }

    /// Sends `POST /v1/system/shutdown` over UDS for cooperative backend termination.
    public func requestShutdown(
        reason: String = "echo_app_quit",
        timeout: TimeInterval? = nil
    ) async throws -> BridgeShutdownResponse {
        try await sendJSON(
            method: "POST",
            path: "/v1/system/shutdown",
            body: BridgeShutdownRequest(reason: reason),
            timeout: timeout
        )
    }

    // MARK: - Memory Engine UDS APIs (`PHASE-H H4`)

    public func listMemories(
        type: BridgeMemoryType,
        limit: Int = 100,
        timeout: TimeInterval? = nil
    ) async throws -> BridgeMemoryListResponse {
        try await sendJSON(
            method: "GET",
            path: "/v1/memory?memory_type=\(type.rawValue)&limit=\(max(1, min(limit, 500)))",
            body: Optional<BridgeShutdownRequest>.none,
            timeout: timeout
        )
    }

    public func searchMemories(
        query: String,
        type: BridgeMemoryType? = nil,
        limit: Int = 100,
        timeout: TimeInterval? = nil
    ) async throws -> BridgeMemorySearchResponse {
        let encodedQuery = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? query
        var path = "/v1/memory/search?query=\(encodedQuery)&limit=\(max(1, min(limit, 500)))"
        if let type {
            path += "&memory_type=\(type.rawValue)"
        }
        return try await sendJSON(
            method: "GET",
            path: path,
            body: Optional<BridgeShutdownRequest>.none,
            timeout: timeout
        )
    }

    public func createMemory(
        _ request: BridgeMemoryCreateRequest,
        timeout: TimeInterval? = nil
    ) async throws -> BridgeMemoryRecord {
        try await sendJSON(
            method: "POST",
            path: "/v1/memory",
            body: request,
            timeout: timeout
        )
    }

    public func updateMemory(
        type: BridgeMemoryType,
        id: Int,
        update: BridgeMemoryUpdateRequest,
        timeout: TimeInterval? = nil
    ) async throws -> BridgeMemoryRecord {
        try await sendJSON(
            method: "PATCH",
            path: "/v1/memory/\(type.rawValue)/\(id)",
            body: update,
            timeout: timeout
        )
    }

    public func deleteMemory(
        type: BridgeMemoryType,
        id: Int,
        timeout: TimeInterval? = nil
    ) async throws -> BridgeMemoryDeleteResponse {
        try await sendJSON(
            method: "DELETE",
            path: "/v1/memory/\(type.rawValue)/\(id)",
            body: Optional<BridgeShutdownRequest>.none,
            timeout: timeout
        )
    }

    public func recordProceduralOutcome(
        id: Int,
        succeeded: Bool,
        timeout: TimeInterval? = nil
    ) async throws -> BridgeMemoryRecord {
        try await sendJSON(
            method: "POST",
            path: "/v1/memory/procedural/\(id)/outcome",
            body: BridgeProceduralOutcomeRequest(succeeded: succeeded),
            timeout: timeout
        )
    }

    public func recallMemories(
        _ request: BridgeMemoryRecallRequest,
        timeout: TimeInterval? = nil
    ) async throws -> BridgeMemoryRecallResponse {
        try await sendJSON(
            method: "POST",
            path: "/v1/memory/recall",
            body: request,
            timeout: timeout
        )
    }

    public func listRagCollections(
        collection: String? = nil,
        limit: Int = 200,
        timeout: TimeInterval? = nil
    ) async throws -> BridgeRagCollectionsResponse {
        var components = URLComponents()
        components.path = "/v1/rag/collections"
        var queryItems: [URLQueryItem] = [URLQueryItem(name: "limit", value: String(limit))]
        if let collection, !collection.isEmpty {
            queryItems.append(URLQueryItem(name: "collection", value: collection))
        }
        components.queryItems = queryItems
        let route = components.string ?? "/v1/rag/collections"
        return try await sendJSON(
            method: "GET",
            path: route,
            body: Optional<BridgeShutdownRequest>.none,
            timeout: timeout
        )
    }

    public func ingestRagPath(
        _ request: BridgeRagIngestRequest,
        timeout: TimeInterval? = nil
    ) async throws -> BridgeRagIngestResponse {
        try await sendJSON(
            method: "POST",
            path: "/v1/rag/ingest",
            body: request,
            timeout: timeout ?? 30.0
        )
    }

    public func deleteRagSource(
        id: Int,
        timeout: TimeInterval? = nil
    ) async throws -> BridgeRagDeleteResponse {
        try await sendJSON(
            method: "DELETE",
            path: "/v1/rag/sources/\(id)",
            body: Optional<BridgeShutdownRequest>.none,
            timeout: timeout
        )
    }

    public func reindexRag(
        _ request: BridgeRagReindexRequest = BridgeRagReindexRequest(),
        timeout: TimeInterval? = nil
    ) async throws -> BridgeRagReindexResponse {
        try await sendJSON(
            method: "POST",
            path: "/v1/rag/reindex",
            body: request,
            timeout: timeout ?? 30.0
        )
    }

    public func searchRag(
        _ request: BridgeRagSearchRequest,
        timeout: TimeInterval? = nil
    ) async throws -> BridgeRagSearchResponse {
        try await sendJSON(
            method: "POST",
            path: "/v1/rag/search",
            body: request,
            timeout: timeout
        )
    }

    /// Fetches all active clamped Stage 3 behaviour policy deltas from `echo_core` (`PHASE-J J2`).
    public func fetchPolicyDeltas(
        contextScope: String? = nil,
        limit: Int = 200,
        timeout: TimeInterval? = nil
    ) async throws -> BridgePolicyDeltasListResponse {
        var queryItems: [String] = ["limit=\(max(1, min(1000, limit)))"]
        if let contextScope, !contextScope.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let encoded = contextScope.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? contextScope
            queryItems.append("context_scope=\(encoded)")
        }
        let route = "/v1/learning/deltas?\(queryItems.joined(separator: "&"))"
        return try await sendJSON(
            method: "GET",
            path: route,
            body: Optional<BridgeShutdownRequest>.none,
            timeout: timeout
        )
    }

    /// Applies a natural-language or desktop-signal feedback item and returns persisted deltas (`PHASE-J J2`).
    public func applyLearningFeedback(
        _ request: BridgeLearningApplyRequest,
        timeout: TimeInterval? = nil
    ) async throws -> BridgeLearningApplyResponse {
        try await sendJSON(
            method: "POST",
            path: "/v1/learning/apply",
            body: request,
            timeout: timeout
        )
    }

    /// Lists Rapid Learning audit events from `echo_core` (`PHASE-J J3`).
    public func fetchLearningEvents(
        feedbackType: String? = nil,
        targetDomain: String? = nil,
        includeReverted: Bool = true,
        limit: Int = 100,
        timeout: TimeInterval? = nil
    ) async throws -> BridgeLearningEventsListResponse {
        var queryItems: [String] = [
            "include_reverted=\(includeReverted ? "true" : "false")",
            "limit=\(max(1, min(1000, limit)))",
        ]
        if let feedbackType, !feedbackType.isEmpty {
            let encoded = feedbackType.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? feedbackType
            queryItems.append("feedback_type=\(encoded)")
        }
        if let targetDomain, !targetDomain.isEmpty {
            let encoded = targetDomain.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? targetDomain
            queryItems.append("target_domain=\(encoded)")
        }
        let route = "/v1/learning/events?\(queryItems.joined(separator: "&"))"
        return try await sendJSON(
            method: "GET",
            path: route,
            body: Optional<BridgeShutdownRequest>.none,
            timeout: timeout
        )
    }

    /// Rolls back a persisted Rapid Learning event atomically (`PHASE-J J3`).
    public func rollbackLearningEvent(
        id: Int,
        timeout: TimeInterval? = nil
    ) async throws -> BridgeLearningRollbackResponse {
        try await sendJSON(
            method: "POST",
            path: "/v1/learning/events/\(id)/rollback",
            body: Optional<BridgeShutdownRequest>.none,
            timeout: timeout
        )
    }

    /// Fetches the persisted 8-trait PersonalityProfile & Swift behaviour priors (`PHASE-K K1`).
    public func fetchPersonalityState(
        timeout: TimeInterval? = nil
    ) async throws -> BridgePersonalityStateResponse {
        try await sendJSON(
            method: "GET",
            path: "/v1/personality",
            body: Optional<BridgeShutdownRequest>.none,
            timeout: timeout
        )
    }

    /// Updates the active PersonalityProfile / preset & broadcasts `personality.updated` (`K1`).
    public func updatePersonalityState(
        _ request: BridgePersonalityUpdateRequest,
        timeout: TimeInterval? = nil
    ) async throws -> BridgePersonalityStateResponse {
        try await sendJSON(
            method: "PUT",
            path: "/v1/personality",
            body: request,
            timeout: timeout
        )
    }

    /// Transcribes in-memory PCM samples via optional backend `VoiceService` (`PHASE-L L2`).
    public func transcribeVoice(
        _ request: BridgeVoiceTranscribeRequest,
        timeout: TimeInterval? = nil
    ) async throws -> BridgeVoiceTranscribeResponse {
        try await sendJSON(
            method: "POST",
            path: "/v1/voice/transcribe",
            body: request,
            timeout: timeout
        )
    }

    /// Synthesizes RAM WAV audio for a text utterance via optional backend `TTSService` (`PHASE-L L3`).
    public func synthesizeVoice(
        _ request: BridgeVoiceSynthesizeRequest,
        timeout: TimeInterval? = nil
    ) async throws -> BridgeVoiceSynthesizeResponse {
        try await sendJSON(
            method: "POST",
            path: "/v1/voice/synthesize",
            body: request,
            timeout: timeout
        )
    }

    /// Records a strictly non-content perception audit event in SQLite v8 (`PHASE-M M4`).
    public func recordPerceptionAuditEvent(
        _ request: BridgePerceptionAuditEventRequest,
        timeout: TimeInterval? = nil
    ) async throws -> BridgePerceptionAuditEntry {
        try await sendJSON(
            method: "POST",
            path: "/v1/perception/audit",
            body: request,
            timeout: timeout
        )
    }

    /// Lists recent strictly non-content perception audit events from SQLite v8 (`PHASE-M M4`).
    public func fetchPerceptionAuditEvents(
        limit: Int = 50,
        timeout: TimeInterval? = nil
    ) async throws -> BridgePerceptionAuditListResponse {
        let clampedLimit = max(1, min(500, limit))
        return try await sendJSON(
            method: "GET",
            path: "/v1/perception/audit?limit=\(clampedLimit)",
            body: Optional<BridgeShutdownRequest>.none,
            timeout: timeout
        )
    }

    /// Fetches active pending Tier 2/3 tool approval requests from `echo_core` (`PHASE-N N2`).
    public func fetchPendingApprovals(
        timeout: TimeInterval? = nil
    ) async throws -> BridgeAgentApprovalRequestListResponse {
        try await sendJSON(
            method: "GET",
            path: "/v1/agent/approvals",
            body: Optional<BridgeShutdownRequest>.none,
            timeout: timeout
        )
    }

    /// Submits a user Approve or Deny decision for a pending agent action (`PHASE-N N2`).
    public func submitAgentApproval(
        _ request: BridgeAgentApproveRequest,
        timeout: TimeInterval? = nil
    ) async throws -> BridgeAgentApproveResponse {
        try await sendJSON(
            method: "POST",
            path: "/v1/agent/approve",
            body: request,
            timeout: timeout
        )
    }

    /// Plans and launches a multi-step agent task over UDS (`PHASE-N N3`).
    public func runAgentTask(
        _ request: BridgeAgentRunRequest,
        timeout: TimeInterval? = nil
    ) async throws -> BridgeAgentTaskResponse {
        try await sendJSON(
            method: "POST",
            path: "/v1/agent/run",
            body: request,
            timeout: timeout ?? 30.0
        )
    }

    /// Runs Stage DL-3 sub-5ms neural intent, tool & slot classification over UDS.
    public func classifyIntent(
        _ request: BridgeRouteClassifyRequest,
        timeout: TimeInterval? = nil
    ) async throws -> BridgeRouteClassifyResponse {
        try await sendJSON(
            method: "POST",
            path: "/v1/routing/classify",
            body: request,
            timeout: timeout ?? 1.0
        )
    }

    /// Runs the unified Stage DL-4 offline Deep Learning bench across DL-1..DL-3 over UDS.
    public func fetchDLBenchmark(
        fast: Bool = true,
        timeout: TimeInterval? = nil
    ) async throws -> BridgeDLBenchResponse {
        try await sendJSON(
            method: "GET",
            path: "/v1/dl/bench?fast=\(fast ? "true" : "false")",
            body: Optional<BridgeShutdownRequest>.none,
            timeout: timeout ?? 30.0
        )
    }

    /// Triggers a gated continual learning replay & non-regression cycle (`Stage DL-4`).
    public func runContinualLearning(
        _ request: BridgeDLContinualRequest = BridgeDLContinualRequest(),
        timeout: TimeInterval? = nil
    ) async throws -> BridgeDLContinualResponse {
        try await sendJSON(
            method: "POST",
            path: "/v1/dl/continual/run",
            body: request,
            timeout: timeout ?? 60.0
        )
    }

    /// Fetches pending replay counts and continual-learning cycle history over UDS (`V2.6`).
    public func fetchContinualHistory(
        limit: Int = 12,
        timeout: TimeInterval? = nil
    ) async throws -> BridgeDLContinualHistoryResponse {
        let clamped = max(1, min(limit, 50))
        return try await sendJSON(
            method: "GET",
            path: "/v1/dl/continual/history?limit=\(clamped)",
            body: Optional<BridgeShutdownRequest>.none,
            timeout: timeout ?? 10.0
        )
    }

    /// Cancels an active or approval-waiting agent task cleanly over UDS (`PHASE-N N3`).
    public func cancelAgentTask(
        taskId: String,
        timeout: TimeInterval? = nil
    ) async throws -> BridgeAgentTaskResponse {
        let encoded = taskId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? taskId
        return try await sendJSON(
            method: "POST",
            path: "/v1/agent/tasks/\(encoded)/cancel",
            body: Optional<BridgeShutdownRequest>.none,
            timeout: timeout
        )
    }

    /// Sends a typed JSON HTTP/1.1 request over the configured Unix Domain Socket and decodes the JSON response.
    public func sendJSON<RequestBody: Encodable & Sendable, ResponseBody: Decodable & Sendable>(
        method: String,
        path: String,
        body: RequestBody? = nil,
        timeout: TimeInterval? = nil
    ) async throws -> ResponseBody {
        let socketURL = configuration.socketPath
        let effectiveTimeout = timeout ?? configuration.defaultTimeout

        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let result: ResponseBody = try Self.performBlockingHTTP(
                        socketURL: socketURL,
                        method: method,
                        path: path,
                        body: body,
                        timeout: effectiveTimeout
                    )
                    continuation.resume(returning: result)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    /// Connects a WebSocket `/v1/events` stream over the Unix Domain Socket.
    public func openEventStream(
        path: String = "/v1/events",
        timeout: TimeInterval? = nil,
        onEvent: @escaping @Sendable (BridgeEventMessage) -> Void,
        onDisconnect: (@Sendable (Error?) -> Void)? = nil
    ) async throws -> UDSEventStreamTask {
        let socketURL = configuration.socketPath
        let effectiveTimeout = timeout ?? configuration.defaultTimeout

        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                do {
                    let fd = try Self.openConnectedSocket(socketURL: socketURL)
                    do {
                        let initialRemainder = try Self.performWebSocketUpgrade(
                            fd: fd,
                            path: path,
                            timeout: effectiveTimeout
                        )
                        let task = UDSEventStreamTask(
                            fd: fd,
                            initialBuffer: initialRemainder,
                            onEvent: onEvent,
                            onDisconnect: onDisconnect
                        )
                        continuation.resume(returning: task)
                    } catch {
                        Darwin.close(fd)
                        throw error
                    }
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    // MARK: - POSIX UDS HTTP/1.1 & WS Helpers

    private static func openConnectedSocket(socketURL: URL) throws -> Int32 {
        let resolvedPath = socketURL.path
        let utf8Bytes = Array(resolvedPath.utf8)
        let maxSunPath = MemoryLayout.size(ofValue: sockaddr_un().sun_path) - 1
        guard !utf8Bytes.isEmpty && utf8Bytes.count <= maxSunPath else {
            throw UDSClientError.invalidSocketPath(
                "Path length \(utf8Bytes.count) exceeds limit \(maxSunPath): \(resolvedPath)"
            )
        }

        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw UDSClientError.connectionFailed(String(cString: strerror(errno)))
        }

        var noSigPipe: Int32 = 1
        Darwin.setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &addr.sun_path) { rawPtr in
            rawPtr.initializeMemory(as: UInt8.self, repeating: 0)
            for (index, byte) in utf8Bytes.enumerated() {
                rawPtr[index] = byte
            }
        }

        let connectResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPtr in
                Darwin.connect(fd, sockaddrPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connectResult == 0 else {
            let errText = String(cString: strerror(errno))
            Darwin.close(fd)
            throw UDSClientError.connectionFailed("\(errText) (\(resolvedPath))")
        }
        return fd
    }

    private static func performBlockingHTTP<RequestBody: Encodable, ResponseBody: Decodable>(
        socketURL: URL,
        method: String,
        path: String,
        body: RequestBody?,
        timeout: TimeInterval
    ) throws -> ResponseBody {
        let fd = try openConnectedSocket(socketURL: socketURL)
        defer { Darwin.close(fd) }

        var bodyData = Data()
        if let body {
            bodyData = try JSONEncoder().encode(body)
        }

        var headerLines = [
            "\(method) \(path) HTTP/1.1",
            "Host: echo.local",
            "Accept: application/json",
            "Connection: close",
        ]
        if !bodyData.isEmpty {
            headerLines.append("Content-Type: application/json")
            headerLines.append("Content-Length: \(bodyData.count)")
        } else if method.uppercased() == "POST" {
            headerLines.append("Content-Length: 0")
        }
        let headerString = headerLines.joined(separator: "\r\n") + "\r\n\r\n"
        var requestData = Data(headerString.utf8)
        requestData.append(bodyData)

        let deadline = Date().addingTimeInterval(timeout)
        try writeAll(fd: fd, data: requestData, deadline: deadline)
        let rawResponse = try readHTTPResponse(fd: fd, deadline: deadline)

        guard (200...299).contains(rawResponse.statusCode) else {
            let envelope = try? JSONDecoder().decode(BridgeErrorEnvelope.self, from: rawResponse.body)
            throw UDSClientError.serverError(statusCode: rawResponse.statusCode, envelope: envelope)
        }

        do {
            return try JSONDecoder().decode(ResponseBody.self, from: rawResponse.body)
        } catch {
            throw UDSClientError.decodingFailed(error.localizedDescription)
        }
    }

    private static func performWebSocketUpgrade(
        fd: Int32,
        path: String,
        timeout: TimeInterval
    ) throws -> Data {
        var nonceBytes = [UInt8](repeating: 0, count: 16)
        for i in 0..<16 {
            nonceBytes[i] = UInt8.random(in: 0...255)
        }
        let key = Data(nonceBytes).base64EncodedString()
        let requestLines = [
            "GET \(path) HTTP/1.1",
            "Host: echo.local",
            "Upgrade: websocket",
            "Connection: Upgrade",
            "Sec-WebSocket-Key: \(key)",
            "Sec-WebSocket-Version: 13",
            "",
            "",
        ].joined(separator: "\r\n")

        let deadline = Date().addingTimeInterval(timeout)
        try writeAll(fd: fd, data: Data(requestLines.utf8), deadline: deadline)

        var buffer = Data()
        let separator = Data("\r\n\r\n".utf8)
        while buffer.range(of: separator) == nil {
            let chunk = try recvChunk(fd: fd, deadline: deadline)
            if chunk.isEmpty {
                throw UDSClientError.malformedResponse("EOF during WebSocket handshake")
            }
            buffer.append(chunk)
        }

        let splitRange = buffer.range(of: separator)!
        let headerText = String(decoding: buffer[..<splitRange.lowerBound], as: UTF8.self)
        guard headerText.starts(with: "HTTP/1.1 101") else {
            throw UDSClientError.malformedResponse("Expected 101 Switching Protocols, got: \(headerText)")
        }
        return Data(buffer[splitRange.upperBound...])
    }

    private static func writeAll(fd: Int32, data: Data, deadline: Date) throws {
        var offset = 0
        try data.withUnsafeBytes { rawBuffer in
            guard let base = rawBuffer.baseAddress else { return }
            while offset < data.count {
                let remainingMs = Int32(max(1, Int(deadline.timeIntervalSinceNow * 1000.0)))
                if deadline.timeIntervalSinceNow <= 0 {
                    throw UDSClientError.timeout
                }
                var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
                let ready = Darwin.poll(&pfd, 1, remainingMs)
                if ready == 0 { throw UDSClientError.timeout }
                if ready < 0 {
                    if errno == EINTR { continue }
                    throw UDSClientError.connectionFailed(String(cString: strerror(errno)))
                }
                let sent = Darwin.send(fd, base.advanced(by: offset), data.count - offset, 0)
                if sent <= 0 {
                    throw UDSClientError.connectionFailed(String(cString: strerror(errno)))
                }
                offset += sent
            }
        }
    }

    private static func recvChunk(fd: Int32, deadline: Date) throws -> Data {
        while true {
            let remainingMs = Int32(max(1, Int(deadline.timeIntervalSinceNow * 1000.0)))
            if deadline.timeIntervalSinceNow <= 0 {
                throw UDSClientError.timeout
            }
            var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let ready = Darwin.poll(&pfd, 1, remainingMs)
            if ready == 0 { throw UDSClientError.timeout }
            if ready < 0 {
                if errno == EINTR { continue }
                throw UDSClientError.connectionFailed(String(cString: strerror(errno)))
            }
            var buf = [UInt8](repeating: 0, count: 4096)
            let n = Darwin.recv(fd, &buf, buf.count, 0)
            if n < 0 {
                if errno == EINTR { continue }
                throw UDSClientError.connectionFailed(String(cString: strerror(errno)))
            }
            return Data(buf[0..<n])
        }
    }

    private struct HTTPResponseHead {
        let statusCode: Int
        let contentLength: Int?
        let isChunked: Bool
        let remainder: Data
    }

    private static func readHTTPResponseHead(fd: Int32, deadline: Date) throws -> HTTPResponseHead {
        var buffer = Data()
        let separator = Data("\r\n\r\n".utf8)
        while buffer.range(of: separator) == nil {
            let chunk = try recvChunk(fd: fd, deadline: deadline)
            if chunk.isEmpty {
                throw UDSClientError.malformedResponse("EOF before HTTP headers completed")
            }
            buffer.append(chunk)
        }

        let headerEnd = buffer.range(of: separator)!
        let headerString = String(decoding: buffer[..<headerEnd.lowerBound], as: UTF8.self)
        let lines = headerString.components(separatedBy: "\r\n")
        guard let statusLine = lines.first else {
            throw UDSClientError.malformedResponse("Missing HTTP status line")
        }
        let statusParts = statusLine.split(separator: " ", maxSplits: 2)
        guard statusParts.count >= 2, let statusCode = Int(statusParts[1]) else {
            throw UDSClientError.malformedResponse("Invalid status line: \(statusLine)")
        }

        var contentLength: Int?
        var isChunked = false
        for line in lines.dropFirst() {
            if let colon = line.firstIndex(of: ":") {
                let name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                if name == "content-length", let len = Int(value) {
                    contentLength = len
                } else if name == "transfer-encoding", value.lowercased().contains("chunked") {
                    isChunked = true
                }
            }
        }

        return HTTPResponseHead(
            statusCode: statusCode,
            contentLength: contentLength,
            isChunked: isChunked,
            remainder: Data(buffer[headerEnd.upperBound...])
        )
    }

    private static func readHTTPResponse(fd: Int32, deadline: Date) throws -> (statusCode: Int, body: Data) {
        let head = try readHTTPResponseHead(fd: fd, deadline: deadline)
        let body = try readHTTPBody(fd: fd, head: head, deadline: deadline)
        return (head.statusCode, body)
    }

    private static func readHTTPBody(
        fd: Int32,
        head: HTTPResponseHead,
        deadline: Date
    ) throws -> Data {
        var bodyBuffer = head.remainder
        if let expectedLen = head.contentLength {
            while bodyBuffer.count < expectedLen {
                let chunk = try recvChunk(fd: fd, deadline: deadline)
                if chunk.isEmpty { break }
                bodyBuffer.append(chunk)
            }
            return Data(bodyBuffer.prefix(expectedLen))
        }

        if head.isChunked {
            var decoder = ChunkedStreamDecoder()
            var decoded = try decoder.append(bodyBuffer)
            while !decoder.isFinished {
                let chunk = try recvChunk(fd: fd, deadline: deadline)
                if chunk.isEmpty { break }
                decoded.append(try decoder.append(chunk))
            }
            return decoded
        }

        while true {
            let chunk = try recvChunk(fd: fd, deadline: deadline)
            if chunk.isEmpty { break }
            bodyBuffer.append(chunk)
        }
        return bodyBuffer
    }

    private static func sanitizedTimeout(_ timeout: TimeInterval) -> TimeInterval {
        timeout.isFinite ? min(max(0.01, timeout), 300.0) : 30.0
    }

    private static func runCognitiveChatSSEStream(
        socketURL: URL,
        request: BridgeCognitiveChatRequest,
        timeout: TimeInterval,
        streamState: SSEStreamState,
        continuation: AsyncThrowingStream<BridgeCognitiveSSEEvent, Error>.Continuation
    ) {
        do {
            let fd = try openConnectedSocket(socketURL: socketURL)
            guard streamState.setFD(fd) else {
                Darwin.close(fd)
                continuation.finish()
                return
            }

            let bodyData = try JSONEncoder().encode(request)
            let headerLines = [
                "POST /v1/cognitive/chat HTTP/1.1",
                "Host: echo.local",
                "Accept: text/event-stream",
                "Content-Type: application/json",
                "Content-Length: \(bodyData.count)",
                "Connection: close",
            ]
            var requestData = Data((headerLines.joined(separator: "\r\n") + "\r\n\r\n").utf8)
            requestData.append(bodyData)

            let handshakeDeadline = Date().addingTimeInterval(timeout)
            try writeAll(fd: fd, data: requestData, deadline: handshakeDeadline)

            let head = try readHTTPResponseHead(fd: fd, deadline: handshakeDeadline)
            if head.statusCode >= 400 {
                let errorBody = try readHTTPBody(fd: fd, head: head, deadline: handshakeDeadline)
                let envelope = try? JSONDecoder().decode(BridgeErrorEnvelope.self, from: errorBody)
                throw UDSClientError.serverError(statusCode: head.statusCode, envelope: envelope)
            }
            guard (200...299).contains(head.statusCode) else {
                throw UDSClientError.malformedResponse(
                    "Unexpected HTTP status \(head.statusCode) for SSE stream"
                )
            }

            var chunkDecoder = ChunkedStreamDecoder()
            var sseParser = SSEEventParser()
            var rawBuffer = head.remainder
            var remainingExpected = head.contentLength

            while !streamState.isCancelled {
                if !rawBuffer.isEmpty {
                    let sseBytes: Data
                    var streamReachedEOF = false

                    if head.isChunked {
                        sseBytes = try chunkDecoder.append(rawBuffer)
                        streamReachedEOF = chunkDecoder.isFinished
                    } else if let expected = remainingExpected {
                        let take = min(expected, rawBuffer.count)
                        sseBytes = Data(rawBuffer.prefix(take))
                        remainingExpected = expected - take
                        streamReachedEOF = (remainingExpected == 0)
                    } else {
                        sseBytes = rawBuffer
                    }
                    rawBuffer.removeAll(keepingCapacity: true)

                    if !sseBytes.isEmpty {
                        let events = try sseParser.append(sseBytes)
                        for event in events {
                            if streamState.isCancelled {
                                continuation.finish()
                                return
                            }
                            continuation.yield(event)
                        }
                    }

                    if streamReachedEOF {
                        continuation.finish()
                        return
                    }
                }

                let readDeadline = Date().addingTimeInterval(timeout)
                let nextChunk = try recvChunk(fd: fd, deadline: readDeadline)
                if nextChunk.isEmpty {
                    continuation.finish()
                    return
                }
                rawBuffer = nextChunk
            }

            continuation.finish()
        } catch {
            if streamState.isCancelled {
                continuation.finish()
            } else {
                continuation.finish(throwing: error)
            }
        }
    }
}

private final class SSEStreamState: @unchecked Sendable {
    private let lock = NSLock()
    private var fd: Int32 = -1
    private var cancelled = false

    var isCancelled: Bool {
        lock.withLock { cancelled }
    }

    func setFD(_ newFD: Int32) -> Bool {
        lock.withLock {
            guard !cancelled else { return false }
            fd = newFD
            return true
        }
    }

    func cancel() {
        let fdToClose: Int32 = lock.withLock {
            cancelled = true
            let current = fd
            fd = -1
            return current
        }
        if fdToClose >= 0 {
            Darwin.shutdown(fdToClose, SHUT_RDWR)
            Darwin.close(fdToClose)
        }
    }

    func closeIfOpen() {
        let fdToClose: Int32 = lock.withLock {
            let current = fd
            fd = -1
            return current
        }
        if fdToClose >= 0 {
            Darwin.close(fdToClose)
        }
    }
}

private struct ChunkedStreamDecoder {
    private enum State {
        case readingSize
        case readingData(remaining: Int)
        case readingDataCRLF
        case readingTrailers
        case finished
    }

    private var state: State = .readingSize
    private var buffer = Data()

    var isFinished: Bool {
        if case .finished = state { return true }
        return false
    }

    mutating func append(_ input: Data) throws -> Data {
        guard !isFinished, !input.isEmpty else { return Data() }
        buffer.append(input)
        var output = Data()
        let crlf = Data("\r\n".utf8)

        loop: while !isFinished {
            switch state {
            case .readingSize:
                guard let lineEnd = buffer.range(of: crlf) else {
                    break loop
                }
                let sizeLine = String(decoding: buffer[..<lineEnd.lowerBound], as: UTF8.self)
                buffer.removeSubrange(buffer.startIndex..<lineEnd.upperBound)
                let hexPart = sizeLine.split(separator: ";", maxSplits: 1).first?
                    .trimmingCharacters(in: .whitespaces) ?? ""
                guard let chunkSize = Int(hexPart, radix: 16), chunkSize >= 0 else {
                    throw UDSClientError.malformedResponse("Invalid chunked size header: '\(sizeLine)'")
                }
                if chunkSize == 0 {
                    state = .readingTrailers
                } else {
                    state = .readingData(remaining: chunkSize)
                }

            case .readingData(let remaining):
                guard !buffer.isEmpty else { break loop }
                let take = min(remaining, buffer.count)
                let endIdx = buffer.index(buffer.startIndex, offsetBy: take)
                output.append(buffer[buffer.startIndex..<endIdx])
                buffer.removeSubrange(buffer.startIndex..<endIdx)
                let left = remaining - take
                if left == 0 {
                    state = .readingDataCRLF
                } else {
                    state = .readingData(remaining: left)
                }

            case .readingDataCRLF:
                guard !buffer.isEmpty else { break loop }
                if buffer.first == 0x0A {
                    buffer.removeFirst(1)
                    state = .readingSize
                } else if buffer.count >= 2 {
                    if buffer.prefix(2) == crlf {
                        buffer.removeFirst(2)
                        state = .readingSize
                    } else {
                        throw UDSClientError.malformedResponse("Missing CRLF after chunk payload")
                    }
                } else if buffer.first != 0x0D {
                    throw UDSClientError.malformedResponse("Invalid delimiter after chunk payload")
                } else {
                    break loop
                }

            case .readingTrailers:
                while let lineEnd = buffer.range(of: crlf) {
                    let isEmptyLine = lineEnd.lowerBound == buffer.startIndex
                    buffer.removeSubrange(buffer.startIndex..<lineEnd.upperBound)
                    if isEmptyLine {
                        state = .finished
                        break loop
                    }
                }
                break loop

            case .finished:
                break loop
            }
        }

        return output
    }
}

private struct SSEEventParser {
    private var lineBuffer = Data()
    private var currentEventName: String?
    private var currentDataLines: [String] = []
    private let decoder = JSONDecoder()

    mutating func append(_ chunk: Data) throws -> [BridgeCognitiveSSEEvent] {
        guard !chunk.isEmpty else { return [] }
        lineBuffer.append(chunk)
        var events: [BridgeCognitiveSSEEvent] = []

        let lf: UInt8 = 0x0A
        while let newlineIndex = lineBuffer.firstIndex(of: lf) {
            var lineData = lineBuffer[lineBuffer.startIndex..<newlineIndex]
            if lineData.last == 0x0D {
                lineData = lineData.dropLast()
            }
            lineBuffer.removeSubrange(lineBuffer.startIndex...newlineIndex)

            let line = String(decoding: lineData, as: UTF8.self)
            if let event = try processLine(line) {
                events.append(event)
            }
        }
        return events
    }

    private mutating func processLine(_ line: String) throws -> BridgeCognitiveSSEEvent? {
        if line.isEmpty {
            defer {
                currentEventName = nil
                currentDataLines.removeAll(keepingCapacity: true)
            }
            guard !currentDataLines.isEmpty else {
                return nil
            }
            let payloadText = currentDataLines.joined(separator: "\n")
            let eventName = currentEventName ?? "message"
            return try decodeEvent(name: eventName, payloadText: payloadText)
        }

        if line.hasPrefix(":") {
            return nil
        }

        let field: String
        let value: String
        if let colonIndex = line.firstIndex(of: ":") {
            field = String(line[..<colonIndex])
            let afterColon = line[line.index(after: colonIndex)...]
            value = afterColon.hasPrefix(" ") ? String(afterColon.dropFirst()) : String(afterColon)
        } else {
            field = line
            value = ""
        }

        switch field {
        case "event":
            currentEventName = value
        case "data":
            currentDataLines.append(value)
        default:
            break
        }
        return nil
    }

    private func decodeEvent(name: String, payloadText: String) throws -> BridgeCognitiveSSEEvent? {
        let payloadData = Data(payloadText.utf8)
        do {
            switch name {
            case "metadata":
                return .metadata(try decoder.decode(BridgeCognitiveMetadataEvent.self, from: payloadData))
            case "token":
                return .token(try decoder.decode(BridgeCognitiveTokenEvent.self, from: payloadData))
            case "done":
                return .done(try decoder.decode(BridgeCognitiveDoneEvent.self, from: payloadData))
            case "error":
                return .error(try decoder.decode(BridgeCognitiveErrorEvent.self, from: payloadData))
            default:
                return nil
            }
        } catch {
            throw UDSClientError.decodingFailed(
                "SSE '\(name)' payload decoding failed: \(error.localizedDescription)"
            )
        }
    }
}
