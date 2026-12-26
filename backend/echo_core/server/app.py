"""FastAPI application factory, exception envelopes & endpoints for `echo_core` (`F2`)."""

from __future__ import annotations

import asyncio
import base64
import json
import os
import sys
import time
import uuid
from collections.abc import AsyncIterator, Callable
from contextlib import asynccontextmanager, suppress
from pathlib import Path
from typing import Any

from fastapi import Body, FastAPI, Request, WebSocket, WebSocketDisconnect
from fastapi.exceptions import RequestValidationError
from fastapi.responses import JSONResponse, StreamingResponse
from starlette.exceptions import HTTPException as StarletteHTTPException

from echo_core import ECHO_CORE_VERSION, check_python_runtime
from echo_core.agents import (
    ExecutionEngine,
    InvalidTaskTransitionError,
    PlannedStep,
    Planner,
    PlannerError,
    Reporter,
    TaskManager,
    TaskNotFoundError,
    TaskRecord,
    TaskStatus,
    TaskStepNotFoundError,
    TaskStepStatus,
    TaskStore,
    Verifier,
)
from echo_core.behaviour_nn.bandits import DisjointLinUCBBandit, ShadowPolicyScorer
from echo_core.behaviour_nn.service import (
    BehaviourNNService,
    InvalidFeatureVectorError,
    SchemaHashMismatchError,
)
from echo_core.cognitive.prompt import PromptAssembler, PromptBudget
from echo_core.cognitive.resilience import (
    ActiveCognitiveRequestRegistry,
    ResilientStreamMetrics,
)
from echo_core.cognitive.router import ModelTierRouter
from echo_core.cognitive.types import (
    ChatMessage,
    ChatRole,
    CognitiveTurnTelemetry,
    LLMProviderError,
    LLMRequestConfig,
    RetryPolicy,
    friendly_error_message,
)
from echo_core.config import EchoCoreConfig
from echo_core.eq import (
    EchoEmotionService,
    EmotionClassification,
    SessionMoodSnapshot,
    SessionMoodTracker,
)
from echo_core.evaluation import run_deep_learning_bench
from echo_core.learning import (
    ContinualLearningCoordinator,
    DesktopFeedbackInput,
    FeedbackEvent,
    FeedbackInterpreter,
    LearningAuditStore,
    LearningEventRecord,
    PolicyDeltaEngine,
    PolicyDeltaRecord,
)
from echo_core.logging_utils import configure_logging, redact_secrets
from echo_core.memory import (
    UNSET,
    EpisodicMemoryRecord,
    MemoryExtractor,
    MemoryRecallEngine,
    MemoryRepository,
    MemoryType,
    PreferenceMemory,
    PreferenceMemoryRecord,
    ProceduralMemory,
    ProceduralMemoryRecord,
    SemanticMemoryRecord,
    SessionTurnRecord,
    ShortTermMemory,
)
from echo_core.perception import PerceptionAuditStore
from echo_core.personality import (
    STARTER_PRESETS,
    PersonalityEngine,
    PersonalityProfile,
    PersonalityTraits,
)
from echo_core.rag import (
    DualIndexStore,
    HybridRetriever,
    HybridSearchConfig,
    LocalEmbedder,
    NeuralBiEncoderBackend,
    NeuralCrossEncoderRerankerService,
    PackedRagContext,
    RAGContextPacker,
    RagIngestionError,
    RagIngestionPipeline,
    RagParseError,
    RagQueryRouter,
    SourceRegistry,
    load_verified_rag_bundle,
    resolve_default_rag_bundle_dir,
)
from echo_core.routing import (
    NeuralRouterService,
    classify_heuristic_baseline,
    extract_tool_slots,
)
from echo_core.security import (
    ApprovalDecisionError,
    ApprovalManager,
    ApprovalRequest,
    GuardedToolExecutor,
    SecurityGate,
    SecurityGateError,
    SecurityPolicyConfig,
)
from echo_core.server.events import EventHub
from echo_core.server.schemas import (
    AgentApprovalRequestCreate,
    AgentApprovalRequestListResponse,
    AgentApprovalRequestResponse,
    AgentApproveRequest,
    AgentApproveResponse,
    AgentRunRequest,
    BehaviourScoreRequest,
    BehaviourScoreResponse,
    BehaviourShadowSummaryResponse,
    ClearShortTermRequest,
    ClearShortTermResponse,
    CognitiveCancelResponse,
    CognitiveChatRequest,
    CognitiveConfigRequest,
    CognitiveHealthResponse,
    DLBenchResponse,
    DLContinualHistoryResponse,
    DLContinualRunRequest,
    DLContinualRunResponse,
    ErrorDetail,
    ErrorEnvelope,
    HealthResponse,
    LearningApplyRequest,
    LearningApplyResponse,
    LearningEventResponse,
    LearningEventsListResponse,
    LearningInterpretRequest,
    LearningInterpretResponse,
    LearningRollbackResponse,
    MemoryCreateRequest,
    MemoryDeleteResponse,
    MemoryExtractRequest,
    MemoryExtractResponse,
    MemoryListResponse,
    MemoryRecallRequest,
    MemoryRecallResponse,
    MemoryRecordResponse,
    MemorySearchResponse,
    MemoryUpdateRequest,
    PerceptionAuditCreateRequest,
    PerceptionAuditEntryResponse,
    PerceptionAuditListResponse,
    PersonalityBehaviourPriorsResponse,
    PersonalityProfileResponse,
    PersonalityStateResponse,
    PersonalityTraitsSchema,
    PersonalityUpdateRequest,
    PolicyDeltaResponse,
    PolicyDeltasListResponse,
    ProceduralOutcomeRequest,
    RagCitationResponse,
    RagCollectionsResponse,
    RagDeleteResponse,
    RagHybridHitResponse,
    RagIngestRequest,
    RagIngestResponse,
    RagReindexRequest,
    RagReindexResponse,
    RagSearchRequest,
    RagSearchResponse,
    RagSourceSummaryResponse,
    RagStatsResponse,
    RankedBehaviourPrediction,
    RecalledMemoryItemResponse,
    RouteClassifyRequest,
    RouteClassifyResponse,
    SaveTaskProcedureRequest,
    ShadowComparisonRecordResponse,
    ShutdownRequest,
    ShutdownResponse,
    SubsystemStatus,
    TaskListResponse,
    TaskResponse,
    TaskStepResponse,
    ToolAuditEntryResponse,
    ToolAuditListResponse,
    ToolAuthorizeRequest,
    ToolAuthorizeResponse,
    ToolListResponse,
    ToolSpecResponse,
    ToolValidateCallRequest,
    ToolValidateCallResponse,
    VoiceSynthesizeRequest,
    VoiceSynthesizeResponse,
    VoiceTranscribeRequest,
    VoiceTranscribeResponse,
)
from echo_core.server.watchdog import watch_parent_process
from echo_core.storage.sqlite import SQLiteDatabase
from echo_core.tools import (
    AppLauncher,
    FileLauncher,
    RiskTier,
    ToolAuditLogger,
    ToolRegistry,
    ToolValidationError,
    UnregisteredToolError,
    UrlLauncher,
    WebResearchClient,
    register_builtin_tools,
)
from echo_core.voice import (
    TTSService,
    VoiceService,
    VoiceSTTUnavailableError,
    VoiceTTSUnavailableError,
)


