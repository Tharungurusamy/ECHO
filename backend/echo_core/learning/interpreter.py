"""Hybrid deterministic + optional fast-LLM `FeedbackInterpreter` (`PHASE-J J1`)."""

from __future__ import annotations

import re
from typing import Literal

from pydantic import BaseModel, Field

from echo_core.cognitive.router import ModelTierRouter
from echo_core.cognitive.types import ChatMessage, ChatRole, LLMRequestConfig, ModelTier
from echo_core.learning.types import (
    DesktopFeedbackInput,
    FeedbackEvent,
    FeedbackTargetDomain,
    FeedbackType,
    InterpretationResult,
    TaskOutcomeInput,
    clamp_signed_unit,
    clamp_unit,
)
from echo_core.logging_utils import redact_secrets

_SENSITIVE_PATTERNS = (
    re.compile(r"sk-[A-Za-z0-9_\-]{8,}"),
    re.compile(r"AIza[A-Za-z0-9_\-]{8,}"),
    re.compile(r"(?i)\bbearer\s+[A-Za-z0-9._\-]{8,}"),
    re.compile(r"(?i)(?:api[_-]?key|password|passwd|secret|token)\s*[=:]\s*\S+"),
)


def _contains_secret(text: str) -> bool:
    if redact_secrets(text) != text:
        return True
    return any(pattern.search(text) for pattern in _SENSITIVE_PATTERNS)

_NON_FEEDBACK_CHATTER: frozenset[str] = frozenset(
    {
        "hi",
        "hello",
        "hey",
        "yo",
        "ok",
        "okay",
        "k",
        "cool",
        "nice",
        "thanks",
        "thank you",
        "thx",
        "ty",
        "got it",
        "sounds good",
        "bye",
        "goodbye",
        "morning",
        "good morning",
        "good night",
    }
)

_BEHAVIOUR_RULES: tuple[tuple[re.Pattern[str], str, float, float, str], ...] = (
    (
        re.compile(
            r"\b(?:stop|don't|do not|quit|never)\b.*"
            r"\b(?:follow(?:ing)?|chas(?:e|ing)|watch(?:ing)?)\b.*\b(?:cursor|mouse|pointer)\b",
            re.IGNORECASE,
        ),
        "cursor_gaze",
        -0.9,
        0.94,
        "Disable or reduce cursor gaze following",
    ),
    (
        re.compile(
            r"\b(?:stop|don't|do not|quit|less|stay still)\b.*"
            r"\b(?:wander(?:ing)?|mov(?:e|ing)|walk(?:ing)?|roam(?:ing)?)\b",
            re.IGNORECASE,
        ),
        "wander",
        -0.85,
        0.92,
        "Reduce autonomous wandering",
    ),
    (
        re.compile(
            r"\b(?:stay still|don't move|remain calm|be quiet)\b.*"
            r"\b(?:coding|typing|focus|working)\b",
            re.IGNORECASE,
        ),
        "wander",
        -0.85,
        0.9,
        "Suppress autonomous movement during focused work",
    ),
    (
        re.compile(
            r"\b(?:wander|move around|explore)\b.*\b(?:more|often)\b",
            re.IGNORECASE,
        ),
        "wander",
        0.75,
        0.88,
        "Increase autonomous wandering frequency",
    ),
    (
        re.compile(
            r"\b(?:stop|don't|do not|less)\b.*\b(?:greet(?:ing)?|waving|interrupt(?:ing)?)\b",
            re.IGNORECASE,
        ),
        "greet",
        -0.8,
        0.9,
        "Reduce unsolicited greetings or interruptions",
    ),
)

