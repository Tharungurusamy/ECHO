"""Typed Pydantic v2 HTTP/WebSocket contracts for `echo_core.server` (`PHASE-F F2`)."""

from __future__ import annotations

from typing import Any, Literal

from pydantic import BaseModel, ConfigDict, Field, SecretStr

from echo_core.cognitive.prompt import PromptContextBlock
from echo_core.cognitive.types import (
    ChatImageAttachment,
    ChatMessage,
    ModelTier,
    ProviderKind,
)
from echo_core.memory.types import MemoryType, TurnRole


class ErrorDetail(BaseModel):
    """Structured API error payload shared with Swift `EchoBridge`."""

    code: str
    message: str
    request_id: str | None = None
    details: dict[str, Any] | None = None


class ErrorEnvelope(BaseModel):
    """Canonical top-level error envelope emitted by all HTTP error handlers."""

    error: ErrorDetail


class SubsystemStatus(BaseModel):
    """Health report for an individual `echo_core` subsystem."""

    name: str
    status: Literal["ready", "degraded", "disabled", "unconfigured"]
    detail: str | None = None


class HealthResponse(BaseModel):
    """Response payload for `GET /v1/health`."""

    status: Literal["ok", "shutting_down"]
    version: str
    python_version: str
    pid: int
    parent_pid: int | None = None
    uptime_seconds: float = Field(ge=0.0)
    data_dir: str
    socket_path: str
    subsystems: list[SubsystemStatus]


class ShutdownRequest(BaseModel):
    """Optional JSON body for `POST /v1/system/shutdown`."""

    reason: str = Field(default="requested", min_length=1, max_length=120)


class ShutdownResponse(BaseModel):
    """Response payload confirming cooperative sidecar termination."""

    accepted: bool
    status: Literal["shutting_down"]
    reason: str


class ServerEventMessage(BaseModel):
    """Structured event frame broadcast over `WS /v1/events`."""

    type: str
    timestamp: str
    sequence: int = Field(ge=1)
    payload: dict[str, Any] = Field(default_factory=dict)


class BehaviourScoreRequest(BaseModel):
    """Request payload for `POST /v1/behaviour/score` (`PHASE-E E3` / `PHASE-O O3`)."""

    schema_version: int = Field(default=1, ge=1)
    schema_hash: str = Field(min_length=1)
    features: list[float]
    policy_mode: Literal["mlp", "bandit"] = "mlp"
    shadow_mode: bool = False


class RankedBehaviourPrediction(BaseModel):
    """Ordered `(behaviour_id, probability)` pair emitted by `BehaviourNNService`."""

    behaviour_id: str
    probability: float = Field(ge=0.0, le=1.0)


class BehaviourScoreResponse(BaseModel):
    """Calibrated advisory score distribution returned by `POST /v1/behaviour/score`."""

    model_config = ConfigDict(protected_namespaces=())

    model_version: str
    schema_version: int
    schema_hash: str
    top_behaviour: str
    confidence: float = Field(ge=0.0, le=1.0)
    scores: dict[str, float]
    ranked: list[RankedBehaviourPrediction]
    inference_ms: float = Field(ge=0.0)
    policy_used: Literal["mlp", "bandit"] = "mlp"
    shadow_policy: str | None = None
    shadow_top_behaviour: str | None = None
    shadow_agreed: bool | None = None


class CognitiveConfigRequest(BaseModel):
    """Configuration update for `POST /v1/cognitive/config` (`PHASE-G G1`)."""

    provider: ProviderKind | None = None
    default_tier: ModelTier | None = None
    fast_model: str | None = None
    reasoning_model: str | None = None
    base_url: str | None = None
    api_key: SecretStr | None = None
    clear_api_key: bool = False
    fallback_provider: ProviderKind | None = None
    fallback_fast_model: str | None = None
    fallback_reasoning_model: str | None = None
    fallback_base_url: str | None = None
    fallback_api_key: SecretStr | None = None
    clear_fallback_api_key: bool = False


class CognitiveHealthResponse(BaseModel):
    """Secret-free cognitive readiness & active tier snapshot."""

    provider: ProviderKind
    default_tier: ModelTier
    fast_model: str
    reasoning_model: str
    base_url: str
    configured: bool
    requires_api_key: bool
    has_api_key: bool
    status: Literal["ready", "unconfigured", "degraded"]
    detail: str | None = None


PromptContextBlockInput = PromptContextBlock


