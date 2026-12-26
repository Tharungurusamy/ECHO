import EchoBehaviour
import Foundation

/// Sendable JSON value union for structured UDS event payloads across Swift <-> Python (`PHASE-F F3`).
public enum BridgeJSONValue: Codable, Equatable, Sendable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case array([BridgeJSONValue])
    case object([String: BridgeJSONValue])
    case null

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let boolVal = try? container.decode(Bool.self) {
            self = .bool(boolVal)
        } else if let doubleVal = try? container.decode(Double.self) {
            self = .number(doubleVal)
        } else if let stringVal = try? container.decode(String.self) {
            self = .string(stringVal)
        } else if let arrayVal = try? container.decode([BridgeJSONValue].self) {
            self = .array(arrayVal)
        } else if let objectVal = try? container.decode([String: BridgeJSONValue].self) {
            self = .object(objectVal)
        } else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Unsupported JSON value in BridgeJSONValue"
            )
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let s): try container.encode(s)
        case .number(let n): try container.encode(n)
        case .bool(let b): try container.encode(b)
        case .array(let a): try container.encode(a)
        case .object(let o): try container.encode(o)
        case .null: try container.encodeNil()
        }
    }

    public var displayString: String {
        switch self {
        case .string(let s):
            return s
        case .number(let n):
            return n.rounded() == n ? String(Int64(n)) : String(n)
        case .bool(let b):
            return b ? "true" : "false"
        case .array(let items):
            return "[" + items.map(\.displayString).joined(separator: ", ") + "]"
        case .object(let map):
            let pairs = map.keys.sorted().compactMap { key in
                map[key].map { "\(key): \($0.displayString)" }
            }
            return "{" + pairs.joined(separator: ", ") + "}"
        case .null:
            return "null"
        }
    }

    public var stringValue: String? {
        if case .string(let s) = self { return s }
        return nil
    }

    public var doubleValue: Double? {
        if case .number(let n) = self { return n }
        return nil
    }

    public var intValue: Int? {
        if case .number(let n) = self { return Int(n) }
        return nil
    }

    public var boolValue: Bool? {
        if case .bool(let b) = self { return b }
        return nil
    }
}

public struct BridgeErrorDetail: Codable, Equatable, Sendable {
    public let code: String
    public let message: String
    public let requestId: String?
    public let details: [String: BridgeJSONValue]?

    enum CodingKeys: String, CodingKey {
        case code
        case message
        case requestId = "request_id"
        case details
    }
}

public struct BridgeErrorEnvelope: Codable, Equatable, Sendable {
    public let error: BridgeErrorDetail
}

public struct BridgeSubsystemStatus: Codable, Equatable, Sendable {
    public let name: String
    public let status: String
    public let detail: String?
}

public struct BridgeHealthResponse: Codable, Equatable, Sendable {
    public let status: String
    public let version: String
    public let pythonVersion: String
    public let pid: Int
    public let parentPid: Int?
    public let uptimeSeconds: Double
    public let dataDir: String
    public let socketPath: String
    public let subsystems: [BridgeSubsystemStatus]

    enum CodingKeys: String, CodingKey {
        case status
        case version
        case pythonVersion = "python_version"
        case pid
        case parentPid = "parent_pid"
        case uptimeSeconds = "uptime_seconds"
        case dataDir = "data_dir"
        case socketPath = "socket_path"
        case subsystems
    }
}

public struct BridgeShutdownRequest: Codable, Equatable, Sendable {
    public let reason: String

    public init(reason: String = "echo_app_quit") {
        self.reason = reason
    }
}

public struct BridgeShutdownResponse: Codable, Equatable, Sendable {
    public let accepted: Bool
    public let status: String
    public let reason: String
}

public struct BridgeEventMessage: Codable, Equatable, Sendable {
    public let type: String
    public let timestamp: String
    public let sequence: Int
    public let payload: [String: BridgeJSONValue]

    public init(
        type: String,
        timestamp: String,
        sequence: Int,
        payload: [String: BridgeJSONValue]
    ) {
        self.type = type
        self.timestamp = timestamp
        self.sequence = sequence
        self.payload = payload
    }
}

public struct BridgeBehaviourScoreRequest: Codable, Equatable, Sendable {
    public let schemaVersion: Int
    public let schemaHash: String
    public let features: [Double]
    public let policyMode: String
    public let shadowMode: Bool

    enum CodingKeys: String, CodingKey {
        case schemaVersion = "schema_version"
        case schemaHash = "schema_hash"
        case features
        case policyMode = "policy_mode"
        case shadowMode = "shadow_mode"
    }

    public init(
        schemaVersion: Int = 1,
        schemaHash: String,
        features: [Double],
        policyMode: String = "mlp",
        shadowMode: Bool = false
    ) {
        self.schemaVersion = schemaVersion
        self.schemaHash = schemaHash
        self.features = features
        self.policyMode = policyMode
        self.shadowMode = shadowMode
    }
}

public struct BridgeRankedBehaviourPrediction: Codable, Equatable, Sendable {
    public let behaviourId: String
    public let probability: Double

    enum CodingKeys: String, CodingKey {
        case behaviourId = "behaviour_id"
        case probability
    }
}

public struct BridgeBehaviourScoreResponse: Codable, Equatable, Sendable {
    public let modelVersion: String
    public let schemaVersion: Int
    public let schemaHash: String
    public let topBehaviour: String
    public let confidence: Double
    public let scores: [String: Double]
    public let ranked: [BridgeRankedBehaviourPrediction]
    public let inferenceMs: Double
    public let policyUsed: String?
    public let shadowPolicy: String?
    public let shadowTopBehaviour: String?
    public let shadowAgreed: Bool?

    enum CodingKeys: String, CodingKey {
        case modelVersion = "model_version"
        case schemaVersion = "schema_version"
        case schemaHash = "schema_hash"
        case topBehaviour = "top_behaviour"
        case confidence
        case scores
        case ranked
        case inferenceMs = "inference_ms"
        case policyUsed = "policy_used"
        case shadowPolicy = "shadow_policy"
        case shadowTopBehaviour = "shadow_top_behaviour"
        case shadowAgreed = "shadow_agreed"
    }
}

/// Outbound cognitive routing + optional Keychain API key sync sent over UDS to `echo_core` (`G1`).
/// Credentials reside strictly in memory on both sides and are never written to disk or logs.
public struct BridgeCognitiveConfigRequest: Codable, Equatable, Sendable {
    public let provider: String?
    public let defaultTier: String?
    public let fastModel: String?
    public let reasoningModel: String?
    public let baseUrl: String?
    public let apiKey: String?
    public let clearApiKey: Bool
    public let fallbackProvider: String?
    public let fallbackFastModel: String?
    public let fallbackReasoningModel: String?
    public let fallbackBaseUrl: String?
    public let fallbackApiKey: String?
    public let clearFallbackApiKey: Bool

    enum CodingKeys: String, CodingKey {
        case provider
        case defaultTier = "default_tier"
        case fastModel = "fast_model"
        case reasoningModel = "reasoning_model"
        case baseUrl = "base_url"
        case apiKey = "api_key"
        case clearApiKey = "clear_api_key"
        case fallbackProvider = "fallback_provider"
        case fallbackFastModel = "fallback_fast_model"
        case fallbackReasoningModel = "fallback_reasoning_model"
        case fallbackBaseUrl = "fallback_base_url"
        case fallbackApiKey = "fallback_api_key"
        case clearFallbackApiKey = "clear_fallback_api_key"
    }

    public init(
        provider: String? = nil,
        defaultTier: String? = nil,
        fastModel: String? = nil,
        reasoningModel: String? = nil,
        baseUrl: String? = nil,
        apiKey: String? = nil,
        clearApiKey: Bool = false,
        fallbackProvider: String? = nil,
        fallbackFastModel: String? = nil,
        fallbackReasoningModel: String? = nil,
        fallbackBaseUrl: String? = nil,
        fallbackApiKey: String? = nil,
        clearFallbackApiKey: Bool = false
    ) {
        self.provider = provider
        self.defaultTier = defaultTier
        self.fastModel = fastModel
        self.reasoningModel = reasoningModel
        self.baseUrl = baseUrl
        self.apiKey = apiKey
        self.clearApiKey = clearApiKey
        self.fallbackProvider = fallbackProvider
        self.fallbackFastModel = fallbackFastModel
        self.fallbackReasoningModel = fallbackReasoningModel
        self.fallbackBaseUrl = fallbackBaseUrl
        self.fallbackApiKey = fallbackApiKey
        self.clearFallbackApiKey = clearFallbackApiKey
    }
}

/// Secret-free cognitive readiness snapshot returned by `/v1/cognitive/health` and `/v1/cognitive/config`.
public struct BridgeCognitiveHealthResponse: Codable, Equatable, Sendable {
    public let provider: String
    public let defaultTier: String
    public let fastModel: String
    public let reasoningModel: String
    public let baseUrl: String
    public let configured: Bool
    public let requiresApiKey: Bool
    public let hasApiKey: Bool
    public let status: String
    public let detail: String?

    enum CodingKeys: String, CodingKey {
        case provider
        case defaultTier = "default_tier"
        case fastModel = "fast_model"
        case reasoningModel = "reasoning_model"
        case baseUrl = "base_url"
        case configured
        case requiresApiKey = "requires_api_key"
        case hasApiKey = "has_api_key"
        case status
        case detail
    }
}

/// Role inside a cognitive chat message (`PHASE-G G2`).
public enum BridgeCognitiveChatRole: String, Codable, Equatable, Sendable {
    case system
    case user
    case assistant
}

/// Single conversation turn sent to `POST /v1/cognitive/chat` (`G2`).
public struct BridgeCognitiveChatMessage: Codable, Equatable, Sendable {
    public let role: BridgeCognitiveChatRole
    public let content: String

    public init(role: BridgeCognitiveChatRole, content: String) {
        self.role = role
        self.content = content
    }
}

/// Priority-ordered context block attached to a cognitive prompt (`G2`).
public struct BridgePromptContextBlock: Codable, Equatable, Sendable {
    public let label: String
    public let content: String
    public let priority: Int

