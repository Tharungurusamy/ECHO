"""Model-tier routing and secret-safe cognitive configuration manager (`PHASE-G G1`)."""

from __future__ import annotations

import asyncio
import time
from collections.abc import AsyncIterator, Callable, Sequence
from typing import TypeVar

import httpx
from pydantic import BaseModel, Field

from echo_core.cognitive.provider import LLMProvider
from echo_core.cognitive.providers.openai_compatible import OpenAICompatibleProvider
from echo_core.cognitive.resilience import (
    ResilientStreamMetrics,
    compute_backoff_delay,
    run_resilient_chat_stream,
)
from echo_core.cognitive.types import (
    ChatMessage,
    LLMProviderError,
    LLMRequestConfig,
    LLMStreamChunk,
    ModelTier,
    ProviderHealthReport,
    ProviderKind,
)

TModel = TypeVar("TModel", bound=BaseModel)


class CognitiveRoutingConfig(BaseModel):
    """Non-secret routing policy controlling active provider and per-tier models."""

    provider: ProviderKind = ProviderKind.OPENAI
    default_tier: ModelTier = ModelTier.FAST
    fast_model: str = Field(default="gpt-4o-mini", min_length=1)
    reasoning_model: str = Field(default="gpt-4o", min_length=1)
    base_url: str | None = None

    def model_for_tier(self, tier: ModelTier) -> str:
        return self.fast_model if tier is ModelTier.FAST else self.reasoning_model


