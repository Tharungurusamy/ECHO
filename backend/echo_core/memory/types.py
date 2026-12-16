"""Typed records and lifecycle DTOs for ECHO's 5-type Memory Engine (`PHASE-H H1`)."""

from __future__ import annotations

from dataclasses import dataclass
from typing import Any, Literal

MemoryType = Literal[
    "session_turn",
    "episodic",
    "semantic",
    "preference",
    "procedural",
]

TurnRole = Literal["system", "user", "assistant"]


@dataclass(frozen=True, slots=True)
class SessionTurnRecord:
    """Short-term working-memory conversation turn persisted cleanly across restarts."""

    id: int
    session_id: str
    role: str
    content: str
    token_count: int
    source: str
    confidence: float
    importance: float
    created_at: str
    last_accessed_at: str
    expires_at: str | None
    superseded_by: int | None
    user_pinned: bool
    metadata: dict[str, Any]


@dataclass(frozen=True, slots=True)
class EpisodicMemoryRecord:
    """Time-anchored episodic summary memory record."""

    id: int
    summary: str
    context_tags: tuple[str, ...]
    source: str
    confidence: float
    importance: float
    created_at: str
    last_accessed_at: str
    expires_at: str | None
    superseded_by: int | None
    user_pinned: bool
    metadata: dict[str, Any]


@dataclass(frozen=True, slots=True)
class SemanticMemoryRecord:
    """Durable factual/conceptual semantic memory record."""

    id: int
    subject: str
    fact: str
    category: str
    source: str
    confidence: float
    importance: float
    created_at: str
    last_accessed_at: str
    expires_at: str | None
    superseded_by: int | None
    user_pinned: bool
    metadata: dict[str, Any]


@dataclass(frozen=True, slots=True)
class PreferenceMemoryRecord:
    """Scoped user preference key-value record."""

    id: int
    scope: str
    pref_key: str
    pref_value: str
    priority: int
    source: str
    confidence: float
    importance: float
    created_at: str
    last_accessed_at: str
    expires_at: str | None
    superseded_by: int | None
    user_pinned: bool
    metadata: dict[str, Any]


@dataclass(frozen=True, slots=True)
class ProceduralMemoryRecord:
    """Learned reusable workflow / procedural pattern record."""

    id: int
    title: str
    trigger_pattern: str
    steps: tuple[str, ...]
    success_count: int
    failure_count: int
    last_verified_at: str | None
    source: str
    confidence: float
    importance: float
    created_at: str
    last_accessed_at: str
    expires_at: str | None
    superseded_by: int | None
    user_pinned: bool
    metadata: dict[str, Any]


@dataclass(frozen=True, slots=True)
class MemorySearchHit:
    """Ranked FTS5 lexical match across active episodic/semantic memories."""

    memory_type: Literal["episodic", "semantic"]
    record_id: int
    rank_score: float
    preview: str
    importance: float
    confidence: float
    last_accessed_at: str


@dataclass(frozen=True, slots=True)
class ExpirationSweepReport:
    """Per-table counts removed during a transactional expiration sweep."""

    deleted_by_table: dict[str, int]
    total_deleted: int
    swept_at: str