    public init(label: String, content: String, priority: Int = 0) {
        self.label = label
        self.content = content
        self.priority = priority
    }
}

/// Clickable grounded RAG source citation emitted on SSE `metadata`/`done` events (`PHASE-I I3`).
public struct BridgeRagCitation: Codable, Equatable, Sendable {
    public let citationIndex: Int
    public let chunkId: Int
    public let sourceId: Int
    public let collection: String
    public let sourcePath: String
    public let fileUri: String
    public let section: String?
    public let pageNumber: Int?
    public let chunkIndex: Int
    public let snippet: String
    public let rrfScore: Double
    public let lexicalScore: Double
    public let vectorScore: Double?
    public let matchedModes: [String]

    enum CodingKeys: String, CodingKey {
        case citationIndex = "citation_index"
        case chunkId = "chunk_id"
        case sourceId = "source_id"
        case collection
        case sourcePath = "source_path"
        case fileUri = "file_uri"
        case section
        case pageNumber = "page_number"
        case chunkIndex = "chunk_index"
        case snippet
        case rrfScore = "rrf_score"
        case lexicalScore = "lexical_score"
        case vectorScore = "vector_score"
        case matchedModes = "matched_modes"
    }

    public init(
        citationIndex: Int,
        chunkId: Int,
        sourceId: Int,
        collection: String,
        sourcePath: String,
        fileUri: String,
        section: String? = nil,
        pageNumber: Int? = nil,
        chunkIndex: Int,
        snippet: String,
        rrfScore: Double,
        lexicalScore: Double,
        vectorScore: Double? = nil,
        matchedModes: [String] = []
    ) {
        self.citationIndex = citationIndex
        self.chunkId = chunkId
        self.sourceId = sourceId
        self.collection = collection
        self.sourcePath = sourcePath
        self.fileUri = fileUri
        self.section = section
        self.pageNumber = pageNumber
        self.chunkIndex = chunkIndex
        self.snippet = snippet
        self.rrfScore = rrfScore
        self.lexicalScore = lexicalScore
        self.vectorScore = vectorScore
        self.matchedModes = matchedModes
    }
}

/// Opt-in cropped/downscaled RAM image attachment forwarded on `POST /v1/cognitive/chat` (`PHASE-M M4`).
public struct BridgeCognitiveImageAttachment: Codable, Equatable, Sendable {
    public let mimeType: String
    public let dataBase64: String
    public let detail: String
    public let width: Int?
    public let height: Int?

    enum CodingKeys: String, CodingKey {
        case mimeType = "mime_type"
        case dataBase64 = "data_base64"
        case detail
        case width
        case height
    }

    public init(
        mimeType: String = "image/jpeg",
        dataBase64: String,
        detail: String = "low",
        width: Int? = nil,
        height: Int? = nil
    ) {
        self.mimeType = mimeType
        self.dataBase64 = dataBase64
        self.detail = detail
        self.width = width
        self.height = height
    }
}

/// Request payload for `POST /v1/cognitive/chat` (`G2`–`I3`, multimodal `M4`).
public struct BridgeCognitiveChatRequest: Codable, Equatable, Sendable {
    public let messages: [BridgeCognitiveChatMessage]
    public let requestId: String?
    public let sessionId: String?
    public let includeMemoryContext: Bool
    public let includeEmotionContext: Bool
    public let includeRagContext: Bool
    public let ragCollections: [String]?
    public let includeWebContext: Bool
    public let webResearchMode: String
    public let tier: String?
    public let systemPrompt: String?
    public let contextBlocks: [BridgePromptContextBlock]
    public let temperature: Double
    public let maxOutputTokens: Int?
    public let maxContextTokens: Int
    public let modelOverride: String?
    public let timeoutSeconds: Double?
    public let maxRetries: Int?
    public let images: [BridgeCognitiveImageAttachment]
    public let multimodalConsented: Bool

    enum CodingKeys: String, CodingKey {
        case messages
        case requestId = "request_id"
        case sessionId = "session_id"
        case includeMemoryContext = "include_memory_context"
        case includeEmotionContext = "include_emotion_context"
        case includeRagContext = "include_rag_context"
        case ragCollections = "rag_collections"
        case includeWebContext = "include_web_context"
        case webResearchMode = "web_research_mode"
        case tier
        case systemPrompt = "system_prompt"
        case contextBlocks = "context_blocks"
        case temperature
        case maxOutputTokens = "max_output_tokens"
        case maxContextTokens = "max_context_tokens"
        case modelOverride = "model_override"
        case timeoutSeconds = "timeout_seconds"
        case maxRetries = "max_retries"
        case images
        case multimodalConsented = "multimodal_consented"
    }

    public init(
        messages: [BridgeCognitiveChatMessage],
        requestId: String? = nil,
        sessionId: String? = nil,
        includeMemoryContext: Bool = true,
        includeEmotionContext: Bool = false,
        includeRagContext: Bool = true,
        ragCollections: [String]? = nil,
        includeWebContext: Bool = true,
        webResearchMode: String = "auto",
        tier: String? = nil,
        systemPrompt: String? = nil,
        contextBlocks: [BridgePromptContextBlock] = [],
        temperature: Double = 0.7,
        maxOutputTokens: Int? = nil,
        maxContextTokens: Int = 4096,
        modelOverride: String? = nil,
        timeoutSeconds: Double? = nil,
        maxRetries: Int? = nil,
        images: [BridgeCognitiveImageAttachment] = [],
        multimodalConsented: Bool = false
    ) {
        self.messages = messages
        self.requestId = requestId
        self.sessionId = sessionId
        self.includeMemoryContext = includeMemoryContext
        self.includeEmotionContext = includeEmotionContext
        self.includeRagContext = includeRagContext
        self.ragCollections = ragCollections
        self.includeWebContext = includeWebContext
        self.webResearchMode = webResearchMode
        self.tier = tier
        self.systemPrompt = systemPrompt
        self.contextBlocks = contextBlocks
        self.temperature = temperature
        self.maxOutputTokens = maxOutputTokens
        self.maxContextTokens = maxContextTokens
        self.modelOverride = modelOverride
        self.timeoutSeconds = timeoutSeconds
        self.maxRetries = maxRetries
        self.images = images
        self.multimodalConsented = multimodalConsented
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.messages = try container.decode([BridgeCognitiveChatMessage].self, forKey: .messages)
        self.requestId = try container.decodeIfPresent(String.self, forKey: .requestId)
        self.sessionId = try container.decodeIfPresent(String.self, forKey: .sessionId)
        self.includeMemoryContext = try container.decodeIfPresent(Bool.self, forKey: .includeMemoryContext) ?? true
        self.includeEmotionContext = try container.decodeIfPresent(Bool.self, forKey: .includeEmotionContext) ?? false
        self.includeRagContext = try container.decodeIfPresent(Bool.self, forKey: .includeRagContext) ?? true
        self.ragCollections = try container.decodeIfPresent([String].self, forKey: .ragCollections)
        self.includeWebContext = try container.decodeIfPresent(Bool.self, forKey: .includeWebContext) ?? true
        self.webResearchMode = try container.decodeIfPresent(String.self, forKey: .webResearchMode) ?? "auto"
        self.tier = try container.decodeIfPresent(String.self, forKey: .tier)
        self.systemPrompt = try container.decodeIfPresent(String.self, forKey: .systemPrompt)
        self.contextBlocks = try container.decodeIfPresent([BridgePromptContextBlock].self, forKey: .contextBlocks) ?? []
        self.temperature = try container.decodeIfPresent(Double.self, forKey: .temperature) ?? 0.7
        self.maxOutputTokens = try container.decodeIfPresent(Int.self, forKey: .maxOutputTokens)
        self.maxContextTokens = try container.decodeIfPresent(Int.self, forKey: .maxContextTokens) ?? 4096
        self.modelOverride = try container.decodeIfPresent(String.self, forKey: .modelOverride)
        self.timeoutSeconds = try container.decodeIfPresent(Double.self, forKey: .timeoutSeconds)
        self.maxRetries = try container.decodeIfPresent(Int.self, forKey: .maxRetries)
        self.images = try container.decodeIfPresent([BridgeCognitiveImageAttachment].self, forKey: .images) ?? []
        self.multimodalConsented = try container.decodeIfPresent(Bool.self, forKey: .multimodalConsented) ?? false
    }
}

/// Non-PII GoEmotions emotion confidence item emitted in SSE `event: metadata` (`PHASE-EQ EQ4.1`).
public struct BridgeDetectedEmotion: Codable, Equatable, Sendable {
    public let emotion: String
    public let probability: Double

    public init(emotion: String, probability: Double) {
        self.emotion = emotion
        self.probability = probability
    }
}

/// Sanitized per-turn emotional tone metadata emitted on `/v1/cognitive/chat` (`PHASE-EQ EQ4.1`–`EQ5.3`).
public struct BridgeEmotionToneMetadata: Codable, Equatable, Sendable {
    public let primaryEmotion: String
    public let detectedEmotions: [BridgeDetectedEmotion]
    public let sessionTrend: String?

    enum CodingKeys: String, CodingKey {
        case primaryEmotion = "primary_emotion"
        case detectedEmotions = "detected_emotions"
        case sessionTrend = "session_trend"
    }

    public init(
        primaryEmotion: String,
        detectedEmotions: [BridgeDetectedEmotion],
        sessionTrend: String? = nil
    ) {
        self.primaryEmotion = primaryEmotion
        self.detectedEmotions = detectedEmotions
        self.sessionTrend = sessionTrend
    }

    /// Compact display label for session mood trend badges (`EQ5.3`).
    public var displayTrendLabel: String? {
        switch sessionTrend {
        case "improving":
            return "Improving"
        case "sustained_positive":
            return "Warm Rapport"
        case "sustained_distressed":
            return "Supportive"
        case "escalating_tension":
            return "Steady Calm"
        case "steady":
            return "Steady"
        default:
            return nil
        }
    }
}