class CognitiveChatRequest(BaseModel):
    """Streaming cognitive chat request for `POST /v1/cognitive/chat` (`PHASE-G G2`–`I3`)."""

    messages: list[ChatMessage] = Field(min_length=1)
    request_id: str | None = Field(default=None, min_length=1, max_length=128)
    session_id: str | None = Field(default=None, min_length=1, max_length=128)
    include_memory_context: bool = True
    preference_scopes: list[str] | None = None
    include_rag_context: bool = True
    include_personality_style: bool = True
    include_emotion_context: bool = False
    include_web_context: bool = True
    web_research_mode: Literal["auto", "always", "off"] = "auto"
    web_max_results: int = Field(default=3, ge=1, le=6)
    rag_routing_mode: Literal["auto", "always", "off"] = "auto"
    rag_collections: list[str] | None = None
    rag_max_chunks: int = Field(default=5, ge=1, le=12)
    rag_max_tokens: int = Field(default=900, ge=128, le=4096)
    tier: ModelTier | None = None
    system_prompt: str | None = None
    context_blocks: list[PromptContextBlock] = Field(default_factory=list)
    temperature: float = Field(default=0.7, ge=0.0, le=2.0)
    max_output_tokens: int | None = Field(default=None, ge=1)
    max_context_tokens: int = Field(default=4096, ge=128)
    model_override: str | None = None
    timeout_seconds: float | None = Field(default=None, gt=0.0, le=300.0)
    max_retries: int | None = Field(default=None, ge=0, le=5)
    images: list[ChatImageAttachment] = Field(default_factory=list, max_length=2)
    multimodal_consented: bool = False


class CognitiveCancelResponse(BaseModel):
    """Response payload for `POST /v1/cognitive/chat/{request_id}/cancel` (`G3`)."""

    accepted: bool
    request_id: str
    status: Literal["cancelled", "not_found"]


class MemoryRecordResponse(BaseModel):
    """Unified serialized view of any persistent memory record (`PHASE-H H2`)."""

    id: int
    memory_type: MemoryType
    source: str
    confidence: float
    importance: float
    created_at: str
    last_accessed_at: str
    expires_at: str | None = None
    superseded_by: int | None = None
    user_pinned: bool = False
    metadata: dict[str, Any] = Field(default_factory=dict)

    # Type-specific fields
    session_id: str | None = None
    role: str | None = None
    content: str | None = None
    token_count: int | None = None
    summary: str | None = None
    context_tags: list[str] | None = None
    subject: str | None = None
    fact: str | None = None
    category: str | None = None
    scope: str | None = None
    pref_key: str | None = None
    pref_value: str | None = None
    priority: int | None = None
    title: str | None = None
    trigger_pattern: str | None = None
    steps: list[str] | None = None
    success_count: int | None = None
    failure_count: int | None = None
    last_verified_at: str | None = None


class MemoryListResponse(BaseModel):
    """Response payload for `GET /v1/memory`."""

    memory_type: MemoryType
    items: list[MemoryRecordResponse]
    count: int


class MemoryCreateRequest(BaseModel):
    """Create payload for `POST /v1/memory` across all 5 memory types."""

    memory_type: MemoryType = "preference"
    source: str | None = None
    confidence: float | None = None
    importance: float | None = None
    expires_at: str | None = None
    user_pinned: bool | None = None
    metadata: dict[str, Any] = Field(default_factory=dict)

    # Short-term (`session_turn`)
    session_id: str | None = None
    role: TurnRole | None = None
    content: str | None = None
    token_count: int | None = Field(default=None, ge=0)

    # Episodic
    summary: str | None = None
    context_tags: list[str] = Field(default_factory=list)

    # Semantic
    subject: str | None = None
    fact: str | None = None
    category: str | None = None

    # Preference
    scope: str = "global"
    pref_key: str | None = None
    pref_value: str | None = None
    priority: int = 0
    supersede_existing: bool = True

    # Procedural
    title: str | None = None
    trigger_pattern: str | None = None
    steps: list[str] | None = None
    success_count: int = Field(default=0, ge=0)
    failure_count: int = Field(default=0, ge=0)
    last_verified_at: str | None = None


class MemoryUpdateRequest(BaseModel):
    """Partial update payload for `PATCH /v1/memory/{memory_type}/{record_id}`."""

    confidence: float | None = None
    importance: float | None = None
    expires_at: str | None = None
    clear_expires_at: bool = False
    user_pinned: bool | None = None
    metadata: dict[str, Any] | None = None

    content: str | None = None
    summary: str | None = None
    context_tags: list[str] | None = None
    subject: str | None = None
    fact: str | None = None
    category: str | None = None
    scope: str | None = None
    pref_key: str | None = None
    pref_value: str | None = None
    priority: int | None = None
    title: str | None = None
    trigger_pattern: str | None = None
    steps: list[str] | None = None
    success_count: int | None = Field(default=None, ge=0)
    failure_count: int | None = Field(default=None, ge=0)
    last_verified_at: str | None = None