_PREF_RULES: tuple[tuple[re.Pattern[str], str, str, float, float], ...] = (
    (
        re.compile(
            r"\b(?:be\s+(?:more\s+)?concise|keep\s+(?:it|answers?|replies)\s+(?:brief|short|concise)|shorter\s+(?:answers?|replies))\b",
            re.IGNORECASE,
        ),
        "response_brevity",
        "Keep answers concise and brief",
        0.92,
        0.94,
    ),
    (
        re.compile(
            r"\b(?:be\s+(?:more\s+)?detailed|give\s+(?:more\s+)?detail|explain\s+in\s+depth|longer\s+explanations)\b",
            re.IGNORECASE,
        ),
        "response_detail",
        "Provide detailed in-depth explanations",
        0.9,
        0.91,
    ),
    (
        re.compile(
            r"\b(?:always\s+use|prefer|switch\s+to)\s+(bullet\s+points?|numbered\s+lists?|code\s+blocks?|examples?)\b",
            re.IGNORECASE,
        ),
        "formatting_style",
        "Prefer structured formatting as requested",
        0.9,
        0.9,
    ),
    (
        re.compile(
            r"\b(?:stop|don't|do not|never)\s+us(?:e|ing)\s+(emojis?|jargon|filler)\b",
            re.IGNORECASE,
        ),
        "style_avoidance",
        "Avoid disallowed formatting/tone",
        -0.9,
        0.92,
    ),
    (
        re.compile(
            r"\b(?:from\s+now\s+on|always|please)\s+(?:respond|reply|answer|speak|write)\s+in\s+([A-Za-z]+)\b",
            re.IGNORECASE,
        ),
        "response_language",
        "Follow explicit language preference",
        0.9,
        0.92,
    ),
)

_CORRECTION_PATTERNS: tuple[re.Pattern[str], ...] = (
    re.compile(
        r"^(?:actually|no|correction|sorry|fyi)[,:]?\s+(?:i|my|we)\s+(.+)$",
        re.IGNORECASE,
    ),
    re.compile(
        r"\bnot\s+[^,.!?;]+,\s*(?:it'?s|it is|i'?m|i am|we use|use)\s+(.+)$",
        re.IGNORECASE,
    ),
    re.compile(
        r"\bi\s+(?:switched|moved|changed|migrated)\s+(?:from\s+[^,.!?;]+\s+)?to\s+([^.!?;]+)",
        re.IGNORECASE,
    ),
    re.compile(
        r"\bmy\s+(name|city|role|editor|language|framework|os|timezone)\s+is\s+([^.!?;]+)",
        re.IGNORECASE,
    ),
)

_TASK_WORKED_RE = re.compile(
    r"\bthat\s+(?:script|command|fix|tool|workflow|solution)\s+(?:worked|succeeded)\b",
    re.IGNORECASE,
)
_TASK_FAILED_RE = re.compile(
    r"\bthat\s+(?:script|command|fix|tool|workflow|solution)\s+"
    r"(?:failed|broke|did not work|didn't work)\b",
    re.IGNORECASE,
)


class _LLMFeedbackSchema(BaseModel):
    is_feedback: bool = True
    feedback_type: Literal[
        "explicit_correction",
        "explicit_preference",
        "implicit_dismissal",
        "task_outcome",
    ] = "explicit_preference"
    target_domain: Literal["preference", "semantic", "behaviour", "task", "none"] = "preference"
    extracted_key: str | None = Field(default=None, max_length=120)
    extracted_value: str | None = Field(default=None, max_length=320)
    polarity: float = Field(default=0.0, ge=-1.0, le=1.0)
    confidence: float = Field(default=0.75, ge=0.0, le=1.0)
    summary: str = Field(default="", max_length=240)


