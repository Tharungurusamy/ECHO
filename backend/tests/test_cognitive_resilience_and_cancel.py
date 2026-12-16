"""Fault-injection tests for `echo_core.cognitive` retries, timeouts, and cancellation (`G3`)."""

from __future__ import annotations

import asyncio
import json
import time
from collections.abc import AsyncIterator, Sequence
from pathlib import Path

import httpx

from echo_core.cognitive import (
    ChatMessage,
    ChatRole,
    LLMProviderError,
    LLMRequestConfig,
    LLMStreamChunk,
    ModelTier,
    ModelTierRouter,
    ProviderHealthReport,
    ProviderKind,
    RetryPolicy,
)
from echo_core.config import EchoCoreConfig
from echo_core.server.app import create_app


def _parse_sse_events(body_text: str) -> list[tuple[str, dict]]:
    events: list[tuple[str, dict]] = []
    blocks = [b for b in body_text.strip().split("\n\n") if b.strip()]
    for block in blocks:
        event_name = "message"
        data_lines: list[str] = []
        for line in block.splitlines():
            if line.startswith("event:"):
                event_name = line[6:].strip()
            elif line.startswith("data:"):
                data_lines.append(line[5:].strip())
        if data_lines:
            events.append((event_name, json.loads("\n".join(data_lines))))
    return events


def test_pre_first_token_retries_and_telemetry_persistence(tmp_path: Path) -> None:
    async def _run() -> None:
        attempt_counter = 0

        def handler(request: httpx.Request) -> httpx.Response:
            nonlocal attempt_counter
            attempt_counter += 1
            if attempt_counter == 1:
                return httpx.Response(
                    status_code=429,
                    headers={"retry-after": "0.02"},
                    json={"error": "rate_limited"},
                )
            if attempt_counter == 2:
                return httpx.Response(
                    status_code=503,
                    text="upstream overloaded",
                )
            sse_payload = (
                'data: {"model":"gpt-4o-mini","choices":[{"delta":{"content":"Recovered "},'
                '"finish_reason":null}]}\n\n'
                'data: {"model":"gpt-4o-mini","choices":[{"delta":{"content":"cleanly!"},'
                '"finish_reason":"stop"}],"usage":{"prompt_tokens":12,"completion_tokens":4}}\n\n'
                "data: [DONE]\n\n"
            )
            return httpx.Response(
                status_code=200,
                headers={"content-type": "text/event-stream"},
                content=sse_payload.encode("utf-8"),
            )

        config = EchoCoreConfig(data_dir=tmp_path)
        router = ModelTierRouter(transport=httpx.MockTransport(handler))
        secret_key = "sk-proj-TestSecretKeyRetryNeverLogged1234"
        router.configure(provider=ProviderKind.OPENAI, api_key=secret_key)
        app = create_app(config, cognitive_router=router)

        prompt_text = "Confidential prompt should never appear in telemetry logs."
        async with app.router.lifespan_context(app):
            async with httpx.AsyncClient(
                transport=httpx.ASGITransport(app=app),
                base_url="http://echo.local",
            ) as client:
                response = await client.post(
                    "/v1/cognitive/chat",
                    json={
                        "request_id": "req-retry-ok",
                        "messages": [{"role": "user", "content": prompt_text}],
                        "max_retries": 2,
                    },
                )
                assert response.status_code == 200
                events = _parse_sse_events(response.text)

        assert attempt_counter == 3
        names = [name for name, _ in events]
        assert names == ["metadata", "token", "token", "done"]
        tokens = "".join(data["delta"] for name, data in events if name == "token")
        assert tokens == "Recovered cleanly!"

        done_data = events[-1][1]
        assert done_data["retry_count"] == 2
        assert done_data["emitted_chunks"] == 2
        assert done_data["first_token_ms"] is not None
        assert done_data["total_ms"] >= done_data["first_token_ms"]
        assert done_data["usage"] == {"prompt_tokens": 12, "completion_tokens": 4}

        telemetry_rows = app.state.database.list_recent_telemetry(limit=5)
        assert len(telemetry_rows) >= 1
        latest = telemetry_rows[0]
        assert latest["category"] == "cognitive_turn"
        assert latest["outcome"] == "completed"
        assert latest["payload"]["retry_count"] == 2
        assert latest["payload"]["emitted_chunks"] == 2

        for file_path in tmp_path.rglob("*"):
            if file_path.is_file():
                raw = file_path.read_text(encoding="utf-8", errors="ignore")
                assert secret_key not in raw
                assert prompt_text not in raw

    asyncio.run(_run())


