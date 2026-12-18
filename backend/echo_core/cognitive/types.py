"""Core types, friendly errors, telemetry, and exceptions for `echo_core.cognitive` (`G1`–`G3`)."""

from __future__ import annotations

from enum import StrEnum
from typing import Literal

from pydantic import BaseModel, Field, field_validator

from echo_core.logging_utils import redact_secrets


class ModelTier(StrEnum):
    """Logical capability/latency tier requested by downstream cognitive workflows."""

    FAST = "fast"
    REASONING = "reasoning"


class ProviderKind(StrEnum):
    """Supported LLM backend provider identifiers."""

    OPENAI = "openai"
    ANTHROPIC = "anthropic"
    GEMINI = "gemini"
    OLLAMA_LOCAL = "ollama_local"
    CUSTOM = "custom"

    @property
    def requires_api_key(self) -> bool:
        return self not in (ProviderKind.OLLAMA_LOCAL, ProviderKind.CUSTOM)

    @property
    def default_base_url(self) -> str:
        defaults = {
            ProviderKind.OPENAI: "https://api.openai.com/v1",
            ProviderKind.ANTHROPIC: "https://api.anthropic.com/v1",
            ProviderKind.GEMINI: "https://generativelanguage.googleapis.com/v1beta/openai",
            ProviderKind.OLLAMA_LOCAL: "http://127.0.0.1:11434/v1",
            ProviderKind.CUSTOM: "http://127.0.0.1:8080/v1",
        }
        return defaults[self]

    @property
    def default_fast_model(self) -> str:
        defaults = {
            ProviderKind.OPENAI: "gpt-4o-mini",
            ProviderKind.ANTHROPIC: "claude-3-5-haiku-latest",
            ProviderKind.GEMINI: "gemini-2.5-flash",
            ProviderKind.OLLAMA_LOCAL: "qwen2.5:7b",
            ProviderKind.CUSTOM: "mlx-community/Qwen2.5-7B-Instruct-4bit",
        }
        return defaults[self]

    @property
    def default_reasoning_model(self) -> str:
        defaults = {
            ProviderKind.OPENAI: "gpt-4o",
            ProviderKind.ANTHROPIC: "claude-sonnet-4-20250514",
            ProviderKind.GEMINI: "gemini-2.5-pro",
            ProviderKind.OLLAMA_LOCAL: "qwen2.5:14b",
            ProviderKind.CUSTOM: "mlx-community/Qwen2.5-14B-Instruct-4bit",
        }
        return defaults[self]


class ChatRole(StrEnum):
    """Supported roles inside normalized conversation messages."""

    SYSTEM = "system"
    USER = "user"
    ASSISTANT = "assistant"


class ChatImageAttachment(BaseModel):
    """Opt-in cropped/downscaled screen frame attachment for multimodal chat (`PHASE-M M4`)."""

    mime_type: Literal["image/jpeg", "image/png", "image/webp"] = "image/jpeg"
    data_base64: str = Field(min_length=4, max_length=2_000_000)
    detail: Literal["low", "high", "auto"] = "low"
    width: int | None = Field(default=None, ge=1, le=4096)
    height: int | None = Field(default=None, ge=1, le=4096)

    @field_validator("data_base64")
    @classmethod
    def _validate_base64_payload(cls, value: str) -> str:
        stripped = value.strip()
        if not stripped:
            raise ValueError("data_base64 must not be empty")
        if stripped.lower().startswith("data:"):
            raise ValueError("data_base64 must be raw base64 without data: URI prefix")
        return stripped


class ChatMessage(BaseModel):
    """Normalized provider-agnostic chat message."""

    role: ChatRole
    content: str = Field(min_length=1)
    images: list[ChatImageAttachment] = Field(default_factory=list, max_length=2)


class RetryPolicy(BaseModel):
    """Bounded exponential backoff policy for pre-first-token transient failures (`G3`)."""

    max_retries: int = Field(default=2, ge=0, le=5)
    initial_delay_seconds: float = Field(default=0.25, ge=0.0, le=5.0)
    backoff_multiplier: float = Field(default=2.0, ge=1.0, le=4.0)
    max_delay_seconds: float = Field(default=4.0, ge=0.0, le=30.0)
    jitter_ratio: float = Field(default=0.1, ge=0.0, le=0.5)
    retry_after_cap_seconds: float = Field(default=5.0, ge=0.0, le=30.0)


