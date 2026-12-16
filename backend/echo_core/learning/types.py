"""Typed domain contracts for ECHO Rapid Learning feedback & audit store (`PHASE-J J1`)."""

from __future__ import annotations

import math
import uuid
from dataclasses import dataclass, field
from typing import Any, Literal

MAX_RAPID_LEARNING_DELTA: float = 0.5

FeedbackType = Literal[
    "explicit_correction",
    "explicit_preference",
    "implicit_dismissal",
    "task_outcome",
]
FeedbackTargetDomain = Literal["preference", "semantic", "behaviour", "task", "none"]
ClassifierMethod = Literal["deterministic_rule", "llm_fast", "desktop_detector"]

VALID_FEEDBACK_TYPES: frozenset[str] = frozenset(
    {
        "explicit_correction",
        "explicit_preference",
        "implicit_dismissal",
        "task_outcome",
    }
)
VALID_TARGET_DOMAINS: frozenset[str] = frozenset(
    {"preference", "semantic", "behaviour", "task", "none"}
)
VALID_CLASSIFIER_METHODS: frozenset[str] = frozenset(
    {"deterministic_rule", "llm_fast", "desktop_detector"}
)


def clamp_unit(value: float, *, default: float = 0.0) -> float:
    """Clamp a value into ``[0.0, 1.0]`` safely replacing non-finite numbers."""
    try:
        numeric = float(value)
    except (TypeError, ValueError):
        return default
    if numeric != numeric:  # NaN check
        return default
    return max(0.0, min(1.0, numeric))


def clamp_signed_unit(value: float, *, default: float = 0.0) -> float:
    """Clamp polarity into ``[-1.0, 1.0]`` safely replacing non-finite numbers."""
    try:
        numeric = float(value)
    except (TypeError, ValueError):
        return default
    if numeric != numeric:
        return default
    return max(-1.0, min(1.0, numeric))


def clamp_policy_delta(value: float, *, default: float = 0.0) -> float:
    """Clamp Stage 3 rapid-learning deltas strictly into ``[-0.5, +0.5]`` (`J2`)."""
    try:
        numeric = float(value)
    except (TypeError, ValueError):
        return default
    if not math.isfinite(numeric):
        return default
    return round(max(-MAX_RAPID_LEARNING_DELTA, min(MAX_RAPID_LEARNING_DELTA, numeric)), 4)


def normalize_context_scope(raw_scope: str | None) -> str:
    """Normalize context scopes identically to Swift `BehaviourPolicyDelta` (`J2`)."""
    cleaned = (raw_scope or "").strip().lower()
    mapping = {
        "": "global",
        "*": "global",
        "all": "global",
        "global": "global",
        "coding": "development",
        "code": "development",
        "ide": "development",
        "programming": "development",
        "web": "browser",
        "browsing": "browser",
        "chat": "communication",
        "messaging": "communication",
        "docs": "documentation",
        "reading": "documentation",
    }
    return mapping.get(cleaned, cleaned)


def normalize_policy_target_key(raw_key: str | None) -> str:
    """Normalize rapid-learning behaviour target keys (`J2`)."""
    cleaned = (raw_key or "").strip().lower()
    aliases = {
        "dragged_shortly_after_wander": "wander",
        "wander_interrupted_by_user": "wander",
        "dragged_shortly_after_look_around": "look_around",
        "ambient_cue": "look_around",
        "ambient_cues": "look_around",
        "lookaround": "look_around",
        "cancelled_proactive_prompt": "greet",
    }
    return aliases.get(cleaned, cleaned)