/// Initial SSE `event: metadata` payload emitted before token chunks (`G2`–`EQ4`).
public struct BridgeCognitiveMetadataEvent: Codable, Equatable, Sendable {
    public let requestId: String
    public let provider: String
    public let model: String
    public let tier: String
    public let estimatedPromptTokens: Int
    public let trimmedTurnCount: Int
    public let droppedContextCount: Int
    public let citations: [BridgeRagCitation]?
    public let emotionTone: BridgeEmotionToneMetadata?

    enum CodingKeys: String, CodingKey {
        case requestId = "request_id"
        case provider
        case model
        case tier
        case estimatedPromptTokens = "estimated_prompt_tokens"
        case trimmedTurnCount = "trimmed_turn_count"
        case droppedContextCount = "dropped_context_count"
        case citations
        case emotionTone = "emotion_tone"
    }

    public init(
        requestId: String,
        provider: String,
        model: String,
        tier: String,
        estimatedPromptTokens: Int,
        trimmedTurnCount: Int,
        droppedContextCount: Int,
        citations: [BridgeRagCitation]? = nil,
        emotionTone: BridgeEmotionToneMetadata? = nil
    ) {
        self.requestId = requestId
        self.provider = provider
        self.model = model
        self.tier = tier
        self.estimatedPromptTokens = estimatedPromptTokens
        self.trimmedTurnCount = trimmedTurnCount
        self.droppedContextCount = droppedContextCount
        self.citations = citations
        self.emotionTone = emotionTone
    }
}

/// Incremental SSE `event: token` delta payload (`G2`).
public struct BridgeCognitiveTokenEvent: Codable, Equatable, Sendable {
    public let delta: String
    public let index: Int

    public init(delta: String, index: Int) {
        self.delta = delta
        self.index = index
    }
}

/// Terminal SSE `event: done` summary payload (`G2`–`I3`).
public struct BridgeCognitiveDoneEvent: Codable, Equatable, Sendable {
    public let requestId: String
    public let provider: String
    public let model: String
    public let finishReason: String?
    public let emittedChunks: Int
    public let usage: [String: Int]?
    public let retryCount: Int?
    public let firstTokenMs: Double?
    public let totalMs: Double?
    public let citations: [BridgeRagCitation]?

    enum CodingKeys: String, CodingKey {
        case requestId = "request_id"
        case provider
        case model
        case finishReason = "finish_reason"
        case emittedChunks = "emitted_chunks"
        case usage
        case retryCount = "retry_count"
        case firstTokenMs = "first_token_ms"
        case totalMs = "total_ms"
        case citations
    }

    public init(
        requestId: String,
        provider: String,
        model: String,
        finishReason: String?,
        emittedChunks: Int,
        usage: [String: Int]?,
        retryCount: Int? = nil,
        firstTokenMs: Double? = nil,
        totalMs: Double? = nil,
        citations: [BridgeRagCitation]? = nil
    ) {
        self.requestId = requestId
        self.provider = provider
        self.model = model
        self.finishReason = finishReason
        self.emittedChunks = emittedChunks
        self.usage = usage
        self.retryCount = retryCount
        self.firstTokenMs = firstTokenMs
        self.totalMs = totalMs
        self.citations = citations
    }
}

/// Mid-stream SSE `event: error` payload (`G2`–`G3`).
public struct BridgeCognitiveErrorEvent: Codable, Equatable, Sendable {
    public let code: String
    public let message: String
    public let statusCode: Int?
    public let userMessage: String?
    public let retryable: Bool?

    enum CodingKeys: String, CodingKey {
        case code
        case message
        case statusCode = "status_code"
        case userMessage = "user_message"
        case retryable
    }

    public init(
        code: String,
        message: String,
        statusCode: Int? = nil,
        userMessage: String? = nil,
        retryable: Bool? = nil
    ) {
        self.code = code
        self.message = message
        self.statusCode = statusCode
        self.userMessage = userMessage
        self.retryable = retryable
    }
}

/// Response payload for `POST /v1/cognitive/chat/{request_id}/cancel` (`G3`).
public struct BridgeCognitiveCancelResponse: Codable, Equatable, Sendable {
    public let accepted: Bool
    public let requestId: String
    public let status: String

    enum CodingKeys: String, CodingKey {
        case accepted
        case requestId = "request_id"
        case status
    }

    public init(accepted: Bool, requestId: String, status: String) {
        self.accepted = accepted
        self.requestId = requestId
        self.status = status
    }
}

/// Typed Server-Sent Event yielded incrementally by `UDSClient.streamCognitiveChat` (`G2`).
public enum BridgeCognitiveSSEEvent: Equatable, Sendable {
    case metadata(BridgeCognitiveMetadataEvent)
    case token(BridgeCognitiveTokenEvent)
    case done(BridgeCognitiveDoneEvent)
    case error(BridgeCognitiveErrorEvent)
}

// MARK: - Memory Engine DTOs (`PHASE-H H4`)

/// Five-type persistent memory categories managed by Python `echo_core.memory`.
public enum BridgeMemoryType: String, Codable, CaseIterable, Identifiable, Sendable {
    case sessionTurn = "session_turn"
    case episodic
    case semantic
    case preference
    case procedural

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .sessionTurn: "Session"
        case .episodic: "Episodic"
        case .semantic: "Semantic"
        case .preference: "Preference"
        case .procedural: "Procedural"
        }
    }
}

/// Unified DTO matching `echo_core.server.schemas.MemoryRecordResponse`.
public struct BridgeMemoryRecord: Codable, Equatable, Identifiable, Sendable {
    public let id: Int
    public let memoryType: BridgeMemoryType
    public let source: String
    public let confidence: Double
    public let importance: Double
    public let createdAt: String
    public let lastAccessedAt: String
    public let expiresAt: String?
    public let supersededBy: Int?
    public let userPinned: Bool

    // Type-specific optional fields
    public let sessionId: String?
    public let role: String?
    public let content: String?
    public let tokenCount: Int?
    public let summary: String?
    public let contextTags: [String]?
    public let subject: String?
    public let fact: String?
    public let category: String?
    public let scope: String?
    public let prefKey: String?
    public let prefValue: String?
    public let priority: Int?
    public let title: String?
    public let triggerPattern: String?
    public let steps: [String]?
    public let successCount: Int?
    public let failureCount: Int?
    public let lastVerifiedAt: String?

    enum CodingKeys: String, CodingKey {
        case id
        case memoryType = "memory_type"
        case source
        case confidence
        case importance
        case createdAt = "created_at"
        case lastAccessedAt = "last_accessed_at"
        case expiresAt = "expires_at"
        case supersededBy = "superseded_by"
        case userPinned = "user_pinned"
        case sessionId = "session_id"
        case role
        case content
        case tokenCount = "token_count"
        case summary
        case contextTags = "context_tags"
        case subject
        case fact
        case category
        case scope
        case prefKey = "pref_key"
        case prefValue = "pref_value"
        case priority
        case title
        case triggerPattern = "trigger_pattern"
        case steps
        case successCount = "success_count"
        case failureCount = "failure_count"
        case lastVerifiedAt = "last_verified_at"
    }

    public init(
        id: Int,
        memoryType: BridgeMemoryType,
        source: String,
        confidence: Double,
        importance: Double,
        createdAt: String,
        lastAccessedAt: String,
        expiresAt: String? = nil,
        supersededBy: Int? = nil,
        userPinned: Bool = false,
        sessionId: String? = nil,
        role: String? = nil,
        content: String? = nil,
        tokenCount: Int? = nil,
        summary: String? = nil,
        contextTags: [String]? = nil,
        subject: String? = nil,
        fact: String? = nil,
        category: String? = nil,
        scope: String? = nil,
        prefKey: String? = nil,
        prefValue: String? = nil,
        priority: Int? = nil,
        title: String? = nil,
        triggerPattern: String? = nil,
        steps: [String]? = nil,
        successCount: Int? = nil,
        failureCount: Int? = nil,
        lastVerifiedAt: String? = nil
    ) {
        self.id = id
        self.memoryType = memoryType
        self.source = source
        self.confidence = confidence
        self.importance = importance
        self.createdAt = createdAt
        self.lastAccessedAt = lastAccessedAt
        self.expiresAt = expiresAt
        self.supersededBy = supersededBy
        self.userPinned = userPinned
        self.sessionId = sessionId
        self.role = role
        self.content = content
        self.tokenCount = tokenCount
        self.summary = summary
        self.contextTags = contextTags
        self.subject = subject
        self.fact = fact
        self.category = category
        self.scope = scope
        self.prefKey = prefKey
        self.prefValue = prefValue
        self.priority = priority
        self.title = title
        self.triggerPattern = triggerPattern
        self.steps = steps
        self.successCount = successCount
        self.failureCount = failureCount
        self.lastVerifiedAt = lastVerifiedAt
    }

    public var uniqueKey: String {
        "\(memoryType.rawValue)#\(id)"
    }

    public var displayTitle: String {
        switch memoryType {
        case .semantic:
            if let subject, !subject.isEmpty { return subject }
            return "Semantic Fact #\(id)"
        case .episodic:
            if let contextTags, !contextTags.isEmpty {
                return "Episodic (\(contextTags.joined(separator: ", ")))"
            }
            return "Episodic #\(id)"
        case .preference:
            if let prefKey, !prefKey.isEmpty {
                return "\(prefKey) [\(scope ?? "global")]"
            }
            return "Preference #\(id)"
        case .procedural:
            if let title, !title.isEmpty { return title }
            return "Procedure #\(id)"
        case .sessionTurn:
            return "Turn (\(role ?? "user") • \(sessionId ?? "default"))"
        }
    }

    public var displayBody: String {
        switch memoryType {
        case .semantic:
            return fact ?? ""
        case .episodic:
            return summary ?? ""
        case .preference:
            return prefValue ?? ""
        case .procedural:
            let stepList = (steps ?? []).joined(separator: " -> ")
            if let triggerPattern, !triggerPattern.isEmpty {
                return "When: \(triggerPattern)\nSteps: \(stepList)"
            }
            return stepList
        case .sessionTurn:
            return content ?? ""
        }
    }
}

