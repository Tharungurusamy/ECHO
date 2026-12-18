"""Stage V2.2A tests: Custom OpenAI-compatible engine, provider failover & idle timeout."""

from __future__ import annotations

import asyncio
import json
from pathlib import Path

import httpx

from echo_core.cognitive.resilience import ResilientStreamMetrics, run_resilient_chat_stream
from echo_core.cognitive.router import ModelTierRouter
from echo_core.cognitive.types import (
    ChatMessage,
    ChatRole,
    LLMStreamChunk,
    ProviderKind,
    RetryPolicy,
)
from echo_core.config import EchoCoreConfig
from echo_core.memory import MemoryRepository, ShortTermMemory
from echo_core.server.app import create_app
from echo_core.storage.sqlite import SQLiteDatabase


def _parse_sse(raw: str) -> list[tuple[str, dict[str, object]]]:
    events: list[tuple[str, dict[str, object]]] = []
    cur_event: str | None = None
    for block in raw.strip().split("\n\n"):
        if not block.strip():
            continue
        data_lines: list[str] = []
        for line in block.splitlines():
            if line.startswith("event: "):
                cur_event = line[7:].strip()
            elif line.startswith("data: "):
                data_lines.append(line[6:])
        if cur_event and data_lines:
            events.append((cur_event, json.loads("\n".join(data_lines))))
        cur_event = None
    return events


def test_v2_2a_custom_provider_and_seamless_failover(tmp_path: Path) -> None:
    calls: list[str] = []

    def handler(request: httpx.Request) -> httpx.Response:
        calls.append(str(request.url))
        if "11434" in str(request.url):
            return httpx.Response(status_code=503, text="ollama sleeping")
        sse_payload = (
            'data: {"model":"mlx-qwen","choices":[{"delta":{"content":"Fallback OK"},'
            '"finish_reason":"stop"}]}\n\n'
            "data: [DONE]\n\n"
        )
        return httpx.Response(
            status_code=200,
            headers={"content-type": "text/event-stream"},
            content=sse_payload.encode("utf-8"),
        )

    cfg = EchoCoreConfig(data_dir=tmp_path)
    router = ModelTierRouter(transport=httpx.MockTransport(handler))
    router.configure(
        provider=ProviderKind.OLLAMA_LOCAL,
        fallback_provider=ProviderKind.CUSTOM,
        fallback_base_url="http://127.0.0.1:8080/v1",
        fallback_fast_model="mlx-qwen",
    )
    app = create_app(cfg, cognitive_router=router)

    async def _run() -> None:
        async with app.router.lifespan_context(app):
            async with httpx.AsyncClient(
                transport=httpx.ASGITransport(app=app),
                base_url="http://echo.local",
            ) as client:
                # 1. Verify /v1/cognitive/config accepts custom + fallback fields cleanly
                conf = await client.post(
                    "/v1/cognitive/config",
                    json={
                        "provider": "custom",
                        "base_url": "http://127.0.0.1:8080/v1",
                        "fast_model": "mlx-qwen",
                        "fallback_provider": "ollama_local",
                    },
                )
                assert conf.status_code == 200
                body = conf.json()
                assert body["provider"] == "custom"
                assert body["configured"] is True

                # Restore primary=ollama (503) -> fallback=custom (200) for failover test
                router.configure(
                    provider=ProviderKind.OLLAMA_LOCAL,
                    fallback_provider=ProviderKind.CUSTOM,
                    fallback_base_url="http://127.0.0.1:8080/v1",
                    fallback_fast_model="mlx-qwen",
                )
                chat = await client.post(
                    "/v1/cognitive/chat",
                    json={
                        "messages": [{"role": "user", "content": "hello"}],
                        "max_retries": 0,
                    },
                )
                assert chat.status_code == 200
                ev = _parse_sse(chat.text)
                tokens = "".join(str(d["delta"]) for n, d in ev if n == "token")
                assert tokens == "Fallback OK"
                assert ev[-1][0] == "done"

    asyncio.run(_run())
    assert any("11434" in u for u in calls)
    assert any("8080" in u for u in calls)


def test_v2_2a_idle_stall_streaming_and_sliding_short_term_window(tmp_path: Path) -> None:
    cfg = EchoCoreConfig(data_dir=tmp_path)
    db = SQLiteDatabase.from_config(cfg)
    db.run_migrations()
    stm = ShortTermMemory(MemoryRepository(db))
    for i in range(20):
        stm.record_turn(session_id="s1", role="user", content=f"Turn {i}")

    recent = stm.to_chat_messages("s1", limit=12)
    assert len(recent) == 12
    assert recent[0] == ChatMessage(role=ChatRole.USER, content="Turn 8")
    assert recent[-1] == ChatMessage(role=ChatRole.USER, content="Turn 19")

    # Verify chunk-gap idle timeout allows continuous slow-drip streams when stall_budget >= 5s
    async def _slow_stream():
        for i in range(3):
            await asyncio.sleep(0.02)
            yield LLMStreamChunk(delta_text=f"{i}", model="m", provider=ProviderKind.CUSTOM)

    async def _consume() -> str:
        metrics = ResilientStreamMetrics()
        parts: list[str] = []
        async for chunk in run_resilient_chat_stream(
            _slow_stream,
            retry_policy=RetryPolicy(max_retries=0),
            timeout_seconds=5.0,
            metrics=metrics,
        ):
            parts.append(chunk.delta_text)
        return "".join(parts)

    assert asyncio.run(_consume()) == "012"