class LLMRequestConfig(BaseModel):
    """Per-call generation preferences resolved through `ModelTierRouter`."""

    tier: ModelTier = ModelTier.FAST
    temperature: float = Field(default=0.7, ge=0.0, le=2.0)
    max_tokens: int | None = Field(default=None, ge=1)
    model_override: str | None = None
    timeout_seconds: float = Field(default=45.0, gt=0.0, le=300.0)
    system_prompt: str | None = None
    retry_policy: RetryPolicy = Field(default_factory=RetryPolicy)


class LLMStreamChunk(BaseModel):
    """Single streaming token/delta emitted by `LLMProvider.stream_chat`."""

    delta_text: str = ""
    finish_reason: str | None = None
    model: str
    provider: ProviderKind
    usage: dict[str, int] | None = None


class ProviderHealthReport(BaseModel):
    """Safe, secret-free provider readiness report."""

    provider: ProviderKind
    configured: bool
    requires_api_key: bool
    has_api_key: bool
    base_url: str
    active_models: dict[str, str]
    status: Literal["ready", "unconfigured", "degraded"]
    detail: str | None = None


class CognitiveTurnTelemetry(BaseModel):
    """Secret-free structured telemetry recorded per cognitive chat turn (`G3`)."""

    request_id: str
    provider: str
    model: str
    tier: str
    outcome: Literal["completed", "cancelled", "error"]
    retry_count: int = Field(default=0, ge=0)
    emitted_chunks: int = Field(default=0, ge=0)
    first_token_ms: float | None = Field(default=None, ge=0.0)
    total_ms: float = Field(default=0.0, ge=0.0)
    estimated_prompt_tokens: int = Field(default=0, ge=0)
    trimmed_turn_count: int = Field(default=0, ge=0)
    dropped_context_count: int = Field(default=0, ge=0)
    usage: dict[str, int] | None = None
    error_code: str | None = None
    status_code: int | None = None


def friendly_error_message(code: str, *, status_code: int | None = None) -> str:
    """Return a safe, concise user-facing error summary for known cognitive error codes."""
    mapping = {
        "missing_api_key": (
            "Add an API key in Settings -> Behavior or switch to a local provider."
        ),
        "authentication_failed": (
            "The AI provider rejected your API key. Check your credentials in Settings."
        ),
        "rate_limited": (
            "The AI provider rate-limited this request. Wait a moment and try again."
        ),
        "provider_timeout": (
            "The AI provider timed out before completing the response. Please try again."
        ),
        "upstream_unavailable": (
            "The AI provider is temporarily unavailable. Please try again shortly."
        ),
        "provider_transport_error": (
            "Connection to the AI provider was interrupted before completing."
        ),
        "request_cancelled": "Generation was cancelled.",
        "prompt_budget_exceeded": (
            "Your message exceeds the configured context budget. Try shortening it."
        ),
        "malformed_stream_chunk": (
            "Received a malformed streaming response from the AI provider."
        ),
    }
    if code in mapping:
        return mapping[code]
    if status_code == 429:
        return mapping["rate_limited"]
    if status_code in (401, 403):
        return mapping["authentication_failed"]
    if status_code == 504:
        return mapping["provider_timeout"]
    if status_code is not None and 500 <= status_code < 600:
        return mapping["upstream_unavailable"]
    return "Unable to complete the AI request. Check your provider settings and try again."


class LLMProviderError(RuntimeError):
    """Normalized cognitive provider exception with automatic secret scrubbing."""

    def __init__(
        self,
        code: str,
        message: str,
        *,
        status_code: int | None = None,
        retryable: bool = False,
        retry_after_seconds: float | None = None,
        user_message: str | None = None,
    ) -> None:
        cleaned = redact_secrets(message)
        super().__init__(cleaned)
        self.code = code
        self.message = cleaned
        self.status_code = status_code
        self.retryable = retryable
        self.retry_after_seconds = retry_after_seconds
        self.user_message = (
            redact_secrets(user_message)
            if user_message
            else friendly_error_message(code, status_code=status_code)
        )