public struct BridgeMemoryListResponse: Codable, Equatable, Sendable {
    public let memoryType: BridgeMemoryType
    public let items: [BridgeMemoryRecord]
    public let count: Int

    enum CodingKeys: String, CodingKey {
        case memoryType = "memory_type"
        case items
        case count
    }
}

public struct BridgeMemorySearchResponse: Codable, Equatable, Sendable {
    public let query: String
    public let items: [BridgeMemoryRecord]
    public let count: Int
}

public struct BridgeMemoryCreateRequest: Codable, Equatable, Sendable {
    public let memoryType: BridgeMemoryType
    public let source: String?
    public let confidence: Double?
    public let importance: Double?
    public let userPinned: Bool?
    public let sessionId: String?
    public let role: String?
    public let content: String?
    public let summary: String?
    public let contextTags: [String]?
    public let subject: String?
    public let fact: String?
    public let category: String?
    public let scope: String?
    public let prefKey: String?
    public let prefValue: String?
    public let priority: Int?
    public let title: String?
    public let triggerPattern: String?
    public let steps: [String]?

    enum CodingKeys: String, CodingKey {
        case memoryType = "memory_type"
        case source
        case confidence
        case importance
        case userPinned = "user_pinned"
        case sessionId = "session_id"
        case role
        case content
        case summary
        case contextTags = "context_tags"
        case subject
        case fact
        case category
        case scope
        case prefKey = "pref_key"
        case prefValue = "pref_value"
        case priority
        case title
        case triggerPattern = "trigger_pattern"
        case steps
    }

    public init(
        memoryType: BridgeMemoryType,
        source: String? = nil,
        confidence: Double? = nil,
        importance: Double? = nil,
        userPinned: Bool? = nil,
        sessionId: String? = nil,
        role: String? = nil,
        content: String? = nil,
        summary: String? = nil,
        contextTags: [String]? = nil,
        subject: String? = nil,
        fact: String? = nil,
        category: String? = nil,
        scope: String? = nil,
        prefKey: String? = nil,
        prefValue: String? = nil,
        priority: Int? = nil,
        title: String? = nil,
        triggerPattern: String? = nil,
        steps: [String]? = nil
    ) {
        self.memoryType = memoryType
        self.source = source
        self.confidence = confidence
        self.importance = importance
        self.userPinned = userPinned
        self.sessionId = sessionId
        self.role = role
        self.content = content
        self.summary = summary
        self.contextTags = contextTags
        self.subject = subject
        self.fact = fact
        self.category = category
        self.scope = scope
        self.prefKey = prefKey
        self.prefValue = prefValue
        self.priority = priority
        self.title = title
        self.triggerPattern = triggerPattern
        self.steps = steps
    }
}

public struct BridgeMemoryUpdateRequest: Codable, Equatable, Sendable {
    public let confidence: Double?
    public let importance: Double?
    public let userPinned: Bool?
    public let content: String?
    public let summary: String?
    public let contextTags: [String]?
    public let subject: String?
    public let fact: String?
    public let category: String?
    public let scope: String?
    public let prefKey: String?
    public let prefValue: String?
    public let priority: Int?
    public let title: String?
    public let triggerPattern: String?
    public let steps: [String]?

    enum CodingKeys: String, CodingKey {
        case confidence
        case importance
        case userPinned = "user_pinned"
        case content
        case summary
        case contextTags = "context_tags"
        case subject
        case fact
        case category
        case scope
        case prefKey = "pref_key"
        case prefValue = "pref_value"
        case priority
        case title
        case triggerPattern = "trigger_pattern"
        case steps
    }

    public init(
        confidence: Double? = nil,
        importance: Double? = nil,
        userPinned: Bool? = nil,
        content: String? = nil,
        summary: String? = nil,
        contextTags: [String]? = nil,
        subject: String? = nil,
        fact: String? = nil,
        category: String? = nil,
        scope: String? = nil,
        prefKey: String? = nil,
        prefValue: String? = nil,
        priority: Int? = nil,
        title: String? = nil,
        triggerPattern: String? = nil,
        steps: [String]? = nil
    ) {
        self.confidence = confidence
        self.importance = importance
        self.userPinned = userPinned
        self.content = content
        self.summary = summary
        self.contextTags = contextTags
        self.subject = subject
        self.fact = fact
        self.category = category
        self.scope = scope
        self.prefKey = prefKey
        self.prefValue = prefValue
        self.priority = priority
        self.title = title
        self.triggerPattern = triggerPattern
        self.steps = steps
    }
}

public struct BridgeMemoryDeleteResponse: Codable, Equatable, Sendable {
    public let deleted: Bool
    public let memoryType: BridgeMemoryType
    public let recordId: Int

    enum CodingKeys: String, CodingKey {
        case deleted
        case memoryType = "memory_type"
        case recordId = "record_id"
    }
}

public struct BridgeProceduralOutcomeRequest: Codable, Equatable, Sendable {
    public let succeeded: Bool

    public init(succeeded: Bool) {
        self.succeeded = succeeded
    }
}

public struct BridgeMemoryRecallRequest: Codable, Equatable, Sendable {
    public let query: String
    public let maxMemories: Int
    public let includeEpisodic: Bool
    public let includeSemantic: Bool
    public let includeProcedural: Bool
    public let touchAccessed: Bool

    enum CodingKeys: String, CodingKey {
        case query
        case maxMemories = "max_memories"
        case includeEpisodic = "include_episodic"
        case includeSemantic = "include_semantic"
        case includeProcedural = "include_procedural"
        case touchAccessed = "touch_accessed"
    }

    public init(
        query: String,
        maxMemories: Int = 6,
        includeEpisodic: Bool = true,
        includeSemantic: Bool = true,
        includeProcedural: Bool = true,
        touchAccessed: Bool = true
    ) {
        self.query = query
        self.maxMemories = maxMemories
        self.includeEpisodic = includeEpisodic
        self.includeSemantic = includeSemantic
        self.includeProcedural = includeProcedural
        self.touchAccessed = touchAccessed
    }
}

public struct BridgeRecalledMemoryItem: Codable, Equatable, Identifiable, Sendable {
    public var id: String { "\(memoryType.rawValue)#\(recordId)" }
    public let memoryType: BridgeMemoryType
    public let recordId: Int
    public let score: Double
    public let recencyScore: Double
    public let importanceScore: Double
    public let relevanceScore: Double
    public let title: String
    public let content: String
    public let source: String
    public let confidence: Double
    public let importance: Double
    public let userPinned: Bool
    public let createdAt: String
    public let lastAccessedAt: String

    enum CodingKeys: String, CodingKey {
        case memoryType = "memory_type"
        case recordId = "record_id"
        case score
        case recencyScore = "recency_score"
        case importanceScore = "importance_score"
        case relevanceScore = "relevance_score"
        case title
        case content
        case source
        case confidence
        case importance
        case userPinned = "user_pinned"
        case createdAt = "created_at"
        case lastAccessedAt = "last_accessed_at"
    }

    public init(
        memoryType: BridgeMemoryType,
        recordId: Int,
        score: Double,
        recencyScore: Double,
        importanceScore: Double,
        relevanceScore: Double,
        title: String,
        content: String,
        source: String,
        confidence: Double,
        importance: Double,
        userPinned: Bool,
        createdAt: String,
        lastAccessedAt: String
    ) {
        self.memoryType = memoryType
        self.recordId = recordId
        self.score = score
        self.recencyScore = recencyScore
        self.importanceScore = importanceScore
        self.relevanceScore = relevanceScore
        self.title = title
        self.content = content
        self.source = source
        self.confidence = confidence
        self.importance = importance
        self.userPinned = userPinned
        self.createdAt = createdAt
        self.lastAccessedAt = lastAccessedAt
    }
}

public struct BridgeMemoryRecallResponse: Codable, Equatable, Sendable {
    public let query: String
    public let items: [BridgeRecalledMemoryItem]
    public let count: Int
}

// MARK: - RAG Collection Management & Hybrid Search DTOs (PHASE-I I4)

public struct BridgeRagStats: Codable, Equatable, Sendable {
    public let sourceCount: Int
    public let chunkCount: Int
    public let ftsCount: Int
    public let vectorCount: Int
    public let inSync: Bool
    public let collections: [String]

    enum CodingKeys: String, CodingKey {
        case sourceCount = "source_count"
        case chunkCount = "chunk_count"
        case ftsCount = "fts_count"
        case vectorCount = "vector_count"
        case inSync = "in_sync"
        case collections
    }

    public init(
        sourceCount: Int,
        chunkCount: Int,
        ftsCount: Int,
        vectorCount: Int,
        inSync: Bool,
        collections: [String]
    ) {
        self.sourceCount = sourceCount
        self.chunkCount = chunkCount
        self.ftsCount = ftsCount
        self.vectorCount = vectorCount
        self.inSync = inSync
        self.collections = collections
    }
}

public struct BridgeRagSourceSummary: Codable, Identifiable, Equatable, Sendable {
    public let id: Int
    public let path: String
    public let collection: String
    public let mediaType: String
    public let fileSize: Int
    public let chunkCount: Int
    public let updatedAt: String

    enum CodingKeys: String, CodingKey {
        case id
        case path
        case collection
        case mediaType = "media_type"
        case fileSize = "file_size"
        case chunkCount = "chunk_count"
        case updatedAt = "updated_at"
    }

    public init(
        id: Int,
        path: String,
        collection: String,
        mediaType: String,
        fileSize: Int,
        chunkCount: Int,
        updatedAt: String
    ) {
        self.id = id
        self.path = path
        self.collection = collection
        self.mediaType = mediaType
        self.fileSize = fileSize
        self.chunkCount = chunkCount
        self.updatedAt = updatedAt
    }
}

public struct BridgeRagCollectionsResponse: Codable, Equatable, Sendable {
    public let stats: BridgeRagStats
    public let sources: [BridgeRagSourceSummary]

    public init(stats: BridgeRagStats, sources: [BridgeRagSourceSummary]) {
        self.stats = stats
        self.sources = sources
    }
}

