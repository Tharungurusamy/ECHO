"""Transactional CRUD, FTS5 search, and expiration sweep across the 5 memory types (`H1`)."""

from __future__ import annotations

import json
import math
import re
import sqlite3
from datetime import UTC, datetime
from typing import Any

from echo_core.memory.types import (
    EpisodicMemoryRecord,
    ExpirationSweepReport,
    MemorySearchHit,
    MemoryType,
    PreferenceMemoryRecord,
    ProceduralMemoryRecord,
    SemanticMemoryRecord,
    SessionTurnRecord,
    TurnRole,
)
from echo_core.storage.sqlite import SQLiteDatabase

_TABLE_BY_TYPE: dict[MemoryType, str] = {
    "session_turn": "session_turns",
    "episodic": "episodic_memories",
    "semantic": "semantic_memories",
    "preference": "preference_memories",
    "procedural": "procedural_memories",
}

UNSET: Any = object()

_ACTIVE_FILTER_CLAUSE = "(superseded_by IS NULL AND (expires_at IS NULL OR expires_at > ?))"
_TOKEN_RE = re.compile(r"[^\w]+", flags=re.UNICODE)


def _format_utc_iso(value: datetime | str | None = None) -> str:
    """Normalize datetimes and ISO strings into lexicographically comparable UTC Z strings."""
    if value is None:
        dt = datetime.now(tz=UTC)
    elif isinstance(value, datetime):
        dt = value.astimezone(UTC) if value.tzinfo else value.replace(tzinfo=UTC)
    elif isinstance(value, str):
        raw = value.strip()
        if not raw:
            raise ValueError("Timestamp string cannot be empty")
        normalized = raw[:-1] + "+00:00" if raw.endswith("Z") else raw
        parsed = datetime.fromisoformat(normalized)
        dt = parsed.astimezone(UTC) if parsed.tzinfo else parsed.replace(tzinfo=UTC)
    else:
        raise TypeError("Timestamp must be datetime, ISO string, or None")
    return dt.strftime("%Y-%m-%dT%H:%M:%S.%fZ")


def _normalize_optional_utc_iso(value: datetime | str | None) -> str | None:
    if value is None:
        return None
    return _format_utc_iso(value)


def _clamp_unit_float(value: float, name: str) -> float:
    numeric = float(value)
    if not math.isfinite(numeric):
        raise ValueError(f"{name} must be finite")
    return min(1.0, max(0.0, numeric))


def _require_non_empty(value: str, name: str) -> str:
    cleaned = str(value).strip()
    if not cleaned:
        raise ValueError(f"{name} must be non-empty")
    return cleaned


def _build_safe_fts_query(raw_query: str) -> str | None:
    """Tokenize free-form user text into safe quoted FTS5 OR terms avoiding operator errors."""
    tokens = [tok for tok in _TOKEN_RE.split(raw_query) if tok]
    if not tokens:
        return None
    escaped = ['"' + tok.replace('"', '""') + '"' for tok in tokens[:24]]
    return " OR ".join(escaped)