def test_non_retryable_401_and_no_mid_stream_retry(tmp_path: Path) -> None:
    async def _run() -> None:
        calls_401 = 0

        def auth_fail_handler(_: httpx.Request) -> httpx.Response:
            nonlocal calls_401
            calls_401 += 1
            return httpx.Response(status_code=401, text="Bad key sk-proj-badsecret123456")

        config = EchoCoreConfig(data_dir=tmp_path)
        router = ModelTierRouter(transport=httpx.MockTransport(auth_fail_handler))
        router.configure(provider=ProviderKind.OPENAI, api_key="sk-proj-fake1234567890abcd")
        app = create_app(config, cognitive_router=router)

        async with app.router.lifespan_context(app):
            async with httpx.AsyncClient(
                transport=httpx.ASGITransport(app=app),
                base_url="http://echo.local",
            ) as client:
                resp = await client.post(
                    "/v1/cognitive/chat",
                    json={
                        "request_id": "req-auth-fail",
                        "messages": [{"role": "user", "content": "hello"}],
                        "max_retries": 3,
                    },
                )
                assert resp.status_code == 200
                events = _parse_sse_events(resp.text)

        assert calls_401 == 1
        assert [name for name, _ in events] == ["metadata", "error"]
        err = events[1][1]
        assert err["code"] == "authentication_failed"
        assert err["status_code"] == 401
        assert err["retryable"] is False
        assert "API key" in err["user_message"]
        assert "sk-proj-badsecret123456" not in err["message"]

        # Mid-stream failure AFTER token 0 must NOT retry and duplicate tokens
        stream_attempts = 0

        class MidStreamDropProvider:
            @property
            def provider_kind(self) -> ProviderKind:
                return ProviderKind.OPENAI

            @property
            def base_url(self) -> str:
                return "https://mock.local/v1"

            @property
            def has_api_key(self) -> bool:
                return True

            async def stream_chat(
                self,
                messages: Sequence[ChatMessage],
                *,
                model: str,
                config: LLMRequestConfig | None = None,
            ) -> AsyncIterator[LLMStreamChunk]:
                nonlocal stream_attempts
                stream_attempts += 1
                yield LLMStreamChunk(
                    delta_text="Partial ",
                    finish_reason=None,
                    model=model,
                    provider=ProviderKind.OPENAI,
                )
                raise LLMProviderError(
                    "upstream_unavailable",
                    "Upstream dropped mid-stream",
                    status_code=503,
                    retryable=True,
                )

            async def generate_structured(self, messages, response_model, *, model, config=None):
                raise AssertionError("not used")

            async def health(self, *, active_models=None, verify_network=False):
                return ProviderHealthReport(
                    provider=ProviderKind.OPENAI,
                    configured=True,
                    requires_api_key=True,
                    has_api_key=True,
                    base_url=self.base_url,
                    active_models=active_models or {},
                    status="ready",
                )

        mid_router = ModelTierRouter(providers={ProviderKind.OPENAI: MidStreamDropProvider()})
        chunks_seen: list[str] = []
        mid_err: LLMProviderError | None = None
        try:
            async for chunk in mid_router.stream_chat_resilient(
                [ChatMessage(role=ChatRole.USER, content="hi")],
                config=LLMRequestConfig(
                    tier=ModelTier.FAST,
                    retry_policy=RetryPolicy(max_retries=3, initial_delay_seconds=0.01),
                ),
            ):
                chunks_seen.append(chunk.delta_text)
        except LLMProviderError as exc:
            mid_err = exc

        assert stream_attempts == 1
        assert chunks_seen == ["Partial "]
        assert mid_err is not None
        assert mid_err.code == "upstream_unavailable"

    asyncio.run(_run())