class MemoryDeleteResponse(BaseModel):
    """Response payload for `DELETE /v1/memory/{memory_type}/{record_id}`."""

    deleted: bool
    memory_type: MemoryType
    record_id: int


class ClearShortTermRequest(BaseModel):
    """Request payload for `POST /v1/memory/short-term/clear`."""

    session_id: str | None = None
    compact: bool = False
    min_turns_to_compact: int = Field(default=2, ge=1, le=50)


class ClearShortTermResponse(BaseModel):
    """Response payload for `POST /v1/memory/short-term/clear`."""

    cleared_count: int
    session_id: str | None = None
    compacted_episodic: MemoryRecordResponse | None = None


class MemoryExtractRequest(BaseModel):
    """Explicit request to selectively extract episodic/semantic memories (`H3`)."""

    messages: list[ChatMessage] | None = None
    session_id: str | None = None


class MemoryExtractResponse(BaseModel):
    """Outcome summary returned by `POST /v1/memory/extract` (`H3`)."""

    skipped_trivial: bool
    created_episodic_ids: list[int]
    created_semantic_ids: list[int]
    deduplicated_episodic_ids: list[int]
    deduplicated_semantic_ids: list[int]
    superseded_semantic_pairs: list[list[int]]
    rejected_low_salience: int
    rejected_sensitive: int
    notes: list[str] = Field(default_factory=list)


class MemorySearchResponse(BaseModel):
    """Response payload for `GET /v1/memory/search` across all 5 memory types (`H4`)."""

    query: str
    items: list[MemoryRecordResponse]
    count: int


class ProceduralOutcomeRequest(BaseModel):
    """Outcome update payload for `POST /v1/memory/procedural/{record_id}/outcome` (`H4`)."""

    succeeded: bool


class MemoryRecallRequest(BaseModel):
    """Unified multi-factor cognitive recall request (`H4`)."""

    query: str
    max_memories: int = Field(default=6, ge=1, le=50)
    include_episodic: bool = True
    include_semantic: bool = True
    include_procedural: bool = True
    touch_accessed: bool = True


class RecalledMemoryItemResponse(BaseModel):
    """Single scored memory item returned by `POST /v1/memory/recall` (`H4`)."""

    memory_type: MemoryType
    record_id: int
    score: float
    recency_score: float
    importance_score: float
    relevance_score: float
    title: str
    content: str
    source: str
    confidence: float
    importance: float
    user_pinned: bool
    created_at: str
    last_accessed_at: str
    metadata: dict[str, Any] = Field(default_factory=dict)


class MemoryRecallResponse(BaseModel):
    """Response payload for `POST /v1/memory/recall` (`H4`)."""

    query: str
    items: list[RecalledMemoryItemResponse]
    count: int


class RagCitationResponse(BaseModel):
    """Clickable source citation attached to RAG search and cognitive chat answers (`I3`)."""

    citation_index: int
    chunk_id: int
    source_id: int
    collection: str
    source_path: str
    file_uri: str
    section: str | None = None
    page_number: int | None = None
    chunk_index: int
    snippet: str
    rrf_score: float
    lexical_score: float
    vector_score: float | None = None
    matched_modes: list[str] = Field(default_factory=list)


class RagHybridHitResponse(BaseModel):
    """RRF-fused chunk hit returned by `POST /v1/rag/search` (`I3`)."""

    chunk_id: int
    source_id: int
    collection: str
    source_path: str
    section: str | None = None
    page_number: int | None = None
    chunk_index: int
    content: str
    rrf_score: float
    lexical_rank: int | None = None
    vector_rank: int | None = None
    bm25_score: float | None = None
    lexical_score: float
    vector_score: float | None = None
    matched_modes: list[str] = Field(default_factory=list)


class RagSearchRequest(BaseModel):
    """Hybrid search payload for `POST /v1/rag/search` (`I3`)."""

    query: str
    collections: list[str] | None = None
    limit: int = Field(default=6, ge=1, le=25)
    min_vector_similarity: float | None = Field(default=None, ge=-1.0, le=1.0)
    enable_mmr: bool = True
    include_packed_context: bool = True
    max_context_tokens: int = Field(default=900, ge=128, le=4096)


class RagSearchResponse(BaseModel):
    """Response payload for `POST /v1/rag/search` (`I3`)."""

    query: str
    hits: list[RagHybridHitResponse]
    citations: list[RagCitationResponse] = Field(default_factory=list)
    packed_context: str | None = None
    used_tokens: int = 0
    count: int