class MemoryRepository:
    """ACID SQLite repository across ECHO's 5 memory stores."""

    def __init__(self, database: SQLiteDatabase) -> None:
        self.database = database

    # MARK: - Short-Term Working Memory (`session_turns`)

    def create_session_turn(
        self,
        *,
        session_id: str,
        role: TurnRole,
        content: str,
        token_count: int = 0,
        source: str = "chat",
        confidence: float = 1.0,
        importance: float = 0.5,
        expires_at: datetime | str | None = None,
        user_pinned: bool = False,
        metadata: dict[str, Any] | None = None,
        now: datetime | str | None = None,
    ) -> SessionTurnRecord:
        if role not in ("system", "user", "assistant"):
            raise ValueError(f"Unsupported session turn role: {role}")
        cleaned_session = _require_non_empty(session_id, "session_id")
        cleaned_content = _require_non_empty(content, "content")
        cleaned_source = _require_non_empty(source, "source")
        clamped_tokens = max(0, int(token_count))
        clamped_conf = _clamp_unit_float(confidence, "confidence")
        clamped_imp = _clamp_unit_float(importance, "importance")
        ts = _format_utc_iso(now)
        exp_ts = _normalize_optional_utc_iso(expires_at)
        meta_json = json.dumps(metadata or {}, sort_keys=True)

        row = self._insert_and_fetch(
            """
            INSERT INTO session_turns (
                session_id, role, content, token_count, source, confidence, importance,
                created_at, last_accessed_at, expires_at, superseded_by, user_pinned, metadata_json
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, NULL, ?, ?);
            """,
            (
                cleaned_session,
                role,
                cleaned_content,
                clamped_tokens,
                cleaned_source,
                clamped_conf,
                clamped_imp,
                ts,
                ts,
                exp_ts,
                1 if user_pinned else 0,
                meta_json,
            ),
            "session_turns",
        )
        return self._row_to_session_turn(row)

    def get_session_turn(self, turn_id: int) -> SessionTurnRecord | None:
        row = self._fetch_by_id("session_turns", turn_id)
        return self._row_to_session_turn(row) if row is not None else None

    def list_session_turns(
        self,
        session_id: str | None = None,
        *,
        limit: int = 50,
        include_expired: bool = False,
        include_superseded: bool = False,
        now: datetime | str | None = None,
    ) -> list[SessionTurnRecord]:
        clamped = min(max(1, int(limit)), 1000)
        now_ts = _format_utc_iso(now)

        clauses: list[str] = []
        params: list[Any] = []
        if session_id is not None:
            clauses.append("session_id = ?")
            params.append(_require_non_empty(session_id, "session_id"))
        if not include_superseded:
            clauses.append("superseded_by IS NULL")
        if not include_expired:
            clauses.append("(expires_at IS NULL OR expires_at > ?)")
            params.append(now_ts)
        where_sql = f"WHERE {' AND '.join(clauses)}" if clauses else ""
        params.append(clamped)

        sql = f"""
            SELECT * FROM session_turns
            {where_sql}
            ORDER BY created_at ASC, id ASC
            LIMIT ?;
        """
        with self.database.connect() as conn:
            rows = conn.execute(sql, tuple(params)).fetchall()
        return [self._row_to_session_turn(row) for row in rows]

    def clear_session_turns(self, session_id: str | None = None) -> int:
        with self.database.connect() as conn:
            conn.execute("BEGIN IMMEDIATE;")
            try:
                if session_id is None:
                    cursor = conn.execute("DELETE FROM session_turns;")
                else:
                    cleaned = _require_non_empty(session_id, "session_id")
                    cursor = conn.execute(
                        "DELETE FROM session_turns WHERE session_id = ?;",
                        (cleaned,),
                    )
                deleted = int(cursor.rowcount or 0)
                conn.execute("COMMIT;")
                return deleted
            except Exception:
                conn.execute("ROLLBACK;")
                raise

    # MARK: - Episodic Memory (`episodic_memories`)

    def create_episodic(
        self,
        *,
        summary: str,
        context_tags: tuple[str, ...] | list[str] = (),
        source: str = "cognitive_extraction",
        confidence: float = 0.7,
        importance: float = 0.5,
        expires_at: datetime | str | None = None,
        user_pinned: bool = False,
        metadata: dict[str, Any] | None = None,
        now: datetime | str | None = None,
    ) -> EpisodicMemoryRecord:
        cleaned_summary = _require_non_empty(summary, "summary")
        cleaned_source = _require_non_empty(source, "source")
        tags = [str(tag).strip() for tag in context_tags if str(tag).strip()]
        ts = _format_utc_iso(now)
        row = self._insert_and_fetch(
            """
            INSERT INTO episodic_memories (
                summary, context_tags_json, source, confidence, importance,
                created_at, last_accessed_at, expires_at, superseded_by, user_pinned, metadata_json
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, NULL, ?, ?);
            """,
            (
                cleaned_summary,
                json.dumps(tags),
                cleaned_source,
                _clamp_unit_float(confidence, "confidence"),
                _clamp_unit_float(importance, "importance"),
                ts,
                ts,
                _normalize_optional_utc_iso(expires_at),
                1 if user_pinned else 0,
                json.dumps(metadata or {}, sort_keys=True),
            ),
            "episodic_memories",
        )
        return self._row_to_episodic(row)

    def get_episodic(self, memory_id: int) -> EpisodicMemoryRecord | None:
        row = self._fetch_by_id("episodic_memories", memory_id)
        return self._row_to_episodic(row) if row is not None else None

    def list_active_episodic(
        self,
        *,
        limit: int = 50,
        now: datetime | str | None = None,
    ) -> list[EpisodicMemoryRecord]:
        rows = self._list_active_rows(
            "episodic_memories", limit=limit, order_by="importance DESC, id DESC", now=now
        )
        return [self._row_to_episodic(row) for row in rows]

    # MARK: - Semantic Memory (`semantic_memories`)

    def create_semantic(
        self,
        *,
        subject: str,
        fact: str,
        category: str = "general",
        source: str = "cognitive_extraction",
        confidence: float = 0.8,
        importance: float = 0.6,
        expires_at: datetime | str | None = None,
        user_pinned: bool = False,
        metadata: dict[str, Any] | None = None,
        now: datetime | str | None = None,
    ) -> SemanticMemoryRecord:
        cleaned_subject = _require_non_empty(subject, "subject")
        cleaned_fact = _require_non_empty(fact, "fact")
        cleaned_category = _require_non_empty(category, "category")
        cleaned_source = _require_non_empty(source, "source")
        ts = _format_utc_iso(now)
        row = self._insert_and_fetch(
            """
            INSERT INTO semantic_memories (
                subject, fact, category, source, confidence, importance,
                created_at, last_accessed_at, expires_at, superseded_by, user_pinned, metadata_json
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, NULL, ?, ?);
            """,
            (
                cleaned_subject,
                cleaned_fact,
                cleaned_category,
                cleaned_source,
                _clamp_unit_float(confidence, "confidence"),
                _clamp_unit_float(importance, "importance"),
                ts,
                ts,
                _normalize_optional_utc_iso(expires_at),
                1 if user_pinned else 0,
                json.dumps(metadata or {}, sort_keys=True),
            ),
            "semantic_memories",
        )
        return self._row_to_semantic(row)

    def get_semantic(self, memory_id: int) -> SemanticMemoryRecord | None:
        row = self._fetch_by_id("semantic_memories", memory_id)
        return self._row_to_semantic(row) if row is not None else None

    def list_active_semantic(
        self,
        *,
        category: str | None = None,
        limit: int = 50,
        now: datetime | str | None = None,
    ) -> list[SemanticMemoryRecord]:
        clamped = min(max(1, int(limit)), 500)
        now_ts = _format_utc_iso(now)
        clauses = [_ACTIVE_FILTER_CLAUSE]
        params: list[Any] = [now_ts]
        if category is not None:
            clauses.append("category = ?")
            params.append(_require_non_empty(category, "category"))
        params.append(clamped)
        sql = f"""
            SELECT * FROM semantic_memories
            WHERE {" AND ".join(clauses)}
            ORDER BY importance DESC, id DESC
            LIMIT ?;
        """
        with self.database.connect() as conn:
            rows = conn.execute(sql, tuple(params)).fetchall()
        return [self._row_to_semantic(row) for row in rows]

    # MARK: - Preference Memory (`preference_memories`)

    def create_preference(
        self,
        *,
        pref_key: str,
        pref_value: str,
        scope: str = "global",
        priority: int = 0,
        source: str = "explicit_user",
        confidence: float = 1.0,
        importance: float = 0.8,
        expires_at: datetime | str | None = None,
        user_pinned: bool = True,
        metadata: dict[str, Any] | None = None,
        now: datetime | str | None = None,
    ) -> PreferenceMemoryRecord:
        cleaned_scope = _require_non_empty(scope, "scope")
        cleaned_key = _require_non_empty(pref_key, "pref_key")
        cleaned_value = _require_non_empty(pref_value, "pref_value")
        cleaned_source = _require_non_empty(source, "source")
        ts = _format_utc_iso(now)
        row = self._insert_and_fetch(
            """
            INSERT INTO preference_memories (
                scope, pref_key, pref_value, priority, source, confidence, importance,
                created_at, last_accessed_at, expires_at, superseded_by, user_pinned, metadata_json
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, NULL, ?, ?);
            """,
            (
                cleaned_scope,
                cleaned_key,
                cleaned_value,
                int(priority),
                cleaned_source,
                _clamp_unit_float(confidence, "confidence"),
                _clamp_unit_float(importance, "importance"),
                ts,
                ts,
                _normalize_optional_utc_iso(expires_at),
                1 if user_pinned else 0,
                json.dumps(metadata or {}, sort_keys=True),
            ),
            "preference_memories",
        )
        return self._row_to_preference(row)

    def get_preference(self, memory_id: int) -> PreferenceMemoryRecord | None:
        row = self._fetch_by_id("preference_memories", memory_id)
        return self._row_to_preference(row) if row is not None else None

    def list_active_preferences(
        self,
        *,
        scope: str | None = None,
        limit: int = 50,
        now: datetime | str | None = None,
    ) -> list[PreferenceMemoryRecord]:
        clamped = min(max(1, int(limit)), 500)
        now_ts = _format_utc_iso(now)
        clauses = [_ACTIVE_FILTER_CLAUSE]
        params: list[Any] = [now_ts]
        if scope is not None:
            clauses.append("scope = ?")
            params.append(_require_non_empty(scope, "scope"))
        params.append(clamped)
        sql = f"""
            SELECT * FROM preference_memories
            WHERE {" AND ".join(clauses)}
            ORDER BY priority DESC, importance DESC, id DESC
            LIMIT ?;
        """
        with self.database.connect() as conn:
            rows = conn.execute(sql, tuple(params)).fetchall()
        return [self._row_to_preference(row) for row in rows]

    # MARK: - Procedural Memory (`procedural_memories`)

    def create_procedural(
        self,
        *,
        title: str,
        trigger_pattern: str,
        steps: tuple[str, ...] | list[str],
        success_count: int = 0,
        failure_count: int = 0,
        last_verified_at: datetime | str | None = None,
        source: str = "learned_workflow",
        confidence: float = 0.7,
        importance: float = 0.6,
        expires_at: datetime | str | None = None,
        user_pinned: bool = False,
        metadata: dict[str, Any] | None = None,
        now: datetime | str | None = None,
    ) -> ProceduralMemoryRecord:
        cleaned_title = _require_non_empty(title, "title")
        cleaned_trigger = _require_non_empty(trigger_pattern, "trigger_pattern")
        cleaned_steps = [str(step).strip() for step in steps if str(step).strip()]
        if not cleaned_steps:
            raise ValueError("steps must contain at least one non-empty step")
        cleaned_source = _require_non_empty(source, "source")
        ts = _format_utc_iso(now)
        row = self._insert_and_fetch(
            """
            INSERT INTO procedural_memories (
                title, trigger_pattern, steps_json, success_count, failure_count, last_verified_at,
                source, confidence, importance, created_at, last_accessed_at, expires_at,
                superseded_by, user_pinned, metadata_json
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, NULL, ?, ?);
            """,
            (
                cleaned_title,
                cleaned_trigger,
                json.dumps(cleaned_steps),
                max(0, int(success_count)),
                max(0, int(failure_count)),
                _normalize_optional_utc_iso(last_verified_at),
                cleaned_source,
                _clamp_unit_float(confidence, "confidence"),
                _clamp_unit_float(importance, "importance"),
                ts,
                ts,
                _normalize_optional_utc_iso(expires_at),
                1 if user_pinned else 0,
                json.dumps(metadata or {}, sort_keys=True),
            ),
            "procedural_memories",
        )
        return self._row_to_procedural(row)

    def get_procedural(self, memory_id: int) -> ProceduralMemoryRecord | None:
        row = self._fetch_by_id("procedural_memories", memory_id)
        return self._row_to_procedural(row) if row is not None else None

    def list_active_procedural(
        self,
        *,
        limit: int = 50,
        now: datetime | str | None = None,
    ) -> list[ProceduralMemoryRecord]:
        rows = self._list_active_rows(
            "procedural_memories", limit=limit, order_by="importance DESC, id DESC", now=now
        )
        return [self._row_to_procedural(row) for row in rows]

    # MARK: - Cross-Type Lifecycle, Search & Sweep

    def touch_accessed(
        self,
        memory_type: MemoryType,
        memory_id: int,
        *,
        at: datetime | str | None = None,
    ) -> bool:
        table = self._resolve_table(memory_type)
        ts = _format_utc_iso(at)
        with self.database.connect() as conn:
            conn.execute("BEGIN IMMEDIATE;")
            try:
                cursor = conn.execute(
                    f"UPDATE {table} SET last_accessed_at = ? WHERE id = ?;",
                    (ts, int(memory_id)),
                )
                updated = int(cursor.rowcount or 0) > 0
                conn.execute("COMMIT;")
                return updated
            except Exception:
                conn.execute("ROLLBACK;")
                raise

    def set_user_pinned(self, memory_type: MemoryType, memory_id: int, *, pinned: bool) -> bool:
        table = self._resolve_table(memory_type)
        with self.database.connect() as conn:
            conn.execute("BEGIN IMMEDIATE;")
            try:
                cursor = conn.execute(
                    f"UPDATE {table} SET user_pinned = ? WHERE id = ?;",
                    (1 if pinned else 0, int(memory_id)),
                )
                updated = int(cursor.rowcount or 0) > 0
                conn.execute("COMMIT;")
                return updated
            except Exception:
                conn.execute("ROLLBACK;")
                raise

    def update_record(
        self,
        memory_type: MemoryType,
        memory_id: int,
        *,
        fields: dict[str, Any],
        now: datetime | str | None = None,
    ) -> (
        SessionTurnRecord
        | EpisodicMemoryRecord
        | SemanticMemoryRecord
        | PreferenceMemoryRecord
        | ProceduralMemoryRecord
        | None
    ):
        """Atomically update validated whitelisted columns on an existing memory row."""
        table = self._resolve_table(memory_type)
        assignments: list[str] = ["last_accessed_at = ?"]
        params: list[Any] = [_format_utc_iso(now)]

        def _add(column: str, value: Any) -> None:
            assignments.append(f"{column} = ?")
            params.append(value)

        if "confidence" in fields and fields["confidence"] is not None:
            _add("confidence", _clamp_unit_float(fields["confidence"], "confidence"))
        if "importance" in fields and fields["importance"] is not None:
            _add("importance", _clamp_unit_float(fields["importance"], "importance"))
        if "expires_at" in fields and fields["expires_at"] is not UNSET:
            _add("expires_at", _normalize_optional_utc_iso(fields["expires_at"]))
        if "user_pinned" in fields and fields["user_pinned"] is not None:
            _add("user_pinned", 1 if bool(fields["user_pinned"]) else 0)
        if "metadata" in fields and fields["metadata"] is not None:
            _add("metadata_json", json.dumps(fields["metadata"], sort_keys=True))

        if memory_type == "session_turn":
            if "content" in fields and fields["content"] is not None:
                _add("content", _require_non_empty(fields["content"], "content"))
            if "token_count" in fields and fields["token_count"] is not None:
                _add("token_count", max(0, int(fields["token_count"])))
        elif memory_type == "episodic":
            if "summary" in fields and fields["summary"] is not None:
                _add("summary", _require_non_empty(fields["summary"], "summary"))
            if "context_tags" in fields and fields["context_tags"] is not None:
                tags = [str(t).strip() for t in fields["context_tags"] if str(t).strip()]
                _add("context_tags_json", json.dumps(tags))
        elif memory_type == "semantic":
            if "subject" in fields and fields["subject"] is not None:
                _add("subject", _require_non_empty(fields["subject"], "subject"))
            if "fact" in fields and fields["fact"] is not None:
                _add("fact", _require_non_empty(fields["fact"], "fact"))
            if "category" in fields and fields["category"] is not None:
                _add("category", _require_non_empty(fields["category"], "category"))
        elif memory_type == "preference":
            if "scope" in fields and fields["scope"] is not None:
                _add("scope", _require_non_empty(fields["scope"], "scope"))
            if "pref_key" in fields and fields["pref_key"] is not None:
                _add("pref_key", _require_non_empty(fields["pref_key"], "pref_key"))
            if "pref_value" in fields and fields["pref_value"] is not None:
                _add("pref_value", _require_non_empty(fields["pref_value"], "pref_value"))
            if "priority" in fields and fields["priority"] is not None:
                _add("priority", int(fields["priority"]))
        elif memory_type == "procedural":
            if "title" in fields and fields["title"] is not None:
                _add("title", _require_non_empty(fields["title"], "title"))
            if "trigger_pattern" in fields and fields["trigger_pattern"] is not None:
                _add(
                    "trigger_pattern",
                    _require_non_empty(fields["trigger_pattern"], "trigger_pattern"),
                )
            if "steps" in fields and fields["steps"] is not None:
                steps = [str(s).strip() for s in fields["steps"] if str(s).strip()]
                if not steps:
                    raise ValueError("steps must contain at least one non-empty step")
                _add("steps_json", json.dumps(steps))
            if "success_count" in fields and fields["success_count"] is not None:
                _add("success_count", max(0, int(fields["success_count"])))
            if "failure_count" in fields and fields["failure_count"] is not None:
                _add("failure_count", max(0, int(fields["failure_count"])))
            if "last_verified_at" in fields and fields["last_verified_at"] is not UNSET:
                _add(
                    "last_verified_at",
                    _normalize_optional_utc_iso(fields["last_verified_at"]),
                )

        params.append(int(memory_id))
        with self.database.connect() as conn:
            conn.execute("BEGIN IMMEDIATE;")
            try:
                cursor = conn.execute(
                    f"UPDATE {table} SET {', '.join(assignments)} WHERE id = ?;",
                    tuple(params),
                )
                if int(cursor.rowcount or 0) == 0:
                    conn.execute("ROLLBACK;")
                    return None
                row = conn.execute(
                    f"SELECT * FROM {table} WHERE id = ?;",
                    (int(memory_id),),
                ).fetchone()
                conn.execute("COMMIT;")
                assert row is not None
            except Exception:
                conn.execute("ROLLBACK;")
                raise

        if memory_type == "session_turn":
            return self._row_to_session_turn(row)
        if memory_type == "episodic":
            return self._row_to_episodic(row)
        if memory_type == "semantic":
            return self._row_to_semantic(row)
        if memory_type == "preference":
            return self._row_to_preference(row)
        return self._row_to_procedural(row)

    def supersede_memory(self, memory_type: MemoryType, *, old_id: int, new_id: int) -> bool:
        if old_id == new_id:
            raise ValueError("A memory record cannot supersede itself")
        table = self._resolve_table(memory_type)
        with self.database.connect() as conn:
            conn.execute("BEGIN IMMEDIATE;")
            try:
                existing_old = conn.execute(
                    f"SELECT id FROM {table} WHERE id = ?;", (int(old_id),)
                ).fetchone()
                existing_new = conn.execute(
                    f"SELECT id FROM {table} WHERE id = ?;", (int(new_id),)
                ).fetchone()
                if existing_old is None or existing_new is None:
                    conn.execute("ROLLBACK;")
                    return False
                conn.execute(
                    f"UPDATE {table} SET superseded_by = ? WHERE id = ?;",
                    (int(new_id), int(old_id)),
                )
                conn.execute("COMMIT;")
                return True
            except Exception:
                conn.execute("ROLLBACK;")
                raise

    def delete_memory(self, memory_type: MemoryType, memory_id: int) -> bool:
        table = self._resolve_table(memory_type)
        with self.database.connect() as conn:
            conn.execute("BEGIN IMMEDIATE;")
            try:
                cursor = conn.execute(f"DELETE FROM {table} WHERE id = ?;", (int(memory_id),))
                deleted = int(cursor.rowcount or 0) > 0
                conn.execute("COMMIT;")
                return deleted
            except Exception:
                conn.execute("ROLLBACK;")
                raise

    def clear_superseded(
        self,
        memory_type: MemoryType,
        *,
        memory_id: int,
        expected_superseded_by: int | None = None,
    ) -> bool:
        """Restore a superseded memory row (`superseded_by = NULL`) during rollback (`J3`)."""
        table = self._resolve_table(memory_type)
        with self.database.connect() as conn:
            conn.execute("BEGIN IMMEDIATE;")
            try:
                if expected_superseded_by is not None:
                    cursor = conn.execute(
                        f"""
                        UPDATE {table}
                        SET superseded_by = NULL
                        WHERE id = ? AND superseded_by = ?;
                        """,
                        (int(memory_id), int(expected_superseded_by)),
                    )
                else:
                    cursor = conn.execute(
                        f"UPDATE {table} SET superseded_by = NULL WHERE id = ?;",
                        (int(memory_id),),
                    )
                updated = int(cursor.rowcount or 0) > 0
                conn.execute("COMMIT;")
                return updated
            except Exception:
                conn.execute("ROLLBACK;")
                raise

    def sweep_expired(
        self,
        *,
        now: datetime | str | None = None,
        preserve_pinned: bool = True,
    ) -> ExpirationSweepReport:
        now_ts = _format_utc_iso(now)
        pin_clause = "AND user_pinned = 0" if preserve_pinned else ""
        deleted_by_table: dict[str, int] = {}
        total = 0

        with self.database.connect() as conn:
            conn.execute("BEGIN IMMEDIATE;")
            try:
                for table in _TABLE_BY_TYPE.values():
                    cursor = conn.execute(
                        f"DELETE FROM {table} "
                        f"WHERE expires_at IS NOT NULL AND expires_at <= ? {pin_clause};",
                        (now_ts,),
                    )
                    count = int(cursor.rowcount or 0)
                    deleted_by_table[table] = count
                    total += count
                conn.execute("COMMIT;")
            except Exception:
                conn.execute("ROLLBACK;")
                raise

        return ExpirationSweepReport(
            deleted_by_table=deleted_by_table,
            total_deleted=total,
            swept_at=now_ts,
        )

    def search_lexical(
        self,
        query: str,
        *,
        include_episodic: bool = True,
        include_semantic: bool = True,
        limit: int = 20,
        now: datetime | str | None = None,
    ) -> list[MemorySearchHit]:
        fts_query = _build_safe_fts_query(query)
        if fts_query is None or (not include_episodic and not include_semantic):
            return []

        clamped = min(max(1, int(limit)), 200)
        now_ts = _format_utc_iso(now)
        hits: list[MemorySearchHit] = []

        with self.database.connect() as conn:
            if include_episodic:
                epi_rows = conn.execute(
                    f"""
                    SELECT e.id, e.summary, e.importance, e.confidence, e.last_accessed_at,
                           bm25(episodic_memories_fts) AS rank_score
                    FROM episodic_memories_fts
                    JOIN episodic_memories AS e ON e.id = episodic_memories_fts.rowid
                    WHERE episodic_memories_fts MATCH ?
                      AND {_ACTIVE_FILTER_CLAUSE}
                    ORDER BY rank_score ASC, e.importance DESC
                    LIMIT ?;
                    """,
                    (fts_query, now_ts, clamped),
                ).fetchall()
                for row in epi_rows:
                    hits.append(
                        MemorySearchHit(
                            memory_type="episodic",
                            record_id=int(row["id"]),
                            rank_score=float(row["rank_score"]),
                            preview=str(row["summary"]),
                            importance=float(row["importance"]),
                            confidence=float(row["confidence"]),
                            last_accessed_at=str(row["last_accessed_at"]),
                        )
                    )

            if include_semantic:
                sem_rows = conn.execute(
                    f"""
                    SELECT s.id, s.subject, s.fact, s.importance, s.confidence, s.last_accessed_at,
                           bm25(semantic_memories_fts) AS rank_score
                    FROM semantic_memories_fts
                    JOIN semantic_memories AS s ON s.id = semantic_memories_fts.rowid
                    WHERE semantic_memories_fts MATCH ?
                      AND {_ACTIVE_FILTER_CLAUSE}
                    ORDER BY rank_score ASC, s.importance DESC
                    LIMIT ?;
                    """,
                    (fts_query, now_ts, clamped),
                ).fetchall()
                for row in sem_rows:
                    hits.append(
                        MemorySearchHit(
                            memory_type="semantic",
                            record_id=int(row["id"]),
                            rank_score=float(row["rank_score"]),
                            preview=f"{row['subject']}: {row['fact']}",
                            importance=float(row["importance"]),
                            confidence=float(row["confidence"]),
                            last_accessed_at=str(row["last_accessed_at"]),
                        )
                    )

        hits.sort(key=lambda item: (item.rank_score, -item.importance, item.record_id))
        return hits[:clamped]

    # MARK: - Internal Helpers

    def _resolve_table(self, memory_type: MemoryType) -> str:
        table = _TABLE_BY_TYPE.get(memory_type)
        if table is None:
            raise ValueError(f"Unsupported memory_type: {memory_type}")
        return table

    def _insert_and_fetch(self, sql: str, params: tuple[Any, ...], table: str) -> sqlite3.Row:
        with self.database.connect() as conn:
            conn.execute("BEGIN IMMEDIATE;")
            try:
                cursor = conn.execute(sql, params)
                row_id = int(cursor.lastrowid or 0)
                row = conn.execute(f"SELECT * FROM {table} WHERE id = ?;", (row_id,)).fetchone()
                conn.execute("COMMIT;")
                assert row is not None
                return row
            except Exception:
                conn.execute("ROLLBACK;")
                raise

    def _fetch_by_id(self, table: str, record_id: int) -> sqlite3.Row | None:
        with self.database.connect() as conn:
            return conn.execute(
                f"SELECT * FROM {table} WHERE id = ?;", (int(record_id),)
            ).fetchone()

    def _list_active_rows(
        self,
        table: str,
        *,
        limit: int,
        order_by: str,
        now: datetime | str | None,
    ) -> list[sqlite3.Row]:
        clamped = min(max(1, int(limit)), 500)
        now_ts = _format_utc_iso(now)
        with self.database.connect() as conn:
            return conn.execute(
                f"SELECT * FROM {table} WHERE {_ACTIVE_FILTER_CLAUSE} ORDER BY {order_by} LIMIT ?;",
                (now_ts, clamped),
            ).fetchall()

    @staticmethod
    def _row_to_session_turn(row: sqlite3.Row) -> SessionTurnRecord:
        return SessionTurnRecord(
            id=int(row["id"]),
            session_id=str(row["session_id"]),
            role=str(row["role"]),
            content=str(row["content"]),
            token_count=int(row["token_count"]),
            source=str(row["source"]),
            confidence=float(row["confidence"]),
            importance=float(row["importance"]),
            created_at=str(row["created_at"]),
            last_accessed_at=str(row["last_accessed_at"]),
            expires_at=str(row["expires_at"]) if row["expires_at"] is not None else None,
            superseded_by=int(row["superseded_by"]) if row["superseded_by"] is not None else None,
            user_pinned=bool(int(row["user_pinned"])),
            metadata=json.loads(str(row["metadata_json"])),
        )

    @staticmethod
    def _row_to_episodic(row: sqlite3.Row) -> EpisodicMemoryRecord:
        tags = tuple(str(item) for item in json.loads(str(row["context_tags_json"])))
        return EpisodicMemoryRecord(
            id=int(row["id"]),
            summary=str(row["summary"]),
            context_tags=tags,
            source=str(row["source"]),
            confidence=float(row["confidence"]),
            importance=float(row["importance"]),
            created_at=str(row["created_at"]),
            last_accessed_at=str(row["last_accessed_at"]),
            expires_at=str(row["expires_at"]) if row["expires_at"] is not None else None,
            superseded_by=int(row["superseded_by"]) if row["superseded_by"] is not None else None,
            user_pinned=bool(int(row["user_pinned"])),
            metadata=json.loads(str(row["metadata_json"])),
        )

    @staticmethod
    def _row_to_semantic(row: sqlite3.Row) -> SemanticMemoryRecord:
        return SemanticMemoryRecord(
            id=int(row["id"]),
            subject=str(row["subject"]),
            fact=str(row["fact"]),
            category=str(row["category"]),
            source=str(row["source"]),
            confidence=float(row["confidence"]),
            importance=float(row["importance"]),
            created_at=str(row["created_at"]),
            last_accessed_at=str(row["last_accessed_at"]),
            expires_at=str(row["expires_at"]) if row["expires_at"] is not None else None,
            superseded_by=int(row["superseded_by"]) if row["superseded_by"] is not None else None,
            user_pinned=bool(int(row["user_pinned"])),
            metadata=json.loads(str(row["metadata_json"])),
        )

    @staticmethod
    def _row_to_preference(row: sqlite3.Row) -> PreferenceMemoryRecord:
        return PreferenceMemoryRecord(
            id=int(row["id"]),
            scope=str(row["scope"]),
            pref_key=str(row["pref_key"]),
            pref_value=str(row["pref_value"]),
            priority=int(row["priority"]),
            source=str(row["source"]),
            confidence=float(row["confidence"]),
            importance=float(row["importance"]),
            created_at=str(row["created_at"]),
            last_accessed_at=str(row["last_accessed_at"]),
            expires_at=str(row["expires_at"]) if row["expires_at"] is not None else None,
            superseded_by=int(row["superseded_by"]) if row["superseded_by"] is not None else None,
            user_pinned=bool(int(row["user_pinned"])),
            metadata=json.loads(str(row["metadata_json"])),
        )

    @staticmethod
    def _row_to_procedural(row: sqlite3.Row) -> ProceduralMemoryRecord:
        steps = tuple(str(item) for item in json.loads(str(row["steps_json"])))
        return ProceduralMemoryRecord(
            id=int(row["id"]),
            title=str(row["title"]),
            trigger_pattern=str(row["trigger_pattern"]),
            steps=steps,
            success_count=int(row["success_count"]),
            failure_count=int(row["failure_count"]),
            last_verified_at=(
                str(row["last_verified_at"]) if row["last_verified_at"] is not None else None
            ),
            source=str(row["source"]),
            confidence=float(row["confidence"]),
            importance=float(row["importance"]),
            created_at=str(row["created_at"]),
            last_accessed_at=str(row["last_accessed_at"]),
            expires_at=str(row["expires_at"]) if row["expires_at"] is not None else None,
            superseded_by=int(row["superseded_by"]) if row["superseded_by"] is not None else None,
            user_pinned=bool(int(row["user_pinned"])),
            metadata=json.loads(str(row["metadata_json"])),
        )
