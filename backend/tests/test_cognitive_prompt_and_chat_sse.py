"""Tests for `PromptAssembler` & incremental SSE `POST /v1/cognitive/chat` (`PHASE-G G2`)."""

from __future__ import annotations

import asyncio
import json
from collections.abc import AsyncIterator, Sequence
from pathlib import Path
from typing import TypeVar

import httpx
import pytest
from pydantic import BaseModel, ValidationError

from echo_core.cognitive import (
    DEFAULT_ECHO_SYSTEM_PROMPT,
    ChatMessage,
    ChatRole,
    CognitiveRoutingConfig,
    LLMProviderError,
    LLMRequestConfig,
    LLMStreamChunk,
    ModelTier,
    ModelTierRouter,
    OpenAICompatibleProvider,
    PromptAssembler,
    PromptBudget,
    PromptContextBlock,
    ProviderHealthReport,
    ProviderKind,
    estimate_message_tokens,
    estimate_tokens,
)
from echo_core.config import EchoCoreConfig
from echo_core.server.app import create_app

TModel = TypeVar("TModel", bound=BaseModel)


def _parse_sse_block(lines: list[str]) -> tuple[str, dict[str, object]]:
    event_name = ""
    data_lines: list[str] = []
    for line in lines:
        if line.startswith("event:"):
            event_name = line[6:].strip()
        elif line.startswith("data:"):
            data_lines.append(line[5:].strip())
    assert event_name, f"Missing SSE event name in block: {lines!r}"
    assert data_lines, f"Missing SSE data in block: {lines!r}"
    return event_name, json.loads("\n".join(data_lines))


def test_prompt_budget_validation_and_deterministic_estimation() -> None:
    with pytest.raises(ValidationError):
        PromptBudget(max_context_tokens=0, reserved_output_tokens=1)
    with pytest.raises(ValidationError):
        PromptBudget(max_context_tokens=256, reserved_output_tokens=0)
    with pytest.raises(ValidationError):
        PromptBudget(max_context_tokens=256, reserved_output_tokens=256)

    msg = ChatMessage(role=ChatRole.USER, content="abcd")  # 4 chars -> 1 + 4 = 5
    assert estimate_message_tokens(msg) == 5
    msg2 = ChatMessage(role=ChatRole.ASSISTANT, content="abcde")  # 5 chars -> 2 + 4 = 6
    assert estimate_message_tokens(msg2) == 6
    assert estimate_tokens([msg, msg2]) == 11


def test_prompt_assembler_trims_oldest_turns_first_preserving_system_and_latest_turn() -> None:
    assembler = PromptAssembler(base_system_prompt="Base ECHO.")
    turns = [
        ChatMessage(role=ChatRole.USER, content="oldest-user-turn-" + ("a" * 60)),
        ChatMessage(role=ChatRole.ASSISTANT, content="oldest-assistant-turn-" + ("b" * 60)),
        ChatMessage(role=ChatRole.USER, content="recent-user-turn-" + ("c" * 24)),
        ChatMessage(role=ChatRole.ASSISTANT, content="recent-assistant-turn-" + ("d" * 24)),
        ChatMessage(role=ChatRole.USER, content="latest-user-question"),
    ]

    # Budget enough for base system + custom system + last 3 turns, but not oldest 2 turns.
    sys_msg = ChatMessage(role=ChatRole.SYSTEM, content="Base ECHO.\n\nStay brief.")
    target_tokens = estimate_tokens([sys_msg, turns[2], turns[3], turns[4]])
    budget = PromptBudget(
        max_context_tokens=target_tokens + 32,
        reserved_output_tokens=32,
    )

    assembled = assembler.assemble(
        turns,
        system_prompt="Stay brief.",
        budget=budget,
    )

    assert assembled.messages[0].role is ChatRole.SYSTEM
    assert "Base ECHO." in assembled.messages[0].content
    assert "Stay brief." in assembled.messages[0].content
    assert assembled.messages[-1] == turns[-1]
    assert assembled.trimmed_turn_count == 2
    assert assembled.dropped_context_count == 0
    assert assembled.estimated_tokens == target_tokens
    assert [m.content for m in assembled.messages[1:]] == [
        turns[2].content,
        turns[3].content,
        turns[4].content,
    ]


