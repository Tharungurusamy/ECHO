"""Unified cognitive memory recall ranking & PromptAssembler context packing (`H4`)."""

from __future__ import annotations

import re
from collections.abc import Sequence
from dataclasses import dataclass
from datetime import datetime, timezone
from typing import Any

from echo_core.cognitive.prompt import PromptContextBlock
from echo_core.memory.preferences import PreferenceMemory
from echo_core.memory.procedural import ProceduralMemory
from echo_core.memory.repository import MemoryRepository
from echo_core.memory.types import (
    EpisodicMemoryRecord,
    MemoryType,
    ProceduralMemoryRecord,
    SemanticMemoryRecord,
)

_TOKEN_RE = re.compile(r"[a-z0-9_]+")


def _tokenize(text: str) -> set[str]:
    return {tok for tok in _TOKEN_RE.findall(text.lower()) if len(tok) >= 2}


def _tokens_match(a: str, b: str) -> bool:
    if a == b:
        return True
    if a.rstrip("s") == b.rstrip("s") and len(a) >= 3 and len(b) >= 3:
        return True
    return len(a) >= 5 and len(b) >= 5 and a[:5] == b[:5]


def _coverage(query_tokens: set[str], doc_tokens: set[str]) -> float:
    if not query_tokens or not doc_tokens:
        return 0.0
    matched = sum(1 for q in query_tokens if any(_tokens_match(q, d) for d in doc_tokens))
    return matched / len(query_tokens)


def _parse_utc_iso(value: str | datetime | None) -> datetime | None:
    if value is None:
        return None
    if isinstance(value, datetime):
        return (
            value.astimezone(timezone.utc)
            if value.tzinfo is not None
            else value.replace(tzinfo=timezone.utc)
        )
    text = str(value).strip()
    if not text:
        return None
    if text.endswith("Z"):
        text = text[:-1] + "+00:00"
    try:
        parsed = datetime.fromisoformat(text)
    except ValueError:
        return None
    return (
        parsed.astimezone(timezone.utc)
        if parsed.tzinfo is not None
        else parsed.replace(tzinfo=timezone.utc)
    )


def _clamp01(value: float) -> float:
    return min(1.0, max(0.0, float(value)))


@dataclass(frozen=True, slots=True)
class RecallWeights:
    """Deterministic blending weights combining recency, importance, relevance, and pins."""

    recency: float = 0.25
    importance: float = 0.30
    relevance: float = 0.45
    pin_bonus: float = 0.15
    recency_half_life_days: float = 7.0


@dataclass(frozen=True, slots=True)
class RecalledMemoryItem:
    """Single ranked memory surfaced by `MemoryRecallEngine`."""

    memory_type: MemoryType
    record_id: int
    score: float
    recency_score: float
    importance_score: float
    relevance_score: float
    title: str
    content: str
    source: str
    confidence: float
    importance: float
    user_pinned: bool
    created_at: str
    last_accessed_at: str
    metadata: dict[str, Any]