public struct BridgeRagIngestRequest: Codable, Equatable, Sendable {
    public let path: String
    public let collection: String
    public let recursive: Bool
    public let pruneDeleted: Bool

    enum CodingKeys: String, CodingKey {
        case path
        case collection
        case recursive
        case pruneDeleted = "prune_deleted"
    }

    public init(
        path: String,
        collection: String = "default",
        recursive: Bool = true,
        pruneDeleted: Bool = false
    ) {
        self.path = path
        self.collection = collection
        self.recursive = recursive
        self.pruneDeleted = pruneDeleted
    }
}

public struct BridgeRagIngestResponse: Codable, Equatable, Sendable {
    public let path: String
    public let collection: String
    public let ingestedCount: Int
    public let updatedCount: Int
    public let skippedCount: Int
    public let errorCount: Int
    public let stats: BridgeRagStats

    enum CodingKeys: String, CodingKey {
        case path
        case collection
        case ingestedCount = "ingested_count"
        case updatedCount = "updated_count"
        case skippedCount = "skipped_count"
        case errorCount = "error_count"
        case stats
    }

    public init(
        path: String,
        collection: String,
        ingestedCount: Int,
        updatedCount: Int,
        skippedCount: Int,
        errorCount: Int,
        stats: BridgeRagStats
    ) {
        self.path = path
        self.collection = collection
        self.ingestedCount = ingestedCount
        self.updatedCount = updatedCount
        self.skippedCount = skippedCount
        self.errorCount = errorCount
        self.stats = stats
    }
}

public struct BridgeRagDeleteResponse: Codable, Equatable, Sendable {
    public let deleted: Bool
    public let sourceId: Int
    public let stats: BridgeRagStats

    enum CodingKeys: String, CodingKey {
        case deleted
        case sourceId = "source_id"
        case stats
    }

    public init(deleted: Bool, sourceId: Int, stats: BridgeRagStats) {
        self.deleted = deleted
        self.sourceId = sourceId
        self.stats = stats
    }
}

public struct BridgeRagReindexRequest: Codable, Equatable, Sendable {
    public let collection: String?
    public let pruneMissing: Bool

    enum CodingKeys: String, CodingKey {
        case collection
        case pruneMissing = "prune_missing"
    }

    public init(collection: String? = nil, pruneMissing: Bool = true) {
        self.collection = collection
        self.pruneMissing = pruneMissing
    }
}

public struct BridgeRagReindexResponse: Codable, Equatable, Sendable {
    public let reindexedChunks: Int
    public let prunedSources: Int
    public let stats: BridgeRagStats

    enum CodingKeys: String, CodingKey {
        case reindexedChunks = "reindexed_chunks"
        case prunedSources = "pruned_sources"
        case stats
    }

    public init(reindexedChunks: Int, prunedSources: Int, stats: BridgeRagStats) {
        self.reindexedChunks = reindexedChunks
        self.prunedSources = prunedSources
        self.stats = stats
    }
}

public struct BridgeRagSearchRequest: Codable, Equatable, Sendable {
    public let query: String
    public let collections: [String]?
    public let limit: Int
    public let includePackedContext: Bool

    enum CodingKeys: String, CodingKey {
        case query
        case collections
        case limit
        case includePackedContext = "include_packed_context"
    }

    public init(
        query: String,
        collections: [String]? = nil,
        limit: Int = 6,
        includePackedContext: Bool = true
    ) {
        self.query = query
        self.collections = collections
        self.limit = limit
        self.includePackedContext = includePackedContext
    }
}

public struct BridgeRagHybridHit: Codable, Equatable, Sendable {
    public let chunkId: Int
    public let sourceId: Int
    public let collection: String
    public let sourcePath: String
    public let section: String?
    public let pageNumber: Int?
    public let chunkIndex: Int
    public let content: String
    public let rrfScore: Double
    public let lexicalRank: Int?
    public let vectorRank: Int?
    public let lexicalScore: Double
    public let vectorScore: Double?
    public let matchedModes: [String]

    enum CodingKeys: String, CodingKey {
        case chunkId = "chunk_id"
        case sourceId = "source_id"
        case collection
        case sourcePath = "source_path"
        case section
        case pageNumber = "page_number"
        case chunkIndex = "chunk_index"
        case content
        case rrfScore = "rrf_score"
        case lexicalRank = "lexical_rank"
        case vectorRank = "vector_rank"
        case lexicalScore = "lexical_score"
        case vectorScore = "vector_score"
        case matchedModes = "matched_modes"
    }

    public init(
        chunkId: Int,
        sourceId: Int,
        collection: String,
        sourcePath: String,
        section: String? = nil,
        pageNumber: Int? = nil,
        chunkIndex: Int,
        content: String,
        rrfScore: Double,
        lexicalRank: Int? = nil,
        vectorRank: Int? = nil,
        lexicalScore: Double,
        vectorScore: Double? = nil,
        matchedModes: [String] = []
    ) {
        self.chunkId = chunkId
        self.sourceId = sourceId
        self.collection = collection
        self.sourcePath = sourcePath
        self.section = section
        self.pageNumber = pageNumber
        self.chunkIndex = chunkIndex
        self.content = content
        self.rrfScore = rrfScore
        self.lexicalRank = lexicalRank
        self.vectorRank = vectorRank
        self.lexicalScore = lexicalScore
        self.vectorScore = vectorScore
        self.matchedModes = matchedModes
    }
}

public struct BridgeRagSearchResponse: Codable, Equatable, Sendable {
    public let query: String
    public let hits: [BridgeRagHybridHit]
    public let citations: [BridgeRagCitation]
    public let packedContext: String?
    public let usedTokens: Int
    public let count: Int

    enum CodingKeys: String, CodingKey {
        case query
        case hits
        case citations
        case packedContext = "packed_context"
        case usedTokens = "used_tokens"
        case count
    }

    public init(
        query: String,
        hits: [BridgeRagHybridHit],
        citations: [BridgeRagCitation],
        packedContext: String? = nil,
        usedTokens: Int = 0,
        count: Int
    ) {
        self.query = query
        self.hits = hits
        self.citations = citations
        self.packedContext = packedContext
        self.usedTokens = usedTokens
        self.count = count
    }
}

// MARK: - Rapid Learning DTOs (`PHASE-J J2`)

public struct BridgeDesktopFeedbackSignalPayload: Codable, Equatable, Sendable {
    public let cueKind: String
    public let relatedBehaviour: String
    public let elapsedSeconds: Double
    public let contextCategory: String
    public let confidence: Double
    public let polarity: Double

    enum CodingKeys: String, CodingKey {
        case cueKind = "cue_kind"
        case relatedBehaviour = "related_behaviour"
        case elapsedSeconds = "elapsed_seconds"
        case contextCategory = "context_category"
        case confidence
        case polarity
    }

    public init(
        cueKind: String,
        relatedBehaviour: String,
        elapsedSeconds: Double = 1.0,
        contextCategory: String = "unknown",
        confidence: Double = 0.65,
        polarity: Double = -0.7
    ) {
        self.cueKind = cueKind
        self.relatedBehaviour = relatedBehaviour
        self.elapsedSeconds = elapsedSeconds
        self.contextCategory = contextCategory
        self.confidence = confidence
        self.polarity = polarity
    }
}

public struct BridgePolicyDelta: Codable, Equatable, Sendable {
    public let id: Int?
    public let deltaUid: String
    public let targetKey: String
    public let contextScope: String
    public let delta: Double
    public let sourceEventId: Int?
    public let active: Bool
    public let createdAt: String?
    public let updatedAt: String
    public let revertedAt: String?

    enum CodingKeys: String, CodingKey {
        case id
        case deltaUid = "delta_uid"
        case targetKey = "target_key"
        case contextScope = "context_scope"
        case delta
        case sourceEventId = "source_event_id"
        case active
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case revertedAt = "reverted_at"
    }

    public init(
        id: Int? = nil,
        deltaUid: String,
        targetKey: String,
        contextScope: String = BehaviourPolicyDelta.globalScope,
        delta: Double,
        sourceEventId: Int? = nil,
        active: Bool = true,
        createdAt: String? = nil,
        updatedAt: String = "",
        revertedAt: String? = nil
    ) {
        self.id = id
        self.deltaUid = deltaUid
        self.targetKey = targetKey
        self.contextScope = contextScope
        self.delta = BehaviourPolicyDelta.clampDelta(delta)
        self.sourceEventId = sourceEventId
        self.active = active
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.revertedAt = revertedAt
    }

    public func toBehaviourPolicyDelta() -> BehaviourPolicyDelta {
        BehaviourPolicyDelta(
            id: deltaUid,
            targetKey: targetKey,
            contextScope: contextScope,
            delta: delta,
            sourceEventID: sourceEventId,
            updatedAt: Date()
        )
    }
}

public struct BridgePolicyDeltasListResponse: Codable, Equatable, Sendable {
    public let items: [BridgePolicyDelta]
    public let count: Int

    public init(items: [BridgePolicyDelta], count: Int) {
        self.items = items
        self.count = count
    }
}

public struct BridgeLearningApplyRequest: Codable, Equatable, Sendable {
    public let text: String?
    public let desktopSignal: BridgeDesktopFeedbackSignalPayload?
    public let source: String
    public let context: [String: BridgeJSONValue]
    public let allowLlmFallback: Bool

    enum CodingKeys: String, CodingKey {
        case text
        case desktopSignal = "desktop_signal"
        case source
        case context
        case allowLlmFallback = "allow_llm_fallback"
    }

    public init(
        text: String? = nil,
        desktopSignal: BridgeDesktopFeedbackSignalPayload? = nil,
        source: String = "chat_turn",
        context: [String: BridgeJSONValue] = [:],
        allowLlmFallback: Bool = true
    ) {
        self.text = text
        self.desktopSignal = desktopSignal
        self.source = source
        self.context = context
        self.allowLlmFallback = allowLlmFallback
    }
}

