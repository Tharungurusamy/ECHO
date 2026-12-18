"""OpenAI-compatible `httpx` LLM adapter for OpenAI, Gemini OpenAI-compat & Ollama (`G1`)."""

from __future__ import annotations

import json
import re
from collections.abc import AsyncIterator, Sequence
from typing import Any, TypeVar

import httpx
from pydantic import BaseModel, ValidationError

from echo_core.cognitive.types import (
    ChatMessage,
    ChatRole,
    LLMProviderError,
    LLMRequestConfig,
    LLMStreamChunk,
    ProviderHealthReport,
    ProviderKind,
)
from echo_core.logging_utils import redact_secrets

TModel = TypeVar("TModel", bound=BaseModel)

_JSON_FENCE_RE = re.compile(r"^```(?:json)?\s*(.*?)\s*```$", re.DOTALL | re.IGNORECASE)


def _extract_json_text(raw_content: str) -> str:
    stripped = raw_content.strip()
    fence_match = _JSON_FENCE_RE.match(stripped)
    if fence_match:
        return fence_match.group(1).strip()
    return stripped


def _parse_retry_after(headers: httpx.Headers) -> float | None:
    raw = headers.get("retry-after")
    if not raw:
        return None
    try:
        parsed = float(raw.strip())
    except ValueError:
        return None
    return max(0.0, parsed) if parsed == parsed else None


def _classify_http_status_error(
    status_code: int,
    detail: str,
    headers: httpx.Headers,
) -> LLMProviderError:
    cleaned = redact_secrets(detail)[:400]
    retry_after = _parse_retry_after(headers)
    if status_code in (401, 403):
        return LLMProviderError(
            "authentication_failed",
            f"Provider authentication failed (HTTP {status_code}): {cleaned}",
            status_code=status_code,
            retryable=False,
        )
    if status_code == 429:
        return LLMProviderError(
            "rate_limited",
            f"Provider rate limit exceeded (HTTP 429): {cleaned}",
            status_code=status_code,
            retryable=True,
            retry_after_seconds=retry_after,
        )
    if status_code == 504:
        return LLMProviderError(
            "provider_timeout",
            f"Provider gateway timed out (HTTP 504): {cleaned}",
            status_code=status_code,
            retryable=True,
            retry_after_seconds=retry_after,
        )
    if status_code in (500, 502, 503):
        return LLMProviderError(
            "upstream_unavailable",
            f"Provider temporarily unavailable (HTTP {status_code}): {cleaned}",
            status_code=status_code,
            retryable=True,
            retry_after_seconds=retry_after,
        )
    return LLMProviderError(
        "provider_http_error",
        f"Provider returned HTTP {status_code}: {cleaned}",
        status_code=status_code,
        retryable=False,
    )


