"""Unit & integration tests for Phase EQ3 (`backend/echo_core/eq/`) and `/v1/cognitive/chat`."""

from __future__ import annotations

import asyncio
import json
import math
from collections.abc import AsyncIterator, Sequence
from pathlib import Path
from typing import Any

import httpx

from echo_core.cognitive import (
    ChatMessage,
    CognitiveRoutingConfig,
    LLMRequestConfig,
    LLMStreamChunk,
    ModelTierRouter,
    ProviderHealthReport,
    ProviderKind,
)
from echo_core.config import EchoCoreConfig
from echo_core.eq import (
    GOEMOTIONS_CATEGORIES,
    NEUTRAL_LABEL,
    NUM_GOEMOTIONS,
    EchoEmotionService,
    resolve_default_eq_model_dir,
)
from echo_core.server.app import create_app


class _RecordingProvider:
    provider_kind = ProviderKind.CUSTOM
    base_url = "http://echo.local"
    has_api_key = False

    def __init__(self) -> None:
        self.recorded_messages: list[list[ChatMessage]] = []

    async def health(
        self,
        *,
        active_models: dict[str, str] | None = None,
        verify_network: bool = False,
    ) -> ProviderHealthReport:
        return ProviderHealthReport(
            provider=ProviderKind.CUSTOM,
            status="ready",
            configured=True,
            requires_api_key=False,
            has_api_key=False,
            base_url=self.base_url,
            active_models=dict(active_models or {}),
            reachability="reachable" if verify_network else "unchecked",
        )

    async def stream_chat(
        self,
        messages: Sequence[ChatMessage],
        *,
        model: str,
        config: LLMRequestConfig | None = None,
    ) -> AsyncIterator[LLMStreamChunk]:
        self.recorded_messages.append(list(messages))
        yield LLMStreamChunk(
            provider=ProviderKind.CUSTOM,
            model=model,
            delta_text="I hear you — let's work through this step by step.",
            done=False,
        )
        yield LLMStreamChunk(
            provider=ProviderKind.CUSTOM,
            model=model,
            delta_text="",
            done=True,
            finish_reason="stop",
        )


def _one_hot_probs(overrides: dict[str, float]) -> list[float]:
    probs = [0.02] * NUM_GOEMOTIONS
    for name, value in overrides.items():
        idx = GOEMOTIONS_CATEGORIES.index(name)
        probs[idx] = value
    return probs


def test_eq_taxonomy_and_missing_model_degrades_gracefully(
    tmp_path: Path,
    monkeypatch: Any,
) -> None:
    assert NUM_GOEMOTIONS == 28
    assert GOEMOTIONS_CATEGORIES[-1] == NEUTRAL_LABEL

    monkeypatch.setenv("ECHO_EQ_DISABLED", "1")
    config = EchoCoreConfig(data_dir=tmp_path / "echo")
    service = EchoEmotionService(config=config)

    assert service.is_loaded is False
    assert service.health_summary() == ("disabled", "no_model")

    result = service.classify("I am really overwhelmed today.")
    assert result.status == "unavailable"
    assert service.build_prompt_context_block(result) is None


def test_eq_service_prompt_block_clamping_and_neutral_filtering() -> None:
    calls: list[str] = []

    def fake_predict(text: str) -> Sequence[float]:
        calls.append(text)
        if "broken" in text.lower():
            probs = _one_hot_probs({"sadness": 0.91, "confusion": 0.84})
            probs[0] = math.nan  # guarded safely
            return probs
        return _one_hot_probs({"neutral": 0.92})

    service = EchoEmotionService(predict_fn=fake_predict)
    assert service.classify("   ").status == "skipped"

    distressed = service.classify("Everything keeps broken and I feel stuck.")
    assert distressed.status == "ready"
    assert distressed.primary_emotion == "sadness"
    assert [d.emotion for d in distressed.detected_emotions] == ["sadness", "confusion"]
    assert all(0.0 <= p.probability <= 1.0 for p in distressed.top_probabilities)

    block = service.build_prompt_context_block(distressed)
    assert block is not None
    assert block.priority == 350
    assert "sadness (0.91)" in block.content
    assert "confusion (0.84)" in block.content
    assert "without mentioning emotion detection" in block.content

    neutral_res = service.classify("Open README.md please.")
    assert neutral_res.status == "ready"
    assert service.build_prompt_context_block(neutral_res) is None
    assert len(calls) == 2