public struct BridgeLearningEvent: Codable, Equatable, Sendable, Identifiable {
    public let id: Int?
    public let eventUid: String
    public let feedbackType: String
    public let targetDomain: String
    public let source: String
    public let signalSummary: String
    public let extractedKey: String?
    public let extractedValue: String?
    public let polarity: Double
    public let confidence: Double
    public let classifierMethod: String
    public let applied: Bool
    public let beforeState: [String: BridgeJSONValue]?
    public let afterState: [String: BridgeJSONValue]?
    public let context: [String: BridgeJSONValue]?
    public let createdAt: String?
    public let revertedAt: String?

    enum CodingKeys: String, CodingKey {
        case id
        case eventUid = "event_uid"
        case feedbackType = "feedback_type"
        case targetDomain = "target_domain"
        case source
        case signalSummary = "signal_summary"
        case extractedKey = "extracted_key"
        case extractedValue = "extracted_value"
        case polarity
        case confidence
        case classifierMethod = "classifier_method"
        case applied
        case beforeState = "before_state"
        case afterState = "after_state"
        case context
        case createdAt = "created_at"
        case revertedAt = "reverted_at"
    }

    public init(
        id: Int? = nil,
        eventUid: String,
        feedbackType: String,
        targetDomain: String,
        source: String,
        signalSummary: String,
        extractedKey: String? = nil,
        extractedValue: String? = nil,
        polarity: Double = 0.0,
        confidence: Double = 0.9,
        classifierMethod: String = "deterministic_rule",
        applied: Bool = true,
        beforeState: [String: BridgeJSONValue]? = nil,
        afterState: [String: BridgeJSONValue]? = nil,
        context: [String: BridgeJSONValue]? = nil,
        createdAt: String? = nil,
        revertedAt: String? = nil
    ) {
        self.id = id
        self.eventUid = eventUid
        self.feedbackType = feedbackType
        self.targetDomain = targetDomain
        self.source = source
        self.signalSummary = signalSummary
        self.extractedKey = extractedKey
        self.extractedValue = extractedValue
        self.polarity = polarity
        self.confidence = confidence
        self.classifierMethod = classifierMethod
        self.applied = applied
        self.beforeState = beforeState
        self.afterState = afterState
        self.context = context
        self.createdAt = createdAt
        self.revertedAt = revertedAt
    }

    public var isReverted: Bool {
        revertedAt != nil
    }
}

public struct BridgeLearningEventsListResponse: Codable, Equatable, Sendable {
    public let items: [BridgeLearningEvent]
    public let count: Int

    public init(items: [BridgeLearningEvent], count: Int) {
        self.items = items
        self.count = count
    }
}

public struct BridgeLearningRollbackResponse: Codable, Equatable, Sendable {
    public let reverted: Bool
    public let alreadyReverted: Bool
    public let event: BridgeLearningEvent
    public let restoredDelta: BridgePolicyDelta?
    public let activeDeltas: [BridgePolicyDelta]

    enum CodingKeys: String, CodingKey {
        case reverted
        case alreadyReverted = "already_reverted"
        case event
        case restoredDelta = "restored_delta"
        case activeDeltas = "active_deltas"
    }

    public init(
        reverted: Bool,
        alreadyReverted: Bool = false,
        event: BridgeLearningEvent,
        restoredDelta: BridgePolicyDelta? = nil,
        activeDeltas: [BridgePolicyDelta] = []
    ) {
        self.reverted = reverted
        self.alreadyReverted = alreadyReverted
        self.event = event
        self.restoredDelta = restoredDelta
        self.activeDeltas = activeDeltas
    }
}

public struct BridgeLearningApplyResponse: Codable, Equatable, Sendable {
    public let appliedCount: Int
    public let events: [BridgeLearningEvent]
    public let deltas: [BridgePolicyDelta]
    public let supersededSemanticIds: [Int]
    public let updatedPreferenceIds: [Int]
    public let skippedReasons: [String]

    enum CodingKeys: String, CodingKey {
        case appliedCount = "applied_count"
        case events
        case deltas
        case supersededSemanticIds = "superseded_semantic_ids"
        case updatedPreferenceIds = "updated_preference_ids"
        case skippedReasons = "skipped_reasons"
    }
}

public struct BridgePolicyDeltaUpdatePayload: Codable, Equatable, Sendable {
    public let updatedDeltas: [BridgePolicyDelta]
    public let activeDeltas: [BridgePolicyDelta]

    enum CodingKeys: String, CodingKey {
        case updatedDeltas = "updated_deltas"
        case activeDeltas = "active_deltas"
    }
}

extension BridgeEventMessage {
    /// Decodes a `learning.policy_delta_updated` WS event payload into typed DTOs (`J2`).
    public func decodePolicyDeltaUpdate() -> BridgePolicyDeltaUpdatePayload? {
        guard type == "learning.policy_delta_updated" else {
            return nil
        }
        guard let encoded = try? JSONEncoder().encode(payload) else {
            return nil
        }
        return try? JSONDecoder().decode(BridgePolicyDeltaUpdatePayload.self, from: encoded)
    }

    /// Decodes a `personality.updated` WS event payload into typed DTOs (`K1`).
    public func decodePersonalityUpdated() -> BridgePersonalityUpdatedPayload? {
        guard type == "personality.updated" else {
            return nil
        }
        guard let encoded = try? JSONEncoder().encode(payload) else {
            return nil
        }
        return try? JSONDecoder().decode(BridgePersonalityUpdatedPayload.self, from: encoded)
    }

    /// Decodes an `agent.approval_requested` WS event payload into typed DTOs (`N2`).
    public func decodeAgentApprovalRequested() -> BridgeAgentApprovalRequestPayload? {
        guard type == "agent.approval_requested" else {
            return nil
        }
        guard let encoded = try? JSONEncoder().encode(payload) else {
            return nil
        }
        return try? JSONDecoder().decode(BridgeAgentApprovalRequestPayload.self, from: encoded)
    }

    /// Decodes an `agent.approval_resolved` WS event payload (`N2`).
    public func decodeAgentApprovalResolved() -> BridgeAgentApprovalResolvedPayload? {
        guard type == "agent.approval_resolved" else {
            return nil
        }
        guard let encoded = try? JSONEncoder().encode(payload) else {
            return nil
        }
        return try? JSONDecoder().decode(BridgeAgentApprovalResolvedPayload.self, from: encoded)
    }

    /// Decodes an `agent.task_status` WS event payload (`N3`).
    public func decodeAgentTaskStatus() -> BridgeAgentTaskStatusPayload? {
        guard type == "agent.task_status" else {
            return nil
        }
        guard let encoded = try? JSONEncoder().encode(payload) else {
            return nil
        }
        return try? JSONDecoder().decode(BridgeAgentTaskStatusPayload.self, from: encoded)
    }
}

// MARK: - Personality Engine DTOs (`PHASE-K K1`)

public struct BridgePersonalityTraits: Codable, Equatable, Sendable {
    public let curiosity: Double
    public let humor: Double
    public let playfulness: Double
    public let sociability: Double
    public let confidence: Double
    public let patience: Double
    public let calmness: Double
    public let initiative: Double

    public init(
        curiosity: Double = 0.55,
        humor: Double = 0.45,
        playfulness: Double = 0.50,
        sociability: Double = 0.50,
        confidence: Double = 0.60,
        patience: Double = 0.60,
        calmness: Double = 0.55,
        initiative: Double = 0.45
    ) {
        self.curiosity = BehaviourValueNormalizer.clampUnit(curiosity, fallback: 0.55)
        self.humor = BehaviourValueNormalizer.clampUnit(humor, fallback: 0.45)
        self.playfulness = BehaviourValueNormalizer.clampUnit(playfulness, fallback: 0.50)
        self.sociability = BehaviourValueNormalizer.clampUnit(sociability, fallback: 0.50)
        self.confidence = BehaviourValueNormalizer.clampUnit(confidence, fallback: 0.60)
        self.patience = BehaviourValueNormalizer.clampUnit(patience, fallback: 0.60)
        self.calmness = BehaviourValueNormalizer.clampUnit(calmness, fallback: 0.55)
        self.initiative = BehaviourValueNormalizer.clampUnit(initiative, fallback: 0.45)
    }
}

public struct BridgePersonalityProfile: Codable, Equatable, Sendable {
    public let preset: String
    public let name: String
    public let traits: BridgePersonalityTraits
    public let updatedAt: String?

    enum CodingKeys: String, CodingKey {
        case preset
        case name
        case traits
        case updatedAt = "updated_at"
    }

    public init(
        preset: String,
        name: String,
        traits: BridgePersonalityTraits,
        updatedAt: String? = nil
    ) {
        self.preset = preset
        self.name = name
        self.traits = traits
        self.updatedAt = updatedAt
    }
}

public struct BridgePersonalityBehaviourPriors: Codable, Equatable, Sendable {
    public let wanderUtilityBias: Double
    public let lookAroundUtilityBias: Double
    public let sitUtilityBias: Double
    public let wanderMultiplier: Double
    public let ambientCueMultiplier: Double
    public let sitMultiplier: Double
    public let baselineEnergy: Double
    public let baselineEngagement: Double
    public let baselineCuriosity: Double
    public let baselineFocus: Double
    public let baselinePlayfulness: Double
    public let baselineCalmness: Double

    enum CodingKeys: String, CodingKey {
        case wanderUtilityBias = "wander_utility_bias"
        case lookAroundUtilityBias = "look_around_utility_bias"
        case sitUtilityBias = "sit_utility_bias"
        case wanderMultiplier = "wander_multiplier"
        case ambientCueMultiplier = "ambient_cue_multiplier"
        case sitMultiplier = "sit_multiplier"
        case baselineEnergy = "baseline_energy"
        case baselineEngagement = "baseline_engagement"
        case baselineCuriosity = "baseline_curiosity"
        case baselineFocus = "baseline_focus"
        case baselinePlayfulness = "baseline_playfulness"
        case baselineCalmness = "baseline_calmness"
    }