@dataclass(frozen=True, slots=True)
class FeedbackEvent:
    """Normalized candidate feedback signal prior to or ready for audit logging (`J1`)."""

    feedback_type: FeedbackType
    target_domain: FeedbackTargetDomain
    source: str
    signal_summary: str
    confidence: float
    polarity: float = 0.0
    extracted_key: str | None = None
    extracted_value: str | None = None
    classifier_method: ClassifierMethod = "deterministic_rule"
    applied: bool = False
    before_state: dict[str, Any] = field(default_factory=dict)
    after_state: dict[str, Any] = field(default_factory=dict)
    context: dict[str, Any] = field(default_factory=dict)
    event_uid: str = field(default_factory=lambda: f"fb_{uuid.uuid4().hex[:16]}")

    def __post_init__(self) -> None:
        if self.feedback_type not in VALID_FEEDBACK_TYPES:
            raise ValueError(f"Unsupported feedback_type '{self.feedback_type}'")
        if self.target_domain not in VALID_TARGET_DOMAINS:
            raise ValueError(f"Unsupported target_domain '{self.target_domain}'")
        if self.classifier_method not in VALID_CLASSIFIER_METHODS:
            raise ValueError(f"Unsupported classifier_method '{self.classifier_method}'")
        object.__setattr__(self, "confidence", round(clamp_unit(self.confidence), 4))
        object.__setattr__(self, "polarity", round(clamp_signed_unit(self.polarity), 4))
        object.__setattr__(self, "source", self.source.strip() or "unknown")
        object.__setattr__(self, "signal_summary", self.signal_summary.strip() or "(empty)")


@dataclass(frozen=True, slots=True)
class LearningEventRecord:
    """Persisted row from SQLite `learning_events` audit table (`J1`)."""

    id: int
    event_uid: str
    feedback_type: FeedbackType
    target_domain: FeedbackTargetDomain
    source: str
    signal_summary: str
    extracted_key: str | None
    extracted_value: str | None
    polarity: float
    confidence: float
    classifier_method: ClassifierMethod
    applied: bool
    before_state: dict[str, Any]
    after_state: dict[str, Any]
    context: dict[str, Any]
    created_at: str
    reverted_at: str | None = None


@dataclass(frozen=True, slots=True)
class DesktopFeedbackInput:
    """Structured implicit desktop cue emitted by `EchoBehaviour` / `EchoApp` (`J1`)."""

    cue_kind: str
    related_behaviour: str
    elapsed_seconds: float = 1.0
    context_category: str = "unknown"
    confidence: float = 0.65
    polarity: float = -0.7
    metadata: dict[str, Any] = field(default_factory=dict)


@dataclass(frozen=True, slots=True)
class TaskOutcomeInput:
    """Structured task execution outcome signal (`J1`)."""

    task_name: str
    succeeded: bool
    detail: str = ""
    confidence: float = 0.92
    metadata: dict[str, Any] = field(default_factory=dict)


@dataclass(frozen=True, slots=True)
class PolicyDeltaRecord:
    """Active/reverted Stage 3 behaviour policy delta stored in SQLite (`J2`)."""

    id: int
    delta_uid: str
    target_key: str
    context_scope: str
    delta: float
    source_event_id: int | None
    active: bool
    created_at: str
    updated_at: str
    reverted_at: str | None = None


@dataclass(frozen=True, slots=True)
class InterpretationResult:
    """Result returned by `FeedbackInterpreter` classifying natural/desktop signals."""

    matched: bool
    events: tuple[FeedbackEvent, ...]
    used_llm: bool
    skipped_reason: str | None = None


__all__ = [
    "MAX_RAPID_LEARNING_DELTA",
    "VALID_CLASSIFIER_METHODS",
    "VALID_FEEDBACK_TYPES",
    "VALID_TARGET_DOMAINS",
    "ClassifierMethod",
    "DesktopFeedbackInput",
    "FeedbackEvent",
    "FeedbackTargetDomain",
    "FeedbackType",
    "InterpretationResult",
    "LearningEventRecord",
    "PolicyDeltaRecord",
    "TaskOutcomeInput",
    "clamp_policy_delta",
    "clamp_signed_unit",
    "clamp_unit",
    "normalize_context_scope",
    "normalize_policy_target_key",
]
