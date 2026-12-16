"""Provider-agnostic Cognitive Engine subsystem for ECHO (`PHASE-G G1`)."""

from echo_core.cognitive.prompt import (
    DEFAULT_ECHO_SYSTEM_PROMPT,
    AssembledPrompt,
    PromptAssembler,
    PromptBudget,
    PromptContextBlock,
    estimate_message_tokens,
    estimate_tokens,
)
from echo_core.cognitive.provider import LLMProvider
from echo_core.cognitive.providers import OpenAICompatibleProvider
from echo_core.cognitive.resilience import (
    ActiveCognitiveRequestRegistry,
    ResilientStreamMetrics,
    compute_backoff_delay,
    run_resilient_chat_stream,
)
from echo_core.cognitive.router import CognitiveRoutingConfig, ModelTierRouter
from echo_core.cognitive.types import (
    ChatMessage,
    ChatRole,
    CognitiveTurnTelemetry,
    LLMProviderError,
    LLMRequestConfig,
    LLMStreamChunk,
    ModelTier,
    ProviderHealthReport,
    ProviderKind,
    RetryPolicy,
    friendly_error_message,
)

__all__ = [
    "ActiveCognitiveRequestRegistry",
    "AssembledPrompt",
    "ChatMessage",
    "ChatRole",
    "CognitiveRoutingConfig",
    "CognitiveTurnTelemetry",
    "DEFAULT_ECHO_SYSTEM_PROMPT",
    "LLMProvider",
    "LLMProviderError",
    "LLMRequestConfig",
    "LLMStreamChunk",
    "ModelTier",
    "ModelTierRouter",
    "OpenAICompatibleProvider",
    "PromptAssembler",
    "PromptBudget",
    "PromptContextBlock",
    "ProviderHealthReport",
    "ProviderKind",
    "ResilientStreamMetrics",
    "RetryPolicy",
    "compute_backoff_delay",
    "estimate_message_tokens",
    "estimate_tokens",
    "friendly_error_message",
    "run_resilient_chat_stream",
]