class FeedbackInterpreter:
    """Classifies explicit/implicit user feedback with deterministic rules + fast-LLM fallback."""

    _SYSTEM_PROMPT = (
        "Classify user feedback into one structured JSON object with fields: "
        "is_feedback (bool), feedback_type ('explicit_correction'|'explicit_preference'|"
        "'implicit_dismissal'|'task_outcome'), target_domain ('preference'|'semantic'|'behaviour'|"
        "'task'|'none'), extracted_key, extracted_value, polarity (-1..1), confidence (0..1), "
        "summary. Classify non-feedback questions or chatter as is_feedback=false."
    )

    def __init__(self, router: ModelTierRouter | None = None) -> None:
        self._router = router

    def interpret_text_rules(
        self,
        text: str,
        *,
        source: str = "chat_turn",
        context: dict[str, object] | None = None,
    ) -> InterpretationResult:
        """Run fast deterministic rule classification with zero network/LLM calls."""
        cleaned = " ".join(text.strip().split())
        if not cleaned:
            return InterpretationResult(
                matched=False,
                events=(),
                used_llm=False,
                skipped_reason="empty_text",
            )
        if _contains_secret(cleaned):
            return InterpretationResult(
                matched=False,
                events=(),
                used_llm=False,
                skipped_reason="secret_rejected",
            )
        lowered_bare = re.sub(r"[^\w\s]+", "", cleaned.lower()).strip()
        if lowered_bare in _NON_FEEDBACK_CHATTER:
            return InterpretationResult(
                matched=False,
                events=(),
                used_llm=False,
                skipped_reason="non_feedback_chatter",
            )

        ctx = dict(context or {})
        safe_summary = redact_secrets(cleaned[:220])

        # 1. Task outcome textual cues.
        if _TASK_FAILED_RE.search(cleaned):
            return InterpretationResult(
                matched=True,
                events=(
                    FeedbackEvent(
                        feedback_type="task_outcome",
                        target_domain="task",
                        source=source,
                        signal_summary=safe_summary,
                        extracted_key="last_task",
                        extracted_value="failed",
                        polarity=-0.9,
                        confidence=0.9,
                        classifier_method="deterministic_rule",
                        context=ctx,
                    ),
                ),
                used_llm=False,
            )
        if _TASK_WORKED_RE.search(cleaned):
            return InterpretationResult(
                matched=True,
                events=(
                    FeedbackEvent(
                        feedback_type="task_outcome",
                        target_domain="task",
                        source=source,
                        signal_summary=safe_summary,
                        extracted_key="last_task",
                        extracted_value="succeeded",
                        polarity=0.9,
                        confidence=0.9,
                        classifier_method="deterministic_rule",
                        context=ctx,
                    ),
                ),
                used_llm=False,
            )

        # 2. Explicit desktop behaviour preferences (before communication style).
        for pattern, key, polarity, conf, desc in _BEHAVIOUR_RULES:
            if pattern.search(cleaned):
                return InterpretationResult(
                    matched=True,
                    events=(
                        FeedbackEvent(
                            feedback_type="explicit_preference",
                            target_domain="behaviour",
                            source=source,
                            signal_summary=safe_summary,
                            extracted_key=key,
                            extracted_value=desc,
                            polarity=polarity,
                            confidence=conf,
                            classifier_method="deterministic_rule",
                            context=ctx,
                        ),
                    ),
                    used_llm=False,
                )

        # 3. Explicit communication / response preferences.
        for pattern, key, default_val, polarity, conf in _PREF_RULES:
            match = pattern.search(cleaned)
            if match:
                extracted_val = default_val
                if match.lastindex and match.lastindex >= 1:
                    captured = match.group(1).strip()
                    if key == "style_avoidance":
                        extracted_val = f"Avoid using {captured}"
                    elif key == "response_language":
                        extracted_val = f"Respond in {captured}"
                    else:
                        extracted_val = f"Prefer {captured}"
                return InterpretationResult(
                    matched=True,
                    events=(
                        FeedbackEvent(
                            feedback_type="explicit_preference",
                            target_domain="preference",
                            source=source,
                            signal_summary=safe_summary,
                            extracted_key=key,
                            extracted_value=extracted_val,
                            polarity=polarity,
                            confidence=conf,
                            classifier_method="deterministic_rule",
                            context=ctx,
                        ),
                    ),
                    used_llm=False,
                )

        # 4. Explicit factual corrections -> semantic domain.
        for pattern in _CORRECTION_PATTERNS:
            match = pattern.search(cleaned)
            if match:
                if match.lastindex and match.lastindex >= 2:
                    key = match.group(1).strip().lower()
                    val = match.group(2).strip()
                else:
                    key = "user_fact"
                    val = match.group(1).strip() if match.lastindex else cleaned
                return InterpretationResult(
                    matched=True,
                    events=(
                        FeedbackEvent(
                            feedback_type="explicit_correction",
                            target_domain="semantic",
                            source=source,
                            signal_summary=safe_summary,
                            extracted_key=key,
                            extracted_value=redact_secrets(val[:220]),
                            polarity=0.0,
                            confidence=0.88,
                            classifier_method="deterministic_rule",
                            context=ctx,
                        ),
                    ),
                    used_llm=False,
                )

        return InterpretationResult(
            matched=False,
            events=(),
            used_llm=False,
            skipped_reason="no_deterministic_match",
        )

    async def interpret_text_async(
        self,
        text: str,
        *,
        source: str = "chat_turn",
        context: dict[str, object] | None = None,
        allow_llm_fallback: bool = True,
    ) -> InterpretationResult:
        """Classify text using deterministic rules first, falling back to `ModelTier.FAST`."""
        deterministic = self.interpret_text_rules(text, source=source, context=context)
        if deterministic.matched or deterministic.skipped_reason in (
            "empty_text",
            "secret_rejected",
            "non_feedback_chatter",
        ):
            return deterministic

        cleaned = " ".join(text.strip().split())
        if not allow_llm_fallback or self._router is None or cleaned.endswith("?"):
            return deterministic

        # Only invoke fast LLM when provider credentials are actually configured.
        health = await self._router.health(verify_network=False)
        if not health.configured:
            return deterministic

        parsed = await self._router.generate_structured(
            [
                ChatMessage(role=ChatRole.SYSTEM, content=self._SYSTEM_PROMPT),
                ChatMessage(role=ChatRole.USER, content=cleaned),
            ],
            _LLMFeedbackSchema,
            config=LLMRequestConfig(
                tier=ModelTier.FAST,
                temperature=0.1,
                max_output_tokens=220,
            ),
        )
        if not parsed.is_feedback or parsed.target_domain == "none":
            return InterpretationResult(
                matched=False,
                events=(),
                used_llm=True,
                skipped_reason="llm_non_feedback",
            )

        summary_text = redact_secrets((parsed.summary or cleaned)[:220])
        if _contains_secret(summary_text) or (
            parsed.extracted_value and _contains_secret(parsed.extracted_value)
        ):
            return InterpretationResult(
                matched=False,
                events=(),
                used_llm=True,
                skipped_reason="secret_rejected",
            )

        event = FeedbackEvent(
            feedback_type=parsed.feedback_type,
            target_domain=parsed.target_domain,
            source=source,
            signal_summary=summary_text,
            extracted_key=parsed.extracted_key,
            extracted_value=(
                redact_secrets(parsed.extracted_value) if parsed.extracted_value else None
            ),
            polarity=clamp_signed_unit(parsed.polarity),
            confidence=clamp_unit(parsed.confidence),
            classifier_method="llm_fast",
            context=dict(context or {}),
        )
        return InterpretationResult(matched=True, events=(event,), used_llm=True)

    def interpret_desktop_signal(
        self,
        signal: DesktopFeedbackInput,
        *,
        source: str = "desktop_signal",
    ) -> FeedbackEvent:
        """Translate a pure-Swift desktop dismissal signal into a `FeedbackEvent`."""
        behaviour = signal.related_behaviour.strip() or "unknown"
        cue = signal.cue_kind.strip() or "implicit_dismissal"
        elapsed = max(0.0, float(signal.elapsed_seconds))
        summary = f"{cue} on '{behaviour}' after {elapsed:.2f}s ({signal.context_category})"
        ctx = {
            "cue_kind": cue,
            "related_behaviour": behaviour,
            "elapsed_seconds": round(elapsed, 3),
            "context_category": signal.context_category,
            **signal.metadata,
        }
        return FeedbackEvent(
            feedback_type="implicit_dismissal",
            target_domain="behaviour",
            source=source,
            signal_summary=summary,
            extracted_key=behaviour,
            extracted_value=cue,
            polarity=clamp_signed_unit(signal.polarity, default=-0.7),
            confidence=clamp_unit(signal.confidence, default=0.65),
            classifier_method="desktop_detector",
            context=ctx,
        )

    def interpret_task_outcome(
        self,
        outcome: TaskOutcomeInput,
        *,
        source: str = "task_runner",
    ) -> FeedbackEvent:
        """Translate structured task completion or failure into `task_outcome`."""
        name = outcome.task_name.strip() or "task"
        status_word = "succeeded" if outcome.succeeded else "failed"
        safe_detail = redact_secrets(outcome.detail.strip()[:180])
        summary = f"Task '{name}' {status_word}" + (f": {safe_detail}" if safe_detail else "")
        return FeedbackEvent(
            feedback_type="task_outcome",
            target_domain="task",
            source=source,
            signal_summary=summary,
            extracted_key=name,
            extracted_value=status_word,
            polarity=1.0 if outcome.succeeded else -1.0,
            confidence=clamp_unit(outcome.confidence, default=0.92),
            classifier_method="deterministic_rule",
            context=dict(outcome.metadata),
        )


def classify_feedback_type(event: FeedbackEvent) -> FeedbackType:
    """Return validated `FeedbackType` literal cleanly."""
    return event.feedback_type


def target_domain_for_event(event: FeedbackEvent) -> FeedbackTargetDomain:
    """Return validated `FeedbackTargetDomain` literal cleanly."""
    return event.target_domain


__all__ = [
    "FeedbackInterpreter",
    "classify_feedback_type",
    "target_domain_for_event",
]