class RagStatsResponse(BaseModel):
    """Dual-index consistency and inventory metrics (`I4`)."""

    source_count: int
    chunk_count: int
    fts_count: int
    vector_count: int
    in_sync: bool
    collections: list[str] = Field(default_factory=list)


class RagSourceSummaryResponse(BaseModel):
    """Serialized indexed RAG source record (`I4`)."""

    id: int
    path: str
    collection: str
    media_type: str
    file_size: int
    chunk_count: int
    updated_at: str


class RagCollectionsResponse(BaseModel):
    """Response payload for `GET /v1/rag/collections` (`I4`)."""

    stats: RagStatsResponse
    sources: list[RagSourceSummaryResponse] = Field(default_factory=list)


class RagIngestRequest(BaseModel):
    """Request payload for `POST /v1/rag/ingest` (`I4`)."""

    path: str = Field(min_length=1, max_length=2048)
    collection: str = Field(default="default", min_length=1, max_length=128)
    recursive: bool = True
    prune_deleted: bool = False


class RagIngestResponse(BaseModel):
    """Ingestion summary for a file or folder via `/v1/rag/ingest` (`I4`)."""

    path: str
    collection: str
    ingested_count: int
    updated_count: int
    skipped_count: int
    error_count: int
    stats: RagStatsResponse


class RagDeleteResponse(BaseModel):
    """Deletion confirmation for `DELETE /v1/rag/sources/{source_id}` (`I4`)."""

    deleted: bool
    source_id: int
    stats: RagStatsResponse


class RagReindexRequest(BaseModel):
    """Optional collection-scoped re-index trigger (`I4`)."""

    collection: str | None = None
    prune_missing: bool = True


class RagReindexResponse(BaseModel):
    """Re-index summary for `POST /v1/rag/reindex` (`I4`)."""

    reindexed_chunks: int
    pruned_sources: int
    stats: RagStatsResponse


class DesktopFeedbackSignalPayload(BaseModel):
    """Structured implicit desktop signal received from `EchoBehaviour` (`J1`)."""

    cue_kind: str = Field(min_length=1, max_length=120)
    related_behaviour: str = Field(min_length=1, max_length=64)
    elapsed_seconds: float = Field(default=1.0, ge=0.0)
    context_category: str = Field(default="unknown", max_length=64)
    confidence: float = Field(default=0.65, ge=0.0, le=1.0)
    polarity: float = Field(default=-0.7, ge=-1.0, le=1.0)
    metadata: dict[str, Any] = Field(default_factory=dict)


class LearningInterpretRequest(BaseModel):
    """Interpretation request for natural-language feedback or desktop signals (`J1`/`J2`)."""

    text: str | None = None
    desktop_signal: DesktopFeedbackSignalPayload | None = None
    source: str = Field(default="chat_turn", min_length=1, max_length=64)
    context: dict[str, Any] = Field(default_factory=dict)
    allow_llm_fallback: bool = True
    persist: bool = True
    apply_policy: bool = False


class PolicyDeltaResponse(BaseModel):
    """Serialized bounded Stage 3 behaviour policy delta (`J2`)."""

    id: int | None = None
    delta_uid: str
    target_key: str
    context_scope: str
    delta: float = Field(ge=-0.5, le=0.5)
    source_event_id: int | None = None
    active: bool = True
    created_at: str | None = None
    updated_at: str
    reverted_at: str | None = None


class PolicyDeltasListResponse(BaseModel):
    """Active policy deltas response for `GET /v1/learning/deltas` (`J2`)."""

    items: list[PolicyDeltaResponse] = Field(default_factory=list)
    count: int


class LearningApplyRequest(BaseModel):
    """Apply feedback into bounded behaviour deltas and/or memory overrides (`J2`)."""

    text: str | None = None
    desktop_signal: DesktopFeedbackSignalPayload | None = None
    source: str = Field(default="chat_turn", min_length=1, max_length=64)
    context: dict[str, Any] = Field(default_factory=dict)
    allow_llm_fallback: bool = True
    feedback_type: str | None = None
    target_domain: str | None = None
    extracted_key: str | None = None
    extracted_value: str | None = None
    polarity: float = Field(default=0.0, ge=-1.0, le=1.0)
    confidence: float = Field(default=0.9, ge=0.0, le=1.0)
    signal_summary: str | None = None


class LearningEventResponse(BaseModel):
    """Serialized Rapid Learning audit record or classified candidate (`J1`)."""

    id: int | None = None
    event_uid: str
    feedback_type: str
    target_domain: str
    source: str
    signal_summary: str
    extracted_key: str | None = None
    extracted_value: str | None = None
    polarity: float
    confidence: float
    classifier_method: str
    applied: bool
    before_state: dict[str, Any] = Field(default_factory=dict)
    after_state: dict[str, Any] = Field(default_factory=dict)
    context: dict[str, Any] = Field(default_factory=dict)
    created_at: str | None = None
    reverted_at: str | None = None


