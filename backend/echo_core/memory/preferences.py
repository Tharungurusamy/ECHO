"""Scoped Preference memory & deterministic prompt context injection (`H2`)."""

from __future__ import annotations

from collections.abc import Sequence
from datetime import datetime
from typing import Any

from echo_core.cognitive.prompt import PromptContextBlock
from echo_core.memory.repository import UNSET, MemoryRepository
from echo_core.memory.types import PreferenceMemoryRecord


class PreferenceMemory:
    """Manages scoped user preferences (`global`, domain scopes) & prompt injection blocks."""

    def __init__(self, repository: MemoryRepository) -> None:
        self.repository = repository

    def set_preference(
        self,
        *,
        pref_key: str,
        pref_value: str,
        scope: str = "global",
        priority: int = 0,
        source: str = "explicit_user",
        confidence: float = 1.0,
        importance: float = 0.85,
        expires_at: datetime | str | None = None,
        user_pinned: bool = True,
        supersede_existing: bool = True,
        metadata: dict[str, Any] | None = None,
        now: datetime | str | None = None,
    ) -> PreferenceMemoryRecord:
        """Create a scoped preference, optionally superseding older same-(scope, key) entries."""
        existing = self.repository.list_active_preferences(scope=scope, limit=500, now=now)
        matching_old = [
            item for item in existing if item.pref_key == pref_key.strip()
        ]
        created = self.repository.create_preference(
            pref_key=pref_key,
            pref_value=pref_value,
            scope=scope,
            priority=priority,
            source=source,
            confidence=confidence,
            importance=importance,
            expires_at=expires_at,
            user_pinned=user_pinned,
            metadata=metadata,
            now=now,
        )
        if supersede_existing:
            for old in matching_old:
                self.repository.supersede_memory("preference", old_id=old.id, new_id=created.id)
        return created

    def list_preferences(
        self,
        *,
        scope: str | None = None,
        limit: int = 100,
        now: datetime | str | None = None,
    ) -> list[PreferenceMemoryRecord]:
        return self.repository.list_active_preferences(scope=scope, limit=limit, now=now)

    def get_preference(self, preference_id: int) -> PreferenceMemoryRecord | None:
        return self.repository.get_preference(preference_id)

    def update_preference(
        self,
        preference_id: int,
        *,
        pref_value: str | None = None,
        scope: str | None = None,
        priority: int | None = None,
        confidence: float | None = None,
        importance: float | None = None,
        user_pinned: bool | None = None,
        expires_at: Any = UNSET,
        metadata: dict[str, Any] | None = None,
        now: datetime | str | None = None,
    ) -> PreferenceMemoryRecord | None:
        updated = self.repository.update_record(
            "preference",
            preference_id,
            fields={
                "pref_value": pref_value,
                "scope": scope,
                "priority": priority,
                "confidence": confidence,
                "importance": importance,
                "user_pinned": user_pinned,
                "expires_at": expires_at,
                "metadata": metadata,
            },
            now=now,
        )
        assert updated is None or isinstance(updated, PreferenceMemoryRecord)
        return updated

    def delete_preference(self, preference_id: int) -> bool:
        return self.repository.delete_memory("preference", preference_id)

    def resolve_effective(
        self,
        *,
        scopes: Sequence[str] | None = None,
        now: datetime | str | None = None,
    ) -> list[PreferenceMemoryRecord]:
        """Resolve effective non-expired, non-superseded preferences sorted deterministically."""
        all_active = self.repository.list_active_preferences(scope=None, limit=500, now=now)
        if not all_active:
            return []

        scope_rank: dict[str, int] | None = None
        if scopes is not None:
            cleaned_scopes = [item.strip() for item in scopes if item.strip()]
            scope_rank = {name: idx for idx, name in enumerate(cleaned_scopes)}
            filtered = [item for item in all_active if item.scope in scope_rank]
        else:
            filtered = all_active

        # Deduplicate by `pref_key`, preferring higher priority, scope rank, pinned, newer id
        best_by_key: dict[str, PreferenceMemoryRecord] = {}

        def _score_key(item: PreferenceMemoryRecord) -> tuple[int, int, int, int]:
            spec = (
                scope_rank[item.scope]
                if scope_rank is not None
                else (0 if item.scope == "global" else 1)
            )
            return (item.priority, spec, 1 if item.user_pinned else 0, item.id)

        for item in filtered:
            current = best_by_key.get(item.pref_key)
            if current is None or _score_key(item) > _score_key(current):
                best_by_key[item.pref_key] = item

        resolved = list(best_by_key.values())
        resolved.sort(
            key=lambda item: (-item.priority, -int(item.user_pinned), item.scope, item.pref_key)
        )
        return resolved

    def build_prompt_context_block(
        self,
        *,
        scopes: Sequence[str] | None = None,
        priority: int = 1000,
        now: datetime | str | None = None,
    ) -> PromptContextBlock | None:
        """Render active preferences as a high-priority `PromptContextBlock`, or `None`."""
        effective = self.resolve_effective(scopes=scopes, now=now)
        if not effective:
            return None
        lines = [
            f"- {item.pref_key} ({item.scope}): {item.pref_value}"
            for item in effective
        ]
        return PromptContextBlock(
            label="User Preferences",
            content="\n".join(lines),
            priority=int(priority),
        )