def test_prompt_assembler_drops_lower_priority_context_blocks_first() -> None:
    assembler = PromptAssembler(base_system_prompt="Base ECHO.")
    latest_user = ChatMessage(role=ChatRole.USER, content="What should I do next?")
    high_block = PromptContextBlock(label="active_window", content="Editor: main.py", priority=10)
    mid_block = PromptContextBlock(
        label="recent_note",
        content="Finish milestone G2 " + ("x" * 80),
        priority=5,
    )
    low_block = PromptContextBlock(
        label="ambient_noise",
        content="Background music " + ("y" * 120),
        priority=1,
    )

    # Exact tokens for system + high_block + mid_block + latest_user (excluding low_block).
    expected_sys = ChatMessage(
        role=ChatRole.SYSTEM,
        content=(
            "Base ECHO.\n\n"
            f"[{high_block.label}]\n{high_block.content}\n\n"
            f"[{mid_block.label}]\n{mid_block.content}"
        ),
    )
    exact_input_budget = estimate_tokens([expected_sys, latest_user])
    budget = PromptBudget(
        max_context_tokens=exact_input_budget + 20,
        reserved_output_tokens=20,
    )

    assembled = assembler.assemble(
        [latest_user],
        context_blocks=[low_block, high_block, mid_block],
        budget=budget,
    )

    assert assembled.dropped_context_count == 1
    assert assembled.trimmed_turn_count == 0
    assert assembled.estimated_tokens <= budget.available_input_tokens
    sys_content = assembled.messages[0].content
    assert high_block.content in sys_content
    assert mid_block.content in sys_content
    assert low_block.content not in sys_content
    assert assembled.messages[-1] == latest_user


def test_prompt_assembler_raises_when_mandatory_prompt_exceeds_budget() -> None:
    assembler = PromptAssembler(base_system_prompt=DEFAULT_ECHO_SYSTEM_PROMPT)
    oversized_user = ChatMessage(role=ChatRole.USER, content="z" * 400)
    tiny_budget = PromptBudget(max_context_tokens=64, reserved_output_tokens=16)

    with pytest.raises(LLMProviderError) as exc_info:
        assembler.assemble([oversized_user], budget=tiny_budget)
    assert exc_info.value.code == "prompt_budget_exceeded"


class _GatedStreamingProvider:
    """Mock provider that blocks chunk 1 behind an `asyncio.Event` gate."""

    def __init__(self, chunk0_sent: asyncio.Event, allow_chunk1: asyncio.Event) -> None:
        self._chunk0_sent = chunk0_sent
        self._allow_chunk1 = allow_chunk1
        self.seen_messages: list[ChatMessage] = []
        self.seen_model: str | None = None
        self.seen_config: LLMRequestConfig | None = None

    @property
    def provider_kind(self) -> ProviderKind:
        return ProviderKind.OPENAI

    @property
    def base_url(self) -> str:
        return "https://mock.echo.local/v1"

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
        self.seen_messages = list(messages)
        self.seen_model = model
        self.seen_config = config

        yield LLMStreamChunk(
            delta_text="Hello ",
            finish_reason=None,
            model=model,
            provider=self.provider_kind,
        )
        self._chunk0_sent.set()
        await self._allow_chunk1.wait()

        yield LLMStreamChunk(
            delta_text="ECHO!",
            finish_reason=None,
            model=model,
            provider=self.provider_kind,
        )
        # Empty final chunk carrying finish_reason & usage, matching OpenAI stream_options.
        yield LLMStreamChunk(
            delta_text="",
            finish_reason="stop",
            model=model,
            provider=self.provider_kind,
            usage={"prompt_tokens": 18, "completion_tokens": 2, "total_tokens": 20},
        )

    async def generate_structured(
        self,
        messages: Sequence[ChatMessage],
        response_model: type[TModel],
        *,
        model: str,
        config: LLMRequestConfig | None = None,
    ) -> TModel:
        raise NotImplementedError

    async def health(
        self,
        *,
        active_models: dict[str, str] | None = None,
        verify_network: bool = False,
    ) -> ProviderHealthReport:
        return ProviderHealthReport(
            provider=self.provider_kind,
            configured=True,
            requires_api_key=True,
            has_api_key=True,
            base_url=self.base_url,
            active_models=dict(active_models or {}),
            status="ready",
            detail="mock_ready",
        )


