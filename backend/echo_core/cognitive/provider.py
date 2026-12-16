"""Provider-agnostic `LLMProvider` protocol (`PHASE-G G1`)."""

from __future__ import annotations

from collections.abc import AsyncIterator, Sequence
from typing import Protocol, TypeVar, runtime_checkable

from pydantic import BaseModel

from echo_core.cognitive.types import (
    ChatMessage,
    LLMRequestConfig,
    LLMStreamChunk,
    ProviderHealthReport,
    ProviderKind,
)

TModel = TypeVar("TModel", bound=BaseModel)


@runtime_checkable
class LLMProvider(Protocol):
    """Abstract interface decoupling ECHO cognitive logic from specific LLM vendors."""

    @property
    def provider_kind(self) -> ProviderKind:
        """Identify which provider kind this adapter serves."""
        ...

    @property
    def base_url(self) -> str:
        """Return the normalized base URL (never contains credentials)."""
        ...

    @property
    def has_api_key(self) -> bool:
        """Report whether a non-empty API credential is currently held in memory."""
        ...

    def stream_chat(
        self,
        messages: Sequence[ChatMessage],
        *,
        model: str,
        config: LLMRequestConfig | None = None,
    ) -> AsyncIterator[LLMStreamChunk]:
        """Yield incremental text deltas for the given message sequence."""
        ...

    async def generate_structured(
        self,
        messages: Sequence[ChatMessage],
        response_model: type[TModel],
        *,
        model: str,
        config: LLMRequestConfig | None = None,
    ) -> TModel:
        """Generate and validate a Pydantic-structured JSON response."""
        ...

    async def health(
        self,
        *,
        active_models: dict[str, str] | None = None,
        verify_network: bool = False,
    ) -> ProviderHealthReport:
        """Report readiness without making unsolicited cloud requests unless requested."""
        ...
