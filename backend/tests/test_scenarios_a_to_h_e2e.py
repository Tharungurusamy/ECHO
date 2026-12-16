"""End-to-end backend Scenario A-H regression suite (`PHASE-P Milestone P1`).

Exercises all 8 scenarios from `docs/DATA_FLOW.md` inside one cohesive
`TestClient(create_app(...))` session sharing live SQLite `v1`-`v9`, BehaviourNN/Bandit,
Memory, Hybrid RAG, Rapid Learning, Controlled Agent, Voice, and Perception audit state.
"""

from __future__ import annotations

import base64
import json
import math
import time
from collections.abc import AsyncIterator, Sequence
from pathlib import Path
from typing import Any

import httpx
from fastapi.testclient import TestClient

from echo_core.behaviour_nn.schema import FeatureSchema
from echo_core.behaviour_nn.sim import DesktopSimState
from echo_core.cognitive.router import ModelTierRouter
from echo_core.cognitive.types import (
    ChatMessage,
    LLMRequestConfig,
    LLMStreamChunk,
    ProviderHealthReport,
    ProviderKind,
)
from echo_core.config import EchoCoreConfig
from echo_core.security import SecurityPolicyConfig
from echo_core.server import create_app
from echo_core.voice import (
    HTTPNeuralTTSProvider,
    HTTPWhisperSTTProvider,
    TTSService,
    VoiceService,
    encode_mono_wav,
)


def _parse_sse_events(body: str) -> list[tuple[str, dict[str, Any]]]:
    events: list[tuple[str, dict[str, Any]]] = []
    current_event = "message"
    data_lines: list[str] = []
    for raw_line in body.splitlines():
        line = raw_line.rstrip("\r")
        if line == "":
            if data_lines:
                payload = json.loads("\n".join(data_lines))
                events.append((current_event, payload))
                current_event = "message"
                data_lines = []
            continue
        if line.startswith("event:"):
            current_event = line.split(":", 1)[1].strip()
        elif line.startswith("data:"):
            data_lines.append(line.split(":", 1)[1].strip())
    if data_lines:
        events.append((current_event, json.loads("\n".join(data_lines))))
    return events


class _DeterministicScenarioLLM:
    """Mock LLM provider handling extraction JSON, planning JSON, and grounded chat SSE."""

    def __init__(self) -> None:
        self.calls: list[list[str]] = []

    @property
    def provider_kind(self) -> ProviderKind:
        return ProviderKind.OPENAI

    @property
    def base_url(self) -> str:
        return "https://mock.echo.p1/v1"

    @property
    def has_api_key(self) -> bool:
        return True

    async def health(
        self,
        *,
        active_models: dict[str, str],
        verify_network: bool = False,
    ) -> ProviderHealthReport:
        return ProviderHealthReport(
            provider=self.provider_kind,
            configured=True,
            requires_api_key=False,
            has_api_key=True,
            base_url=self.base_url,
            active_models=active_models,
            status="ready",
            detail="deterministic mock",
        )

    async def generate_structured(
        self,
        messages: Sequence[ChatMessage],
        response_model: type[Any],
        *,
        model: str,
        config: LLMRequestConfig | None = None,
    ) -> Any:
        chunks: list[str] = []
        async for chunk in self.stream_chat(messages, model=model, config=config):
            if chunk.delta_text:
                chunks.append(chunk.delta_text)
        return response_model.model_validate_json("".join(chunks))

    async def stream_chat(
        self,
        messages: Sequence[ChatMessage],
        *,
        model: str,
        config: LLMRequestConfig | None = None,
    ) -> AsyncIterator[LLMStreamChunk]:
        contents = [m.content for m in messages]
        self.calls.append(contents)
        combined = "\n".join(contents)

        # Scenario C structured memory extraction prompt check
        if "existing semantic facts:" in combined.lower():
            if "April 2" in combined:
                payload = {
                    "episodic": [],
                    "semantic": [
                        {
                            "subject": "user",
                            "fact": "User thesis deadline is now April 2",
                            "category": "schedule",
                            "importance": 0.95,
                            "confidence": 1.0,
                        }
                    ],
                }
            else:
                payload = {
                    "episodic": [
                        {
                            "summary": "User shared initial thesis deadline",
                            "context_tags": ["thesis"],
                            "importance": 0.7,
                            "confidence": 0.9,
                        }
                    ],
                    "semantic": [
                        {
                            "subject": "user",
                            "fact": "User thesis deadline is March 15",
                            "category": "schedule",
                            "importance": 0.95,
                            "confidence": 1.0,
                        }
                    ],
                }
            yield LLMStreamChunk(
                delta_text=json.dumps(payload),
                finish_reason="stop",
                model=model,
                provider=self.provider_kind,
            )
            return

        # Scenario B / D / H conversational stream
        reply_text = (
            "Your notes [1] highlight the caching bug race condition in UDSClient."
            if "caching bug" in combined.lower()
            else "Got it — keeping responses concise and grounded."
        )
        yield LLMStreamChunk(
            delta_text=reply_text,
            finish_reason="stop",
            model=model,
            provider=self.provider_kind,
        )