def test_eq_chat_endpoint_respects_opt_in_and_never_loads_eagerly_on_health(
    tmp_path: Path,
) -> None:
    seen_texts: list[str] = []

    def fake_predict(text: str) -> Sequence[float]:
        seen_texts.append(text)
        return _one_hot_probs({"confusion": 0.88, "curiosity": 0.72})

    provider = _RecordingProvider()
    router = ModelTierRouter(
        config=CognitiveRoutingConfig(
            provider=ProviderKind.CUSTOM,
            fast_model="qwen2.5:7b",
            reasoning_model="qwen2.5:14b",
        ),
        providers={ProviderKind.CUSTOM: provider},
    )
    eq_service = EchoEmotionService(predict_fn=fake_predict)
    app = create_app(
        EchoCoreConfig(data_dir=tmp_path / "echo"),
        cognitive_router=router,
        emotion_service=eq_service,
    )

    async def _run() -> tuple[dict[str, Any], list[list[ChatMessage]]]:
        transport = httpx.ASGITransport(app=app)
        async with (
            app.router.lifespan_context(app),
            httpx.AsyncClient(
                transport=transport,
                base_url="http://echo.local",
            ) as client,
        ):
            health_resp = await client.get("/v1/health")
            assert health_resp.status_code == 200
            health_data = health_resp.json()

            # 1) Opt-out default (include_emotion_context omitted / False)
            resp_off = await client.post(
                "/v1/cognitive/chat",
                json={
                    "messages": [{"role": "user", "content": "Why is this failing?"}],
                    "include_memory_context": False,
                    "include_rag_context": False,
                    "include_web_context": False,
                },
            )
            assert resp_off.status_code == 200
            assert "event: done" in resp_off.text, resp_off.text
            assert seen_texts == []
            assert "emotion_tone" not in resp_off.text

            # 2) Opt-in enabled (include_emotion_context=True)
            resp_on = await client.post(
                "/v1/cognitive/chat",
                json={
                    "messages": [{"role": "user", "content": "Why is this failing?"}],
                    "include_memory_context": False,
                    "include_rag_context": False,
                    "include_web_context": False,
                    "include_emotion_context": True,
                },
            )
            assert resp_on.status_code == 200
            assert "event: done" in resp_on.text, resp_on.text
            assert len(seen_texts) == 1
            return health_data, provider.recorded_messages, resp_on.text

    health_data, recorded_batches, on_sse_text = asyncio.run(_run())
    subsystems = {item["name"]: item for item in health_data["subsystems"]}
    assert "emotion_eq" in subsystems
    assert subsystems["emotion_eq"]["status"] == "ready"

    assert len(recorded_batches) == 2
    sys_off = recorded_batches[0][0].content
    sys_on = recorded_batches[1][0].content
    assert "User Emotional Tone Context (GoEmotions)" not in sys_off
    assert "User Emotional Tone Context (GoEmotions)" in sys_on
    assert "confusion (0.88)" in sys_on

    # EQ4.1: metadata SSE event carries sanitized non-PII emotion_tone summary
    meta_lines = [
        block
        for block in on_sse_text.split("\n\n")
        if block.startswith("event: metadata")
    ]
    assert len(meta_lines) == 1
    meta_data_line = next(
        line[5:].strip()
        for line in meta_lines[0].splitlines()
        if line.startswith("data:")
    )
    meta_json = json.loads(meta_data_line)
    assert meta_json["emotion_tone"]["primary_emotion"] == "confusion"
    assert [e["emotion"] for e in meta_json["emotion_tone"]["detected_emotions"]] == [
        "confusion",
        "curiosity",
    ]
    assert "Why is this failing?" not in json.dumps(meta_json["emotion_tone"])


def test_eq_local_trained_distilbert_artifact_if_present(tmp_path: Path) -> None:
    config = EchoCoreConfig(data_dir=tmp_path / "echo")
    model_dir = resolve_default_eq_model_dir(config)
    if model_dir is None:
        # Artifact not bundled in clean CI environments; health stays disabled cleanly.
        svc = EchoEmotionService(config=config)
        assert svc.health_summary() == ("disabled", "no_model")
        return

    svc = EchoEmotionService(config=config, model_dir=model_dir, device="cpu")
    assert svc.is_loaded is False
    assert svc.health_summary() == ("disabled", "available_lazy")

    res = svc.classify("Thank you so much, this saved my whole afternoon!")
    assert svc.is_loaded is True
    assert res.status == "ready"
    assert res.model_id == "distilbert-goemotions-v1"
    detected_names = {d.emotion for d in res.detected_emotions}
    assert "gratitude" in detected_names
    block = svc.build_prompt_context_block(res)
    assert block is not None
    assert "gratitude" in block.content
    assert json.loads(block.model_dump_json())["priority"] == 350