class LearningInterpretResponse(BaseModel):
    """Response payload for `POST /v1/learning/interpret` (`J1`/`J2`)."""

    matched: bool
    used_llm: bool
    persisted: bool
    skipped_reason: str | None = None
    events: list[LearningEventResponse] = Field(default_factory=list)
    deltas: list[PolicyDeltaResponse] = Field(default_factory=list)


class LearningApplyResponse(BaseModel):
    """Response payload for `POST /v1/learning/apply` (`J2`)."""

    applied_count: int
    events: list[LearningEventResponse] = Field(default_factory=list)
    deltas: list[PolicyDeltaResponse] = Field(default_factory=list)
    superseded_semantic_ids: list[int] = Field(default_factory=list)
    updated_preference_ids: list[int] = Field(default_factory=list)
    skipped_reasons: list[str] = Field(default_factory=list)


class LearningEventsListResponse(BaseModel):
    """Audit listing response for `GET /v1/learning/events` (`J1`)."""

    items: list[LearningEventResponse] = Field(default_factory=list)
    count: int


class LearningRollbackResponse(BaseModel):
    """Rollback result for `POST /v1/learning/events/{event_id}/rollback` (`J3`)."""

    reverted: bool
    already_reverted: bool = False
    event: LearningEventResponse
    restored_delta: PolicyDeltaResponse | None = None
    active_deltas: list[PolicyDeltaResponse] = Field(default_factory=list)


class PersonalityTraitsSchema(BaseModel):
    """8 normalized ``[0.0, 1.0]`` personality traits (`PHASE-K K1`)."""

    curiosity: float = Field(default=0.55, ge=0.0, le=1.0)
    humor: float = Field(default=0.45, ge=0.0, le=1.0)
    playfulness: float = Field(default=0.50, ge=0.0, le=1.0)
    sociability: float = Field(default=0.50, ge=0.0, le=1.0)
    confidence: float = Field(default=0.60, ge=0.0, le=1.0)
    patience: float = Field(default=0.60, ge=0.0, le=1.0)
    calmness: float = Field(default=0.55, ge=0.0, le=1.0)
    initiative: float = Field(default=0.45, ge=0.0, le=1.0)


class PersonalityProfileResponse(BaseModel):
    """Serialized persisted `PersonalityProfile` (`K1`)."""

    preset: str
    name: str
    traits: PersonalityTraitsSchema
    updated_at: str | None = None


class PersonalityBehaviourPriorsResponse(BaseModel):
    """Clamped priors & baselines synced into Swift `EchoBehaviour` (`K1`)."""

    wander_utility_bias: float = Field(ge=-0.25, le=0.25)
    look_around_utility_bias: float = Field(ge=-0.25, le=0.25)
    sit_utility_bias: float = Field(ge=-0.25, le=0.25)
    wander_multiplier: float = Field(ge=0.5, le=1.5)
    ambient_cue_multiplier: float = Field(ge=0.5, le=1.5)
    sit_multiplier: float = Field(ge=0.5, le=1.5)
    baseline_energy: float = Field(ge=0.0, le=1.0)
    baseline_engagement: float = Field(ge=0.0, le=1.0)
    baseline_curiosity: float = Field(ge=0.0, le=1.0)
    baseline_focus: float = Field(ge=0.0, le=1.0)
    baseline_playfulness: float = Field(ge=0.0, le=1.0)
    baseline_calmness: float = Field(ge=0.0, le=1.0)


class PersonalityStateResponse(BaseModel):
    """Combined payload returned by `GET /v1/personality` and `PUT /v1/personality` (`K1`)."""

    profile: PersonalityProfileResponse
    priors: PersonalityBehaviourPriorsResponse
    presets: list[str] = Field(default_factory=list)
    style_preview: str


class PersonalityUpdateRequest(BaseModel):
    """Update request switching preset or tuning individual `[0, 1]` traits (`K1`)."""

    preset: str | None = Field(default=None, min_length=1, max_length=64)
    name: str | None = Field(default=None, min_length=1, max_length=64)
    traits: PersonalityTraitsSchema | None = None


class VoiceTranscribeRequest(BaseModel):
    """In-memory audio samples submitted to optional backend `VoiceService` (`L2`)."""

    samples: list[float] = Field(default_factory=list, max_length=480_000)
    sample_rate: int = Field(default=16_000, ge=8_000, le=48_000)
    language: str | None = Field(default=None, max_length=16)