    public init(
        wanderUtilityBias: Double = 0.0,
        lookAroundUtilityBias: Double = 0.0,
        sitUtilityBias: Double = 0.0,
        wanderMultiplier: Double = 1.0,
        ambientCueMultiplier: Double = 1.0,
        sitMultiplier: Double = 1.0,
        baselineEnergy: Double = 0.65,
        baselineEngagement: Double = 0.50,
        baselineCuriosity: Double = 0.55,
        baselineFocus: Double = 0.55,
        baselinePlayfulness: Double = 0.50,
        baselineCalmness: Double = 0.55
    ) {
        self.wanderUtilityBias = wanderUtilityBias
        self.lookAroundUtilityBias = lookAroundUtilityBias
        self.sitUtilityBias = sitUtilityBias
        self.wanderMultiplier = wanderMultiplier
        self.ambientCueMultiplier = ambientCueMultiplier
        self.sitMultiplier = sitMultiplier
        self.baselineEnergy = baselineEnergy
        self.baselineEngagement = baselineEngagement
        self.baselineCuriosity = baselineCuriosity
        self.baselineFocus = baselineFocus
        self.baselinePlayfulness = baselinePlayfulness
        self.baselineCalmness = baselineCalmness
    }

    public func toDomainPriors() -> PersonalityBehaviourPriors {
        PersonalityBehaviourPriors(
            wanderUtilityBias: wanderUtilityBias,
            lookAroundUtilityBias: lookAroundUtilityBias,
            sitUtilityBias: sitUtilityBias,
            wanderMultiplier: wanderMultiplier,
            ambientCueMultiplier: ambientCueMultiplier,
            sitMultiplier: sitMultiplier,
            baselineEnergy: baselineEnergy,
            baselineEngagement: baselineEngagement,
            baselineCuriosity: baselineCuriosity,
            baselineFocus: baselineFocus,
            baselinePlayfulness: baselinePlayfulness,
            baselineCalmness: baselineCalmness
        )
    }
}

public struct BridgePersonalityStateResponse: Codable, Equatable, Sendable {
    public let profile: BridgePersonalityProfile
    public let priors: BridgePersonalityBehaviourPriors
    public let presets: [String]
    public let stylePreview: String

    enum CodingKeys: String, CodingKey {
        case profile
        case priors
        case presets
        case stylePreview = "style_preview"
    }

    public init(
        profile: BridgePersonalityProfile,
        priors: BridgePersonalityBehaviourPriors,
        presets: [String] = [],
        stylePreview: String = ""
    ) {
        self.profile = profile
        self.priors = priors
        self.presets = presets
        self.stylePreview = stylePreview
    }
}

public struct BridgePersonalityUpdateRequest: Codable, Equatable, Sendable {
    public let preset: String?
    public let name: String?
    public let traits: BridgePersonalityTraits?

    public init(
        preset: String? = nil,
        name: String? = nil,
        traits: BridgePersonalityTraits? = nil
    ) {
        self.preset = preset
        self.name = name
        self.traits = traits
    }
}

public struct BridgePersonalityUpdatedPayload: Codable, Equatable, Sendable {
    public let profile: BridgePersonalityProfile
    public let priors: BridgePersonalityBehaviourPriors
}

public struct BridgeVoiceTranscribeRequest: Codable, Equatable, Sendable {
    public let samples: [Float]
    public let sampleRate: Int
    public let language: String?

    enum CodingKeys: String, CodingKey {
        case samples
        case sampleRate = "sample_rate"
        case language
    }

    public init(
        samples: [Float],
        sampleRate: Int = 16_000,
        language: String? = nil
    ) {
        self.samples = samples
        self.sampleRate = min(max(sampleRate, 8_000), 48_000)
        self.language = language
    }
}

public struct BridgeVoiceTranscribeResponse: Codable, Equatable, Sendable {
    public let text: String
    public let isFinal: Bool
    public let filteredNoise: Bool
    public let provider: String
    public let confidence: Double

    enum CodingKeys: String, CodingKey {
        case text
        case isFinal = "is_final"
        case filteredNoise = "filtered_noise"
        case provider
        case confidence
    }

    public init(
        text: String,
        isFinal: Bool = true,
        filteredNoise: Bool = false,
        provider: String,
        confidence: Double
    ) {
        self.text = text
        self.isFinal = isFinal
        self.filteredNoise = filteredNoise
        self.provider = provider
        self.confidence = confidence
    }
}

public struct BridgeVoiceSynthesizeRequest: Codable, Equatable, Sendable {
    public let text: String
    public let voice: String?
    public let speed: Double

    public init(text: String, voice: String? = nil, speed: Double = 1.0) {
        self.text = text
        self.voice = voice
        self.speed = min(max(speed.isFinite ? speed : 1.0, 0.5), 2.0)
    }
}

public struct BridgeVoiceSynthesizeResponse: Codable, Equatable, Sendable {
    public let audioBase64: String
    public let sampleRate: Int
    public let provider: String

    enum CodingKeys: String, CodingKey {
        case audioBase64 = "audio_base64"
        case sampleRate = "sample_rate"
        case provider
    }

    public init(audioBase64: String, sampleRate: Int, provider: String) {
        self.audioBase64 = audioBase64
        self.sampleRate = sampleRate
        self.provider = provider
    }
}

/// Strictly non-content perception audit event forwarded to SQLite v8 (`PHASE-M M4`).
public struct BridgePerceptionAuditEventRequest: Codable, Equatable, Sendable {
    public let eventId: String?
    public let timestamp: String?
    public let tier: String
    public let appName: String?
    public let bundleIdentifier: String?
    public let outcome: String
    public let usedMultimodalImage: Bool
    public let redactionCount: Int

    enum CodingKeys: String, CodingKey {
        case eventId = "event_id"
        case timestamp
        case tier
        case appName = "app_name"
        case bundleIdentifier = "bundle_identifier"
        case outcome
        case usedMultimodalImage = "used_multimodal_image"
        case redactionCount = "redaction_count"
    }

    public init(
        eventId: String? = nil,
        timestamp: String? = nil,
        tier: String,
        appName: String? = nil,
        bundleIdentifier: String? = nil,
        outcome: String,
        usedMultimodalImage: Bool = false,
        redactionCount: Int = 0
    ) {
        self.eventId = eventId
        self.timestamp = timestamp
        self.tier = tier
        self.appName = appName
        self.bundleIdentifier = bundleIdentifier
        self.outcome = outcome
        self.usedMultimodalImage = usedMultimodalImage
        self.redactionCount = max(0, redactionCount)
    }
}

public struct BridgePerceptionAuditEntry: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let timestamp: String
    public let tier: String
    public let appName: String?
    public let bundleIdentifier: String?
    public let outcome: String
    public let usedMultimodalImage: Bool
    public let redactionCount: Int

    enum CodingKeys: String, CodingKey {
        case id
        case timestamp
        case tier
        case appName = "app_name"
        case bundleIdentifier = "bundle_identifier"
        case outcome
        case usedMultimodalImage = "used_multimodal_image"
        case redactionCount = "redaction_count"
    }

    public init(
        id: String,
        timestamp: String,
        tier: String,
        appName: String?,
        bundleIdentifier: String?,
        outcome: String,
        usedMultimodalImage: Bool,
        redactionCount: Int
    ) {
        self.id = id
        self.timestamp = timestamp
        self.tier = tier
        self.appName = appName
        self.bundleIdentifier = bundleIdentifier
        self.outcome = outcome
        self.usedMultimodalImage = usedMultimodalImage
        self.redactionCount = redactionCount
    }
}

public struct BridgePerceptionAuditListResponse: Codable, Equatable, Sendable {
    public let entries: [BridgePerceptionAuditEntry]
    public let totalCount: Int

    enum CodingKeys: String, CodingKey {
        case entries
        case totalCount = "total_count"
    }

    public init(entries: [BridgePerceptionAuditEntry], totalCount: Int) {
        self.entries = entries
        self.totalCount = totalCount
    }
}

// MARK: - Agent Security & Human Approval DTOs (`PHASE-N N2`)

public struct BridgeAgentApprovalRequestPayload: Codable, Equatable, Identifiable, Sendable {
    public let requestId: String
    public let taskId: String?
    public let stepId: String?
    public let toolName: String
    public let riskTier: Int
    public let riskLabel: String
    public let argumentsSummary: [String: BridgeJSONValue]
    public let targetPaths: [String]
    public let targetUrls: [String]
    public let status: String
    public let createdAt: String
    public let expiresAt: String
    public let decisionReason: String?

    public var id: String { requestId }

    enum CodingKeys: String, CodingKey {
        case requestId = "request_id"
        case taskId = "task_id"
        case stepId = "step_id"
        case toolName = "tool_name"
        case riskTier = "risk_tier"
        case riskLabel = "risk_label"
        case argumentsSummary = "arguments_summary"
        case targetPaths = "target_paths"
        case targetUrls = "target_urls"
        case status
        case createdAt = "created_at"
        case expiresAt = "expires_at"
        case decisionReason = "decision_reason"
    }

    public init(
        requestId: String,
        taskId: String? = nil,
        stepId: String? = nil,
        toolName: String,
        riskTier: Int,
        riskLabel: String,
        argumentsSummary: [String: BridgeJSONValue] = [:],
        targetPaths: [String] = [],
        targetUrls: [String] = [],
        status: String = "pending",
        createdAt: String = "",
        expiresAt: String = "",
        decisionReason: String? = nil
    ) {
        self.requestId = requestId
        self.taskId = taskId
        self.stepId = stepId
        self.toolName = toolName
        self.riskTier = riskTier
        self.riskLabel = riskLabel
        self.argumentsSummary = argumentsSummary
        self.targetPaths = targetPaths
        self.targetUrls = targetUrls
        self.status = status
        self.createdAt = createdAt
        self.expiresAt = expiresAt
        self.decisionReason = decisionReason
    }
}

public struct BridgeAgentApprovalRequestListResponse: Codable, Equatable, Sendable {
    public let requests: [BridgeAgentApprovalRequestPayload]
    public let totalCount: Int

    enum CodingKeys: String, CodingKey {
        case requests
        case totalCount = "total_count"
    }
}