class MemoryRecallEngine:
    """Ranks active episodic, semantic, and procedural memories by multi-factor score."""

    def __init__(
        self,
        repository: MemoryRepository,
        *,
        preference_memory: PreferenceMemory | None = None,
        procedural_memory: ProceduralMemory | None = None,
        weights: RecallWeights = RecallWeights(),
    ) -> None:
        self.repository = repository
        self.preference_memory = preference_memory or PreferenceMemory(repository)
        self.procedural_memory = procedural_memory or ProceduralMemory(repository)
        self.weights = weights

    def compute_recency_score(
        self,
        last_accessed_at: str,
        *,
        now: datetime | str | None = None,
    ) -> float:
        ref = _parse_utc_iso(now) or datetime.now(timezone.utc)
        ts = _parse_utc_iso(last_accessed_at)
        if ts is None:
            return 0.5
        age_days = max(0.0, (ref - ts).total_seconds() / 86400.0)
        half_life = max(0.1, float(self.weights.recency_half_life_days))
        return _clamp01(0.5 ** (age_days / half_life))

    def recall(
        self,
        query: str,
        *,
        max_memories: int = 8,
        include_episodic: bool = True,
        include_semantic: bool = True,
        include_procedural: bool = True,
        touch_accessed: bool = True,
        now: datetime | str | None = None,
    ) -> list[RecalledMemoryItem]:
        """Retrieve and rank memories deterministically across active stores."""
        clamped_limit = min(max(1, int(max_memories)), 50)
        cleaned_query = query.strip()
        query_lower = cleaned_query.lower()
        query_tokens = _tokenize(cleaned_query)

        bm25_scores: dict[tuple[str, int], float] = {}
        if cleaned_query and (include_episodic or include_semantic):
            hits = self.repository.search_lexical(
                cleaned_query,
                include_episodic=include_episodic,
                include_semantic=include_semantic,
                limit=100,
                now=now,
            )
            if hits:
                # SQLite FTS5 `bm25()` returns smaller (more negative) values for better matches.
                raw_ranks = [-hit.rank_score for hit in hits]
                min_r = min(raw_ranks)
                max_r = max(raw_ranks)
                span = max(1e-6, max_r - min_r)
                for hit, rank_val in zip(hits, raw_ranks):
                    norm = 0.60 + 0.40 * ((rank_val - min_r) / span) if max_r > min_r else 0.85
                    bm25_scores[(hit.memory_type, hit.record_id)] = _clamp01(norm)

        candidates: list[RecalledMemoryItem] = []

        def _lexical_relevance(text: str, fts_key: tuple[str, int] | None) -> float:
            fts_val = bm25_scores.get(fts_key, 0.0) if fts_key is not None else 0.0
            if not cleaned_query:
                return 0.5
            text_lower = text.lower()
            text_tokens = _tokenize(text)
            coverage = _coverage(query_tokens, text_tokens)
            substr = 0.85 if query_lower and query_lower in text_lower else 0.0
            return _clamp01(max(fts_val, coverage, substr))

        def _append_candidate(
            *,
            memory_type: MemoryType,
            record_id: int,
            title: str,
            content: str,
            search_text: str,
            source: str,
            confidence: float,
            importance: float,
            user_pinned: bool,
            created_at: str,
            last_accessed_at: str,
            metadata: dict[str, Any],
            fts_key: tuple[str, int] | None = None,
            extra_relevance: float = 0.0,
        ) -> None:
            relevance = max(
                _lexical_relevance(search_text, fts_key),
                _clamp01(extra_relevance),
            )
            if cleaned_query and relevance <= 0.0:
                return
            recency = self.compute_recency_score(last_accessed_at, now=now)
            imp = _clamp01(importance)
            pin = self.weights.pin_bonus if user_pinned else 0.0
            total = (
                self.weights.recency * recency
                + self.weights.importance * imp
                + self.weights.relevance * relevance
                + pin
            )
            candidates.append(
                RecalledMemoryItem(
                    memory_type=memory_type,
                    record_id=record_id,
                    score=round(total, 4),
                    recency_score=round(recency, 4),
                    importance_score=round(imp, 4),
                    relevance_score=round(relevance, 4),
                    title=title,
                    content=content,
                    source=source,
                    confidence=confidence,
                    importance=importance,
                    user_pinned=user_pinned,
                    created_at=created_at,
                    last_accessed_at=last_accessed_at,
                    metadata=metadata,
                )
            )

        if include_semantic:
            for sem in self.repository.list_active_semantic(limit=200, now=now):
                _append_candidate(
                    memory_type="semantic",
                    record_id=sem.id,
                    title=f"{sem.subject} ({sem.category})",
                    content=f"{sem.subject}: {sem.fact}",
                    search_text=f"{sem.subject} {sem.fact} {sem.category}",
                    source=sem.source,
                    confidence=sem.confidence,
                    importance=sem.importance,
                    user_pinned=sem.user_pinned,
                    created_at=sem.created_at,
                    last_accessed_at=sem.last_accessed_at,
                    metadata=sem.metadata,
                    fts_key=("semantic", sem.id),
                )

        if include_episodic:
            for epi in self.repository.list_active_episodic(limit=200, now=now):
                tags = ", ".join(epi.context_tags)
                content = f"{epi.summary} [tags: {tags}]" if tags else epi.summary
                _append_candidate(
                    memory_type="episodic",
                    record_id=epi.id,
                    title="Episodic Summary",
                    content=content,
                    search_text=f"{epi.summary} {tags}",
                    source=epi.source,
                    confidence=epi.confidence,
                    importance=epi.importance,
                    user_pinned=epi.user_pinned,
                    created_at=epi.created_at,
                    last_accessed_at=epi.last_accessed_at,
                    metadata=epi.metadata,
                    fts_key=("episodic", epi.id),
                )

        if include_procedural:
            for proc in self.procedural_memory.list_procedures(limit=200, now=now):
                steps_joined = " -> ".join(proc.steps)
                trigger_lower = proc.trigger_pattern.lower()
                extra_rel = (
                    0.95
                    if (trigger_lower and query_lower and trigger_lower in query_lower)
                    else 0.0
                )
                _append_candidate(
                    memory_type="procedural",
                    record_id=proc.id,
                    title=proc.title,
                    content=(
                        f"{proc.title} (trigger: {proc.trigger_pattern}): {steps_joined}"
                    ),
                    search_text=(
                        f"{proc.title} {proc.trigger_pattern} {' '.join(proc.steps)}"
                    ),
                    source=proc.source,
                    confidence=proc.confidence,
                    importance=proc.importance,
                    user_pinned=proc.user_pinned,
                    created_at=proc.created_at,
                    last_accessed_at=proc.last_accessed_at,
                    metadata=proc.metadata,
                    extra_relevance=extra_rel,
                )

        candidates.sort(
            key=lambda item: (
                -item.score,
                -item.confidence,
                -int(item.user_pinned),
                -item.record_id,
            )
        )
        selected = candidates[:clamped_limit]

        if touch_accessed and selected:
            for item in selected:
                self.repository.touch_accessed(item.memory_type, item.record_id, at=now)

        return selected

    def build_prompt_context_blocks(
        self,
        query: str,
        *,
        scopes: Sequence[str] | None = None,
        max_memories: int = 6,
        touch_accessed: bool = True,
        now: datetime | str | None = None,
    ) -> tuple[list[PromptContextBlock], list[RecalledMemoryItem]]:
        """Assemble prioritized `PromptContextBlock` entries for `PromptAssembler`."""
        blocks: list[PromptContextBlock] = []
        pref_block = self.preference_memory.build_prompt_context_block(
            scopes=scopes, priority=1000, now=now
        )
        if pref_block is not None:
            blocks.append(pref_block)

        recalled = self.recall(
            query,
            max_memories=max_memories,
            include_episodic=True,
            include_semantic=True,
            include_procedural=True,
            touch_accessed=touch_accessed,
            now=now,
        )

        knowledge_lines = [
            f"- [{item.memory_type} | conf={item.confidence:.2f} | "
            f"src={item.source}] {item.content}"
            for item in recalled
            if item.memory_type in {"semantic", "episodic"}
        ]
        if knowledge_lines:
            blocks.append(
                PromptContextBlock(
                    label="Recalled Memories",
                    content="\n".join(knowledge_lines),
                    priority=700,
                )
            )

        procedural_lines = [
            f"- {item.content}"
            for item in recalled
            if item.memory_type == "procedural"
        ]
        if procedural_lines:
            blocks.append(
                PromptContextBlock(
                    label="Learned Procedures",
                    content="\n".join(procedural_lines),
                    priority=600,
                )
            )

        return blocks, recalled

    def search_records(
        self,
        query: str,
        *,
        memory_type: MemoryType | None = None,
        limit: int = 100,
        now: datetime | str | None = None,
    ) -> list[
        EpisodicMemoryRecord
        | SemanticMemoryRecord
        | ProceduralMemoryRecord
        | Any
    ]:
        """Filter active records across one or all 5 memory types for Inspector UI."""
        clamped = min(max(1, int(limit)), 500)
        q = query.strip().lower()
        target_types: tuple[MemoryType, ...] = (
            (memory_type,)
            if memory_type is not None
            else ("preference", "semantic", "episodic", "procedural", "session_turn")
        )
        matched: list[Any] = []

        def _matches(haystack: str) -> bool:
            if not q:
                return True
            if q in haystack.lower():
                return True
            q_tokens = _tokenize(q)
            return bool(q_tokens and q_tokens <= _tokenize(haystack))

        for mtype in target_types:
            if mtype == "preference":
                for rec in self.repository.list_active_preferences(limit=clamped, now=now):
                    if _matches(f"{rec.scope} {rec.pref_key} {rec.pref_value} {rec.source}"):
                        matched.append(rec)
            elif mtype == "semantic":
                for rec in self.repository.list_active_semantic(limit=clamped, now=now):
                    if _matches(f"{rec.subject} {rec.fact} {rec.category} {rec.source}"):
                        matched.append(rec)
            elif mtype == "episodic":
                for rec in self.repository.list_active_episodic(limit=clamped, now=now):
                    if _matches(f"{rec.summary} {' '.join(rec.context_tags)} {rec.source}"):
                        matched.append(rec)
            elif mtype == "procedural":
                for rec in self.repository.list_active_procedural(limit=clamped, now=now):
                    if _matches(
                        f"{rec.title} {rec.trigger_pattern} {' '.join(rec.steps)} {rec.source}"
                    ):
                        matched.append(rec)
            else:
                for rec in self.repository.list_session_turns(None, limit=clamped, now=now):
                    if _matches(f"{rec.session_id} {rec.role} {rec.content} {rec.source}"):
                        matched.append(rec)

        return matched[:clamped]