class VoiceTranscribeResponse(BaseModel):
    """Normalized STT transcript or noise-filtered result returned by `/v1/voice/transcribe`."""

    text: str
    is_final: bool = True
    filtered_noise: bool = False
    provider: str
    confidence: float = Field(ge=0.0, le=1.0)


class VoiceSynthesizeRequest(BaseModel):
    """Speech synthesis request routed to optional backend `TTSService` (`L3`)."""

    text: str = Field(min_length=1, max_length=4096)
    voice: str | None = Field(default=None, max_length=64)
    speed: float = Field(default=1.0, ge=0.5, le=2.0)


class VoiceSynthesizeResponse(BaseModel):
    """In-memory synthesized audio response returned by `/v1/voice/synthesize` (`L3`)."""

    audio_base64: str
    sample_rate: int
    provider: str


class PerceptionAuditCreateRequest(BaseModel):
    """Strict non-content perception audit write schema (`PHASE-M M4`)."""

    model_config = ConfigDict(extra="forbid")

    event_id: str | None = Field(default=None, min_length=1, max_length=128)
    timestamp: str | None = Field(default=None, min_length=1, max_length=64)
    tier: Literal["tier0", "tier1", "tier2", "tier2_multimodal"]
    app_name: str | None = Field(default=None, max_length=120)
    bundle_identifier: str | None = Field(default=None, max_length=160)
    outcome: Literal[
        "captured",
        "blocked_by_user_setting",
        "blocked_by_consent",
        "blocked_by_denylist",
        "blocked_by_tcc",
        "unavailable",
        "timed_out",
    ]
    used_multimodal_image: bool = False
    redaction_count: int = Field(default=0, ge=0, le=100_000)


class PerceptionAuditEntryResponse(BaseModel):
    """Strictly non-content perception audit entry returned by `/v1/perception/audit`."""

    id: str
    timestamp: str
    tier: str
    app_name: str | None = None
    bundle_identifier: str | None = None
    outcome: str
    used_multimodal_image: bool
    redaction_count: int


class PerceptionAuditListResponse(BaseModel):
    """Paginated list of non-content perception audit entries."""

    entries: list[PerceptionAuditEntryResponse] = Field(default_factory=list)
    total_count: int = Field(ge=0)


class ToolSpecResponse(BaseModel):
    """Serialized registered tool contract and JSON schemas (`PHASE-N N1`)."""

    name: str
    description: str
    risk_tier: int = Field(ge=0, le=3)
    risk_label: str
    requires_approval: bool
    timeout_seconds: float
    input_schema: dict[str, Any] = Field(default_factory=dict)
    output_schema: dict[str, Any] = Field(default_factory=dict)


class ToolListResponse(BaseModel):
    """List of registered tools in `ToolRegistry`."""

    tools: list[ToolSpecResponse] = Field(default_factory=list)
    count: int = Field(ge=0)


class ToolValidateCallRequest(BaseModel):
    """Schema-validation preflight payload for `POST /v1/tools/validate` (`N1`)."""

    model_config = ConfigDict(extra="forbid")

    tool_name: str = Field(min_length=1, max_length=120)
    arguments: dict[str, Any] = Field(default_factory=dict)
    task_id: str | None = Field(default=None, max_length=128)
    step_id: str | None = Field(default=None, max_length=128)


class ToolValidateCallResponse(BaseModel):
    """Normalized Pydantic-validated tool call contract returned by `/v1/tools/validate`."""

    valid: bool
    tool_name: str
    risk_tier: int = Field(ge=0, le=3)
    requires_approval: bool
    validated_input: dict[str, Any] = Field(default_factory=dict)


class ToolAuditEntryResponse(BaseModel):
    """Single secret-redacted `tool_audit_log` row."""

    audit_id: str
    task_id: str | None = None
    step_id: str | None = None
    tool_name: str
    risk_tier: int = Field(ge=0, le=3)
    arguments_summary: dict[str, Any] = Field(default_factory=dict)
    outcome: str
    error_code: str | None = None
    error_message: str | None = None
    approval_token_id: str | None = None
    duration_ms: float | None = None
    created_at: str


class ToolAuditListResponse(BaseModel):
    """Paginated `tool_audit_log` entries returned by `GET /v1/tools/audit`."""

    entries: list[ToolAuditEntryResponse] = Field(default_factory=list)
    total_count: int = Field(ge=0)


class TaskStepResponse(BaseModel):
    """Serialized persisted `TaskStepRecord` (`PHASE-N N1`)."""

    id: str
    task_id: str
    step_index: int
    title: str
    tool_name: str | None = None
    tool_args: dict[str, Any] = Field(default_factory=dict)
    risk_tier: int = Field(ge=0, le=3)
    status: str
    output: dict[str, Any] | None = None
    error_message: str | None = None
    created_at: str
    updated_at: str