def test_request_timeout_and_cooperative_cancellation_under_200ms(tmp_path: Path) -> None:
    async def _run() -> None:
        upstream_closed = asyncio.Event()
        upstream_started = asyncio.Event()

        class StallingProvider:
            @property
            def provider_kind(self) -> ProviderKind:
                return ProviderKind.OPENAI

            @property
            def base_url(self) -> str:
                return "https://mock.local/v1"

            @property
            def has_api_key(self) -> bool:
                return True

            async def stream_chat(
                self,
                messages: Sequence[ChatMessage],
                *,
                model: str,
                config: LLMRequestConfig | None = None,
            ) -> AsyncIterator[LLMStreamChunk]:
                upstream_started.set()
                try:
                    yield LLMStreamChunk(
                        delta_text="Start ",
                        finish_reason=None,
                        model=model,
                        provider=ProviderKind.OPENAI,
                    )
                    await asyncio.sleep(10.0)
                finally:
                    upstream_closed.set()

            async def generate_structured(self, messages, response_model, *, model, config=None):
                raise AssertionError("not used")

            async def health(self, *, active_models=None, verify_network=False):
                return ProviderHealthReport(
                    provider=ProviderKind.OPENAI,
                    configured=True,
                    requires_api_key=True,
                    has_api_key=True,
                    base_url=self.base_url,
                    active_models=active_models or {},
                    status="ready",
                )

        # 1. Verify cooperative cancel endpoint aborts blocked upstream in < 200 ms
        config = EchoCoreConfig(data_dir=tmp_path)
        router = ModelTierRouter(providers={ProviderKind.OPENAI: StallingProvider()})
        app = create_app(config, cognitive_router=router)

        async with app.router.lifespan_context(app):
            async with httpx.AsyncClient(
                transport=httpx.ASGITransport(app=app),
                base_url="http://echo.local",
            ) as client:
                stream_task = asyncio.create_task(
                    client.post(
                        "/v1/cognitive/chat",
                        json={
                            "request_id": "req-cancel-fast",
                            "messages": [{"role": "user", "content": "Tell me a long story"}],
                            "timeout_seconds": 10.0,
                        },
                    )
                )
                await asyncio.wait_for(upstream_started.wait(), timeout=2.0)
                await asyncio.sleep(0.02)

                cancel_started = time.monotonic()
                cancel_resp = await client.post("/v1/cognitive/chat/req-cancel-fast/cancel")
                assert cancel_resp.status_code == 200
                assert cancel_resp.json() == {
                    "accepted": True,
                    "request_id": "req-cancel-fast",
                    "status": "cancelled",
                }

                stream_resp = await asyncio.wait_for(stream_task, timeout=1.0)
                elapsed_ms = (time.monotonic() - cancel_started) * 1000.0
                await asyncio.wait_for(upstream_closed.wait(), timeout=0.5)

                assert elapsed_ms < 200.0, f"Cancel took {elapsed_ms:.2f} ms"
                events = _parse_sse_events(stream_resp.text)
                assert events[0][0] == "metadata"
                assert any(name == "token" and data["delta"] == "Start " for name, data in events)
                assert events[-1][0] == "error"
                assert events[-1][1]["code"] == "request_cancelled"
                assert app.state.cognitive_requests.active_count == 0

                # Missing request cancel returns clean accepted=False not_found
                missing_cancel = await client.post("/v1/cognitive/chat/nonexistent-id/cancel")
                assert missing_cancel.status_code == 200
                assert missing_cancel.json()["accepted"] is False
                assert missing_cancel.json()["status"] == "not_found"

            # 2. Verify request timeout guard aborts cleanly without retry loops
            upstream_closed.clear()
            upstream_started.clear()
            async with httpx.AsyncClient(
                transport=httpx.ASGITransport(app=app),
                base_url="http://echo.local",
            ) as client:
                timeout_resp = await client.post(
                    "/v1/cognitive/chat",
                    json={
                        "request_id": "req-timeout-fast",
                        "messages": [{"role": "user", "content": "Stall please"}],
                        "timeout_seconds": 0.12,
                        "max_retries": 2,
                    },
                )
                await asyncio.wait_for(upstream_closed.wait(), timeout=0.5)
                timeout_events = _parse_sse_events(timeout_resp.text)
                assert timeout_events[-1][0] == "error"
                assert timeout_events[-1][1]["code"] == "provider_timeout"
                assert timeout_events[-1][1]["status_code"] == 504
                assert app.state.cognitive_requests.active_count == 0

    asyncio.run(_run())