public struct BridgeAgentApprovalResolvedPayload: Codable, Equatable, Sendable {
    public let requestId: String
    public let status: String
    public let approved: Bool
    public let tokenId: String?

    enum CodingKeys: String, CodingKey {
        case requestId = "request_id"
        case status
        case approved
        case tokenId = "token_id"
    }
}

public struct BridgeAgentApproveRequest: Codable, Equatable, Sendable {
    public let requestId: String
    public let approved: Bool
    public let reason: String?
    public let ttlSeconds: Double?

    enum CodingKeys: String, CodingKey {
        case requestId = "request_id"
        case approved
        case reason
        case ttlSeconds = "ttl_seconds"
    }

    public init(
        requestId: String,
        approved: Bool,
        reason: String? = nil,
        ttlSeconds: Double? = nil
    ) {
        self.requestId = requestId
        self.approved = approved
        self.reason = reason
        self.ttlSeconds = ttlSeconds
    }
}

public struct BridgeAgentApproveResponse: Codable, Equatable, Sendable {
    public let requestId: String
    public let status: String
    public let approved: Bool
    public let approvalToken: String?
    public let tokenId: String?
    public let expiresAt: String?

    enum CodingKeys: String, CodingKey {
        case requestId = "request_id"
        case status
        case approved
        case approvalToken = "approval_token"
        case tokenId = "token_id"
        case expiresAt = "expires_at"
    }

    public init(
        requestId: String,
        status: String,
        approved: Bool,
        approvalToken: String? = nil,
        tokenId: String? = nil,
        expiresAt: String? = nil
    ) {
        self.requestId = requestId
        self.status = status
        self.approved = approved
        self.approvalToken = approvalToken
        self.tokenId = tokenId
        self.expiresAt = expiresAt
    }
}

// MARK: - Multi-Step Agent Execution DTOs (`PHASE-N N3`)

public struct BridgeAgentTaskStatusPayload: Codable, Equatable, Sendable {
    public let taskId: String
    public let goal: String
    public let status: String
    public let currentStepIndex: Int
    public let behaviourCue: String
    public let resultSummary: String?
    public let errorMessage: String?
    public let detail: String?

    enum CodingKeys: String, CodingKey {
        case taskId = "task_id"
        case goal
        case status
        case currentStepIndex = "current_step_index"
        case behaviourCue = "behaviour_cue"
        case resultSummary = "result_summary"
        case errorMessage = "error_message"
        case detail
    }
}

public struct BridgeAgentPlannedStepInput: Codable, Equatable, Sendable {
    public let title: String
    public let toolName: String
    public let toolArgs: [String: BridgeJSONValue]
    public let expectedOutputKeys: [String]

    enum CodingKeys: String, CodingKey {
        case title
        case toolName = "tool_name"
        case toolArgs = "tool_args"
        case expectedOutputKeys = "expected_output_keys"
    }

    public init(
        title: String,
        toolName: String,
        toolArgs: [String: BridgeJSONValue] = [:],
        expectedOutputKeys: [String] = []
    ) {
        self.title = title
        self.toolName = toolName
        self.toolArgs = toolArgs
        self.expectedOutputKeys = expectedOutputKeys
    }
}

public struct BridgeAgentRunRequest: Codable, Equatable, Sendable {
    public let goal: String
    public let steps: [BridgeAgentPlannedStepInput]?
    public let waitForCompletion: Bool
    public let tier: String?
    public let maxRiskTier: Int?

    enum CodingKeys: String, CodingKey {
        case goal
        case steps
        case waitForCompletion = "wait_for_completion"
        case tier
        case maxRiskTier = "max_risk_tier"
    }

    public init(
        goal: String,
        steps: [BridgeAgentPlannedStepInput]? = nil,
        waitForCompletion: Bool = true,
        tier: String? = nil,
        maxRiskTier: Int? = nil
    ) {
        self.goal = goal
        self.steps = steps
        self.waitForCompletion = waitForCompletion
        self.tier = tier
        self.maxRiskTier = maxRiskTier
    }
}

public struct BridgeAgentTaskStepResponse: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let taskId: String
    public let stepIndex: Int
    public let title: String
    public let toolName: String?
    public let riskTier: Int
    public let status: String
    public let errorMessage: String?
    public let output: [String: BridgeJSONValue]?

    enum CodingKeys: String, CodingKey {
        case id
        case taskId = "task_id"
        case stepIndex = "step_index"
        case title
        case toolName = "tool_name"
        case riskTier = "risk_tier"
        case status
        case errorMessage = "error_message"
        case output
    }
}

public struct BridgeAgentTaskResponse: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let goal: String
    public let status: String
    public let currentStepIndex: Int
    public let errorMessage: String?
    public let resultSummary: String?
    public let createdAt: String
    public let updatedAt: String
    public let completedAt: String?
    public let steps: [BridgeAgentTaskStepResponse]

    enum CodingKeys: String, CodingKey {
        case id
        case goal
        case status
        case currentStepIndex = "current_step_index"
        case errorMessage = "error_message"
        case resultSummary = "result_summary"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case completedAt = "completed_at"
        case steps
    }
}

public struct BridgeRouteClassifyRequest: Codable, Equatable, Sendable {
    public let text: String
    public let recentTurns: [String]

    enum CodingKeys: String, CodingKey {
        case text
        case recentTurns = "recent_turns"
    }

    public init(text: String, recentTurns: [String] = []) {
        self.text = text
        self.recentTurns = recentTurns
    }
}

public struct BridgeRouteClassifyResponse: Codable, Equatable, Sendable {
    public let intent: String
    public let confidence: Double
    public let isDesktopAction: Bool
    public let shouldUseRag: Bool
    public let toolName: String?
    public let stepTitle: String
    public let actionGoal: String?
    public let rootHint: String
    public let fileType: String
    public let isFollowup: Bool
    public let safetyBlocked: Bool
    public let blockedReason: String?
    public let latencyMs: Double
    public let bundleVersion: String

    enum CodingKeys: String, CodingKey {
        case intent
        case confidence
        case isDesktopAction = "is_desktop_action"
        case shouldUseRag = "should_use_rag"
        case toolName = "tool_name"
        case stepTitle = "step_title"
        case actionGoal = "action_goal"
        case rootHint = "root_hint"
        case fileType = "file_type"
        case isFollowup = "is_followup"
        case safetyBlocked = "safety_blocked"
        case blockedReason = "blocked_reason"
        case latencyMs = "latency_ms"
        case bundleVersion = "bundle_version"
    }
}

public struct BridgeDLBenchResponse: Codable, Equatable, Sendable {
    public let generatedAtIso: String
    public let fastMode: Bool
    public let totalEvalSeconds: Double
    public let allGatesPassed: Bool
    public let failedGates: [String]
    public let behaviour: [String: BridgeJSONValue]
    public let rag: [String: BridgeJSONValue]?
    public let intentRouter: [String: BridgeJSONValue]?

    enum CodingKeys: String, CodingKey {
        case generatedAtIso = "generated_at_iso"
        case fastMode = "fast_mode"
        case totalEvalSeconds = "total_eval_seconds"
        case allGatesPassed = "all_gates_passed"
        case failedGates = "failed_gates"
        case behaviour
        case rag
        case intentRouter = "intent_router"
    }
}

public struct BridgeDLContinualRequest: Codable, Equatable, Sendable {
    public let fineTuneRouter: Bool
    public let epochs: Int

    enum CodingKeys: String, CodingKey {
        case fineTuneRouter = "fine_tune_router"
        case epochs
    }

    public init(fineTuneRouter: Bool = true, epochs: Int = 3) {
        self.fineTuneRouter = fineTuneRouter
        self.epochs = epochs
    }
}

public struct BridgeDLContinualResponse: Codable, Equatable, Sendable {
    public let banditUpdatesApplied: Int
    public let banditCheckpointPath: String?
    public let routerReplaySamples: Int
    public let routerPromoted: Bool
    public let previousRouterVersion: String?
    public let newRouterVersion: String?
    public let rejectedReasons: [String]

    enum CodingKeys: String, CodingKey {
        case banditUpdatesApplied = "bandit_updates_applied"
        case banditCheckpointPath = "bandit_checkpoint_path"
        case routerReplaySamples = "router_replay_samples"
        case routerPromoted = "router_promoted"
        case previousRouterVersion = "previous_router_version"
        case newRouterVersion = "new_router_version"
        case rejectedReasons = "rejected_reasons"
    }
}

public struct BridgeDLContinualHistoryEntry: Codable, Equatable, Identifiable, Sendable {
    public let traceId: String
    public let recordedAt: String
    public let banditUpdates: Int
    public let replaySamples: Int
    public let routerPromoted: Bool
    public let previousVersion: String?
    public let newVersion: String?
    public let rejectedReasons: [String]
    public let outcome: String

    public var id: String { traceId.isEmpty ? recordedAt : traceId }

    enum CodingKeys: String, CodingKey {
        case traceId = "trace_id"
        case recordedAt = "recorded_at"
        case banditUpdates = "bandit_updates"
        case replaySamples = "replay_samples"
        case routerPromoted = "router_promoted"
        case previousVersion = "previous_version"
        case newVersion = "new_version"
        case rejectedReasons = "rejected_reasons"
        case outcome
    }
}

public struct BridgeDLContinualHistoryResponse: Codable, Equatable, Sendable {
    public let activeRouterVersion: String?
    public let pendingRouterReplaySamples: Int
    public let pendingFeedbackEvents: Int
    public let lastCycleAt: String?
    public let cooldownRemainingSeconds: Double
    public let readyForAutoCycle: Bool
    public let totalCycles: Int
    public let history: [BridgeDLContinualHistoryEntry]

    enum CodingKeys: String, CodingKey {
        case activeRouterVersion = "active_router_version"
        case pendingRouterReplaySamples = "pending_router_replay_samples"
        case pendingFeedbackEvents = "pending_feedback_events"
        case lastCycleAt = "last_cycle_at"
        case cooldownRemainingSeconds = "cooldown_remaining_seconds"
        case readyForAutoCycle = "ready_for_auto_cycle"
        case totalCycles = "total_cycles"
        case history
    }
}
