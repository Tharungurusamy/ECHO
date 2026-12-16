"""Tests for `echo_core.cognitive` (`LLMProvider`, routing, & UDS config)."""

from __future__ import annotations

import asyncio
import json
from pathlib import Path

import httpx
import pytest
from pydantic import BaseModel

from echo_core.cognitive import (
    ChatMessage,
    ChatRole,
    CognitiveRoutingConfig,
    LLMProviderError,
    LLMRequestConfig,
    ModelTier,
    ModelTierRouter,
    OpenAICompatibleProvider,
    ProviderKind,
)
from echo_core.config import EchoCoreConfig
from echo_core.server.app import create_app


class StructuredMoodReply(BaseModel):
    reply: str
    mood: str
    confidence: float


def test_openai_compatible_stream_chat_and_tier_routing() -> None:
    async def _run() -> None:
        recorded_models: list[str] = []
        recorded_headers: list[str] = []

        def handler(request: httpx.Request) -> httpx.Response:
            recorded_headers.append(request.headers.get("authorization", ""))
            body = json.loads(request.content.decode("utf-8"))
            recorded_models.append(body["model"])
            assert body["stream"] is True

            sse_payload = (
                'data: {"id":"c1","model":"'
                + body["model"]
                + '","choices":[{"delta":{"content":"Hello "},"finish_reason":null}]}\n\n'
                'data: {"id":"c1","model":"'
                + body["model"]
                + '","choices":[{"delta":{"content":"ECHO!"},"finish_reason":"stop"}]}\n\n'
                "data: [DONE]\n\n"
            )
            return httpx.Response(
                status_code=200,
                headers={"content-type": "text/event-stream"},
                content=sse_payload.encode("utf-8"),
            )

        transport = httpx.MockTransport(handler)
        router = ModelTierRouter(
            config=CognitiveRoutingConfig(
                provider=ProviderKind.OPENAI,
                default_tier=ModelTier.FAST,
                fast_model="gpt-4o-mini",
                reasoning_model="gpt-4o",
            ),
            transport=transport,
        )
        router.configure(api_key="sk-proj-testkey1234567890abcd")

        messages = [ChatMessage(role=ChatRole.USER, content="Say hello cleanly.")]

        fast_chunks = [chunk.delta_text async for chunk in router.stream_chat(messages)]
        assert "".join(fast_chunks) == "Hello ECHO!"

        # Switch to reasoning tier via config alone with identical caller call site
        reasoning_chunks = [
            chunk.delta_text
            async for chunk in router.stream_chat(
                messages,
                config=LLMRequestConfig(tier=ModelTier.REASONING),
            )
        ]
        assert "".join(reasoning_chunks) == "Hello ECHO!"
        assert recorded_models == ["gpt-4o-mini", "gpt-4o"]
        assert all(h == "Bearer sk-proj-testkey1234567890abcd" for h in recorded_headers)

    asyncio.run(_run())


def test_openai_compatible_generate_structured_validates_schema() -> None:
    async def _run() -> None:
        def handler(request: httpx.Request) -> httpx.Response:
            body = json.loads(request.content.decode("utf-8"))
            assert body["response_format"] == {"type": "json_object"}
            assert body["stream"] is False
            return httpx.Response(
                status_code=200,
                json={
                    "model": body["model"],
                    "choices": [
                        {
                            "message": {
                                "role": "assistant",
                                "content": (
                                    "```json\n"
                                    '{"reply":"Ready","mood":"curious","confidence":0.92}\n'
                                    "```"
                                ),
                            }
                        }
                    ],
                },
            )

        router = ModelTierRouter(transport=httpx.MockTransport(handler))
        router.configure(
            provider=ProviderKind.OLLAMA_LOCAL,
            default_tier=ModelTier.REASONING,
            fast_model="llama3.2",
            reasoning_model="qwen2.5:14b",
        )

        result = await router.generate_structured(
            [ChatMessage(role=ChatRole.USER, content="Summarize your state.")],
            StructuredMoodReply,
        )
        assert result == StructuredMoodReply(reply="Ready", mood="curious", confidence=0.92)

    asyncio.run(_run())


def test_missing_key_and_offline_health_make_zero_network_calls() -> None:
    async def _run() -> None:
        def failing_transport(_: httpx.Request) -> httpx.Response:
            raise AssertionError("Offline health and missing-key guard must not hit the network.")

        provider = OpenAICompatibleProvider(
            provider=ProviderKind.OPENAI,
            api_key=None,
            transport=httpx.MockTransport(failing_transport),
        )
        report = await provider.health(verify_network=False)
        assert report.status == "unconfigured"
        assert report.has_api_key is False

        with pytest.raises(LLMProviderError) as exc_info:
            await provider.generate_structured(
                [ChatMessage(role=ChatRole.USER, content="Hi")],
                StructuredMoodReply,
                model="gpt-4o-mini",
            )
        assert exc_info.value.code == "missing_api_key"

    asyncio.run(_run())


def test_cognitive_endpoints_and_zero_secret_persistence(tmp_path: Path) -> None:
    async def _run() -> None:
        config = EchoCoreConfig(data_dir=tmp_path)
        app = create_app(config)

        secret_token = "sk-proj-NeverPersistMeAnywhere987654321"
        async with app.router.lifespan_context(app):
            async with httpx.AsyncClient(
                transport=httpx.ASGITransport(app=app),
                base_url="http://echo.local",
            ) as client:
                health_resp = await client.get("/v1/health")
                assert health_resp.status_code == 200
                subsystems = {item["name"]: item for item in health_resp.json()["subsystems"]}
                assert "cognitive" in subsystems
                assert subsystems["cognitive"]["status"] == "unconfigured"

                cog_resp = await client.post(
                    "/v1/cognitive/config",
                    json={
                        "provider": "openai",
                        "default_tier": "reasoning",
                        "fast_model": "gpt-4o-mini",
                        "reasoning_model": "o3-mini",
                        "api_key": secret_token,
                    },
                )
                assert cog_resp.status_code == 200
                cog_data = cog_resp.json()
                assert cog_data["status"] == "ready"
                assert cog_data["has_api_key"] is True
                assert cog_data["default_tier"] == "reasoning"
                assert cog_data["reasoning_model"] == "o3-mini"
                assert secret_token not in json.dumps(cog_data)

                # Verify HTTP errors also redact credentials cleanly
                assert "REDACTED" in LLMProviderError(
                    "http_error",
                    f"Authorization: Bearer {secret_token}",
                ).message

                # Switch to local Ollama with key cleared
                local_resp = await client.post(
                    "/v1/cognitive/config",
                    json={"provider": "ollama_local", "clear_api_key": True},
                )
                assert local_resp.status_code == 200
                assert local_resp.json()["status"] == "ready"
                assert local_resp.json()["requires_api_key"] is False
                assert local_resp.json()["has_api_key"] is False

        # Confirm zero plaintext secret leaked onto logs or sqlite/data directory
        for file_path in tmp_path.rglob("*"):
            if file_path.is_file():
                raw = file_path.read_bytes()
                assert secret_token.encode("utf-8") not in raw, (
                    f"Secret leaked into {file_path}"
                )

    asyncio.run(_run())
