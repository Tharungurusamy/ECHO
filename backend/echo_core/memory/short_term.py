"""Short-Term working memory with in-RAM sliding window, persistence & compaction (`H2`)."""

from __future__ import annotations

from collections import deque
from collections.abc import Callable
from datetime import datetime
from typing import Any

from echo_core.cognitive.prompt import estimate_message_tokens
from echo_core.cognitive.types import ChatMessage, ChatRole
from echo_core.memory.repository import MemoryRepository
from echo_core.memory.types import EpisodicMemoryRecord, SessionTurnRecord, TurnRole


def _default_session_compactor(turns: list[SessionTurnRecord]) -> str:
    """Build a bounded deterministic recap for closed sessions when no LLM summary is given."""
    snippets: list[str] = []
    for turn in turns[-6:]:
        text = " ".join(turn.content.split())
        if len(text) > 120:
            text = text[:117] + "..."
        snippets.append(f"{turn.role}: {text}")
    return f"Session summary ({len(turns)} turns): " + " | ".join(snippets)


class ShortTermMemory:
    """Manages active session conversation turns across RAM sliding windows and SQLite."""

    def __init__(
        self,
        repository: MemoryRepository,
        *,
        window_size: int = 24,
    ) -> None:
        self.repository = repository
        self.window_size = min(max(2, int(window_size)), 200)
        self._windows: dict[str, deque[SessionTurnRecord]] = {}

    def record_turn(
        self,
        *,
        session_id: str,
        role: TurnRole,
        content: str,
        token_count: int | None = None,
        source: str = "chat",
        confidence: float = 1.0,
        importance: float = 0.5,
        expires_at: datetime | str | None = None,
        user_pinned: bool = False,
        metadata: dict[str, Any] | None = None,
        now: datetime | str | None = None,
    ) -> SessionTurnRecord:
        """Persist a conversation turn to `session_turns` and append it to the RAM window."""
        resolved_tokens = (
            max(0, int(token_count))
            if token_count is not None
            else estimate_message_tokens(ChatMessage(role=ChatRole(role), content=content))
        )
        record = self.repository.create_session_turn(
            session_id=session_id,
            role=role,
            content=content,
            token_count=resolved_tokens,
            source=source,
            confidence=confidence,
            importance=importance,
            expires_at=expires_at,
            user_pinned=user_pinned,
            metadata=metadata,
            now=now,
        )
        window = self._ensure_window_loaded(record.session_id, now=now)
        if not window or window[-1].id != record.id:
            window.append(record)
        return record

    def get_window(
        self,
        session_id: str,
        *,
        limit: int | None = None,
        now: datetime | str | None = None,
    ) -> list[SessionTurnRecord]:
        """Return active sliding-window turns, warming seamlessly from SQLite after restarts."""
        window = self._ensure_window_loaded(session_id, now=now)
        items = list(window)
        if limit is not None:
            clamped = max(1, int(limit))
            return items[-clamped:]
        return items

    def to_chat_messages(
        self,
        session_id: str,
        *,
        limit: int | None = None,
        now: datetime | str | None = None,
    ) -> list[ChatMessage]:
        """Convert active sliding-window turns into chronological `ChatMessage` items."""
        turns = self.get_window(session_id, limit=limit, now=now)
        return [ChatMessage(role=ChatRole(turn.role), content=turn.content) for turn in turns]

    def update_turn(
        self,
        turn_id: int,
        *,
        content: str | None = None,
        importance: float | None = None,
        user_pinned: bool | None = None,
        now: datetime | str | None = None,
    ) -> SessionTurnRecord | None:
        """Update an existing turn and invalidate the session cache cleanly."""
        updated = self.repository.update_record(
            "session_turn",
            turn_id,
            fields={"content": content, "importance": importance, "user_pinned": user_pinned},
            now=now,
        )
        if updated is None:
            return None
        assert isinstance(updated, SessionTurnRecord)
        self._windows.pop(updated.session_id, None)
        return updated

    def delete_turn(self, turn_id: int) -> bool:
        """Delete a single working-memory turn from SQLite and drop cached RAM window."""
        existing = self.repository.get_session_turn(turn_id)
        deleted = self.repository.delete_memory("session_turn", turn_id)
        if deleted and existing is not None:
            self._windows.pop(existing.session_id, None)
        return deleted

    def clear_session(self, session_id: str | None = None) -> int:
        """Clear one session (or all sessions) from RAM and SQLite."""
        if session_id is None:
            self._windows.clear()
        else:
            self._windows.pop(session_id.strip(), None)
        return self.repository.clear_session_turns(session_id)

    def close_and_compact_session(
        self,
        session_id: str,
        *,
        min_turns_to_compact: int = 2,
        summary_builder: Callable[[list[SessionTurnRecord]], str] | None = None,
        clear_turns_after_compaction: bool = True,
        now: datetime | str | None = None,
    ) -> EpisodicMemoryRecord | None:
        """Compact closed working-memory turns into `episodic_memories` and clear state."""
        turns = self.repository.list_session_turns(session_id, limit=500, now=now)
        if len(turns) < max(1, int(min_turns_to_compact)):
            if clear_turns_after_compaction and turns:
                self.clear_session(session_id)
            else:
                self._windows.pop(session_id.strip(), None)
            return None

        builder = summary_builder or _default_session_compactor
        summary_text = builder(turns).strip()
        if not summary_text:
            summary_text = _default_session_compactor(turns)

        max_importance = max(turn.importance for turn in turns)
        episodic = self.repository.create_episodic(
            summary=summary_text,
            context_tags=("session_compaction", session_id.strip()),
            source="session_compaction",
            confidence=0.75,
            importance=max(0.55, max_importance),
            metadata={"session_id": session_id.strip(), "compacted_turn_count": len(turns)},
            now=now,
        )
        if clear_turns_after_compaction:
            self.clear_session(session_id)
        else:
            self._windows.pop(session_id.strip(), None)
        return episodic

    def invalidate_cache(self, session_id: str | None = None) -> None:
        """Drop in-RAM cache (useful in testing restart reload behavior)."""
        if session_id is None:
            self._windows.clear()
        else:
            self._windows.pop(session_id.strip(), None)

    def _ensure_window_loaded(
        self,
        session_id: str,
        *,
        now: datetime | str | None,
    ) -> deque[SessionTurnRecord]:
        cleaned = session_id.strip()
        if cleaned in self._windows:
            return self._windows[cleaned]
        rows = self.repository.list_session_turns(cleaned, limit=500, now=now)
        window: deque[SessionTurnRecord] = deque(rows[-self.window_size :], maxlen=self.window_size)
        self._windows[cleaned] = window
        return window
