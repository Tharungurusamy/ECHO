"""Unit & API integration tests for Phase EQ5.2 Session Mood Continuity."""

from __future__ import annotations

import asyncio
import json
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
    NUM_GOEMOTIONS,
    EchoEmotionService,
    SessionMoodTracker,
    compute_turn_valence,
)
from echo_core.server.app import create_app


class _StubProvider:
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
        del active_models
        return ProviderHealthReport(
            provider=ProviderKind.CUSTOM,
            status="ready",
            configured=True,
            requires_api_key=False,
            has_api_key=False,
            base_url=self.base_url,
            active_models={},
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
            delta_text="Got it.",
            done=False,
        )
        yield LLMStreamChunk(
            provider=ProviderKind.CUSTOM,
            model=model,
            delta_text="",
            done=True,
            finish_reason="stop",
        )


def _probs(overrides: dict[str, float]) -> list[float]:
    arr = [0.02] * NUM_GOEMOTIONS
    for name, val in overrides.items():
        arr[GOEMOTIONS_CATEGORIES.index(name)] = val
    return arr


def _extract_metadata(sse_text: str) -> dict[str, Any]:
    for block in sse_text.split("\n\n"):
        if block.startswith("event: metadata"):
            data_line = next(
                line[5:].strip()
                for line in block.splitlines()
                if line.startswith("data:")
            )
            return dict(json.loads(data_line))
    raise AssertionError("Missing metadata event")


def test_session_mood_tracker_transitions_eviction_and_clear() -> None:
    tracker = SessionMoodTracker(max_sessions=2, window_size=6, ema_alpha=0.5)
    svc = EchoEmotionService(
        predict_fn=lambda txt: _probs(
            {"sadness": 0.90}
            if "sad" in txt
            else (
                {"anger": 0.92}
                if "angry" in txt
                else ({"gratitude": 0.91} if "thanks" in txt else {"neutral": 0.95})
            )
        )
    )

    s1 = tracker.record("sess-a", svc.classify("sad day"))
    assert s1.session_trend == "initial"
    assert -1.0 <= compute_turn_valence(svc.classify("sad day")) <= 1.0

    s2 = tracker.record("sess-a", svc.classify("still very sad"))
    assert s2.session_trend == "sustained_distressed"
    assert s2.sustained_emotion == "sadness"

    s3 = tracker.record("sess-a", svc.classify("now really angry"))
    assert s3.session_trend == "escalating_tension"

    s4 = tracker.record("sess-a", svc.classify("oh thanks, that fixed it!"))
    assert s4.session_trend == "improving"

    s5 = tracker.record("sess-a", svc.classify("thanks again, awesome"))
    assert s5.session_trend == "sustained_positive"

    # Bounded LRU session eviction
    tracker.record("sess-b", svc.classify("thanks"))
    tracker.record("sess-c", svc.classify("thanks"))
    assert tracker.active_session_count == 2
    assert tracker.snapshot("sess-a") is None

    tracker.clear_session("sess-b")
    assert tracker.snapshot("sess-b") is None
    tracker.clear_session(None)
    assert tracker.active_session_count == 0


def test_multi_turn_chat_mood_continuity_and_short_term_clear(tmp_path: Path) -> None:
    def fake_predict(text: str) -> Sequence[float]:
        lower = text.lower()
        if "broken" in lower or "stuck" in lower:
            return _probs({"sadness": 0.90, "disappointment": 0.80})
        if "thanks" in lower:
            return _probs({"gratitude": 0.92})
        return _probs({"neutral": 0.95})

    provider = _StubProvider()
    router = ModelTierRouter(
        config=CognitiveRoutingConfig(
            provider=ProviderKind.CUSTOM,
            fast_model="qwen2.5:7b",
            reasoning_model="qwen2.5:14b",
        ),
        providers={ProviderKind.CUSTOM: provider},
    )
    app = create_app(
        EchoCoreConfig(data_dir=tmp_path / "echo"),
        cognitive_router=router,
        emotion_service=EchoEmotionService(predict_fn=fake_predict),
    )

    async def _run() -> tuple[dict[str, Any], dict[str, Any], dict[str, Any]]:
        transport = httpx.ASGITransport(app=app)
        async with (
            app.router.lifespan_context(app),
            httpx.AsyncClient(transport=transport, base_url="http://echo.local") as client,
        ):
            r1 = await client.post(
                "/v1/cognitive/chat",
                json={
                    "session_id": "chat-mood-1",
                    "messages": [{"role": "user", "content": "My app is broken"}],
                    "include_memory_context": False,
                    "include_rag_context": False,
                    "include_web_context": False,
                    "include_emotion_context": True,
                },
            )
            r2 = await client.post(
                "/v1/cognitive/chat",
                json={
                    "session_id": "chat-mood-1",
                    "messages": [{"role": "user", "content": "Still stuck on this"}],
                    "include_memory_context": False,
                    "include_rag_context": False,
                    "include_web_context": False,
                    "include_emotion_context": True,
                },
            )
            r3 = await client.post(
                "/v1/cognitive/chat",
                json={
                    "session_id": "chat-mood-1",
                    "messages": [{"role": "user", "content": "Oh thanks, works now!"}],
                    "include_memory_context": False,
                    "include_rag_context": False,
                    "include_web_context": False,
                    "include_emotion_context": True,
                },
            )
            assert app.state.emotion_mood_tracker.snapshot("chat-mood-1") is not None
            clr = await client.post(
                "/v1/memory/short-term/clear",
                json={"session_id": "chat-mood-1"},
            )
            assert clr.status_code == 200
            assert app.state.emotion_mood_tracker.snapshot("chat-mood-1") is None
            return (
                _extract_metadata(r1.text),
                _extract_metadata(r2.text),
                _extract_metadata(r3.text),
            )

    m1, m2, m3 = asyncio.run(_run())
    assert "session_trend" not in m1["emotion_tone"]
    assert m2["emotion_tone"]["session_trend"] == "sustained_distressed"
    assert m3["emotion_tone"]["session_trend"] == "improving"

    # Prompt injection carried sustained difficulty guidance on turn 2 and improving on turn 3.
    sys2 = provider.recorded_messages[1][0].content
    sys3 = provider.recorded_messages[2][0].content
    assert "sustained difficulty across recent turns" in sys2
    assert "mood is lifting compared to earlier turns" in sys3