class TaskResponse(BaseModel):
    """Serialized persisted `TaskRecord` (`PHASE-N N1`)."""

    id: str
    goal: str
    status: str
    current_step_index: int
    error_message: str | None = None
    result_summary: str | None = None
    metadata: dict[str, Any] = Field(default_factory=dict)
    created_at: str
    updated_at: str
    completed_at: str | None = None
    steps: list[TaskStepResponse] = Field(default_factory=list)


class TaskListResponse(BaseModel):
    """Paginated persisted agent tasks returned by `GET /v1/agent/tasks`."""

    tasks: list[TaskResponse] = Field(default_factory=list)
    total_count: int = Field(ge=0)


class AgentApprovalRequestCreate(BaseModel):
    """Request payload creating a pending human approval prompt (`PHASE-N N2`)."""

    model_config = ConfigDict(extra="forbid")

    tool_name: str = Field(min_length=1, max_length=120)
    arguments: dict[str, Any] = Field(default_factory=dict)
    task_id: str | None = Field(default=None, max_length=128)
    step_id: str | None = Field(default=None, max_length=128)
    ttl_seconds: float | None = Field(default=None, ge=1.0, le=900.0)


class AgentApprovalRequestResponse(BaseModel):
    """Pending or resolved approval prompt emitted over `WS /v1/events` and HTTP."""

    request_id: str
    task_id: str | None = None
    step_id: str | None = None
    tool_name: str
    risk_tier: int = Field(ge=0, le=3)
    risk_label: str
    arguments_summary: dict[str, Any] = Field(default_factory=dict)
    target_paths: list[str] = Field(default_factory=list)
    target_urls: list[str] = Field(default_factory=list)
    status: Literal["pending", "approved", "denied", "expired"]
    created_at: str
    expires_at: str
    decision_reason: str | None = None


class AgentApprovalRequestListResponse(BaseModel):
    """List of active pending human approval requests."""

    requests: list[AgentApprovalRequestResponse] = Field(default_factory=list)
    total_count: int = Field(ge=0)


class AgentApproveRequest(BaseModel):
    """User approval or denial submitted from Swift `ApprovalSheetView` (`PHASE-N N2`)."""

    model_config = ConfigDict(extra="forbid")

    request_id: str = Field(min_length=1, max_length=128)
    approved: bool
    reason: str | None = Field(default=None, max_length=240)
    ttl_seconds: float | None = Field(default=None, ge=1.0, le=900.0)


class AgentApproveResponse(BaseModel):
    """Resolution returned by `POST /v1/agent/approve` including single-use `ApprovalToken`."""

    request_id: str
    status: Literal["approved", "denied"]
    approved: bool
    approval_token: str | None = None
    token_id: str | None = None
    expires_at: str | None = None


class ToolAuthorizeRequest(BaseModel):
    """Preflight security check verifying containment and `ApprovalToken` (`PHASE-N N2`)."""

    model_config = ConfigDict(extra="forbid")

    tool_name: str = Field(min_length=1, max_length=120)
    arguments: dict[str, Any] = Field(default_factory=dict)
    task_id: str | None = Field(default=None, max_length=128)
    step_id: str | None = Field(default=None, max_length=128)
    approval_token: str | None = Field(default=None, max_length=512)


class ToolAuthorizeResponse(BaseModel):
    """Authorization proof returned by `POST /v1/tools/authorize`."""

    authorized: bool
    tool_name: str
    risk_tier: int = Field(ge=0, le=3)
    authorized_paths: list[str] = Field(default_factory=list)
    authorized_urls: list[str] = Field(default_factory=list)
    approval_token_id: str | None = None


class AgentPlannedStepInput(BaseModel):
    """Explicit step input accepted on `POST /v1/agent/run` (`PHASE-N N3`)."""

    model_config = ConfigDict(extra="forbid")

    title: str = Field(min_length=1, max_length=240)
    tool_name: str = Field(min_length=1, max_length=120)
    tool_args: dict[str, Any] = Field(default_factory=dict)
    expected_output_keys: list[str] = Field(default_factory=list, max_length=16)


class AgentRunRequest(BaseModel):
    """Plan and execute a multi-step agent task (`POST /v1/agent/run`, `N3`)."""

    model_config = ConfigDict(extra="forbid")

    goal: str = Field(min_length=1, max_length=1000)
    steps: list[AgentPlannedStepInput] | None = Field(default=None, min_length=1, max_length=20)
    wait_for_completion: bool = True
    tier: ModelTier | None = None
    max_risk_tier: int | None = Field(default=None, ge=0, le=3)


