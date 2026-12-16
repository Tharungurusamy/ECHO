"""Conversation context assembly, token budgeting & prompt trimming (`PHASE-G G2`)."""

from __future__ import annotations

from collections.abc import Sequence

from pydantic import BaseModel, Field, model_validator

from echo_core.cognitive.types import ChatMessage, ChatRole, LLMProviderError

DEFAULT_ECHO_SYSTEM_PROMPT = (
    "You are ECHO, a friendly, quick-witted macOS desktop companion. "
    "Talk naturally like a helpful friend — warm, direct, and concise, never stiff or robotic."
)
MESSAGE_OVERHEAD_TOKENS = 4


class PromptContextBlock(BaseModel):
    """Prioritized supplemental context snippet injected into the system prompt."""

    label: str = Field(min_length=1)
    content: str
    priority: int = 0


class PromptBudget(BaseModel):
    """Token budget bounds separating input context from reserved generation output."""

    max_context_tokens: int = Field(default=4096, gt=0)
    reserved_output_tokens: int = Field(default=512, gt=0)

    @model_validator(mode="after")
    def _validate_positive_input_headroom(self) -> PromptBudget:
        if self.reserved_output_tokens >= self.max_context_tokens:
            raise ValueError(
                "reserved_output_tokens must be strictly less than max_context_tokens."
            )
        return self

    @property
    def available_input_tokens(self) -> int:
        """Maximum tokens available for assembled system, context, and turn messages."""
        return self.max_context_tokens - self.reserved_output_tokens


class AssembledPrompt(BaseModel):
    """Deterministic prompt assembly result with trimming and budget telemetry."""

    messages: list[ChatMessage]
    estimated_tokens: int = Field(ge=0)
    trimmed_turn_count: int = Field(default=0, ge=0)
    dropped_context_count: int = Field(default=0, ge=0)


def estimate_message_tokens(message: ChatMessage) -> int:
    """Deterministic ~4 chars/token heuristic plus fixed framing and optional image overhead."""
    text_tokens = max(1, (len(message.content) + 3) // 4) + MESSAGE_OVERHEAD_TOKENS
    image_tokens = 85 * len(message.images)
    return text_tokens + image_tokens


def estimate_tokens(messages: Sequence[ChatMessage]) -> int:
    """Estimate total input tokens across a sequence of `ChatMessage` instances."""
    return sum(estimate_message_tokens(message) for message in messages)


class PromptAssembler:
    """Assembles bounded prompts from system directives, context blocks, and chat turns.

    Budget enforcement policy:
    1. Always preserves the combined system message and the latest user message (or latest
       non-system message if no user message is present).
    2. Trims oldest prior conversation turns FIFO from the front until within budget.
    3. If still over budget, drops `context_blocks` starting from lowest `priority` first.
    4. Raises `LLMProviderError("prompt_budget_exceeded", ...)` if even the mandatory
       system message and latest turn exceed `available_input_tokens`.
    """

    def __init__(self, *, base_system_prompt: str = DEFAULT_ECHO_SYSTEM_PROMPT) -> None:
        cleaned = base_system_prompt.strip()
        self._base_system_prompt = cleaned or DEFAULT_ECHO_SYSTEM_PROMPT

    def assemble(
        self,
        messages: Sequence[ChatMessage],
        *,
        system_prompt: str | None = None,
        context_blocks: Sequence[PromptContextBlock] = (),
        budget: PromptBudget | None = None,
    ) -> AssembledPrompt:
        """Assemble and budget-fit a prompt ready for `ModelTierRouter.stream_chat`."""
        if not messages:
            raise LLMProviderError(
                "empty_messages",
                "Conversation messages cannot be empty.",
                status_code=400,
            )

        resolved_budget = budget or PromptBudget()
        available_tokens = resolved_budget.available_input_tokens

        caller_system_parts = [
            msg.content.strip()
            for msg in messages
            if msg.role is ChatRole.SYSTEM and msg.content.strip()
        ]
        turns = [msg for msg in messages if msg.role is not ChatRole.SYSTEM]
        if not turns:
            raise LLMProviderError(
                "empty_messages",
                "Conversation must include at least one non-system message.",
                status_code=400,
            )

        pinned_index = len(turns) - 1
        for idx in range(len(turns) - 1, -1, -1):
            if turns[idx].role is ChatRole.USER:
                pinned_index = idx
                break

        prior_turns = list(turns[:pinned_index])
        pinned_turn = turns[pinned_index]
        trailing_turns = list(turns[pinned_index + 1 :])

        system_sections = [self._base_system_prompt]
        if system_prompt and system_prompt.strip():
            system_sections.append(system_prompt.strip())
        system_sections.extend(caller_system_parts)

        def _build_system_message(blocks: Sequence[PromptContextBlock]) -> ChatMessage:
            sections = list(system_sections)
            for block in blocks:
                sections.append(f"[{block.label.strip()}]\n{block.content.strip()}")
            return ChatMessage(role=ChatRole.SYSTEM, content="\n\n".join(sections))

        mandatory_tokens = estimate_tokens([_build_system_message(()), pinned_turn])
        if mandatory_tokens > available_tokens:
            raise LLMProviderError(
                "prompt_budget_exceeded",
                (
                    f"Mandatory system prompt and latest turn require ~{mandatory_tokens} "
                    f"tokens, exceeding available input budget of {available_tokens} tokens."
                ),
                status_code=400,
            )

        valid_blocks = [
            (idx, block)
            for idx, block in enumerate(context_blocks)
            if block.content.strip() and block.label.strip()
        ]
        kept_blocks = [
            block
            for _, block in sorted(
                valid_blocks,
                key=lambda item: (-item[1].priority, item[0]),
            )
        ]
        kept_prior = list(prior_turns)
        kept_trailing = list(trailing_turns)

        def _current_messages() -> list[ChatMessage]:
            return [_build_system_message(kept_blocks), *kept_prior, pinned_turn, *kept_trailing]

        trimmed_turn_count = 0
        dropped_context_count = 0

        while kept_prior and estimate_tokens(_current_messages()) > available_tokens:
            kept_prior.pop(0)
            trimmed_turn_count += 1

        while kept_trailing and estimate_tokens(_current_messages()) > available_tokens:
            kept_trailing.pop(0)
            trimmed_turn_count += 1

        while kept_blocks and estimate_tokens(_current_messages()) > available_tokens:
            kept_blocks.pop()
            dropped_context_count += 1

        final_messages = _current_messages()
        return AssembledPrompt(
            messages=final_messages,
            estimated_tokens=estimate_tokens(final_messages),
            trimmed_turn_count=trimmed_turn_count,
            dropped_context_count=dropped_context_count,
        )