def test_scenarios_a_through_h_end_to_end_cohesiveness(tmp_path: Path) -> None:
    schema = FeatureSchema.load_default()
    workspace = tmp_path / "workspace"
    notes_dir = workspace / "notes"
    archive_dir = workspace / "sorted"
    notes_dir.mkdir(parents=True)

    caching_note = notes_dir / "caching_bug_report.md"
    caching_note.write_text(
        "# Caching Bug Analysis\n\n"
        "Last week we fixed the caching bug where stale UDS frames lingered across reconnects.\n",
        encoding="utf-8",
    )
    draft_pdf_txt = notes_dir / "arch_notes.txt"
    draft_pdf_txt.write_text("Architecture draft spec v1.", encoding="utf-8")

    # Deterministic STT/TTS transports (zero real hardware or network calls)
    sample_wav = encode_mono_wav([0.15, -0.15, 0.25, -0.25], sample_rate=16_000)

    def stt_handler(_request: httpx.Request) -> httpx.Response:
        return httpx.Response(
            200, json={"text": "What did my notes say about the caching bug?", "confidence": 0.95}
        )

    def tts_handler(_request: httpx.Request) -> httpx.Response:
        return httpx.Response(200, content=sample_wav)

    llm_mock = _DeterministicScenarioLLM()
    router = ModelTierRouter()
    router.register_provider(llm_mock)

    app = create_app(
        EchoCoreConfig(data_dir=tmp_path / "echo_p1_e2e"),
        cognitive_router=router,
        voice_service=VoiceService(
            provider=HTTPWhisperSTTProvider(
                endpoint_url="https://mock.stt.local/v1/audio/transcriptions",
                transport=httpx.MockTransport(stt_handler),
            )
        ),
        tts_service=TTSService(
            provider=HTTPNeuralTTSProvider(
                endpoint_url="https://mock.tts.local/v1/audio/speech",
                transport=httpx.MockTransport(tts_handler),
            )
        ),
        security_policy=SecurityPolicyConfig(
            allowed_roots=(workspace,),
            allowed_domains=("docs.python.org",),
        ),
        app_launcher=lambda _app, _target: True,
        url_launcher=lambda _url: True,
    )

    with TestClient(app) as client:
        # ── Scenario A: Idle Behaviour NN + Shadow Comparison with ZERO LLM calls ──
        idle_features = DesktopSimState(
            context_category="development",
            activity_state="active",
            is_typing_suppressed=True,
            typing_recency_norm=0.9,
        ).encode_features()
        sc_a = client.post(
            "/v1/behaviour/score",
            json={
                "schema_version": schema.schema_version,
                "schema_hash": schema.schema_hash,
                "features": idle_features,
                "policy_mode": "mlp",
                "shadow_mode": True,
            },
        )
        assert sc_a.status_code == 200
        a_json = sc_a.json()
        assert a_json["policy_used"] == "mlp"
        assert a_json["shadow_top_behaviour"] in schema.behaviour_classes
        assert len(llm_mock.calls) == 0  # Zero LLM calls during autonomous idle tick

        # ── Scenario B: Interactive Chat SSE + Short-Term Memory Persistence ──
        sc_b = client.post(
            "/v1/cognitive/chat",
            json={
                "messages": [
                    {"role": "user", "content": "Hello ECHO, help me stay focused today."}
                ],
                "session_id": "p1-session",
                "rag_routing_mode": "off",
            },
        )
        assert sc_b.status_code == 200
        events_b = _parse_sse_events(sc_b.text)
        assert any(kind == "token" for kind, _ in events_b)
        assert events_b[-1][0] == "done"

        # ── Scenario C: Remember Fact & Conflict Supersession ──
        sc_c1 = client.post(
            "/v1/memory/extract",
            json={
                "messages": [
                    {
                        "role": "user",
                        "content": "Remember my thesis deadline is March 15.",
                    }
                ],
                "session_id": "p1-session",
            },
        )
        assert sc_c1.status_code == 200
        assert len(sc_c1.json()["created_semantic_ids"]) == 1

        sc_c2 = client.post(
            "/v1/memory/extract",
            json={
                "messages": [
                    {
                        "role": "user",
                        "content": "Actually my thesis deadline moved to April 2.",
                    }
                ],
                "session_id": "p1-session",
            },
        )
        assert sc_c2.status_code == 200
        assert len(sc_c2.json()["superseded_semantic_pairs"]) == 1
        sem_search = client.get(
            "/v1/memory", params={"memory_type": "semantic", "limit": 10}
        )
        assert sem_search.status_code == 200
        items_c = sem_search.json()["items"]
        assert any("April 2" in item.get("fact", "") for item in items_c)

        # ── Scenario D: Hybrid RAG Ingestion + Grounded Citation Recall ──
        ingest = client.post(
            "/v1/rag/ingest",
            json={"path": str(caching_note), "collection": "debug_notes"},
        )
        assert ingest.status_code == 200
        assert ingest.json()["ingested_count"] == 1

        sc_d = client.post(
            "/v1/cognitive/chat",
            json={
                "messages": [
                    {
                        "role": "user",
                        "content": "What did my notes say about the caching bug?",
                    }
                ],
                "session_id": "p1-session",
                "rag_routing_mode": "always",
                "rag_collections": ["debug_notes"],
            },
        )
        assert sc_d.status_code == 200
        events_d = _parse_sse_events(sc_d.text)
        meta_d = next(payload for kind, payload in events_d if kind == "metadata")
        assert len(meta_d["citations"]) >= 1
        assert meta_d["citations"][0]["file_uri"].startswith("file://")

        # ── Scenario E: Rapid Learning Feedback + Rollback Undo ──
        sc_e = client.post(
            "/v1/learning/apply",
            json={
                "text": "Stop following my cursor while coding",
                "source": "chat_turn",
                "context": {"app_category": "coding"},
            },
        )
        assert sc_e.status_code == 200
        event_id = sc_e.json()["events"][0]["id"]
        assert len(client.get("/v1/learning/deltas").json()["items"]) == 1

        rollback_e = client.post(f"/v1/learning/events/{event_id}/rollback")
        assert rollback_e.status_code == 200
        assert client.get("/v1/learning/deltas").json()["items"] == []

        # ── Scenario F: Controlled Agent (Tier 0 + Approved Tier 2 + ProceduralMemory) ──
        dest_file = archive_dir / "arch_notes.txt"
        run_f = client.post(
            "/v1/agent/run",
            json={
                "goal": "Find architecture notes and organize into sorted/",
                "wait_for_completion": False,
                "steps": [
                    {
                        "title": "Search workspace txt",
                        "tool_name": "fs.search",
                        "tool_args": {"root": str(notes_dir), "pattern": "arch_*.txt"},
                    },
                    {
                        "title": "Organize note into sorted/",
                        "tool_name": "fs.organize",
                        "tool_args": {
                            "source_path": str(draft_pdf_txt),
                            "dest_path": str(dest_file),
                        },
                    },
                ],
            },
        )
        assert run_f.status_code == 200
        task_id = run_f.json()["id"]

        pending = []
        for _ in range(50):
            pending = client.get("/v1/agent/approvals").json()["requests"]
            if pending:
                break
            time.sleep(0.01)
        assert len(pending) == 1
        req_id = pending[0]["request_id"]
        assert (
            client.post(
                "/v1/agent/approve",
                json={"request_id": req_id, "approved": True},
            ).status_code
            == 200
        )

        final_task = None
        for _ in range(80):
            t_data = client.get(f"/v1/agent/tasks/{task_id}").json()
            if t_data["status"] == "completed":
                final_task = t_data
                break
            time.sleep(0.01)
        assert final_task is not None
        assert dest_file.exists() and not draft_pdf_txt.exists()

        save_proc = client.post(
            f"/v1/agent/tasks/{task_id}/save-procedure",
            json={"confirmed": True, "title": "Archive arch notes"},
        )
        assert save_proc.status_code == 200
        assert save_proc.json()["title"] == "Archive arch notes"

        # ── Scenario G: Voice STT + TTS Pipeline ──
        speech_samples = [0.2 * math.sin(idx * 0.1) for idx in range(800)]
        stt_res = client.post(
            "/v1/voice/transcribe",
            json={
                "samples": speech_samples,
                "sample_rate": 16_000,
                "language": "en",
            },
        )
        assert stt_res.status_code == 200
        assert stt_res.json()["filtered_noise"] is False
        assert "caching bug" in stt_res.json()["text"].lower()

        tts_res = client.post(
            "/v1/voice/synthesize",
            json={"text": "Caching bug note cited.", "voice": "af_bella", "speed": 1.0},
        )
        assert tts_res.status_code == 200
        assert base64.b64decode(tts_res.json()["audio_base64"]) == sample_wav

        # ── Scenario H: Multimodal Consent Barrier & Non-Content Perception Audit ──
        unconsented_img = client.post(
            "/v1/cognitive/chat",
            json={
                "messages": [{"role": "user", "content": "Look at my screen"}],
                "multimodal_consented": False,
                "images": [{"media_type": "image/jpeg", "data_base64": "AAAA"}],
            },
        )
        assert unconsented_img.status_code == 403

        audit_good = client.post(
            "/v1/perception/audit",
            json={
                "tier": "tier1",
                "app_name": "Xcode",
                "bundle_identifier": "com.apple.dt.Xcode",
                "outcome": "captured",
                "used_multimodal_image": False,
                "redaction_count": 1,
            },
        )
        assert audit_good.status_code == 200
        audit_bad = client.post(
            "/v1/perception/audit",
            json={
                "tier": "tier1",
                "app_name": "Xcode",
                "bundle_identifier": "com.apple.dt.Xcode",
                "outcome": "captured",
                "raw_screen_text": "forbidden leakage",
            },
        )
        assert audit_bad.status_code == 422