def test_cognitive_chat_sse_streams_incrementally_without_buffering(tmp_path: Path) -> None:
    async def _run() -> None:
        chunk0_sent = asyncio.Event()
        allow_chunk1 = asyncio.Event()
        provider = _GatedStreamingProvider(chunk0_sent, allow_chunk1)
        router = ModelTierRouter(
            config=CognitiveRoutingConfig(
                provider=ProviderKind.OPENAI,
                default_tier=ModelTier.FAST,
                fast_model="gpt-4o-mini",
                reasoning_model="gpt-4o",
            ),
            providers={ProviderKind.OPENAI: provider},
        )
        app = create_app(EchoCoreConfig(data_dir=tmp_path), cognitive_router=router)

        request_body = json.dumps(
            {
                "messages": [{"role": "user", "content": "Say hello incrementally."}],
                "tier": "reasoning",
                "context_blocks": [
                    {"label": "workspace", "content": "ECHO Swift", "priority": 5}
                ],
                "temperature": 0.3,
                "max_output_tokens": 128,
            }
        ).encode("utf-8")
        scope = {
            "type": "http",
            "asgi": {"version": "3.0"},
            "http_version": "1.1",
            "method": "POST",
            "scheme": "http",
            "path": "/v1/cognitive/chat",
            "raw_path": b"/v1/cognitive/chat",
            "query_string": b"",
            "headers": [
                (b"content-type", b"application/json"),
                (b"content-length", str(len(request_body)).encode("ascii")),
                (b"x-request-id", b"req-sse-1"),
            ],
            "client": ("127.0.0.1", 0),
            "server": ("echo.local", 80),
            "app": app,
        }
        sent_events: asyncio.Queue[dict[str, object]] = asyncio.Queue()
        body_delivered = False

        async def receive() -> dict[str, object]:
            nonlocal body_delivered
            if not body_delivered:
                body_delivered = True
                return {"type": "http.request", "body": request_body, "more_body": False}
            await asyncio.sleep(0.05)
            return {"type": "http.disconnect"}

        async def send(message: dict[str, object]) -> None:
            await sent_events.put(message)

        async with app.router.lifespan_context(app):
            asgi_task = asyncio.create_task(app(scope, receive, send))
            try:
                start_msg = await asyncio.wait_for(sent_events.get(), timeout=2.0)
                assert start_msg["type"] == "http.response.start"
                assert start_msg["status"] == 200
                raw_headers = start_msg["headers"]
                assert isinstance(raw_headers, list)
                headers = {
                    k.decode("latin-1").lower(): v.decode("latin-1") for k, v in raw_headers
                }
                assert headers["content-type"].startswith("text/event-stream")
                assert headers["cache-control"] == "no-cache"
                assert headers["x-accel-buffering"] == "no"
                assert headers["x-request-id"] == "req-sse-1"

                async def _next_asgi_sse_event() -> tuple[str, dict[str, object]] | None:
                    while True:
                        msg = await asyncio.wait_for(sent_events.get(), timeout=2.0)
                        assert msg["type"] == "http.response.body"
                        raw_chunk = msg.get("body", b"")
                        assert isinstance(raw_chunk, bytes)
                        if raw_chunk:
                            events = _collect_sse_events(raw_chunk.decode("utf-8"))
                            assert len(events) == 1
                            return events[0]
                        if not msg.get("more_body", False):
                            return None

                evt_meta = await _next_asgi_sse_event()
                assert evt_meta is not None
                meta_name, meta_data = evt_meta
                assert meta_name == "metadata"
                assert meta_data["request_id"] == "req-sse-1"
                assert meta_data["provider"] == "openai"
                assert meta_data["model"] == "gpt-4o"
                assert meta_data["tier"] == "reasoning"
                assert meta_data["trimmed_turn_count"] == 0
                assert meta_data["dropped_context_count"] == 0
                assert isinstance(meta_data["estimated_prompt_tokens"], int)
                assert meta_data["estimated_prompt_tokens"] > 0

                # Chunk 0 must arrive while chunk 1 is still blocked by allow_chunk1!
                evt_tok0 = await _next_asgi_sse_event()
                assert evt_tok0 == ("token", {"delta": "Hello ", "index": 0})
                assert chunk0_sent.is_set()
                assert not allow_chunk1.is_set()

                # Unblock chunk 1 and verify remainder + done metadata.
                allow_chunk1.set()
                evt_tok1 = await _next_asgi_sse_event()
                assert evt_tok1 == ("token", {"delta": "ECHO!", "index": 1})

                evt_done = await _next_asgi_sse_event()
                assert evt_done is not None
                done_name, done_data = evt_done
                assert done_name == "done"
                assert done_data["request_id"] == "req-sse-1"
                assert done_data["provider"] == "openai"
                assert done_data["model"] == "gpt-4o"
                assert done_data["finish_reason"] == "stop"
                assert done_data["emitted_chunks"] == 2
                assert done_data["usage"] == {
                    "prompt_tokens": 18,
                    "completion_tokens": 2,
                    "total_tokens": 20,
                }
                assert done_data["retry_count"] == 0
                assert await _next_asgi_sse_event() is None
                await asyncio.wait_for(asgi_task, timeout=2.0)
            finally:
                if not asgi_task.done():
                    asgi_task.cancel()

        # Verify system_prompt was NOT duplicated by OpenAICompatibleProvider config field.
        assert provider.seen_config is not None
        assert provider.seen_config.system_prompt is None
        assert provider.seen_messages[0].role is ChatRole.SYSTEM
        assert "ECHO Swift" in provider.seen_messages[0].content

    asyncio.run(_run())