class ModelTierRouter:
    """Routes `fast` vs `reasoning` requests through the active `LLMProvider`."""

    def __init__(
        self,
        *,
        config: CognitiveRoutingConfig | None = None,
        providers: dict[ProviderKind, LLMProvider] | None = None,
        transport: httpx.AsyncBaseTransport | None = None,
    ) -> None:
        self._config = config or CognitiveRoutingConfig()
        self._transport = transport
        self._providers: dict[ProviderKind, LLMProvider] = dict(providers or {})
        if self._config.provider not in self._providers:
            self._providers[self._config.provider] = OpenAICompatibleProvider(
                provider=self._config.provider,
                base_url=self._config.base_url,
                transport=self._transport,
            )

    @property
    def config(self) -> CognitiveRoutingConfig:
        return self._config

    @property
    def active_provider(self) -> LLMProvider:
        provider = self._providers.get(self._config.provider)
        if provider is None:
            provider = OpenAICompatibleProvider(
                provider=self._config.provider,
                base_url=self._config.base_url,
                transport=self._transport,
            )
            self._providers[self._config.provider] = provider
        return provider

    def register_provider(self, provider: LLMProvider) -> None:
        """Inject or replace a concrete provider adapter (useful for tests & extensions)."""
        self._providers[provider.provider_kind] = provider

    def resolve_model(self, config: LLMRequestConfig | None = None) -> str:
        if config is not None and config.model_override:
            return config.model_override.strip()
        tier = config.tier if config is not None else self._config.default_tier
        return self._config.model_for_tier(tier)

    def configure(
        self,
        *,
        provider: ProviderKind | None = None,
        default_tier: ModelTier | None = None,
        fast_model: str | None = None,
        reasoning_model: str | None = None,
        base_url: str | None = None,
        api_key: str | None = None,
        clear_api_key: bool = False,
    ) -> CognitiveRoutingConfig:
        """Apply non-secret routing settings and optional RAM-only Keychain credential."""
        target_provider = provider or self._config.provider
        resolved_fast = (
            fast_model.strip()
            if fast_model and fast_model.strip()
            else (
                target_provider.default_fast_model
                if target_provider != self._config.provider
                else self._config.fast_model
            )
        )
        resolved_reasoning = (
            reasoning_model.strip()
            if reasoning_model and reasoning_model.strip()
            else (
                target_provider.default_reasoning_model
                if target_provider != self._config.provider
                else self._config.reasoning_model
            )
        )
        resolved_base_url = (
            base_url.strip()
            if base_url and base_url.strip()
            else (
                target_provider.default_base_url
                if target_provider != self._config.provider
                else self._config.base_url
            )
        )

        self._config = CognitiveRoutingConfig(
            provider=target_provider,
            default_tier=default_tier or self._config.default_tier,
            fast_model=resolved_fast,
            reasoning_model=resolved_reasoning,
            base_url=resolved_base_url,
        )

        adapter = self._providers.get(target_provider)
        if adapter is None:
            if target_provider in (
                ProviderKind.OPENAI,
                ProviderKind.OLLAMA_LOCAL,
                ProviderKind.GEMINI,
                ProviderKind.ANTHROPIC,
            ):
                adapter = OpenAICompatibleProvider(
                    provider=target_provider,
                    api_key=None if clear_api_key else api_key,
                    base_url=resolved_base_url,
                    transport=self._transport,
                )
                self._providers[target_provider] = adapter
        elif isinstance(adapter, OpenAICompatibleProvider):
            adapter.update_credentials(
                api_key=api_key,
                base_url=resolved_base_url,
                clear_api_key=clear_api_key,
            )

        return self._config

    def stream_chat(
        self,
        messages: Sequence[ChatMessage],
        *,
        config: LLMRequestConfig | None = None,
    ) -> AsyncIterator[LLMStreamChunk]:
        if not messages:
            raise LLMProviderError("empty_messages", "Chat messages sequence cannot be empty.")
        resolved_cfg = config or LLMRequestConfig(tier=self._config.default_tier)
        model = self.resolve_model(resolved_cfg)
        return self.active_provider.stream_chat(messages, model=model, config=resolved_cfg)

    def stream_chat_resilient(
        self,
        messages: Sequence[ChatMessage],
        *,
        config: LLMRequestConfig | None = None,
        cancel_event: asyncio.Event | None = None,
        metrics: ResilientStreamMetrics | None = None,
        on_retry: Callable[[int, float, str], None] | None = None,
    ) -> AsyncIterator[LLMStreamChunk]:
        """Stream chunks with pre-first-token retry backoff, timeout guard & cancellation."""
        if not messages:
            raise LLMProviderError("empty_messages", "Chat messages sequence cannot be empty.")
        resolved_cfg = config or LLMRequestConfig(tier=self._config.default_tier)
        model = self.resolve_model(resolved_cfg)
        provider = self.active_provider
        return run_resilient_chat_stream(
            lambda: provider.stream_chat(messages, model=model, config=resolved_cfg),
            retry_policy=resolved_cfg.retry_policy,
            timeout_seconds=resolved_cfg.timeout_seconds,
            cancel_event=cancel_event,
            metrics=metrics,
            on_retry=on_retry,
        )

    async def generate_structured(
        self,
        messages: Sequence[ChatMessage],
        response_model: type[TModel],
        *,
        config: LLMRequestConfig | None = None,
    ) -> TModel:
        if not messages:
            raise LLMProviderError("empty_messages", "Chat messages sequence cannot be empty.")
        resolved_cfg = config or LLMRequestConfig(tier=self._config.default_tier)
        model = self.resolve_model(resolved_cfg)
        deadline = time.monotonic() + max(0.05, float(resolved_cfg.timeout_seconds))
        attempt = 0

        while True:
            remaining = deadline - time.monotonic()
            if remaining <= 0.0:
                raise LLMProviderError(
                    "provider_timeout",
                    "Structured generation exceeded configured timeout guard.",
                    status_code=504,
                    retryable=True,
                )
            try:
                return await asyncio.wait_for(
                    self.active_provider.generate_structured(
                        messages,
                        response_model,
                        model=model,
                        config=resolved_cfg,
                    ),
                    timeout=remaining,
                )
            except TimeoutError as exc:
                err = LLMProviderError(
                    "provider_timeout",
                    "Structured generation exceeded configured timeout guard.",
                    status_code=504,
                    retryable=True,
                )
                if attempt >= resolved_cfg.retry_policy.max_retries:
                    raise err from exc
            except LLMProviderError as exc:
                err = exc
                if not exc.retryable or attempt >= resolved_cfg.retry_policy.max_retries:
                    raise

            attempt += 1
            delay = compute_backoff_delay(
                attempt,
                resolved_cfg.retry_policy,
                retry_after_seconds=err.retry_after_seconds,
            )
            remaining = deadline - time.monotonic()
            if remaining <= 0.0:
                raise err
            await asyncio.sleep(min(delay, max(0.0, remaining - 0.01)))

    async def health(self, *, verify_network: bool = False) -> ProviderHealthReport:
        return await self.active_provider.health(
            active_models={
                ModelTier.FAST.value: self._config.fast_model,
                ModelTier.REASONING.value: self._config.reasoning_model,
            },
            verify_network=verify_network,
        )