class OpenAICompatibleProvider:
    """Async `httpx` adapter speaking OpenAI Chat Completions & SSE streaming."""

    def __init__(
        self,
        *,
        provider: ProviderKind = ProviderKind.OPENAI,
        api_key: str | None = None,
        base_url: str | None = None,
        transport: httpx.AsyncBaseTransport | None = None,
        client: httpx.AsyncClient | None = None,
    ) -> None:
        self._provider = provider
        self._base_url = (base_url or provider.default_base_url).rstrip("/")
        trimmed_key = api_key.strip() if isinstance(api_key, str) else ""
        self._api_key: str | None = trimmed_key if trimmed_key else None
        self._transport = transport
        self._injected_client = client

    def __repr__(self) -> str:
        key_state = "configured" if self.has_api_key else "missing"
        return (
            f"OpenAICompatibleProvider(provider={self._provider.value!r}, "
            f"base_url={self._base_url!r}, api_key={key_state!r})"
        )

    @property
    def provider_kind(self) -> ProviderKind:
        return self._provider

    @property
    def base_url(self) -> str:
        return self._base_url

    @property
    def has_api_key(self) -> bool:
        return self._api_key is not None

    def update_credentials(
        self,
        *,
        api_key: str | None = None,
        base_url: str | None = None,
        clear_api_key: bool = False,
    ) -> None:
        """Replace in-memory credentials or endpoint without leaving copies on disk."""
        if base_url is not None and base_url.strip():
            self._base_url = base_url.strip().rstrip("/")
        if clear_api_key:
            self._api_key = None
        elif api_key is not None:
            trimmed = api_key.strip()
            self._api_key = trimmed if trimmed else None

    def _build_headers(self) -> dict[str, str]:
        headers = {
            "Content-Type": "application/json",
            "Accept": "application/json",
        }
        if self._api_key is not None:
            headers["Authorization"] = f"Bearer {self._api_key}"
        return headers

    def _require_credentials_if_needed(self) -> None:
        if self._provider.requires_api_key and not self.has_api_key:
            raise LLMProviderError(
                "missing_api_key",
                f"Provider '{self._provider.value}' requires an API key in Keychain.",
            )

    def _serialize_messages(
        self,
        messages: Sequence[ChatMessage],
        config: LLMRequestConfig,
    ) -> list[dict[str, Any]]:
        serialized: list[dict[str, Any]] = []
        if config.system_prompt:
            serialized.append(
                {"role": ChatRole.SYSTEM.value, "content": config.system_prompt}
            )
        for msg in messages:
            if not msg.images:
                serialized.append({"role": msg.role.value, "content": msg.content})
                continue
            parts: list[dict[str, Any]] = [{"type": "text", "text": msg.content}]
            for image in msg.images:
                parts.append(
                    {
                        "type": "image_url",
                        "image_url": {
                            "url": f"data:{image.mime_type};base64,{image.data_base64}",
                            "detail": image.detail,
                        },
                    }
                )
            serialized.append({"role": msg.role.value, "content": parts})
        return serialized

    def _open_client(self, timeout_seconds: float) -> httpx.AsyncClient:
        per_read = max(0.05, float(timeout_seconds))
        return httpx.AsyncClient(
            base_url=self._base_url,
            timeout=httpx.Timeout(
                timeout=per_read,
                connect=min(15.0, per_read),
                read=per_read,
                write=min(15.0, per_read),
                pool=min(15.0, per_read),
            ),
            transport=self._transport,
        )

    async def stream_chat(
        self,
        messages: Sequence[ChatMessage],
        *,
        model: str,
        config: LLMRequestConfig | None = None,
    ) -> AsyncIterator[LLMStreamChunk]:
        self._require_credentials_if_needed()
        resolved_cfg = config or LLMRequestConfig()
        target_model = (resolved_cfg.model_override or model).strip()
        if not target_model:
            raise LLMProviderError("invalid_model", "Target model identifier cannot be empty.")

        payload: dict[str, Any] = {
            "model": target_model,
            "messages": self._serialize_messages(messages, resolved_cfg),
            "temperature": resolved_cfg.temperature,
            "stream": True,
        }
        if resolved_cfg.max_tokens is not None:
            payload["max_tokens"] = resolved_cfg.max_tokens

        owns_client = self._injected_client is None
        client = self._injected_client or self._open_client(resolved_cfg.timeout_seconds)
        try:
            async with client.stream(
                "POST",
                f"{self._base_url}/chat/completions",
                headers=self._build_headers(),
                json=payload,
            ) as response:
                if response.status_code >= 400:
                    body = await response.aread()
                    raise _classify_http_status_error(
                        response.status_code,
                        body.decode("utf-8", errors="replace"),
                        response.headers,
                    )

                async for raw_line in response.aiter_lines():
                    line = raw_line.strip()
                    if not line or line.startswith(":"):
                        continue
                    if not line.startswith("data:"):
                        continue
                    data_str = line[5:].strip()
                    if data_str == "[DONE]":
                        break
                    try:
                        event = json.loads(data_str)
                    except json.JSONDecodeError as exc:
                        raise LLMProviderError(
                            "malformed_stream_chunk",
                            f"Invalid SSE JSON chunk from provider: {exc}",
                        ) from exc

                    choices = event.get("choices") or []
                    usage = event.get("usage")
                    if not choices:
                        if usage is not None:
                            yield LLMStreamChunk(
                                delta_text="",
                                finish_reason=None,
                                model=event.get("model", target_model),
                                provider=self._provider,
                                usage=usage,
                            )
                        continue

                    choice = choices[0]
                    delta = choice.get("delta") or {}
                    text_piece = delta.get("content") or ""
                    finish_reason = choice.get("finish_reason")
                    if text_piece or finish_reason is not None or usage is not None:
                        yield LLMStreamChunk(
                            delta_text=text_piece,
                            finish_reason=finish_reason,
                            model=event.get("model", target_model),
                            provider=self._provider,
                            usage=usage,
                        )
        except httpx.TimeoutException as exc:
            raise LLMProviderError(
                "provider_timeout",
                f"Timed out waiting for '{self._provider.value}': {exc}",
                status_code=504,
                retryable=True,
            ) from exc
        except httpx.HTTPError as exc:
            raise LLMProviderError(
                "provider_transport_error",
                f"Transport failure talking to '{self._provider.value}': {exc}",
                retryable=True,
            ) from exc
        finally:
            if owns_client:
                await client.aclose()

    async def generate_structured(
        self,
        messages: Sequence[ChatMessage],
        response_model: type[TModel],
        *,
        model: str,
        config: LLMRequestConfig | None = None,
    ) -> TModel:
        self._require_credentials_if_needed()
        resolved_cfg = config or LLMRequestConfig()
        target_model = (resolved_cfg.model_override or model).strip()
        if not target_model:
            raise LLMProviderError("invalid_model", "Target model identifier cannot be empty.")

        schema_json = json.dumps(response_model.model_json_schema(), separators=(",", ":"))
        serialized_messages = self._serialize_messages(messages, resolved_cfg)
        serialized_messages.insert(
            0,
            {
                "role": ChatRole.SYSTEM.value,
                "content": (
                    "Respond strictly with valid JSON conforming to this schema: "
                    f"{schema_json}"
                ),
            },
        )

        payload: dict[str, Any] = {
            "model": target_model,
            "messages": serialized_messages,
            "temperature": resolved_cfg.temperature,
            "response_format": {"type": "json_object"},
            "stream": False,
        }
        if resolved_cfg.max_tokens is not None:
            payload["max_tokens"] = resolved_cfg.max_tokens

        owns_client = self._injected_client is None
        client = self._injected_client or self._open_client(resolved_cfg.timeout_seconds)
        try:
            response = await client.post(
                f"{self._base_url}/chat/completions",
                headers=self._build_headers(),
                json=payload,
            )
            if response.status_code >= 400:
                raise _classify_http_status_error(
                    response.status_code,
                    response.text,
                    response.headers,
                )

            data = response.json()
            choices = data.get("choices") or []
            if not choices:
                raise LLMProviderError(
                    "empty_completion",
                    "Provider returned no completion choices for structured generation.",
                )
            content = ((choices[0].get("message") or {}).get("content")) or ""
            cleaned_json = _extract_json_text(content)
            try:
                return response_model.model_validate_json(cleaned_json)
            except ValidationError as exc:
                raise LLMProviderError(
                    "structured_validation_error",
                    f"Model response did not match {response_model.__name__}: {exc}",
                ) from exc
        except httpx.TimeoutException as exc:
            raise LLMProviderError(
                "provider_timeout",
                f"Timed out waiting for '{self._provider.value}': {exc}",
                status_code=504,
                retryable=True,
            ) from exc
        except httpx.HTTPError as exc:
            raise LLMProviderError(
                "provider_transport_error",
                f"Transport failure talking to '{self._provider.value}': {exc}",
                retryable=True,
            ) from exc
        finally:
            if owns_client:
                await client.aclose()

    async def health(
        self,
        *,
        active_models: dict[str, str] | None = None,
        verify_network: bool = False,
    ) -> ProviderHealthReport:
        models_map = dict(
            active_models
            or {
                "fast": self._provider.default_fast_model,
                "reasoning": self._provider.default_reasoning_model,
            }
        )
        configured = (not self._provider.requires_api_key) or self.has_api_key

        if not configured:
            return ProviderHealthReport(
                provider=self._provider,
                configured=False,
                requires_api_key=self._provider.requires_api_key,
                has_api_key=False,
                base_url=self._base_url,
                active_models=models_map,
                status="unconfigured",
                detail="api_key_missing",
            )

        if not verify_network:
            return ProviderHealthReport(
                provider=self._provider,
                configured=True,
                requires_api_key=self._provider.requires_api_key,
                has_api_key=self.has_api_key,
                base_url=self._base_url,
                active_models=models_map,
                status="ready",
                detail="configured_in_memory",
            )

        owns_client = self._injected_client is None
        client = self._injected_client or self._open_client(5.0)
        try:
            response = await client.get(
                f"{self._base_url}/models",
                headers=self._build_headers(),
            )
            if response.status_code >= 400:
                return ProviderHealthReport(
                    provider=self._provider,
                    configured=True,
                    requires_api_key=self._provider.requires_api_key,
                    has_api_key=self.has_api_key,
                    base_url=self._base_url,
                    active_models=models_map,
                    status="degraded",
                    detail=f"http_{response.status_code}",
                )
            return ProviderHealthReport(
                provider=self._provider,
                configured=True,
                requires_api_key=self._provider.requires_api_key,
                has_api_key=self.has_api_key,
                base_url=self._base_url,
                active_models=models_map,
                status="ready",
                detail="network_verified",
            )
        except httpx.HTTPError as exc:
            return ProviderHealthReport(
                provider=self._provider,
                configured=True,
                requires_api_key=self._provider.requires_api_key,
                has_api_key=self.has_api_key,
                base_url=self._base_url,
                active_models=models_map,
                status="degraded",
                detail=redact_secrets(str(exc)),
            )
        finally:
            if owns_client:
                await client.aclose()