def create_app(
    config: EchoCoreConfig,
    *,
    database: SQLiteDatabase | None = None,
    behaviour_service: BehaviourNNService | None = None,
    bandit_policy: DisjointLinUCBBandit | None = None,
    shadow_log_path: Path | None = None,
    cognitive_router: ModelTierRouter | None = None,
    emotion_service: EchoEmotionService | None = None,
    voice_service: VoiceService | None = None,
    tts_service: TTSService | None = None,
    tool_registry: ToolRegistry | None = None,
    register_default_tools: bool = True,
    web_client: WebResearchClient | None = None,
    app_launcher: AppLauncher | None = None,
    url_launcher: UrlLauncher | None = None,
    file_launcher: FileLauncher | None = None,
    security_policy: SecurityPolicyConfig | None = None,
    approval_manager: ApprovalManager | None = None,
    verifier: Verifier | None = None,
    approval_timeout_seconds: float = 120.0,
    shutdown_callback: Callable[[str], None] | None = None,
    heartbeat_interval: float = 10.0,
    watchdog_poll_interval: float = 0.25,
) -> FastAPI:
    """Create the ASGI FastAPI application bound to `echo_core` subsystems."""
    check_python_runtime()
    config.ensure_directories()
    logger = configure_logging(config)
    resolved_db = database or SQLiteDatabase.from_config(config)
    event_hub = EventHub()
    resolved_cognitive = cognitive_router or ModelTierRouter()
    resolved_emotion_service = emotion_service or EchoEmotionService(config=config)
    emotion_mood_tracker = SessionMoodTracker()
    prompt_assembler = PromptAssembler()
    cognitive_requests = ActiveCognitiveRequestRegistry()
    memory_repository = MemoryRepository(resolved_db)
    short_term_memory = ShortTermMemory(memory_repository)
    preference_memory = PreferenceMemory(memory_repository)
    procedural_memory = ProceduralMemory(memory_repository)
    memory_recall = MemoryRecallEngine(
        memory_repository,
        preference_memory=preference_memory,
        procedural_memory=procedural_memory,
    )
    memory_extractor = MemoryExtractor(memory_repository, router=resolved_cognitive)
    rag_reranker: NeuralCrossEncoderRerankerService | None = None
    rag_bundle_dir = resolve_default_rag_bundle_dir(config)
    if rag_bundle_dir is not None:
        try:
            bi_model, cross_model, rag_manifest = load_verified_rag_bundle(rag_bundle_dir)
            rag_embedder = LocalEmbedder(
                backend=NeuralBiEncoderBackend(
                    bi_model,
                    model_id=rag_manifest.bi_encoder_model_id,
                )
            )
            rag_reranker = NeuralCrossEncoderRerankerService(
                cross_model,
                model_id=rag_manifest.cross_encoder_model_id,
            )
        except Exception as exc:
            logger.warning("Falling back to subword RAG embedder (%s)", exc)
            rag_embedder = LocalEmbedder()
    else:
        rag_embedder = LocalEmbedder()

    rag_dual_index = DualIndexStore(resolved_db, rag_embedder)
    if rag_reranker is not None:
        rag_dual_index.reindex_missing()
    rag_retriever = HybridRetriever(rag_dual_index, reranker=rag_reranker)
    rag_context_packer = RAGContextPacker()
    rag_registry = SourceRegistry(resolved_db)
    rag_pipeline = RagIngestionPipeline(rag_registry, dual_index=rag_dual_index)
    resolved_intent_router: NeuralRouterService | None = None
    try:
        resolved_intent_router = NeuralRouterService.from_config(config)
    except Exception as exc:
        logger.warning("Falling back to rule intent routing (%s)", exc)
    rag_query_router = RagQueryRouter(rag_dual_index, neural_router=resolved_intent_router)
    learning_store = LearningAuditStore(resolved_db)
    feedback_interpreter = FeedbackInterpreter(router=resolved_cognitive)
    personality_engine = PersonalityEngine(resolved_db, preference_memory=preference_memory)
    perception_audit_store = PerceptionAuditStore(resolved_db)
    tool_audit_logger = ToolAuditLogger(resolved_db)
    resolved_tool_registry = tool_registry or ToolRegistry()
    resolved_tool_registry.attach_audit_logger(tool_audit_logger)
    task_store = TaskStore(resolved_db)
    resolved_approval_manager = approval_manager or ApprovalManager()
    resolved_security_gate = SecurityGate(
        policy=security_policy or SecurityPolicyConfig(),
        approval_manager=resolved_approval_manager,
        audit_logger=tool_audit_logger,
    )
    resolved_verifier = verifier or Verifier()
    resolved_web_client = web_client or WebResearchClient()
    if tool_registry is None and register_default_tools:
        register_builtin_tools(
            registry=resolved_tool_registry,
            security_gate=resolved_security_gate,
            verifier=resolved_verifier,
            rag_retriever=rag_retriever,
            web_client=resolved_web_client,
            app_launcher=app_launcher,
            url_launcher=url_launcher,
            file_launcher=file_launcher,
        )
    guarded_executor = GuardedToolExecutor(
        registry=resolved_tool_registry,
        security_gate=resolved_security_gate,
        audit_logger=tool_audit_logger,
    )

    async def _on_agent_status_event(status_payload: dict[str, Any]) -> None:
        approval_payload = status_payload.pop("approval_request", None)
        await event_hub.broadcast("agent.task_status", status_payload)
        if isinstance(approval_payload, dict):
            await event_hub.broadcast("agent.approval_requested", approval_payload)

    agent_planner = Planner(
        registry=resolved_tool_registry,
        security_gate=resolved_security_gate,
        router=resolved_cognitive,
        neural_router=resolved_intent_router,
        procedural_memory=procedural_memory,
    )
    execution_engine = ExecutionEngine(
        task_store=task_store,
        executor=guarded_executor,
        verifier=resolved_verifier,
        reporter=Reporter(),
        approval_timeout_seconds=approval_timeout_seconds,
        status_callback=_on_agent_status_event,
    )
    task_manager = TaskManager(
        planner=agent_planner,
        task_store=task_store,
        engine=execution_engine,
        procedural_memory=procedural_memory,
    )
    resolved_voice_service = voice_service or VoiceService()
    resolved_tts_service = tts_service or TTSService()
    policy_delta_engine = PolicyDeltaEngine(
        resolved_db,
        audit_store=learning_store,
        repository=memory_repository,
        preference_memory=preference_memory,
    )
    continual_coordinator = ContinualLearningCoordinator(
        config=config,
        database=resolved_db,
        learning_store=learning_store,
        task_store=task_store,
    )

    resolved_nn: BehaviourNNService | None = behaviour_service
    nn_load_error: str | None = None
    if resolved_nn is None:
        try:
            resolved_nn = BehaviourNNService.from_config(config)
        except Exception as exc:
            nn_load_error = str(exc)
            logger.error("Failed to initialize BehaviourNNService: %s", exc)

    resolved_shadow_scorer: ShadowPolicyScorer | None = (
        ShadowPolicyScorer(
            mlp_service=resolved_nn,
            bandit_policy=bandit_policy,
            shadow_log_path=shadow_log_path,
        )
        if resolved_nn is not None
        else None
    )

    @asynccontextmanager
    async def lifespan(app: FastAPI) -> AsyncIterator[None]:
        app.state.config = config
        app.state.database = resolved_db
        app.state.event_hub = event_hub
        app.state.behaviour_nn = resolved_nn
        app.state.behaviour_nn_error = nn_load_error
        app.state.behaviour_shadow_scorer = resolved_shadow_scorer
        app.state.cognitive_router = resolved_cognitive
        app.state.emotion_service = resolved_emotion_service
        app.state.emotion_mood_tracker = emotion_mood_tracker
        app.state.cognitive_requests = cognitive_requests
        app.state.memory_repository = memory_repository
        app.state.short_term_memory = short_term_memory
        app.state.preference_memory = preference_memory
        app.state.procedural_memory = procedural_memory
        app.state.memory_recall = memory_recall
        app.state.memory_extractor = memory_extractor
        app.state.rag_embedder = rag_embedder
        app.state.rag_dual_index = rag_dual_index
        app.state.rag_retriever = rag_retriever
        app.state.rag_context_packer = rag_context_packer
        app.state.rag_registry = rag_registry
        app.state.rag_pipeline = rag_pipeline
        app.state.rag_query_router = rag_query_router
        app.state.intent_router = resolved_intent_router
        app.state.learning_store = learning_store
        app.state.feedback_interpreter = feedback_interpreter
        app.state.personality_engine = personality_engine
        app.state.perception_audit_store = perception_audit_store
        app.state.tool_audit_logger = tool_audit_logger
        app.state.tool_registry = resolved_tool_registry
        app.state.task_store = task_store
        app.state.task_manager = task_manager
        app.state.guarded_executor = guarded_executor
        app.state.approval_manager = resolved_approval_manager
        app.state.security_gate = resolved_security_gate
        app.state.web_client = resolved_web_client
        app.state.voice_service = resolved_voice_service
        app.state.tts_service = resolved_tts_service
        app.state.policy_delta_engine = policy_delta_engine
        app.state.continual_coordinator = continual_coordinator
        app.state.started_monotonic = time.monotonic()
        app.state.shutting_down = False
        app.state.shutdown_reason = None

        stop_event = asyncio.Event()
        resolved_db.run_migrations()
        personality_engine.get_profile()
        logger.info("echo_core lifespan ready (pid=%s, data_dir=%s)", os.getpid(), config.data_dir)

        async def _heartbeat_loop() -> None:
            interval = max(0.02, float(heartbeat_interval))
            while not stop_event.is_set():
                try:
                    await asyncio.wait_for(stop_event.wait(), timeout=interval)
                    return
                except TimeoutError:
                    if event_hub.client_count > 0 and not app.state.shutting_down:
                        uptime = max(0.0, time.monotonic() - app.state.started_monotonic)
                        await event_hub.broadcast(
                            "heartbeat",
                            {"pid": os.getpid(), "uptime_seconds": round(uptime, 3)},
                        )

        def _trigger_shutdown(reason: str) -> None:
            app.state.shutting_down = True
            app.state.shutdown_reason = reason
            stop_event.set()
            if shutdown_callback is not None:
                shutdown_callback(reason)

        app.state.trigger_shutdown = _trigger_shutdown

        heartbeat_task = asyncio.create_task(_heartbeat_loop())
        watchdog_task: asyncio.Task[None] | None = None
        if config.parent_pid is not None:

            async def _on_parent_lost() -> None:
                logger.warning(
                    "Parent PID %s exited; initiating sidecar shutdown",
                    config.parent_pid,
                )
                await event_hub.broadcast("system.shutdown", {"reason": "parent_pid_lost"})
                _trigger_shutdown("parent_pid_lost")

            watchdog_task = asyncio.create_task(
                watch_parent_process(
                    config.parent_pid,
                    _on_parent_lost,
                    poll_interval=watchdog_poll_interval,
                    stop_event=stop_event,
                )
            )

        try:
            yield
        finally:
            app.state.shutting_down = True
            stop_event.set()
            heartbeat_task.cancel()
            with suppress(asyncio.CancelledError):
                await heartbeat_task
            if watchdog_task is not None:
                watchdog_task.cancel()
                with suppress(asyncio.CancelledError):
                    await watchdog_task
            await event_hub.close_all()
            logger.info("echo_core lifespan shutdown complete")

    app = FastAPI(
        title="echo_core",
        version=ECHO_CORE_VERSION,
        lifespan=lifespan,
    )

    @app.middleware("http")
    async def attach_request_id(request: Request, call_next: Callable[[Request], Any]) -> Any:
        request_id = request.headers.get("X-Request-ID") or str(uuid.uuid4())
        request.state.request_id = request_id
        response = await call_next(request)
        response.headers["X-Request-ID"] = request_id
        return response

    @app.exception_handler(StarletteHTTPException)
    async def http_exception_handler(
        request: Request, exc: StarletteHTTPException
    ) -> JSONResponse:
        envelope = ErrorEnvelope(
            error=ErrorDetail(
                code=f"http_{exc.status_code}",
                message=str(exc.detail),
                request_id=getattr(request.state, "request_id", None),
            )
        )
        return JSONResponse(status_code=exc.status_code, content=envelope.model_dump())

    @app.exception_handler(RequestValidationError)
    async def validation_exception_handler(
        request: Request, exc: RequestValidationError
    ) -> JSONResponse:
        envelope = ErrorEnvelope(
            error=ErrorDetail(
                code="validation_error",
                message="Request validation failed",
                request_id=getattr(request.state, "request_id", None),
                details={"errors": exc.errors()},
            )
        )
        return JSONResponse(status_code=422, content=envelope.model_dump())

    @app.exception_handler(Exception)
    async def unhandled_exception_handler(request: Request, exc: Exception) -> JSONResponse:
        logger.exception("Unhandled error in echo_core HTTP handler")
        envelope = ErrorEnvelope(
            error=ErrorDetail(
                code="internal_error",
                message="Internal server error",
                request_id=getattr(request.state, "request_id", None),
            )
        )
        return JSONResponse(status_code=500, content=envelope.model_dump())

    @app.get("/v1/health", response_model=HealthResponse)
    async def health(request: Request) -> HealthResponse:
        started: float = getattr(request.app.state, "started_monotonic", time.monotonic())
        uptime = max(0.0, time.monotonic() - started)
        shutting_down: bool = bool(getattr(request.app.state, "shutting_down", False))

        sqlite_status = SubsystemStatus(name="sqlite", status="ready", detail="WAL")
        try:
            summary = resolved_db.pragmas_summary()
            sqlite_status = SubsystemStatus(
                name="sqlite",
                status="ready",
                detail=f"journal={summary['journal_mode']},migrations={summary['migrations']}",
            )
        except Exception as exc:
            sqlite_status = SubsystemStatus(name="sqlite", status="degraded", detail=str(exc))

        watchdog_status = SubsystemStatus(
            name="watchdog",
            status="ready" if config.parent_pid is not None else "disabled",
            detail=f"ppid={config.parent_pid}" if config.parent_pid is not None else None,
        )

        active_nn: BehaviourNNService | None = getattr(request.app.state, "behaviour_nn", None)
        active_nn_error: str | None = getattr(request.app.state, "behaviour_nn_error", None)
        if active_nn is not None:
            nn_status = SubsystemStatus(
                name="behaviour_nn",
                status="ready",
                detail=(
                    f"version={active_nn.manifest.model_version},"
                    f"schema={active_nn.schema.schema_hash[:12]}"
                ),
            )
        elif active_nn_error:
            nn_status = SubsystemStatus(
                name="behaviour_nn", status="degraded", detail=active_nn_error
            )
        else:
            nn_status = SubsystemStatus(name="behaviour_nn", status="disabled", detail="no_bundle")

        active_router: ModelTierRouter = getattr(
            request.app.state, "cognitive_router", resolved_cognitive
        )
        cognitive_report = await active_router.health(verify_network=False)
        cognitive_status = SubsystemStatus(
            name="cognitive",
            status=cognitive_report.status,
            detail=(
                f"provider={cognitive_report.provider.value},"
                f"tier={active_router.config.default_tier.value}"
            ),
        )
        rag_status = SubsystemStatus(name="rag", status="ready", detail="chunks=0")
        try:
            rag_stats = rag_dual_index.stats()
            rag_status = SubsystemStatus(
                name="rag",
                status="ready" if rag_stats.in_sync else "degraded",
                detail=(
                    f"sources={rag_stats.source_count},"
                    f"chunks={rag_stats.chunk_count},"
                    f"sync={rag_stats.in_sync}"
                ),
            )
        except Exception as exc:
            rag_status = SubsystemStatus(name="rag", status="degraded", detail=str(exc))

        active_eq_service: EchoEmotionService = getattr(
            request.app.state, "emotion_service", resolved_emotion_service
        )
        eq_state, eq_detail = active_eq_service.health_summary()

        return HealthResponse(
            status="shutting_down" if shutting_down else "ok",
            version=ECHO_CORE_VERSION,
            python_version=sys.version.split()[0],
            pid=os.getpid(),
            parent_pid=config.parent_pid,
            uptime_seconds=round(uptime, 4),
            data_dir=str(config.data_dir),
            socket_path=str(config.socket_path),
            subsystems=[
                SubsystemStatus(name="config", status="ready"),
                sqlite_status,
                SubsystemStatus(
                    name="events_hub",
                    status="ready",
                    detail=f"clients={event_hub.client_count}",
                ),
                watchdog_status,
                nn_status,
                cognitive_status,
                SubsystemStatus(name="emotion_eq", status=eq_state, detail=eq_detail),
                SubsystemStatus(name="memory", status="ready", detail="types=5"),
                rag_status,
                SubsystemStatus(
                    name="intent_router",
                    status="ready" if resolved_intent_router is not None else "unconfigured",
                    detail=(
                        f"version={resolved_intent_router.version}"
                        if resolved_intent_router is not None
                        else "mode=heuristic"
                    ),
                ),
                SubsystemStatus(
                    name="agent_runtime",
                    status="ready",
                    detail=f"tools={len(resolved_tool_registry.list_specs())}",
                ),
            ],
        )

    @app.post("/v1/behaviour/score", response_model=BehaviourScoreResponse)
    async def score_behaviour(
        request: Request,
        payload: BehaviourScoreRequest,
    ) -> BehaviourScoreResponse | JSONResponse:
        request_id: str | None = getattr(request.state, "request_id", None)
        scorer: ShadowPolicyScorer | None = getattr(
            request.app.state, "behaviour_shadow_scorer", None
        )
        service: BehaviourNNService | None = getattr(request.app.state, "behaviour_nn", None)
        if scorer is None and service is None:
            envelope = ErrorEnvelope(
                error=ErrorDetail(
                    code="behaviour_model_unavailable",
                    message=getattr(request.app.state, "behaviour_nn_error", None)
                    or "Behaviour model bundle not loaded",
                    request_id=request_id,
                )
            )
            return JSONResponse(status_code=503, content=envelope.model_dump())

        active_scorer = scorer or ShadowPolicyScorer(
            mlp_service=service,  # type: ignore[arg-type]
            bandit_policy=bandit_policy,
            shadow_log_path=shadow_log_path,
        )
        try:
            routed = active_scorer.score(
                payload.features,
                schema_hash=payload.schema_hash,
                schema_version=payload.schema_version,
                policy_mode=payload.policy_mode,
                shadow_mode=payload.shadow_mode,
            )
        except SchemaHashMismatchError as exc:
            envelope = ErrorEnvelope(
                error=ErrorDetail(
                    code="schema_hash_mismatch",
                    message=str(exc),
                    request_id=request_id,
                    details={
                        "expected_hash": exc.expected_hash,
                        "received_hash": exc.received_hash,
                    },
                )
            )
            return JSONResponse(status_code=422, content=envelope.model_dump())
        except InvalidFeatureVectorError as exc:
            envelope = ErrorEnvelope(
                error=ErrorDetail(
                    code="invalid_features",
                    message=str(exc),
                    request_id=request_id,
                )
            )
            return JSONResponse(status_code=422, content=envelope.model_dump())

        return BehaviourScoreResponse(
            model_version=routed.model_version,
            schema_version=routed.schema_version,
            schema_hash=routed.schema_hash,
            top_behaviour=routed.top_behaviour,
            confidence=routed.confidence,
            scores=routed.scores,
            ranked=[
                RankedBehaviourPrediction(
                    behaviour_id=item_id,
                    probability=item_prob,
                )
                for item_id, item_prob in routed.ranked
            ],
            inference_ms=routed.inference_ms,
            policy_used=routed.policy_used,
            shadow_policy=routed.shadow_policy,
            shadow_top_behaviour=routed.shadow_top_behaviour,
            shadow_agreed=routed.shadow_agreed,
        )

    @app.get("/v1/behaviour/shadow", response_model=BehaviourShadowSummaryResponse)
    async def behaviour_shadow_summary(
        request: Request,
        limit: int = 20,
    ) -> BehaviourShadowSummaryResponse:
        scorer: ShadowPolicyScorer | None = getattr(
            request.app.state, "behaviour_shadow_scorer", None
        )
        if scorer is None:
            return BehaviourShadowSummaryResponse(
                bandit_available=False,
                bandit_name=None,
                total_comparisons=0,
                agreement_rate=0.0,
                recent=[],
            )
        summary = scorer.summary(limit=limit)
        return BehaviourShadowSummaryResponse(
            bandit_available=summary.bandit_available,
            bandit_name=summary.bandit_name,
            total_comparisons=summary.total_comparisons,
            agreement_rate=summary.agreement_rate,
            recent=[
                ShadowComparisonRecordResponse(**item.model_dump())
                for item in summary.recent
            ],
        )

    @app.get("/v1/cognitive/health", response_model=CognitiveHealthResponse)
    async def cognitive_health_endpoint(
        request: Request,
        verify_network: bool = False,
    ) -> CognitiveHealthResponse:
        router: ModelTierRouter = getattr(
            request.app.state, "cognitive_router", resolved_cognitive
        )
        report = await router.health(verify_network=verify_network)
        cfg = router.config
        return CognitiveHealthResponse(
            provider=report.provider,
            default_tier=cfg.default_tier,
            fast_model=cfg.fast_model,
            reasoning_model=cfg.reasoning_model,
            base_url=report.base_url,
            configured=report.configured,
            requires_api_key=report.requires_api_key,
            has_api_key=report.has_api_key,
            status=report.status,
            detail=report.detail,
        )

    @app.post("/v1/cognitive/config", response_model=CognitiveHealthResponse)
    async def cognitive_config_endpoint(
        request: Request,
        payload: CognitiveConfigRequest,
    ) -> CognitiveHealthResponse:
        router: ModelTierRouter = getattr(
            request.app.state, "cognitive_router", resolved_cognitive
        )
        raw_api_key = payload.api_key.get_secret_value() if payload.api_key is not None else None
        raw_fb_key = (
            payload.fallback_api_key.get_secret_value()
            if payload.fallback_api_key is not None
            else None
        )
        cfg = router.configure(
            provider=payload.provider,
            default_tier=payload.default_tier,
            fast_model=payload.fast_model,
            reasoning_model=payload.reasoning_model,
            base_url=payload.base_url,
            api_key=raw_api_key,
            clear_api_key=payload.clear_api_key,
            fallback_provider=payload.fallback_provider,
            fallback_fast_model=payload.fallback_fast_model,
            fallback_reasoning_model=payload.fallback_reasoning_model,
            fallback_base_url=payload.fallback_base_url,
            fallback_api_key=raw_fb_key,
            clear_fallback_api_key=payload.clear_fallback_api_key,
        )
        report = await router.health(verify_network=False)
        logger.info(
            "Cognitive routing updated (provider=%s, tier=%s, has_api_key=%s)",
            cfg.provider.value,
            cfg.default_tier.value,
            report.has_api_key,
        )
        return CognitiveHealthResponse(
            provider=report.provider,
            default_tier=cfg.default_tier,
            fast_model=cfg.fast_model,
            reasoning_model=cfg.reasoning_model,
            base_url=report.base_url,
            configured=report.configured,
            requires_api_key=report.requires_api_key,
            has_api_key=report.has_api_key,
            status=report.status,
            detail=report.detail,
        )

    def _format_sse(event_name: str, data: dict[str, Any]) -> str:
        return f"event: {event_name}\ndata: {json.dumps(data, separators=(',', ':'))}\n\n"

    @app.post("/v1/cognitive/chat/{request_id}/cancel", response_model=CognitiveCancelResponse)
    async def cancel_cognitive_chat_endpoint(
        request: Request,
        request_id: str,
    ) -> CognitiveCancelResponse:
        registry: ActiveCognitiveRequestRegistry = getattr(
            request.app.state, "cognitive_requests", cognitive_requests
        )
        cancelled = registry.cancel(request_id)
        logger.info(
            "Cognitive chat cancel requested (request_id=%s, accepted=%s)",
            request_id,
            cancelled,
        )
        return CognitiveCancelResponse(
            accepted=cancelled,
            request_id=request_id,
            status="cancelled" if cancelled else "not_found",
        )

    @app.post("/v1/cognitive/chat", response_model=None)
    async def cognitive_chat_endpoint(
        request: Request,
        payload: CognitiveChatRequest,
    ) -> StreamingResponse | JSONResponse:
        has_images = bool(payload.images) or any(
            bool(msg.images) for msg in payload.messages
        )
        if has_images and not payload.multimodal_consented:
            return JSONResponse(
                status_code=403,
                content={
                    "error": {
                        "code": "multimodal_consent_required",
                        "message": (
                            "Multimodal screen image attachments require explicit "
                            "per-request and Settings consent."
                        ),
                        "request_id": (
                            payload.request_id.strip()
                            if payload.request_id and payload.request_id.strip()
                            else getattr(request.state, "request_id", None)
                            or str(uuid.uuid4())
                        ),
                    }
                },
            )
        router: ModelTierRouter = getattr(
            request.app.state, "cognitive_router", resolved_cognitive
        )
        registry: ActiveCognitiveRequestRegistry = getattr(
            request.app.state, "cognitive_requests", cognitive_requests
        )
        request_id = (
            payload.request_id.strip()
            if payload.request_id and payload.request_id.strip()
            else (getattr(request.state, "request_id", None) or str(uuid.uuid4()))
        )
        resolved_tier = payload.tier or router.config.default_tier
        retry_policy = (
            RetryPolicy(max_retries=payload.max_retries)
            if payload.max_retries is not None
            else RetryPolicy()
        )
        llm_config = LLMRequestConfig(
            tier=resolved_tier,
            temperature=payload.temperature,
            max_tokens=payload.max_output_tokens,
            model_override=payload.model_override,
            timeout_seconds=payload.timeout_seconds or 30.0,
            system_prompt=None,
            retry_policy=retry_policy,
        )
        cancel_event = registry.register(request_id)

        def _record_turn_telemetry(telemetry: CognitiveTurnTelemetry) -> None:
            logger.info(
                "Cognitive turn finished (request_id=%s, provider=%s, model=%s, "
                "outcome=%s, retries=%d, chunks=%d, first_token_ms=%s, total_ms=%.2f, error=%s)",
                telemetry.request_id,
                telemetry.provider,
                telemetry.model,
                telemetry.outcome,
                telemetry.retry_count,
                telemetry.emitted_chunks,
                telemetry.first_token_ms,
                telemetry.total_ms,
                telemetry.error_code,
            )
            with suppress(Exception):
                resolved_db.record_telemetry(
                    trace_id=telemetry.request_id,
                    source="cognitive_engine",
                    category="cognitive_turn",
                    chosen_behaviour=telemetry.tier,
                    priority_tier=1,
                    payload=telemetry.model_dump(mode="json"),
                    outcome=telemetry.outcome,
                )

        async def _event_stream() -> AsyncIterator[str]:
            provider_name = router.active_provider.provider_kind.value
            resolved_model = router.resolve_model(llm_config)
            metrics = ResilientStreamMetrics()
            estimated_tokens = 0
            trimmed_turns = 0
            dropped_context = 0
            outcome: str = "error"
            error_code: str | None = None
            status_code: int | None = None
            assistant_chunks: list[str] = []
            session_id = payload.session_id.strip() if payload.session_id else None

            def _on_retry(attempt: int, delay_s: float, code: str) -> None:
                logger.warning(
                    "Retrying cognitive request after transient failure "
                    "(request_id=%s, attempt=%d, delay=%.3fs, code=%s)",
                    request_id,
                    attempt,
                    delay_s,
                    code,
                )

            try:
                reserved_output = (
                    payload.max_output_tokens
                    if payload.max_output_tokens is not None
                    else min(512, max(1, payload.max_context_tokens // 4))
                )
                if reserved_output >= payload.max_context_tokens:
                    raise LLMProviderError(
                        "prompt_budget_exceeded",
                        (
                            f"max_output_tokens ({reserved_output}) must be less than "
                            f"max_context_tokens ({payload.max_context_tokens})."
                        ),
                        status_code=400,
                    )

                effective_blocks = list(payload.context_blocks)
                latest_user_query = next(
                    (
                        msg.content.strip()
                        for msg in reversed(payload.messages)
                        if msg.role is ChatRole.USER and msg.content.strip()
                    ),
                    "",
                )
                if payload.include_memory_context:
                    if latest_user_query:
                        recalled_blocks, _ = memory_recall.build_prompt_context_blocks(
                            latest_user_query,
                            scopes=payload.preference_scopes,
                            max_memories=6,
                            touch_accessed=True,
                        )
                        effective_blocks.extend(recalled_blocks)
                    else:
                        pref_block = preference_memory.build_prompt_context_block(
                            scopes=payload.preference_scopes
                        )
                        if pref_block is not None:
                            effective_blocks.append(pref_block)
                if payload.include_personality_style:
                    effective_blocks.append(
                        personality_engine.build_prompt_context_block(
                            scopes=payload.preference_scopes
                        )
                    )

                eq_classification: EmotionClassification | None = None
                eq_mood_snapshot: SessionMoodSnapshot | None = None
                if payload.include_emotion_context and latest_user_query:
                    try:
                        active_eq: EchoEmotionService = getattr(
                            request.app.state,
                            "emotion_service",
                            resolved_emotion_service,
                        )
                        active_mood_tracker: SessionMoodTracker = getattr(
                            request.app.state,
                            "emotion_mood_tracker",
                            emotion_mood_tracker,
                        )
                        eq_classification = await asyncio.to_thread(
                            active_eq.classify, latest_user_query
                        )
                        if session_id and eq_classification.status == "ready":
                            eq_mood_snapshot = active_mood_tracker.record(
                                session_id, eq_classification
                            )
                        eq_block = active_eq.build_prompt_context_block(
                            eq_classification,
                            mood_snapshot=eq_mood_snapshot,
                        )
                        if eq_block is not None:
                            effective_blocks.append(eq_block)
                    except Exception as exc:
                        logger.warning("Optional GoEmotions tone context skipped (%s)", exc)

                packed_rag = PackedRagContext(
                    context_blocks=(),
                    citations=(),
                    formatted_context="",
                    used_tokens=0,
                    truncated_hits=0,
                )
                if payload.include_rag_context and latest_user_query:
                    routing = rag_query_router.decide(
                        latest_user_query,
                        mode=payload.rag_routing_mode,
                        collections=payload.rag_collections,
                    )
                    if routing.should_use_rag:
                        rag_hits = await rag_retriever.search_async(
                            latest_user_query,
                            limit=payload.rag_max_chunks,
                            collections=payload.rag_collections,
                        )
                        if rag_hits:
                            packed_rag = rag_context_packer.pack(
                                rag_hits,
                                max_tokens=payload.rag_max_tokens,
                                max_chunks=payload.rag_max_chunks,
                            )
                            if packed_rag.context_blocks:
                                effective_blocks.extend(packed_rag.context_blocks)

                web_citations: list[dict[str, Any]] = []
                if (
                    payload.include_web_context
                    and payload.web_research_mode != "off"
                    and latest_user_query
                ):
                    try:
                        web_research = await resolved_web_client.research_for_chat(
                            latest_user_query,
                            mode=payload.web_research_mode,
                            limit=payload.web_max_results,
                            timeout_seconds=4.5,
                        )
                        if web_research.context_blocks:
                            effective_blocks.extend(web_research.context_blocks)
                        if web_research.citations:
                            citation_offset = len(packed_rag.citations)
                            for offset_idx, raw_cit in enumerate(
                                web_research.citations, start=1
                            ):
                                item = dict(raw_cit)
                                item["citation_index"] = citation_offset + offset_idx
                                web_citations.append(item)
                    except Exception as exc:
                        logger.warning("Optional live web research skipped (%s)", exc)

                outbound_messages: list[ChatMessage] = list(payload.messages)
                if session_id and payload.include_memory_context:
                    prior_turns = short_term_memory.to_chat_messages(session_id, limit=12)
                    if prior_turns:
                        non_system_incoming = [
                            m for m in payload.messages if m.role is not ChatRole.SYSTEM
                        ]
                        prior_pairs = [(m.role, m.content) for m in prior_turns]
                        incoming_prefix = [
                            (m.role, m.content)
                            for m in non_system_incoming[: len(prior_pairs)]
                        ]
                        if incoming_prefix != prior_pairs:
                            outbound_messages = [*prior_turns, *payload.messages]

                if payload.images and payload.multimodal_consented:
                    target_idx = next(
                        (
                            idx
                            for idx in range(len(outbound_messages) - 1, -1, -1)
                            if outbound_messages[idx].role is ChatRole.USER
                        ),
                        len(outbound_messages) - 1,
                    )
                    if target_idx >= 0 and not outbound_messages[target_idx].images:
                        target_msg = outbound_messages[target_idx]
                        outbound_messages[target_idx] = target_msg.model_copy(
                            update={"images": [img.model_copy() for img in payload.images]}
                        )

                budget = PromptBudget(
                    max_context_tokens=payload.max_context_tokens,
                    reserved_output_tokens=reserved_output,
                )
                assembled = prompt_assembler.assemble(
                    outbound_messages,
                    system_prompt=payload.system_prompt,
                    context_blocks=effective_blocks,
                    budget=budget,
                )
                estimated_tokens = assembled.estimated_tokens
                trimmed_turns = assembled.trimmed_turn_count
                dropped_context = assembled.dropped_context_count

                logger.info(
                    "Cognitive chat stream starting (request_id=%s, tier=%s, "
                    "estimated_prompt_tokens=%d, trimmed_turn_count=%d)",
                    request_id,
                    resolved_tier.value,
                    estimated_tokens,
                    trimmed_turns,
                )

                metadata_payload: dict[str, Any] = {
                    "request_id": request_id,
                    "provider": provider_name,
                    "model": resolved_model,
                    "tier": resolved_tier.value,
                    "estimated_prompt_tokens": estimated_tokens,
                    "trimmed_turn_count": trimmed_turns,
                    "dropped_context_count": dropped_context,
                }
                merged_citations = [
                    citation.to_dict() for citation in packed_rag.citations
                ] + web_citations
                if merged_citations:
                    metadata_payload["citations"] = merged_citations
                if eq_classification is not None and eq_classification.status == "ready":
                    non_neutral_eq = [
                        {
                            "emotion": item.emotion,
                            "probability": item.probability,
                        }
                        for item in eq_classification.detected_emotions
                        if item.emotion != "neutral"
                    ][:3]
                    session_trend_value = (
                        eq_mood_snapshot.session_trend
                        if eq_mood_snapshot is not None
                        and eq_mood_snapshot.session_trend != "initial"
                        else None
                    )
                    if non_neutral_eq:
                        tone_meta: dict[str, Any] = {
                            "primary_emotion": eq_classification.primary_emotion,
                            "detected_emotions": non_neutral_eq,
                        }
                        if session_trend_value is not None:
                            tone_meta["session_trend"] = session_trend_value
                        metadata_payload["emotion_tone"] = tone_meta
                    elif session_trend_value in {"sustained_distressed", "escalating_tension"}:
                        metadata_payload["emotion_tone"] = {
                            "primary_emotion": eq_mood_snapshot.sustained_emotion or "neutral",
                            "detected_emotions": [],
                            "session_trend": session_trend_value,
                        }
                yield _format_sse("metadata", metadata_payload)

                next_token_index = 0
                async for chunk in router.stream_chat_resilient(
                    assembled.messages,
                    config=llm_config,
                    cancel_event=cancel_event,
                    metrics=metrics,
                    on_retry=_on_retry,
                ):
                    provider_name = chunk.provider.value
                    if chunk.model:
                        resolved_model = chunk.model
                    if chunk.delta_text:
                        if session_id:
                            assistant_chunks.append(chunk.delta_text)
                        yield _format_sse(
                            "token",
                            {
                                "delta": chunk.delta_text,
                                "index": next_token_index,
                            },
                        )
                        next_token_index += 1

                if session_id:
                    latest_user = next(
                        (
                            msg
                            for msg in reversed(payload.messages)
                            if msg.role is ChatRole.USER and msg.content.strip()
                        ),
                        None,
                    )
                    if latest_user is not None:
                        short_term_memory.record_turn(
                            session_id=session_id,
                            role="user",
                            content=latest_user.content,
                        )
                    assistant_reply = "".join(assistant_chunks).strip()
                    if assistant_reply:
                        short_term_memory.record_turn(
                            session_id=session_id,
                            role="assistant",
                            content=assistant_reply,
                        )

                outcome = "completed"
                done_payload: dict[str, Any] = {
                    "request_id": request_id,
                    "provider": provider_name,
                    "model": resolved_model,
                    "finish_reason": metrics.finish_reason,
                    "emitted_chunks": metrics.emitted_chunks,
                    "usage": metrics.usage,
                    "retry_count": metrics.retry_count,
                    "first_token_ms": metrics.first_token_ms,
                    "total_ms": metrics.total_ms,
                }
                if packed_rag.citations:
                    done_payload["citations"] = [
                        citation.to_dict() for citation in packed_rag.citations
                    ]
                yield _format_sse("done", done_payload)
            except LLMProviderError as exc:
                error_code = exc.code
                status_code = exc.status_code
                outcome = "cancelled" if exc.code == "request_cancelled" else "error"
                safe_message = redact_secrets(exc.message)
                yield _format_sse(
                    "error",
                    {
                        "code": exc.code,
                        "message": safe_message,
                        "status_code": exc.status_code,
                        "user_message": exc.user_message,
                        "retryable": exc.retryable,
                    },
                )
            except asyncio.CancelledError:
                outcome = "cancelled"
                error_code = "request_cancelled"
                status_code = 499
                cancel_event.set()
                raise
            except Exception as exc:
                outcome = "error"
                error_code = "cognitive_stream_error"
                status_code = 500
                safe_message = redact_secrets(str(exc)) or "Unexpected cognitive stream failure."
                yield _format_sse(
                    "error",
                    {
                        "code": error_code,
                        "message": safe_message,
                        "status_code": status_code,
                        "user_message": friendly_error_message(error_code, status_code=500),
                        "retryable": False,
                    },
                )
            finally:
                cancel_event.set()
                registry.unregister(request_id)
                if metrics.total_ms <= 0.0:
                    metrics.total_ms = round(
                        (time.monotonic() - metrics.started_monotonic) * 1000.0, 3
                    )
                _record_turn_telemetry(
                    CognitiveTurnTelemetry(
                        request_id=request_id,
                        provider=provider_name,
                        model=resolved_model,
                        tier=resolved_tier.value,
                        outcome=outcome,  # type: ignore[arg-type]
                        retry_count=metrics.retry_count,
                        emitted_chunks=metrics.emitted_chunks,
                        first_token_ms=metrics.first_token_ms,
                        total_ms=metrics.total_ms,
                        estimated_prompt_tokens=estimated_tokens,
                        trimmed_turn_count=trimmed_turns,
                        dropped_context_count=dropped_context,
                        usage=metrics.usage,
                        error_code=error_code,
                        status_code=status_code,
                    )
                )

        return StreamingResponse(
            _event_stream(),
            media_type="text/event-stream",
            headers={
                "Cache-Control": "no-cache",
                "X-Accel-Buffering": "no",
            },
        )

    def _serialize_memory_record(
        record: (
            SessionTurnRecord
            | EpisodicMemoryRecord
            | SemanticMemoryRecord
            | PreferenceMemoryRecord
            | ProceduralMemoryRecord
        ),
    ) -> MemoryRecordResponse:
        if isinstance(record, SessionTurnRecord):
            return MemoryRecordResponse(
                id=record.id,
                memory_type="session_turn",
                source=record.source,
                confidence=record.confidence,
                importance=record.importance,
                created_at=record.created_at,
                last_accessed_at=record.last_accessed_at,
                expires_at=record.expires_at,
                superseded_by=record.superseded_by,
                user_pinned=record.user_pinned,
                metadata=record.metadata,
                session_id=record.session_id,
                role=record.role,
                content=record.content,
                token_count=record.token_count,
            )
        if isinstance(record, EpisodicMemoryRecord):
            return MemoryRecordResponse(
                id=record.id,
                memory_type="episodic",
                source=record.source,
                confidence=record.confidence,
                importance=record.importance,
                created_at=record.created_at,
                last_accessed_at=record.last_accessed_at,
                expires_at=record.expires_at,
                superseded_by=record.superseded_by,
                user_pinned=record.user_pinned,
                metadata=record.metadata,
                summary=record.summary,
                context_tags=list(record.context_tags),
            )
        if isinstance(record, SemanticMemoryRecord):
            return MemoryRecordResponse(
                id=record.id,
                memory_type="semantic",
                source=record.source,
                confidence=record.confidence,
                importance=record.importance,
                created_at=record.created_at,
                last_accessed_at=record.last_accessed_at,
                expires_at=record.expires_at,
                superseded_by=record.superseded_by,
                user_pinned=record.user_pinned,
                metadata=record.metadata,
                subject=record.subject,
                fact=record.fact,
                category=record.category,
            )
        if isinstance(record, PreferenceMemoryRecord):
            return MemoryRecordResponse(
                id=record.id,
                memory_type="preference",
                source=record.source,
                confidence=record.confidence,
                importance=record.importance,
                created_at=record.created_at,
                last_accessed_at=record.last_accessed_at,
                expires_at=record.expires_at,
                superseded_by=record.superseded_by,
                user_pinned=record.user_pinned,
                metadata=record.metadata,
                scope=record.scope,
                pref_key=record.pref_key,
                pref_value=record.pref_value,
                priority=record.priority,
            )
        return MemoryRecordResponse(
            id=record.id,
            memory_type="procedural",
            source=record.source,
            confidence=record.confidence,
            importance=record.importance,
            created_at=record.created_at,
            last_accessed_at=record.last_accessed_at,
            expires_at=record.expires_at,
            superseded_by=record.superseded_by,
            user_pinned=record.user_pinned,
            metadata=record.metadata,
            title=record.title,
            trigger_pattern=record.trigger_pattern,
            steps=list(record.steps),
            success_count=record.success_count,
            failure_count=record.failure_count,
            last_verified_at=record.last_verified_at,
        )

    def _memory_error_response(
        request: Request,
        *,
        status_code: int,
        code: str,
        message: str,
    ) -> JSONResponse:
        envelope = ErrorEnvelope(
            error=ErrorDetail(
                code=code,
                message=message,
                request_id=getattr(request.state, "request_id", None),
            )
        )
        return JSONResponse(status_code=status_code, content=envelope.model_dump())

    @app.get("/v1/memory", response_model=MemoryListResponse)
    async def list_memories_endpoint(
        memory_type: MemoryType = "preference",
        session_id: str | None = None,
        scope: str | None = None,
        category: str | None = None,
        limit: int = 100,
    ) -> MemoryListResponse:
        clamped = min(max(1, int(limit)), 500)
        if memory_type == "session_turn":
            records = (
                short_term_memory.get_window(session_id, limit=clamped)
                if session_id
                else memory_repository.list_session_turns(None, limit=clamped)
            )
        elif memory_type == "preference":
            records = preference_memory.list_preferences(scope=scope, limit=clamped)
        elif memory_type == "episodic":
            records = memory_repository.list_active_episodic(limit=clamped)
        elif memory_type == "semantic":
            records = memory_repository.list_active_semantic(category=category, limit=clamped)
        else:
            records = memory_repository.list_active_procedural(limit=clamped)

        items = [_serialize_memory_record(item) for item in records]
        return MemoryListResponse(memory_type=memory_type, items=items, count=len(items))

    @app.post("/v1/memory", response_model=MemoryRecordResponse, status_code=201)
    async def create_memory_endpoint(
        request: Request,
        payload: MemoryCreateRequest,
    ) -> MemoryRecordResponse | JSONResponse:
        try:
            if payload.memory_type == "session_turn":
                record = short_term_memory.record_turn(
                    session_id=payload.session_id or "default",
                    role=payload.role or "user",
                    content=payload.content or "",
                    token_count=payload.token_count,
                    source=payload.source or "chat",
                    confidence=payload.confidence if payload.confidence is not None else 1.0,
                    importance=payload.importance if payload.importance is not None else 0.5,
                    expires_at=payload.expires_at,
                    user_pinned=bool(payload.user_pinned),
                    metadata=payload.metadata,
                )
            elif payload.memory_type == "preference":
                record = preference_memory.set_preference(
                    pref_key=payload.pref_key or "",
                    pref_value=payload.pref_value or "",
                    scope=payload.scope,
                    priority=payload.priority,
                    source=payload.source or "explicit_user",
                    confidence=payload.confidence if payload.confidence is not None else 1.0,
                    importance=payload.importance if payload.importance is not None else 0.85,
                    expires_at=payload.expires_at,
                    user_pinned=True if payload.user_pinned is None else payload.user_pinned,
                    supersede_existing=payload.supersede_existing,
                    metadata=payload.metadata,
                )
            elif payload.memory_type == "episodic":
                record = memory_repository.create_episodic(
                    summary=payload.summary or "",
                    context_tags=payload.context_tags,
                    source=payload.source or "explicit_user",
                    confidence=payload.confidence if payload.confidence is not None else 0.7,
                    importance=payload.importance if payload.importance is not None else 0.5,
                    expires_at=payload.expires_at,
                    user_pinned=bool(payload.user_pinned),
                    metadata=payload.metadata,
                )
            elif payload.memory_type == "semantic":
                record = memory_repository.create_semantic(
                    subject=payload.subject or "",
                    fact=payload.fact or "",
                    category=payload.category or "general",
                    source=payload.source or "explicit_user",
                    confidence=payload.confidence if payload.confidence is not None else 0.8,
                    importance=payload.importance if payload.importance is not None else 0.6,
                    expires_at=payload.expires_at,
                    user_pinned=bool(payload.user_pinned),
                    metadata=payload.metadata,
                )
            else:
                record = procedural_memory.create_procedure(
                    title=payload.title or "",
                    trigger_pattern=payload.trigger_pattern or "",
                    steps=payload.steps or (),
                    success_count=payload.success_count,
                    failure_count=payload.failure_count,
                    last_verified_at=payload.last_verified_at,
                    source=payload.source or "learned_workflow",
                    confidence=payload.confidence if payload.confidence is not None else 0.75,
                    importance=payload.importance if payload.importance is not None else 0.65,
                    expires_at=payload.expires_at,
                    user_pinned=bool(payload.user_pinned),
                    metadata=payload.metadata,
                )
        except (TypeError, ValueError) as exc:
            return _memory_error_response(
                request,
                status_code=422,
                code="invalid_memory_payload",
                message=str(exc),
            )
        return _serialize_memory_record(record)

    @app.patch("/v1/memory/{memory_type}/{record_id}", response_model=MemoryRecordResponse)
    async def update_memory_endpoint(
        request: Request,
        memory_type: MemoryType,
        record_id: int,
        payload: MemoryUpdateRequest,
    ) -> MemoryRecordResponse | JSONResponse:
        resolved_expires: Any = UNSET
        if payload.clear_expires_at:
            resolved_expires = None
        elif payload.expires_at is not None:
            resolved_expires = payload.expires_at
        fields: dict[str, Any] = {
            "confidence": payload.confidence,
            "importance": payload.importance,
            "expires_at": resolved_expires,
            "user_pinned": payload.user_pinned,
            "metadata": payload.metadata,
            "content": payload.content,
            "summary": payload.summary,
            "context_tags": payload.context_tags,
            "subject": payload.subject,
            "fact": payload.fact,
            "category": payload.category,
            "scope": payload.scope,
            "pref_key": payload.pref_key,
            "pref_value": payload.pref_value,
            "priority": payload.priority,
            "title": payload.title,
            "trigger_pattern": payload.trigger_pattern,
            "steps": payload.steps,
            "success_count": payload.success_count,
            "failure_count": payload.failure_count,
            "last_verified_at": (
                payload.last_verified_at if payload.last_verified_at is not None else UNSET
            ),
        }
        try:
            updated = memory_repository.update_record(memory_type, record_id, fields=fields)
        except (TypeError, ValueError) as exc:
            return _memory_error_response(
                request,
                status_code=422,
                code="invalid_memory_payload",
                message=str(exc),
            )
        if updated is None:
            return _memory_error_response(
                request,
                status_code=404,
                code="memory_not_found",
                message=f"No {memory_type} memory found for id {record_id}.",
            )
        if memory_type == "session_turn":
            short_term_memory.invalidate_cache()
        return _serialize_memory_record(updated)

    @app.delete("/v1/memory/{memory_type}/{record_id}", response_model=MemoryDeleteResponse)
    async def delete_memory_endpoint(
        request: Request,
        memory_type: MemoryType,
        record_id: int,
    ) -> MemoryDeleteResponse | JSONResponse:
        if memory_type == "session_turn":
            deleted = short_term_memory.delete_turn(record_id)
        else:
            deleted = memory_repository.delete_memory(memory_type, record_id)
        if not deleted:
            return _memory_error_response(
                request,
                status_code=404,
                code="memory_not_found",
                message=f"No {memory_type} memory found for id {record_id}.",
            )
        return MemoryDeleteResponse(deleted=True, memory_type=memory_type, record_id=record_id)

    @app.post("/v1/memory/short-term/clear", response_model=ClearShortTermResponse)
    async def clear_short_term_memory_endpoint(
        request: Request,
        payload: ClearShortTermRequest | None = Body(default=None),
    ) -> ClearShortTermResponse:
        resolved = payload or ClearShortTermRequest()
        active_mood_tracker: SessionMoodTracker = getattr(
            request.app.state,
            "emotion_mood_tracker",
            emotion_mood_tracker,
        )
        active_mood_tracker.clear_session(resolved.session_id)
        compacted_item: MemoryRecordResponse | None = None
        if resolved.compact and resolved.session_id:
            existing_turns = memory_repository.list_session_turns(resolved.session_id, limit=500)
            cleared_count = len(existing_turns)
            episodic = short_term_memory.close_and_compact_session(
                resolved.session_id,
                min_turns_to_compact=resolved.min_turns_to_compact,
                clear_turns_after_compaction=True,
            )
            if episodic is not None:
                compacted_item = _serialize_memory_record(episodic)
            return ClearShortTermResponse(
                cleared_count=cleared_count,
                session_id=resolved.session_id,
                compacted_episodic=compacted_item,
            )

        cleared_count = short_term_memory.clear_session(resolved.session_id)
        return ClearShortTermResponse(
            cleared_count=cleared_count,
            session_id=resolved.session_id,
            compacted_episodic=None,
        )

    @app.post("/v1/memory/extract", response_model=MemoryExtractResponse)
    async def extract_memories_endpoint(
        request: Request,
        payload: MemoryExtractRequest,
    ) -> MemoryExtractResponse | JSONResponse:
        target_messages = list(payload.messages or [])
        if not target_messages and payload.session_id:
            turns = memory_repository.list_session_turns(payload.session_id, limit=500)
            target_messages = [
                ChatMessage(role=ChatRole(t.role), content=t.content) for t in turns
            ]
        if not target_messages:
            return _memory_error_response(
                request,
                status_code=422,
                code="invalid_memory_payload",
                message="Provide `messages` or a non-empty `session_id` to extract from.",
            )

        report = await memory_extractor.extract_from_messages(target_messages)
        return MemoryExtractResponse(
            skipped_trivial=report.skipped_trivial,
            created_episodic_ids=list(report.created_episodic_ids),
            created_semantic_ids=list(report.created_semantic_ids),
            deduplicated_episodic_ids=list(report.deduplicated_episodic_ids),
            deduplicated_semantic_ids=list(report.deduplicated_semantic_ids),
            superseded_semantic_pairs=[
                [old_id, new_id] for old_id, new_id in report.superseded_semantic_pairs
            ],
            rejected_low_salience=report.rejected_low_salience,
            rejected_sensitive=report.rejected_sensitive,
            notes=list(report.notes),
        )

    @app.get("/v1/memory/search", response_model=MemorySearchResponse)
    async def search_memories_endpoint(
        query: str = "",
        memory_type: MemoryType | None = None,
        limit: int = 100,
    ) -> MemorySearchResponse:
        matched = memory_recall.search_records(query, memory_type=memory_type, limit=limit)
        items = [_serialize_memory_record(item) for item in matched]
        return MemorySearchResponse(query=query, items=items, count=len(items))

    @app.post("/v1/memory/recall", response_model=MemoryRecallResponse)
    async def recall_memories_endpoint(
        payload: MemoryRecallRequest,
    ) -> MemoryRecallResponse:
        hits = memory_recall.recall(
            payload.query,
            max_memories=payload.max_memories,
            include_episodic=payload.include_episodic,
            include_semantic=payload.include_semantic,
            include_procedural=payload.include_procedural,
            touch_accessed=payload.touch_accessed,
        )
        items = [
            RecalledMemoryItemResponse(
                memory_type=hit.memory_type,
                record_id=hit.record_id,
                score=hit.score,
                recency_score=hit.recency_score,
                importance_score=hit.importance_score,
                relevance_score=hit.relevance_score,
                title=hit.title,
                content=hit.content,
                source=hit.source,
                confidence=hit.confidence,
                importance=hit.importance,
                user_pinned=hit.user_pinned,
                created_at=hit.created_at,
                last_accessed_at=hit.last_accessed_at,
                metadata=hit.metadata,
            )
            for hit in hits
        ]
        return MemoryRecallResponse(query=payload.query, items=items, count=len(items))

    @app.post(
        "/v1/memory/procedural/{record_id}/outcome",
        response_model=MemoryRecordResponse,
    )
    async def record_procedural_outcome_endpoint(
        request: Request,
        record_id: int,
        payload: ProceduralOutcomeRequest,
    ) -> MemoryRecordResponse | JSONResponse:
        updated = procedural_memory.record_outcome(record_id, succeeded=payload.succeeded)
        if updated is None:
            return _memory_error_response(
                request,
                status_code=404,
                code="memory_not_found",
                message=f"No active procedural memory found for id {record_id}.",
            )
        return _serialize_memory_record(updated)

    @app.post("/v1/rag/search", response_model=RagSearchResponse)
    async def search_rag_endpoint(payload: RagSearchRequest) -> RagSearchResponse:
        config_override: HybridSearchConfig | None = None
        if payload.min_vector_similarity is not None or not payload.enable_mmr:
            base_cfg = rag_retriever.config
            config_override = HybridSearchConfig(
                rrf_k=base_cfg.rrf_k,
                bm25_weight=base_cfg.bm25_weight,
                vector_weight=base_cfg.vector_weight,
                candidate_pool_size=base_cfg.candidate_pool_size,
                min_lexical_score=base_cfg.min_lexical_score,
                min_vector_similarity=(
                    payload.min_vector_similarity
                    if payload.min_vector_similarity is not None
                    else base_cfg.min_vector_similarity
                ),
                min_rrf_score=base_cfg.min_rrf_score,
                enable_mmr=payload.enable_mmr,
                mmr_lambda=base_cfg.mmr_lambda,
                dedup_jaccard_threshold=base_cfg.dedup_jaccard_threshold,
            )

        hits = await rag_retriever.search_async(
            payload.query,
            limit=payload.limit,
            collections=payload.collections,
            config=config_override,
        )
        packed = rag_context_packer.pack(
            hits,
            max_tokens=payload.max_context_tokens,
            max_chunks=payload.limit,
        )
        serialized_hits = [
            RagHybridHitResponse(
                chunk_id=hit.chunk_id,
                source_id=hit.source_id,
                collection=hit.collection,
                source_path=hit.source_path,
                section=hit.section,
                page_number=hit.page_number,
                chunk_index=hit.chunk_index,
                content=hit.content,
                rrf_score=hit.rrf_score,
                lexical_rank=hit.lexical_rank,
                vector_rank=hit.vector_rank,
                bm25_score=hit.bm25_score,
                lexical_score=hit.lexical_score,
                vector_score=hit.vector_score,
                matched_modes=list(hit.matched_modes),
            )
            for hit in hits
        ]
        serialized_citations = [
            RagCitationResponse(**citation.to_dict()) for citation in packed.citations
        ]
        return RagSearchResponse(
            query=payload.query,
            hits=serialized_hits,
            citations=serialized_citations,
            packed_context=(
                packed.formatted_context
                if payload.include_packed_context and packed.citations
                else None
            ),
            used_tokens=packed.used_tokens,
            count=len(serialized_hits),
        )

    def _serialize_rag_stats() -> RagStatsResponse:
        stats = rag_dual_index.stats()
        return RagStatsResponse(
            source_count=stats.source_count,
            chunk_count=stats.chunk_count,
            fts_count=stats.fts_count,
            vector_count=stats.vector_count,
            in_sync=stats.in_sync,
            collections=list(stats.collections),
        )

    @app.get("/v1/rag/collections", response_model=RagCollectionsResponse)
    async def list_rag_collections_endpoint(
        collection: str | None = None,
        limit: int = 200,
    ) -> RagCollectionsResponse:
        sources = rag_registry.list_sources(collection=collection, limit=limit)
        serialized = [
            RagSourceSummaryResponse(
                id=src.id,
                path=src.path,
                collection=src.collection,
                media_type=src.media_type,
                file_size=src.file_size,
                chunk_count=src.chunk_count,
                updated_at=src.updated_at,
            )
            for src in sources
        ]
        return RagCollectionsResponse(stats=_serialize_rag_stats(), sources=serialized)

    @app.post("/v1/rag/ingest", response_model=RagIngestResponse)
    async def ingest_rag_endpoint(
        request: Request,
        payload: RagIngestRequest,
    ) -> RagIngestResponse | JSONResponse:
        target = Path(payload.path).expanduser().resolve()
        clean_collection = payload.collection.strip() or "default"
        if not target.exists():
            return _memory_error_response(
                request,
                status_code=404,
                code="rag_path_not_found",
                message=f"Selected path does not exist: {target}",
            )
        scoped_pipeline = RagIngestionPipeline(
            rag_registry,
            allowed_roots=[target.parent if target.is_file() else target],
            dual_index=rag_dual_index,
        )
        try:
            if target.is_file():
                outcome = await asyncio.to_thread(
                    scoped_pipeline.ingest_file,
                    target,
                    collection=clean_collection,
                )
                ingested = 1 if outcome.action == "ingested" else 0
                updated = 1 if outcome.action == "updated" else 0
                skipped = 1 if outcome.action == "skipped_unchanged" else 0
                errors = 1 if outcome.action == "error" else 0
            elif target.is_dir():
                report = await asyncio.to_thread(
                    scoped_pipeline.ingest_directory,
                    target,
                    collection=clean_collection,
                    recursive=payload.recursive,
                    prune_deleted=payload.prune_deleted,
                )
                ingested = report.ingested_count
                updated = report.updated_count
                skipped = report.skipped_count
                errors = report.error_count
            else:
                return _memory_error_response(
                    request,
                    status_code=400,
                    code="rag_invalid_path",
                    message=f"Path must be a file or directory: {target}",
                )
        except (RagIngestionError, RagParseError, OSError) as exc:
            return _memory_error_response(
                request,
                status_code=400,
                code="rag_ingest_error",
                message=str(exc),
            )

        return RagIngestResponse(
            path=str(target),
            collection=clean_collection,
            ingested_count=ingested,
            updated_count=updated,
            skipped_count=skipped,
            error_count=errors,
            stats=_serialize_rag_stats(),
        )

    @app.delete("/v1/rag/sources/{source_id}", response_model=RagDeleteResponse)
    async def delete_rag_source_endpoint(source_id: int) -> RagDeleteResponse:
        deleted = rag_registry.remove_source_by_id(source_id)
        if deleted:
            rag_dual_index.vector_index.invalidate()
        return RagDeleteResponse(
            deleted=deleted,
            source_id=source_id,
            stats=_serialize_rag_stats(),
        )

    @app.post("/v1/rag/reindex", response_model=RagReindexResponse)
    async def reindex_rag_endpoint(
        payload: RagReindexRequest | None = Body(default=None),
    ) -> RagReindexResponse:
        req = payload or RagReindexRequest()
        pruned = 0
        if req.prune_missing:
            pruned = await asyncio.to_thread(
                rag_registry.prune_missing,
                collection=req.collection,
            )
            if pruned > 0:
                rag_dual_index.vector_index.invalidate()
        reindexed = await asyncio.to_thread(
            rag_dual_index.reindex_missing,
            collection=req.collection,
        )
        return RagReindexResponse(
            reindexed_chunks=reindexed,
            pruned_sources=pruned,
            stats=_serialize_rag_stats(),
        )

    def _serialize_learning_event(rec: LearningEventRecord) -> LearningEventResponse:
        return LearningEventResponse(
            id=rec.id,
            event_uid=rec.event_uid,
            feedback_type=rec.feedback_type,
            target_domain=rec.target_domain,
            source=rec.source,
            signal_summary=rec.signal_summary,
            extracted_key=rec.extracted_key,
            extracted_value=rec.extracted_value,
            polarity=rec.polarity,
            confidence=rec.confidence,
            classifier_method=rec.classifier_method,
            applied=rec.applied,
            before_state=rec.before_state,
            after_state=rec.after_state,
            context=rec.context,
            created_at=rec.created_at,
            reverted_at=rec.reverted_at,
        )

    def _serialize_policy_delta(rec: PolicyDeltaRecord) -> PolicyDeltaResponse:
        return PolicyDeltaResponse(
            id=rec.id,
            delta_uid=rec.delta_uid,
            target_key=rec.target_key,
            context_scope=rec.context_scope,
            delta=rec.delta,
            source_event_id=rec.source_event_id,
            active=rec.active,
            created_at=rec.created_at,
            updated_at=rec.updated_at,
            reverted_at=rec.reverted_at,
        )

    async def _broadcast_policy_deltas(
        updated: list[PolicyDeltaResponse],
        *,
        force_broadcast: bool = False,
    ) -> None:
        if not updated and not force_broadcast:
            return
        all_active = [
            _serialize_policy_delta(item).model_dump()
            for item in policy_delta_engine.list_active_deltas(limit=500)
        ]
        await event_hub.broadcast(
            "learning.policy_delta_updated",
            {
                "updated_deltas": [item.model_dump() for item in updated],
                "active_deltas": all_active,
            },
        )

    @app.post("/v1/learning/interpret", response_model=LearningInterpretResponse)
    async def interpret_learning_feedback_endpoint(
        payload: LearningInterpretRequest,
    ) -> LearningInterpretResponse:
        if payload.desktop_signal is not None:
            sig = payload.desktop_signal
            event = feedback_interpreter.interpret_desktop_signal(
                DesktopFeedbackInput(
                    cue_kind=sig.cue_kind,
                    related_behaviour=sig.related_behaviour,
                    elapsed_seconds=sig.elapsed_seconds,
                    context_category=sig.context_category,
                    confidence=sig.confidence,
                    polarity=sig.polarity,
                    metadata=sig.metadata,
                ),
                source=payload.source,
            )
            used_llm = False
            matched = True
            skipped_reason: str | None = None
            raw_events = (event,)
        elif payload.text is not None:
            res = await feedback_interpreter.interpret_text_async(
                payload.text,
                source=payload.source,
                context=payload.context,
                allow_llm_fallback=payload.allow_llm_fallback,
            )
            used_llm = res.used_llm
            matched = res.matched
            skipped_reason = res.skipped_reason
            raw_events = res.events
        else:
            return LearningInterpretResponse(
                matched=False,
                used_llm=False,
                persisted=False,
                skipped_reason="missing_input",
                events=[],
                deltas=[],
            )

        serialized: list[LearningEventResponse] = []
        serialized_deltas: list[PolicyDeltaResponse] = []
        persisted = False
        if payload.persist and payload.apply_policy and raw_events:
            batch_result = policy_delta_engine.apply_events(raw_events)
            persisted = True
            for item in batch_result.results:
                serialized.append(_serialize_learning_event(item.event_record))
                if item.policy_delta is not None:
                    serialized_deltas.append(_serialize_policy_delta(item.policy_delta))
            await _broadcast_policy_deltas(serialized_deltas)
        else:
            for evt in raw_events:
                if payload.persist:
                    rec = learning_store.record_event(evt)
                    persisted = True
                    serialized.append(_serialize_learning_event(rec))
                else:
                    serialized.append(
                        LearningEventResponse(
                            event_uid=evt.event_uid,
                            feedback_type=evt.feedback_type,
                            target_domain=evt.target_domain,
                            source=evt.source,
                            signal_summary=evt.signal_summary,
                            extracted_key=evt.extracted_key,
                            extracted_value=evt.extracted_value,
                            polarity=evt.polarity,
                            confidence=evt.confidence,
                            classifier_method=evt.classifier_method,
                            applied=evt.applied,
                            before_state=evt.before_state,
                            after_state=evt.after_state,
                            context=evt.context,
                        )
                    )

        return LearningInterpretResponse(
            matched=matched,
            used_llm=used_llm,
            persisted=persisted,
            skipped_reason=skipped_reason,
            events=serialized,
            deltas=serialized_deltas,
        )

    @app.post("/v1/learning/apply", response_model=LearningApplyResponse)
    async def apply_learning_feedback_endpoint(
        payload: LearningApplyRequest,
    ) -> LearningApplyResponse:
        candidate_events: list[FeedbackEvent] = []
        skipped_reasons: list[str] = []
        if payload.desktop_signal is not None:
            sig = payload.desktop_signal
            candidate_events.append(
                feedback_interpreter.interpret_desktop_signal(
                    DesktopFeedbackInput(
                        cue_kind=sig.cue_kind,
                        related_behaviour=sig.related_behaviour,
                        elapsed_seconds=sig.elapsed_seconds,
                        context_category=sig.context_category,
                        confidence=sig.confidence,
                        polarity=sig.polarity,
                        metadata=sig.metadata,
                    ),
                    source=payload.source,
                )
            )
        elif payload.text is not None:
            res = await feedback_interpreter.interpret_text_async(
                payload.text,
                source=payload.source,
                context=payload.context,
                allow_llm_fallback=payload.allow_llm_fallback,
            )
            candidate_events.extend(res.events)
            if not res.matched and res.skipped_reason:
                skipped_reasons.append(res.skipped_reason)
        elif payload.feedback_type is not None and payload.target_domain is not None:
            candidate_events.append(
                FeedbackEvent(
                    feedback_type=payload.feedback_type,  # type: ignore[arg-type]
                    target_domain=payload.target_domain,  # type: ignore[arg-type]
                    source=payload.source,
                    signal_summary=(
                        payload.signal_summary
                        or f"{payload.target_domain}: {payload.extracted_key or ''}"
                    ),
                    extracted_key=payload.extracted_key,
                    extracted_value=payload.extracted_value,
                    polarity=payload.polarity,
                    confidence=payload.confidence,
                    context=dict(payload.context),
                )
            )
        else:
            return LearningApplyResponse(
                applied_count=0,
                skipped_reasons=["missing_input"],
            )

        batch_result = policy_delta_engine.apply_events(candidate_events)
        serialized_events: list[LearningEventResponse] = []
        serialized_deltas: list[PolicyDeltaResponse] = []
        superseded_semantic_ids: list[int] = []
        updated_preference_ids: list[int] = []
        applied_count = 0

        for item in batch_result.results:
            serialized_events.append(_serialize_learning_event(item.event_record))
            if item.applied:
                applied_count += 1
            elif item.skipped_reason:
                skipped_reasons.append(item.skipped_reason)
            if item.policy_delta is not None:
                serialized_deltas.append(_serialize_policy_delta(item.policy_delta))
            if item.preference_record is not None:
                updated_preference_ids.append(item.preference_record.id)
            superseded_semantic_ids.extend(item.superseded_semantic_ids)

        await _broadcast_policy_deltas(serialized_deltas)
        return LearningApplyResponse(
            applied_count=applied_count,
            events=serialized_events,
            deltas=serialized_deltas,
            superseded_semantic_ids=superseded_semantic_ids,
            updated_preference_ids=updated_preference_ids,
            skipped_reasons=skipped_reasons,
        )

    @app.get("/v1/learning/deltas", response_model=PolicyDeltasListResponse)
    async def list_policy_deltas_endpoint(
        context_scope: str | None = None,
        limit: int = 200,
    ) -> PolicyDeltasListResponse:
        rows = policy_delta_engine.list_active_deltas(
            context_scope=context_scope,
            limit=limit,
        )
        items = [_serialize_policy_delta(row) for row in rows]
        return PolicyDeltasListResponse(items=items, count=len(items))

    @app.get("/v1/learning/events", response_model=LearningEventsListResponse)
    async def list_learning_events_endpoint(
        feedback_type: str | None = None,
        target_domain: str | None = None,
        include_reverted: bool = True,
        limit: int = 100,
    ) -> LearningEventsListResponse:
        rows = learning_store.list_events(
            feedback_type=feedback_type,  # type: ignore[arg-type]
            target_domain=target_domain,  # type: ignore[arg-type]
            include_reverted=include_reverted,
            limit=limit,
        )
        items = [_serialize_learning_event(row) for row in rows]
        return LearningEventsListResponse(items=items, count=len(items))

    @app.post(
        "/v1/learning/events/{event_id}/rollback",
        response_model=LearningRollbackResponse,
    )
    async def rollback_learning_event_endpoint(event_id: int) -> LearningRollbackResponse:
        try:
            rollback = policy_delta_engine.rollback_learning_event(event_id)
        except LookupError as exc:
            raise StarletteHTTPException(
                status_code=404,
                detail=f"Learning event {event_id} not found",
            ) from exc

        restored_serialized = (
            _serialize_policy_delta(rollback.restored_delta)
            if rollback.restored_delta is not None
            else None
        )
        if rollback.broadcast_delta_update:
            updated_payload = [restored_serialized] if restored_serialized is not None else []
            await _broadcast_policy_deltas(updated_payload, force_broadcast=True)

        active_deltas = [
            _serialize_policy_delta(row)
            for row in policy_delta_engine.list_active_deltas(limit=500)
        ]
        return LearningRollbackResponse(
            reverted=rollback.reverted,
            already_reverted=rollback.already_reverted,
            event=_serialize_learning_event(rollback.event_record),
            restored_delta=restored_serialized,
            active_deltas=active_deltas,
        )

    def _serialize_personality_state(
        profile: PersonalityProfile,
    ) -> PersonalityStateResponse:
        priors = personality_engine.get_priors()
        block = personality_engine.build_prompt_context_block()
        traits_schema = PersonalityTraitsSchema(
            curiosity=profile.traits.curiosity,
            humor=profile.traits.humor,
            playfulness=profile.traits.playfulness,
            sociability=profile.traits.sociability,
            confidence=profile.traits.confidence,
            patience=profile.traits.patience,
            calmness=profile.traits.calmness,
            initiative=profile.traits.initiative,
        )
        return PersonalityStateResponse(
            profile=PersonalityProfileResponse(
                preset=profile.preset,
                name=profile.name,
                traits=traits_schema,
                updated_at=profile.updated_at,
            ),
            priors=PersonalityBehaviourPriorsResponse(
                wander_utility_bias=priors.wander_utility_bias,
                look_around_utility_bias=priors.look_around_utility_bias,
                sit_utility_bias=priors.sit_utility_bias,
                wander_multiplier=priors.wander_multiplier,
                ambient_cue_multiplier=priors.ambient_cue_multiplier,
                sit_multiplier=priors.sit_multiplier,
                baseline_energy=priors.baseline_energy,
                baseline_engagement=priors.baseline_engagement,
                baseline_curiosity=priors.baseline_curiosity,
                baseline_focus=priors.baseline_focus,
                baseline_playfulness=priors.baseline_playfulness,
                baseline_calmness=priors.baseline_calmness,
            ),
            presets=sorted(STARTER_PRESETS.keys()),
            style_preview=block.content,
        )

    @app.get("/v1/personality", response_model=PersonalityStateResponse)
    async def get_personality_endpoint() -> PersonalityStateResponse:
        return _serialize_personality_state(personality_engine.get_profile())

    @app.put("/v1/personality", response_model=PersonalityStateResponse)
    async def update_personality_endpoint(
        payload: PersonalityUpdateRequest,
    ) -> PersonalityStateResponse:
        traits_obj = (
            PersonalityTraits(
                curiosity=payload.traits.curiosity,
                humor=payload.traits.humor,
                playfulness=payload.traits.playfulness,
                sociability=payload.traits.sociability,
                confidence=payload.traits.confidence,
                patience=payload.traits.patience,
                calmness=payload.traits.calmness,
                initiative=payload.traits.initiative,
            )
            if payload.traits is not None
            else None
        )
        try:
            updated = personality_engine.update_profile(
                preset=payload.preset,
                name=payload.name,
                traits=traits_obj,
            )
        except KeyError as exc:
            raise StarletteHTTPException(status_code=400, detail=str(exc)) from exc

        serialized = _serialize_personality_state(updated)
        await event_hub.broadcast(
            "personality.updated",
            {
                "profile": serialized.profile.model_dump(),
                "priors": serialized.priors.model_dump(),
            },
        )
        return serialized

    @app.post("/v1/voice/transcribe", response_model=VoiceTranscribeResponse)
    async def voice_transcribe_endpoint(
        request: Request,
        payload: VoiceTranscribeRequest,
    ) -> VoiceTranscribeResponse:
        service: VoiceService = request.app.state.voice_service
        try:
            result = await service.transcribe_samples(
                payload.samples,
                sample_rate=payload.sample_rate,
                language=payload.language,
            )
        except VoiceSTTUnavailableError as exc:
            raise StarletteHTTPException(status_code=503, detail=str(exc)) from exc
        return VoiceTranscribeResponse(
            text=result.text,
            is_final=result.is_final,
            filtered_noise=result.filtered_noise,
            provider=result.provider,
            confidence=result.confidence,
        )

    @app.post("/v1/voice/synthesize", response_model=VoiceSynthesizeResponse)
    async def voice_synthesize_endpoint(
        request: Request,
        payload: VoiceSynthesizeRequest,
    ) -> VoiceSynthesizeResponse:
        service: TTSService = request.app.state.tts_service
        try:
            result = await service.synthesize(
                payload.text,
                voice=payload.voice,
                speed=payload.speed,
            )
        except ValueError as exc:
            raise StarletteHTTPException(status_code=400, detail=str(exc)) from exc
        except VoiceTTSUnavailableError as exc:
            raise StarletteHTTPException(status_code=503, detail=str(exc)) from exc
        encoded = base64.b64encode(result.wav_bytes).decode("ascii")
        return VoiceSynthesizeResponse(
            audio_base64=encoded,
            sample_rate=result.sample_rate,
            provider=result.provider,
        )

    @app.post("/v1/perception/audit", response_model=PerceptionAuditEntryResponse)
    async def record_perception_audit_endpoint(
        request: Request,
        payload: PerceptionAuditCreateRequest,
    ) -> PerceptionAuditEntryResponse:
        store: PerceptionAuditStore = request.app.state.perception_audit_store
        record = store.record_event(
            event_id=payload.event_id,
            timestamp=payload.timestamp,
            tier=payload.tier,
            app_name=payload.app_name,
            bundle_identifier=payload.bundle_identifier,
            outcome=payload.outcome,
            used_multimodal_image=payload.used_multimodal_image,
            redaction_count=payload.redaction_count,
        )
        return PerceptionAuditEntryResponse(
            id=record.event_id,
            timestamp=record.timestamp,
            tier=record.tier,
            app_name=record.app_name,
            bundle_identifier=record.bundle_identifier,
            outcome=record.outcome,
            used_multimodal_image=record.used_multimodal_image,
            redaction_count=record.redaction_count,
        )

    @app.get("/v1/perception/audit", response_model=PerceptionAuditListResponse)
    async def list_perception_audit_endpoint(
        request: Request,
        limit: int = 50,
    ) -> PerceptionAuditListResponse:
        store: PerceptionAuditStore = request.app.state.perception_audit_store
        records, total_count = store.list_events(limit=limit)
        return PerceptionAuditListResponse(
            entries=[
                PerceptionAuditEntryResponse(
                    id=item.event_id,
                    timestamp=item.timestamp,
                    tier=item.tier,
                    app_name=item.app_name,
                    bundle_identifier=item.bundle_identifier,
                    outcome=item.outcome,
                    used_multimodal_image=item.used_multimodal_image,
                    redaction_count=item.redaction_count,
                )
                for item in records
            ],
            total_count=total_count,
        )

    def _serialize_task(task: TaskRecord) -> TaskResponse:
        return TaskResponse(
            id=task.id,
            goal=task.goal,
            status=task.status.value,
            current_step_index=task.current_step_index,
            error_message=task.error_message,
            result_summary=task.result_summary,
            metadata=task.metadata,
            created_at=task.created_at,
            updated_at=task.updated_at,
            completed_at=task.completed_at,
            steps=[
                TaskStepResponse(
                    id=step.id,
                    task_id=step.task_id,
                    step_index=step.step_index,
                    title=step.title,
                    tool_name=step.tool_name,
                    tool_args=step.tool_args,
                    risk_tier=int(step.risk_tier),
                    status=step.status.value,
                    output=step.output,
                    error_message=step.error_message,
                    created_at=step.created_at,
                    updated_at=step.updated_at,
                )
                for step in task.steps
            ],
        )

    @app.get("/v1/tools", response_model=ToolListResponse)
    async def list_registered_tools_endpoint(request: Request) -> ToolListResponse:
        registry: ToolRegistry = request.app.state.tool_registry
        specs = [
            ToolSpecResponse(**spec.to_descriptor()) for spec in registry.list_specs()
        ]
        return ToolListResponse(tools=specs, count=len(specs))

    @app.post("/v1/tools/validate", response_model=None)
    async def validate_tool_call_endpoint(
        request: Request,
        payload: ToolValidateCallRequest,
    ) -> ToolValidateCallResponse | JSONResponse:
        registry: ToolRegistry = request.app.state.tool_registry
        request_id: str | None = getattr(request.state, "request_id", None)
        try:
            validated = registry.validate_call(
                payload.tool_name,
                payload.arguments,
                task_id=payload.task_id,
                step_id=payload.step_id,
                record_audit=True,
            )
        except UnregisteredToolError as exc:
            return JSONResponse(
                status_code=404,
                content=ErrorEnvelope(
                    error=ErrorDetail(
                        code=exc.code,
                        message=exc.message,
                        request_id=request_id,
                    )
                ).model_dump(),
            )
        except ToolValidationError as exc:
            return JSONResponse(
                status_code=422,
                content=ErrorEnvelope(
                    error=ErrorDetail(
                        code=exc.code,
                        message=exc.message,
                        request_id=request_id,
                    )
                ).model_dump(),
            )
        return ToolValidateCallResponse(
            valid=True,
            tool_name=validated.spec.name,
            risk_tier=int(validated.spec.risk_tier),
            requires_approval=validated.spec.requires_approval,
            validated_input=validated.validated_input.model_dump(),
        )

    @app.get("/v1/tools/audit", response_model=ToolAuditListResponse)
    async def list_tool_audit_endpoint(
        request: Request,
        task_id: str | None = None,
        limit: int = 50,
    ) -> ToolAuditListResponse:
        audit_logger: ToolAuditLogger = request.app.state.tool_audit_logger
        records, total_count = audit_logger.list_events(task_id=task_id, limit=limit)
        return ToolAuditListResponse(
            entries=[
                ToolAuditEntryResponse(
                    audit_id=item.audit_id,
                    task_id=item.task_id,
                    step_id=item.step_id,
                    tool_name=item.tool_name,
                    risk_tier=int(item.risk_tier),
                    arguments_summary=item.arguments_summary,
                    outcome=item.outcome.value,
                    error_code=item.error_code,
                    error_message=item.error_message,
                    approval_token_id=item.approval_token_id,
                    duration_ms=item.duration_ms,
                    created_at=item.created_at,
                )
                for item in records
            ],
            total_count=total_count,
        )

    @app.get("/v1/agent/tasks", response_model=None)
    async def list_agent_tasks_endpoint(
        request: Request,
        status: str | None = None,
        limit: int = 50,
    ) -> TaskListResponse | JSONResponse:
        store: TaskStore = request.app.state.task_store
        parsed_status: TaskStatus | None = None
        if status is not None and status.strip():
            try:
                parsed_status = TaskStatus(status.strip().lower())
            except ValueError:
                return JSONResponse(
                    status_code=422,
                    content=ErrorEnvelope(
                        error=ErrorDetail(
                            code="invalid_task_status",
                            message=f"Unsupported task status filter: {status!r}",
                            request_id=getattr(request.state, "request_id", None),
                        )
                    ).model_dump(),
                )
        items, total_count = store.list_tasks(status=parsed_status, limit=limit)
        return TaskListResponse(
            tasks=[_serialize_task(item) for item in items],
            total_count=total_count,
        )

    @app.get("/v1/agent/tasks/{task_id}", response_model=None)
    async def get_agent_task_endpoint(
        request: Request,
        task_id: str,
    ) -> TaskResponse | JSONResponse:
        store: TaskStore = request.app.state.task_store
        found = store.get_task(task_id)
        if found is None:
            return JSONResponse(
                status_code=404,
                content=ErrorEnvelope(
                    error=ErrorDetail(
                        code="task_not_found",
                        message=f"Task '{task_id}' was not found.",
                        request_id=getattr(request.state, "request_id", None),
                    )
                ).model_dump(),
            )
        return _serialize_task(found)

    def _serialize_approval_request(req: ApprovalRequest) -> AgentApprovalRequestResponse:
        return AgentApprovalRequestResponse(
            request_id=req.request_id,
            task_id=req.task_id,
            step_id=req.step_id,
            tool_name=req.tool_name,
            risk_tier=int(req.risk_tier),
            risk_label=req.risk_tier.label,
            arguments_summary=req.arguments_summary,
            target_paths=list(req.target_paths),
            target_urls=list(req.target_urls),
            status=req.status,
            created_at=req.created_at,
            expires_at=req.expires_at,
            decision_reason=req.decision_reason,
        )

    @app.post("/v1/agent/approval/request", response_model=None)
    async def request_agent_approval_endpoint(
        request: Request,
        payload: AgentApprovalRequestCreate,
    ) -> AgentApprovalRequestResponse | JSONResponse:
        registry: ToolRegistry = request.app.state.tool_registry
        gate: SecurityGate = request.app.state.security_gate
        manager: ApprovalManager = request.app.state.approval_manager
        store: TaskStore = request.app.state.task_store
        request_id: str | None = getattr(request.state, "request_id", None)

        try:
            validated = registry.validate_call(
                payload.tool_name,
                payload.arguments,
                task_id=payload.task_id,
                step_id=payload.step_id,
                record_audit=True,
            )
            preflight = gate.inspect_and_check_containment(
                validated,
                task_id=payload.task_id,
                step_id=payload.step_id,
                record_blocked_audit=True,
            )
        except UnregisteredToolError as exc:
            return JSONResponse(
                status_code=404,
                content=ErrorEnvelope(
                    error=ErrorDetail(
                        code=exc.code,
                        message=exc.message,
                        request_id=request_id,
                    )
                ).model_dump(),
            )
        except ToolValidationError as exc:
            return JSONResponse(
                status_code=422,
                content=ErrorEnvelope(
                    error=ErrorDetail(
                        code=exc.code,
                        message=exc.message,
                        request_id=request_id,
                    )
                ).model_dump(),
            )
        except SecurityGateError as exc:
            return JSONResponse(
                status_code=403,
                content=ErrorEnvelope(
                    error=ErrorDetail(
                        code=exc.code,
                        message=exc.message,
                        request_id=request_id,
                    )
                ).model_dump(),
            )

        approval_req = manager.create_request(
            tool_name=validated.spec.name,
            risk_tier=validated.spec.risk_tier,
            arguments=validated.validated_input.model_dump(),
            target_paths=[str(path) for path in preflight.authorized_paths],
            target_urls=list(preflight.authorized_urls),
            task_id=payload.task_id,
            step_id=payload.step_id,
            ttl_seconds=payload.ttl_seconds,
        )

        if payload.task_id:
            with suppress(TaskNotFoundError, InvalidTaskTransitionError):
                store.transition_task(payload.task_id, TaskStatus.AWAITING_APPROVAL)
        if payload.step_id:
            with suppress(TaskStepNotFoundError, InvalidTaskTransitionError):
                store.transition_step(payload.step_id, TaskStepStatus.AWAITING_APPROVAL)

        serialized = _serialize_approval_request(approval_req)
        await event_hub.broadcast(
            "agent.approval_requested",
            serialized.model_dump(),
        )
        return serialized

    @app.get("/v1/agent/approvals", response_model=AgentApprovalRequestListResponse)
    async def list_pending_approvals_endpoint(
        request: Request,
    ) -> AgentApprovalRequestListResponse:
        manager: ApprovalManager = request.app.state.approval_manager
        pending = [_serialize_approval_request(req) for req in manager.list_pending_requests()]
        return AgentApprovalRequestListResponse(requests=pending, total_count=len(pending))

    @app.post("/v1/agent/approve", response_model=None)
    async def approve_agent_action_endpoint(
        request: Request,
        payload: AgentApproveRequest,
    ) -> AgentApproveResponse | JSONResponse:
        manager: ApprovalManager = request.app.state.approval_manager
        request_id: str | None = getattr(request.state, "request_id", None)
        try:
            if payload.approved:
                token = manager.approve_request(
                    payload.request_id,
                    ttl_seconds=payload.ttl_seconds,
                )
                response = AgentApproveResponse(
                    request_id=payload.request_id,
                    status="approved",
                    approved=True,
                    approval_token=token.secret_token,
                    token_id=token.token_id,
                    expires_at=token.expires_at,
                )
            else:
                denied_req = manager.deny_request(
                    payload.request_id,
                    reason=payload.reason,
                )
                response = AgentApproveResponse(
                    request_id=denied_req.request_id,
                    status="denied",
                    approved=False,
                    approval_token=None,
                    token_id=None,
                    expires_at=denied_req.expires_at,
                )
        except ApprovalDecisionError as exc:
            status_code = 404 if exc.code == "approval_request_not_found" else 409
            return JSONResponse(
                status_code=status_code,
                content=ErrorEnvelope(
                    error=ErrorDetail(
                        code=exc.code,
                        message=exc.message,
                        request_id=request_id,
                    )
                ).model_dump(),
            )

        await event_hub.broadcast(
            "agent.approval_resolved",
            {
                "request_id": response.request_id,
                "status": response.status,
                "approved": response.approved,
                "token_id": response.token_id,
            },
        )
        manager_coordinator: TaskManager = request.app.state.task_manager
        manager_coordinator.notify_approval_decision(
            response.request_id,
            approved=response.approved,
            approval_token=response.approval_token,
            reason=payload.reason,
        )
        return response

    @app.post("/v1/agent/run", response_model=None)
    async def run_agent_task_endpoint(
        request: Request,
        payload: AgentRunRequest,
    ) -> TaskResponse | JSONResponse:
        coordinator: TaskManager = request.app.state.task_manager
        request_id: str | None = getattr(request.state, "request_id", None)
        explicit_steps: list[PlannedStep] | None = None
        if payload.steps is not None:
            explicit_steps = [
                PlannedStep(
                    title=step.title,
                    tool_name=step.tool_name,
                    tool_args=step.tool_args,
                    expected_output_keys=tuple(step.expected_output_keys),
                )
                for step in payload.steps
            ]
        max_tier = RiskTier(payload.max_risk_tier) if payload.max_risk_tier is not None else None
        try:
            task, plan = await coordinator.submit_and_plan(
                payload.goal,
                explicit_steps=explicit_steps,
                tier=payload.tier,
                max_risk_tier=max_tier,
            )
        except PlannerError as exc:
            status_code = 422
            if exc.code == "planner_unconfigured":
                status_code = 503
            elif exc.code in {"path_outside_allowlist", "domain_not_allowlisted"}:
                status_code = 403
            return JSONResponse(
                status_code=status_code,
                content=ErrorEnvelope(
                    error=ErrorDetail(
                        code=exc.code,
                        message=exc.message,
                        request_id=request_id,
                    )
                ).model_dump(),
            )
        except LLMProviderError as exc:
            status_code = (
                exc.status_code
                if exc.status_code in {401, 403, 429, 502, 503, 504}
                else 503
            )
            active_router = getattr(coordinator.planner, "router", None)
            provider_label = (
                active_router.active_provider.provider_kind.value
                if active_router is not None
                else "AI engine"
            )
            friendly_msg = (
                f"AI engine ({provider_label}) is offline or unreachable right now. "
                "Start Ollama or choose another engine in Settings."
            )
            return JSONResponse(
                status_code=status_code,
                content=ErrorEnvelope(
                    error=ErrorDetail(
                        code=exc.code,
                        message=friendly_msg,
                        request_id=request_id,
                    )
                ).model_dump(),
            )

        if payload.wait_for_completion:
            expected_map = {
                idx: step.expected_output_keys
                for idx, step in enumerate(plan.steps)
                if step.expected_output_keys
            }
            completed = await coordinator.engine.execute_task(
                task.id,
                expected_outputs_by_index=expected_map,
            )
            return _serialize_task(completed)

        coordinator.start_background_task(task, plan)
        return _serialize_task(task)

    @app.post("/v1/agent/tasks/{task_id}/cancel", response_model=None)
    async def cancel_agent_task_endpoint(
        request: Request,
        task_id: str,
    ) -> TaskResponse | JSONResponse:
        coordinator: TaskManager = request.app.state.task_manager
        try:
            cancelled = await coordinator.cancel_task(task_id)
        except TaskNotFoundError as exc:
            return JSONResponse(
                status_code=404,
                content=ErrorEnvelope(
                    error=ErrorDetail(
                        code="task_not_found",
                        message=str(exc),
                        request_id=getattr(request.state, "request_id", None),
                    )
                ).model_dump(),
            )
        return _serialize_task(cancelled)

    @app.post("/v1/agent/tasks/{task_id}/save-procedure", response_model=None)
    async def save_task_procedure_endpoint(
        request: Request,
        task_id: str,
        payload: SaveTaskProcedureRequest,
    ) -> MemoryRecordResponse | JSONResponse:
        coordinator: TaskManager = request.app.state.task_manager
        req_id: str | None = getattr(request.state, "request_id", None)
        try:
            saved = coordinator.record_confirmed_workflow(
                task_id,
                user_confirmed=payload.confirmed,
                title=payload.title,
                trigger_pattern=payload.trigger_pattern,
            )
        except PermissionError as exc:
            return JSONResponse(
                status_code=403,
                content=ErrorEnvelope(
                    error=ErrorDetail(
                        code="confirmation_required",
                        message=str(exc),
                        request_id=req_id,
                    )
                ).model_dump(),
            )
        except TaskNotFoundError as exc:
            return JSONResponse(
                status_code=404,
                content=ErrorEnvelope(
                    error=ErrorDetail(
                        code="task_not_found",
                        message=str(exc),
                        request_id=req_id,
                    )
                ).model_dump(),
            )
        except ValueError as exc:
            return JSONResponse(
                status_code=409,
                content=ErrorEnvelope(
                    error=ErrorDetail(
                        code="task_not_completed",
                        message=str(exc),
                        request_id=req_id,
                    )
                ).model_dump(),
            )
        return _serialize_memory_record(saved)

    @app.post("/v1/tools/authorize", response_model=None)
    async def authorize_tool_call_endpoint(
        request: Request,
        payload: ToolAuthorizeRequest,
    ) -> ToolAuthorizeResponse | JSONResponse:
        registry: ToolRegistry = request.app.state.tool_registry
        gate: SecurityGate = request.app.state.security_gate
        request_id: str | None = getattr(request.state, "request_id", None)
        try:
            validated = registry.validate_call(
                payload.tool_name,
                payload.arguments,
                task_id=payload.task_id,
                step_id=payload.step_id,
                record_audit=True,
            )
            decision = gate.authorize_call(
                validated,
                task_id=payload.task_id,
                step_id=payload.step_id,
                approval_token=payload.approval_token,
            )
        except UnregisteredToolError as exc:
            return JSONResponse(
                status_code=404,
                content=ErrorEnvelope(
                    error=ErrorDetail(
                        code=exc.code,
                        message=exc.message,
                        request_id=request_id,
                    )
                ).model_dump(),
            )
        except ToolValidationError as exc:
            return JSONResponse(
                status_code=422,
                content=ErrorEnvelope(
                    error=ErrorDetail(
                        code=exc.code,
                        message=exc.message,
                        request_id=request_id,
                    )
                ).model_dump(),
            )
        except SecurityGateError as exc:
            return JSONResponse(
                status_code=403,
                content=ErrorEnvelope(
                    error=ErrorDetail(
                        code=exc.code,
                        message=exc.message,
                        request_id=request_id,
                    )
                ).model_dump(),
            )

        return ToolAuthorizeResponse(
            authorized=True,
            tool_name=decision.tool_name,
            risk_tier=int(decision.risk_tier),
            authorized_paths=[str(p) for p in decision.authorized_paths],
            authorized_urls=list(decision.authorized_urls),
            approval_token_id=(
                decision.approval_token.token_id if decision.approval_token else None
            ),
        )

    @app.post("/v1/system/shutdown", response_model=ShutdownResponse)
    async def shutdown_endpoint(
        request: Request,
        payload: ShutdownRequest | None = Body(default=None),
    ) -> ShutdownResponse:
        reason = payload.reason if payload is not None else "api_request"
        request.app.state.shutting_down = True
        request.app.state.shutdown_reason = reason
        await event_hub.broadcast("system.shutdown", {"reason": reason})

        trigger: Callable[[str], None] = request.app.state.trigger_shutdown
        loop = asyncio.get_running_loop()
        loop.call_later(0.02, trigger, reason)

        return ShutdownResponse(accepted=True, status="shutting_down", reason=reason)

    @app.post("/v1/routing/classify", response_model=RouteClassifyResponse)
    async def routing_classify_endpoint(
        payload: RouteClassifyRequest,
    ) -> RouteClassifyResponse:
        if resolved_intent_router is not None:
            classified = resolved_intent_router.classify(
                payload.text,
                recent_turns=payload.recent_turns,
                security_gate=resolved_security_gate,
            )
            return RouteClassifyResponse(
                intent=classified.intent,
                confidence=classified.confidence,
                is_desktop_action=classified.is_desktop_action,
                should_use_rag=classified.should_use_rag,
                tool_name=classified.tool_name,
                tool_args=classified.tool_args,
                step_title=classified.step_title,
                action_goal=classified.action_goal,
                root_hint=classified.root_hint,
                file_type=classified.file_type,
                is_followup=classified.is_followup,
                safety_blocked=classified.safety_blocked,
                blocked_reason=classified.blocked_reason,
                latency_ms=classified.latency_ms,
                bundle_version=classified.bundle_version,
                probabilities=classified.probabilities,
            )
        t0 = time.perf_counter()
        ctx = payload.recent_turns[-1] if payload.recent_turns else ""
        base_intent, base_desktop = classify_heuristic_baseline(payload.text, ctx)
        slot_cand = extract_tool_slots(
            utterance=payload.text,
            intent=base_intent,
            recent_turns=payload.recent_turns,
            security_gate=resolved_security_gate,
        )
        return RouteClassifyResponse(
            intent=base_intent,
            confidence=0.85 if base_desktop else 0.70,
            is_desktop_action=base_desktop and slot_cand.blocked_reason is None,
            should_use_rag=False,
            tool_name=slot_cand.tool_name,
            tool_args=slot_cand.tool_args,
            step_title=slot_cand.step_title,
            action_goal=slot_cand.action_goal,
            safety_blocked=slot_cand.blocked_reason is not None,
            blocked_reason=slot_cand.blocked_reason,
            latency_ms=round((time.perf_counter() - t0) * 1000.0, 4),
            bundle_version="heuristic",
        )

    @app.get("/v1/dl/bench", response_model=DLBenchResponse)
    async def dl_bench_endpoint(fast: bool = True) -> DLBenchResponse:
        report = await asyncio.to_thread(run_deep_learning_bench, config, fast=fast)
        return DLBenchResponse(
            generated_at_iso=report.generated_at_iso,
            fast_mode=report.fast_mode,
            total_eval_seconds=report.total_eval_seconds,
            all_gates_passed=report.all_gates_passed,
            failed_gates=report.failed_gates,
            behaviour=report.behaviour.model_dump(),
            rag=report.rag.model_dump() if report.rag is not None else None,
            intent_router=(
                report.intent_router.model_dump()
                if report.intent_router is not None
                else None
            ),
        )

    @app.post("/v1/dl/continual/run", response_model=DLContinualRunResponse)
    async def dl_continual_run_endpoint(
        request: Request,
        payload: DLContinualRunRequest | None = Body(default=None),
    ) -> DLContinualRunResponse:
        nonlocal resolved_intent_router
        req = payload or DLContinualRunRequest()
        result = await asyncio.to_thread(
            continual_coordinator.run_cycle,
            fine_tune_router=req.fine_tune_router,
            epochs=req.epochs,
        )
        if result.router_promoted:
            reloaded = NeuralRouterService.from_config(config)
            if reloaded is not None:
                resolved_intent_router = reloaded
                request.app.state.intent_router = reloaded
                agent_planner.neural_router = reloaded
                rag_query_router._neural_router = reloaded
        return DLContinualRunResponse(**result.model_dump())

    @app.get("/v1/dl/continual/history", response_model=DLContinualHistoryResponse)
    async def dl_continual_history_endpoint(
        limit: int = 12,
    ) -> DLContinualHistoryResponse:
        summary = await asyncio.to_thread(
            continual_coordinator.get_history,
            limit=limit,
        )
        return DLContinualHistoryResponse(**summary.model_dump())

    @app.websocket("/v1/events")
    async def events_websocket(websocket: WebSocket) -> None:
        await event_hub.connect(websocket)
        try:
            await event_hub.send_personal(
                websocket,
                "system.connected",
                {"pid": os.getpid(), "version": ECHO_CORE_VERSION},
            )
            while True:
                incoming = await websocket.receive_text()
                if incoming.strip().lower() == "ping":
                    await event_hub.send_personal(websocket, "pong", {"pid": os.getpid()})
        except WebSocketDisconnect:
            pass
        finally:
            await event_hub.disconnect(websocket)

    return app