class SaveTaskProcedureRequest(BaseModel):
    """Explicit user confirmation payload saving a completed task to ProceduralMemory (`N4`)."""

    model_config = ConfigDict(extra="forbid")

    confirmed: bool = False
    title: str | None = Field(default=None, min_length=1, max_length=120)
    trigger_pattern: str | None = Field(default=None, min_length=1, max_length=160)


class ShadowComparisonRecordResponse(BaseModel):
    """Recent shadow comparison sample emitted on `GET /v1/behaviour/shadow` (`O3`)."""

    timestamp_iso: str
    schema_version: int
    schema_hash: str
    active_policy: Literal["mlp", "bandit"]
    shadow_mode_enabled: bool
    mlp_top_behaviour: str
    mlp_confidence: float
    bandit_top_behaviour: str
    bandit_confidence: float
    agreed: bool


class BehaviourShadowSummaryResponse(BaseModel):
    """Aggregate shadow-mode parity summary returned by `GET /v1/behaviour/shadow` (`O3`)."""

    bandit_available: bool
    bandit_name: str | None = None
    total_comparisons: int
    agreement_rate: float
    recent: list[ShadowComparisonRecordResponse] = Field(default_factory=list)


class RouteClassifyRequest(BaseModel):
    """Request payload for `POST /v1/routing/classify` (`Stage DL-3`)."""

    model_config = ConfigDict(extra="forbid")

    text: str = Field(min_length=1, max_length=1000)
    recent_turns: list[str] = Field(default_factory=list, max_length=8)


class RouteClassifyResponse(BaseModel):
    """Sub-5ms intent, tool & slot classification response (`Stage DL-3`)."""

    model_config = ConfigDict(protected_namespaces=())

    intent: str
    confidence: float = Field(ge=0.0, le=1.0)
    is_desktop_action: bool
    should_use_rag: bool
    tool_name: str | None = None
    tool_args: dict[str, Any] = Field(default_factory=dict)
    step_title: str = ""
    action_goal: str | None = None
    root_hint: str = "none"
    file_type: str = "none"
    is_followup: bool = False
    safety_blocked: bool = False
    blocked_reason: str | None = None
    latency_ms: float = Field(ge=0.0)
    bundle_version: str
    probabilities: dict[str, float] = Field(default_factory=dict)


class DLContinualRunRequest(BaseModel):
    """Request payload for `POST /v1/dl/continual/run` (`Stage DL-4`)."""

    model_config = ConfigDict(extra="forbid")

    fine_tune_router: bool = True
    epochs: int = Field(default=3, ge=1, le=8)


class DLContinualRunResponse(BaseModel):
    """Result payload returned by `POST /v1/dl/continual/run` (`Stage DL-4`)."""

    model_config = ConfigDict(protected_namespaces=())

    bandit_updates_applied: int
    bandit_checkpoint_path: str | None = None
    router_replay_samples: int
    router_promoted: bool
    previous_router_version: str | None = None
    new_router_version: str | None = None
    rejected_reasons: list[str] = Field(default_factory=list)
    before_metrics: dict[str, Any] = Field(default_factory=dict)
    after_metrics: dict[str, Any] = Field(default_factory=dict)


class DLBenchResponse(BaseModel):
    """Unified offline Stage DL-4 bench summary across DL-1..DL-3."""

    model_config = ConfigDict(protected_namespaces=())

    generated_at_iso: str
    fast_mode: bool
    total_eval_seconds: float
    all_gates_passed: bool
    failed_gates: list[str] = Field(default_factory=list)
    behaviour: dict[str, Any]
    rag: dict[str, Any] | None = None
    intent_router: dict[str, Any] | None = None


class DLContinualHistoryEntryResponse(BaseModel):
    """Single historical continual-learning cycle summary (`V2.6`)."""

    model_config = ConfigDict(protected_namespaces=())

    trace_id: str
    recorded_at: str
    bandit_updates: int = 0
    replay_samples: int = 0
    router_promoted: bool = False
    previous_version: str | None = None
    new_version: str | None = None
    rejected_reasons: list[str] = Field(default_factory=list)
    outcome: str = "completed"


class DLContinualHistoryResponse(BaseModel):
    """Replay queue & cycle ledger returned by `GET /v1/dl/continual/history` (`V2.6`)."""

    model_config = ConfigDict(protected_namespaces=())

    active_router_version: str | None = None
    pending_router_replay_samples: int = 0
    pending_feedback_events: int = 0
    last_cycle_at: str | None = None
    cooldown_remaining_seconds: float = 0.0
    ready_for_auto_cycle: bool = False
    total_cycles: int = 0
    history: list[DLContinualHistoryEntryResponse] = Field(default_factory=list)