def test_cognitive_chat_missing_key_provider_error_redaction_and_multiturn_metadata(
    tmp_path: Path,
) -> None:
    async def _run() -> None:
        # 1. Missing API key emits `event: error` with zero network calls.
        def failing_transport(_: httpx.Request) -> httpx.Response:
            raise AssertionError("Missing API key must not touch network.")

        no_key_router = ModelTierRouter(
            config=CognitiveRoutingConfig(provider=ProviderKind.OPENAI),
            providers={
                ProviderKind.OPENAI: OpenAICompatibleProvider(
                    provider=ProviderKind.OPENAI,
                    api_key=None,
                    transport=httpx.MockTransport(failing_transport),
                )
            },
        )
        app = create_app(EchoCoreConfig(data_dir=tmp_path), cognitive_router=no_key_router)

        secret_user_text = "PRIVATE_USER_PROMPT_NEVER_LOG_ME_9911"
        async with app.router.lifespan_context(app):
            async with httpx.AsyncClient(
                transport=httpx.ASGITransport(app=app),
                base_url="http://echo.local",
            ) as client:
                resp = await client.post(
                    "/v1/cognitive/chat",
                    json={"messages": [{"role": "user", "content": secret_user_text}]},
                )
                assert resp.status_code == 200
                events = _collect_sse_events(resp.text)
                assert [name for name, _ in events] == ["metadata", "error"]
                assert events[1][1]["code"] == "missing_api_key"

                # 2. Provider HTTP error redacts API key and reports multi-turn trimming.
                leaked_key = "sk-proj-TestLeakSecretKey1234567890"

                def error_handler(_: httpx.Request) -> httpx.Response:
                    return httpx.Response(
                        status_code=401,
                        text=f"Invalid Authorization: Bearer {leaked_key}",
                    )

                err_router = ModelTierRouter(
                    config=CognitiveRoutingConfig(provider=ProviderKind.OPENAI),
                    providers={
                        ProviderKind.OPENAI: OpenAICompatibleProvider(
                            provider=ProviderKind.OPENAI,
                            api_key=leaked_key,
                            transport=httpx.MockTransport(error_handler),
                        )
                    },
                )
                app.state.cognitive_router = err_router

                multi_turn_messages = [
                    {"role": "user", "content": "old turn one " + ("x" * 160)},
                    {"role": "assistant", "content": "old reply one " + ("y" * 160)},
                    {"role": "user", "content": secret_user_text},
                ]
                assembler = PromptAssembler()
                expected_assembled = assembler.assemble(
                    [ChatMessage(**item) for item in multi_turn_messages],
                    budget=PromptBudget(max_context_tokens=160, reserved_output_tokens=32),
                )

                err_resp = await client.post(
                    "/v1/cognitive/chat",
                    json={
                        "messages": multi_turn_messages,
                        "max_context_tokens": 160,
                        "max_output_tokens": 32,
                        "include_personality_style": False,
                    },
                )
                assert err_resp.status_code == 200
                err_events = _collect_sse_events(err_resp.text)
                assert [name for name, _ in err_events] == ["metadata", "error"]

                meta_payload = err_events[0][1]
                assert meta_payload["trimmed_turn_count"] == expected_assembled.trimmed_turn_count
                assert meta_payload["trimmed_turn_count"] >= 1
                assert (
                    meta_payload["estimated_prompt_tokens"]
                    == expected_assembled.estimated_tokens
                )

                err_payload = err_events[1][1]
                assert err_payload["code"] == "authentication_failed"
                assert err_payload["status_code"] == 401
                assert leaked_key not in json.dumps(err_payload)
                assert "REDACTED" in str(err_payload["message"])

        # Verify neither raw user messages nor API keys leaked into logs.
        log_file = tmp_path / "logs" / "echo_core.log"
        log_text = log_file.read_text(encoding="utf-8")
        assert secret_user_text not in log_text
        assert leaked_key not in log_text

    asyncio.run(_run())


def _collect_sse_events(body: str) -> list[tuple[str, dict[str, object]]]:
    events: list[tuple[str, dict[str, object]]] = []
    block: list[str] = []
    for raw_line in body.splitlines():
        line = raw_line.rstrip("\r\n")
        if line == "":
            if block:
                events.append(_parse_sse_block(block))
                block = []
        else:
            block.append(line)
    if block:
        events.append(_parse_sse_block(block))
    return events
