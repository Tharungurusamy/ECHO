"""Procedural workflow memory CRUD, trigger matching & verification tracking (`H4`)."""

from __future__ import annotations

import re
from collections.abc import Sequence
from datetime import datetime
from typing import Any

from echo_core.cognitive.prompt import PromptContextBlock
from echo_core.memory.repository import UNSET, MemoryRepository, _format_utc_iso
from echo_core.memory.types import ProceduralMemoryRecord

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


class ProceduralMemory:
    """Manages learned multi-step workflows, verification counts, and trigger matching."""

    def __init__(self, repository: MemoryRepository) -> None:
        self.repository = repository

    def create_procedure(
        self,
        *,
        title: str,
        trigger_pattern: str,
        steps: Sequence[str],
        success_count: int = 0,
        failure_count: int = 0,
        last_verified_at: datetime | str | None = None,
        source: str = "learned_workflow",
        confidence: float = 0.75,
        importance: float = 0.65,
        expires_at: datetime | str | None = None,
        user_pinned: bool = False,
        metadata: dict[str, Any] | None = None,
        now: datetime | str | None = None,
    ) -> ProceduralMemoryRecord:
        return self.repository.create_procedural(
            title=title,
            trigger_pattern=trigger_pattern,
            steps=steps,
            success_count=success_count,
            failure_count=failure_count,
            last_verified_at=last_verified_at,
            source=source,
            confidence=confidence,
            importance=importance,
            expires_at=expires_at,
            user_pinned=user_pinned,
            metadata=metadata,
            now=now,
        )

    def get_procedure(self, memory_id: int) -> ProceduralMemoryRecord | None:
        return self.repository.get_procedural(memory_id)

    def list_procedures(
        self,
        *,
        limit: int = 50,
        now: datetime | str | None = None,
    ) -> list[ProceduralMemoryRecord]:
        return self.repository.list_active_procedural(limit=limit, now=now)

    def update_procedure(
        self,
        memory_id: int,
        *,
        title: str | None = None,
        trigger_pattern: str | None = None,
        steps: Sequence[str] | None = None,
        success_count: int | None = None,
        failure_count: int | None = None,
        last_verified_at: Any = UNSET,
        confidence: float | None = None,
        importance: float | None = None,
        user_pinned: bool | None = None,
        expires_at: Any = UNSET,
        metadata: dict[str, Any] | None = None,
        now: datetime | str | None = None,
    ) -> ProceduralMemoryRecord | None:
        updated = self.repository.update_record(
            "procedural",
            memory_id,
            fields={
                "title": title,
                "trigger_pattern": trigger_pattern,
                "steps": list(steps) if steps is not None else None,
                "success_count": success_count,
                "failure_count": failure_count,
                "last_verified_at": last_verified_at,
                "confidence": confidence,
                "importance": importance,
                "user_pinned": user_pinned,
                "expires_at": expires_at,
                "metadata": metadata,
            },
            now=now,
        )
        assert updated is None or isinstance(updated, ProceduralMemoryRecord)
        return updated

    def record_outcome(
        self,
        memory_id: int,
        *,
        succeeded: bool,
        now: datetime | str | None = None,
    ) -> ProceduralMemoryRecord | None:
        """Increment success/failure telemetry and refresh `last_verified_at` & confidence."""
        existing = self.repository.get_procedural(memory_id)
        if existing is None or existing.superseded_by is not None:
            return None

        new_success = existing.success_count + (1 if succeeded else 0)
        new_failure = existing.failure_count + (0 if succeeded else 1)
        verified_ts = _format_utc_iso(now)
        bayesian_confidence = (new_success + 1.0) / (new_success + new_failure + 2.0)
        updated_confidence = min(1.0, max(0.10, round(bayesian_confidence, 4)))

        return self.update_procedure(
            memory_id,
            success_count=new_success,
            failure_count=new_failure,
            last_verified_at=verified_ts,
            confidence=updated_confidence,
            now=now,
        )

    def delete_procedure(self, memory_id: int) -> bool:
        return self.repository.delete_memory("procedural", memory_id)

    def match_procedures(
        self,
        query: str,
        *,
        limit: int = 3,
        now: datetime | str | None = None,
    ) -> list[tuple[ProceduralMemoryRecord, float]]:
        """Score active procedures against a user query by trigger overlap and reliability."""
        clamped_limit = min(max(1, int(limit)), 50)
        active = self.list_procedures(limit=200, now=now)
        if not active:
            return []

        cleaned_query = query.strip().lower()
        query_tokens = _tokenize(cleaned_query)
        scored: list[tuple[ProceduralMemoryRecord, float]] = []

        for item in active:
            trigger_lower = item.trigger_pattern.lower()
            trigger_tokens = _tokenize(item.trigger_pattern) | _tokenize(item.title)
            step_tokens = _tokenize(" ".join(item.steps))

            if not query_tokens:
                relevance = 0.0
            else:
                trigger_cov = _coverage(query_tokens, trigger_tokens)
                step_cov = _coverage(query_tokens, step_tokens)
                substring_hit = 1.0 if trigger_lower and trigger_lower in cleaned_query else 0.0
                relevance = min(
                    1.0,
                    max(substring_hit, 0.75 * trigger_cov + 0.35 * step_cov),
                )
                if relevance <= 0.0:
                    continue

            reliability = (item.success_count + 1.0) / (
                item.success_count + item.failure_count + 2.0
            )
            combined = (
                0.60 * relevance
                + 0.25 * item.importance
                + 0.15 * reliability
                + (0.15 if item.user_pinned else 0.0)
            )
            scored.append((item, round(combined, 4)))

        scored.sort(
            key=lambda pair: (
                -pair[1],
                -int(pair[0].user_pinned),
                -pair[0].importance,
                -pair[0].id,
            )
        )
        return scored[:clamped_limit]

    def find_reusable_skill(
        self,
        goal: str,
        *,
        min_score: float = 0.72,
        now: datetime | str | None = None,
    ) -> tuple[ProceduralMemoryRecord, float] | None:
        """Return highest-scoring reliable learned skill matching `goal` (`V2.7A`)."""
        matches = self.match_procedures(goal, limit=5, now=now)
        for record, score in matches:
            if score < min_score:
                continue
            if record.failure_count > record.success_count + 1:
                continue
            if record.steps:
                return record, score
        return None

    def build_prompt_context_block(
        self,
        query: str,
        *,
        limit: int = 3,
        priority: int = 600,
        now: datetime | str | None = None,
    ) -> PromptContextBlock | None:
        matches = self.match_procedures(query, limit=limit, now=now)
        if not matches:
            return None
        lines: list[str] = []
        for proc, _ in matches:
            step_str = " -> ".join(proc.steps)
            lines.append(
                f"- [{proc.title}] (when: {proc.trigger_pattern}; ok={proc.success_count}/"
                f"fail={proc.failure_count}): {step_str}"
            )
        return PromptContextBlock(
            label="Learned Procedures",
            content="\n".join(lines),
            priority=int(priority),
        )
