"""Tests for Ollama teacher distillation, telemetry replay merge & `v0.2.0` bundle promotion."""

from __future__ import annotations

import asyncio
import json
from collections.abc import AsyncIterator, Sequence
from pathlib import Path

from fastapi.testclient import TestClient

from echo_core.behaviour_nn.distill import (
    OllamaBehaviourTeacher,
    retrain_and_promote_bundle,
)
from echo_core.behaviour_nn.schema import BEHAVIOUR_CLASSES_V1, FeatureSchema
from echo_core.behaviour_nn.service import BehaviourNNService
from echo_core.cognitive.types import (
    ChatMessage,
    LLMRequestConfig,
    LLMStreamChunk,
    ProviderHealthReport,
    ProviderKind,
)
from echo_core.config import EchoCoreConfig
from echo_core.server import create_app


class _MockOllamaTeacherProvider:
    """Simulates local Ollama teacher, deliberately emitting one unsafe label to test filtering."""

    def __init__(self) -> None:
        self.calls = 0

    @property
    def provider_kind(self) -> ProviderKind:
        return ProviderKind.OLLAMA_LOCAL

    @property
    def base_url(self) -> str:
        return "http://127.0.0.1:11434/v1"

    @property
    def has_api_key(self) -> bool:
        return False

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
            has_api_key=False,
            base_url=self.base_url,
            active_models=active_models,
            status="ready",
            detail="mock_ollama",
        )

    async def generate_structured(
        self,
        messages: Sequence[ChatMessage],
        response_model,
        *,
        model: str,
        config: LLMRequestConfig | None = None,
    ):
        self.calls += 1
        user_text = messages[-1].content
        payload = json.loads(user_text.split(":\n", 1)[1])
        feasible = list(payload["feasible_actions"])

        # Deliberately test Stage 1-2 feasibility filter on the first scenario!
        if self.calls == 1 and "wander" not in feasible:
            chosen = "wander"
        elif payload["activity_state"] == "away":
            chosen = "sleep" if "sleep" in feasible else feasible[0]
        elif payload["context_category"] == "development" and "work_focus" in feasible:
            chosen = "work_focus"
        else:
            chosen = feasible[0]

        return response_model.model_validate_json(
            json.dumps(
                {
                    "behaviour_id": chosen,
                    "confidence": 0.91,
                    "rationale": f"Teacher selected {chosen}",
                }
            )
        )

    async def stream_chat(
        self,
        messages: Sequence[ChatMessage],
        *,
        model: str,
        config: LLMRequestConfig | None = None,
    ) -> AsyncIterator[LLMStreamChunk]:
        yield LLMStreamChunk(
            delta_text="ok",
            finish_reason="stop",
            model=model,
            provider=self.provider_kind,
        )


def test_ollama_teacher_distillation_promotes_v0_2_0_and_blocks_unsafe_labels(
    tmp_path: Path,
) -> None:
    telemetry_path = tmp_path / "telemetry.jsonl"
    telemetry_records = [
        {
            "timestamp": "2026-12-16T10:15:00Z",
            "traceID": "trace-p4-retrain",
            "chosenBehaviour": "workFocus",
            "score": 0.82,
            "contextSnapshot": {
                "contextCategoryName": "development",
                "activityStateName": "active",
                "typingInactivitySeconds": 45.0,
                "awayDurationSeconds": 0.0,
                "isFullscreen": False,
                "isQuietModeEnabled": False,
                "isAutonomousMovementEnabled": True,
                "allowsWanderingByPolicy": True,
                "allowsAmbientCuesByPolicy": True,
                "internalState": {
                    "energy": 0.85,
                    "engagement": 0.72,
                    "curiosity": 0.45,
                },
            },
        }
    ]
    telemetry_path.write_text(
        "\n".join(json.dumps(r) for r in telemetry_records) + "\n",
        encoding="utf-8",
    )

    cfg = EchoCoreConfig(data_dir=tmp_path / "echo_retrain_data")
    mock_teacher_llm = _MockOllamaTeacherProvider()
    teacher = OllamaBehaviourTeacher(provider=mock_teacher_llm, model="qwen2.5:7b")

    report = asyncio.run(
        retrain_and_promote_bundle(
            models_root=cfg.models_dir,
            teacher=teacher,
            telemetry_paths=[telemetry_path],
            target_version="v0.2.0",
            seed=42,
            num_teacher_scenarios=14,
            overwrite=True,
        )
    )

    assert report.promoted is True
    assert report.rejection_reasons == []
    assert report.bundle_dir is not None
    assert report.param_count < 15_000
    assert report.distillation.accepted_teacher_samples >= 10
    assert report.distillation.accepted_replay_samples >= 1
    assert report.val_metrics.top1_accuracy >= 0.90
    assert (
        report.golden_report.raw_premask_safety_violation_count
        <= report.baseline_safety_violations
    )

    # Service resolution from config automatically selects highest semver (`v0.2.0`),
    # while explicit `v0.1.0` lookup continues resolving the immutable shipped baseline.
    loaded_latest = BehaviourNNService.from_config(cfg)
    assert loaded_latest is not None
    assert loaded_latest.manifest.model_version == "v0.2.0"

    loaded_v1 = BehaviourNNService.from_config(cfg, model_version="v0.1.0")
    assert loaded_v1 is not None
    assert loaded_v1.manifest.model_version == "v0.1.0"

    # Server `/v1/behaviour/score` + `/v1/health` expose promoted `v0.2.0` seamlessly.
    schema = FeatureSchema.load_default()
    app = create_app(cfg)
    with TestClient(app) as client:
        health = client.get("/v1/health").json()
        nn_sub = next(s for s in health["subsystems"] if s["name"] == "behaviour_nn")
        assert "version=v0.2.0" in nn_sub["detail"]

        scored = client.post(
            "/v1/behaviour/score",
            json={
                "schema_version": 1,
                "schema_hash": schema.schema_hash,
                "features": [0.5] * schema.num_features,
            },
        )
        assert scored.status_code == 200
        body = scored.json()
        assert body["model_version"] == "v0.2.0"
        assert body["top_behaviour"] in BEHAVIOUR_CLASSES_V1
