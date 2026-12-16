"""ACID SQLite audit repository for Rapid Learning `learning_events` (`PHASE-J J1`)."""

from __future__ import annotations

import json
import sqlite3
import uuid
from datetime import UTC, datetime

from echo_core.learning.types import (
    FeedbackEvent,
    FeedbackTargetDomain,
    FeedbackType,
    LearningEventRecord,
    PolicyDeltaRecord,
    clamp_policy_delta,
    normalize_context_scope,
    normalize_policy_target_key,
)
from echo_core.storage.sqlite import SQLiteDatabase


def _utc_now_iso() -> str:
    return datetime.now(tz=UTC).strftime("%Y-%m-%dT%H:%M:%S.%fZ")


class LearningAuditStore:
    """Persists and queries immutable/revertible `learning_events` rows in SQLite."""

    def __init__(self, database: SQLiteDatabase) -> None:
        self.database = database

    def record_event(
        self,
        event: FeedbackEvent,
        *,
        now_iso: str | None = None,
    ) -> LearningEventRecord:
        """Append a feedback/adaptation event inside a `BEGIN IMMEDIATE` transaction."""
        ts = now_iso or _utc_now_iso()
        before_json = json.dumps(event.before_state, sort_keys=True)
        after_json = json.dumps(event.after_state, sort_keys=True)
        context_json = json.dumps(event.context, sort_keys=True)

        with self.database.connect() as conn:
            conn.execute("BEGIN IMMEDIATE;")
            try:
                cur = conn.execute(
                    """
                    INSERT INTO learning_events (
                        event_uid, feedback_type, target_domain, source, signal_summary,
                        extracted_key, extracted_value, polarity, confidence,
                        classifier_method, applied, before_state_json, after_state_json,
                        context_json, created_at, reverted_at
                    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, NULL);
                    """,
                    (
                        event.event_uid,
                        event.feedback_type,
                        event.target_domain,
                        event.source,
                        event.signal_summary,
                        event.extracted_key,
                        event.extracted_value,
                        float(event.polarity),
                        float(event.confidence),
                        event.classifier_method,
                        1 if event.applied else 0,
                        before_json,
                        after_json,
                        context_json,
                        ts,
                    ),
                )
                row_id = int(cur.lastrowid or 0)
                row = conn.execute(
                    "SELECT * FROM learning_events WHERE id = ?;",
                    (row_id,),
                ).fetchone()
                conn.execute("COMMIT;")
                assert row is not None
                return self._row_to_record(row)
            except Exception:
                conn.execute("ROLLBACK;")
                raise

    def get_event(self, event_id: int) -> LearningEventRecord | None:
        with self.database.connect() as conn:
            row = conn.execute(
                "SELECT * FROM learning_events WHERE id = ?;",
                (int(event_id),),
            ).fetchone()
        return self._row_to_record(row) if row is not None else None

    def list_events(
        self,
        *,
        feedback_type: FeedbackType | None = None,
        target_domain: FeedbackTargetDomain | None = None,
        include_reverted: bool = True,
        limit: int = 100,
    ) -> list[LearningEventRecord]:
        clamped = min(max(1, int(limit)), 1000)
        clauses: list[str] = []
        params: list[object] = []
        if feedback_type is not None:
            clauses.append("feedback_type = ?")
            params.append(feedback_type)
        if target_domain is not None:
            clauses.append("target_domain = ?")
            params.append(target_domain)
        if not include_reverted:
            clauses.append("reverted_at IS NULL")
        where_sql = f"WHERE {' AND '.join(clauses)}" if clauses else ""
        params.append(clamped)

        with self.database.connect() as conn:
            rows = conn.execute(
                f"""
                SELECT * FROM learning_events
                {where_sql}
                ORDER BY created_at DESC, id DESC
                LIMIT ?;
                """,
                tuple(params),
            ).fetchall()
        return [self._row_to_record(r) for r in rows]

    def mark_reverted(
        self,
        event_id: int,
        *,
        reverted_at: str | None = None,
        deactivate_linked_delta: bool = True,
    ) -> LearningEventRecord | None:
        """Mark an existing `learning_events` row as reverted without deleting its audit log."""
        ts = reverted_at or _utc_now_iso()
        with self.database.connect() as conn:
            conn.execute("BEGIN IMMEDIATE;")
            try:
                cur = conn.execute(
                    """
                    UPDATE learning_events
                    SET reverted_at = COALESCE(reverted_at, ?)
                    WHERE id = ?;
                    """,
                    (ts, int(event_id)),
                )
                if int(cur.rowcount or 0) == 0:
                    conn.execute("ROLLBACK;")
                    return None
                row = conn.execute(
                    "SELECT * FROM learning_events WHERE id = ?;",
                    (int(event_id),),
                ).fetchone()
                if deactivate_linked_delta:
                    conn.execute(
                        """
                        UPDATE behaviour_policy_deltas
                        SET active = 0,
                            reverted_at = COALESCE(reverted_at, ?),
                            updated_at = ?
                        WHERE source_event_id = ? AND active = 1;
                        """,
                        (ts, ts, int(event_id)),
                    )
                conn.execute("COMMIT;")
                return self._row_to_record(row) if row is not None else None
            except Exception:
                conn.execute("ROLLBACK;")
                raise

    def rollback_policy_delta_state(
        self,
        *,
        event_id: int,
        target_key: str,
        context_scope: str,
        before_delta: float | None,
        before_delta_uid: str | None = None,
        reverted_at: str | None = None,
    ) -> tuple[LearningEventRecord | None, PolicyDeltaRecord | None]:
        """Atomically revert `learning_events` and restore `behaviour_policy_deltas` (`J3`)."""
        ts = reverted_at or _utc_now_iso()
        normalized_key = normalize_policy_target_key(target_key)
        normalized_scope = normalize_context_scope(context_scope)

        with self.database.connect() as conn:
            conn.execute("BEGIN IMMEDIATE;")
            try:
                cur = conn.execute(
                    """
                    UPDATE learning_events
                    SET reverted_at = COALESCE(reverted_at, ?)
                    WHERE id = ?;
                    """,
                    (ts, int(event_id)),
                )
                if int(cur.rowcount or 0) == 0:
                    conn.execute("ROLLBACK;")
                    return None, None

                restored_delta: PolicyDeltaRecord | None = None
                if before_delta is None:
                    conn.execute(
                        """
                        UPDATE behaviour_policy_deltas
                        SET active = 0,
                            reverted_at = COALESCE(reverted_at, ?),
                            updated_at = ?
                        WHERE active = 1 AND target_key = ? AND context_scope = ?;
                        """,
                        (ts, ts, normalized_key, normalized_scope),
                    )
                else:
                    bounded_prev = clamp_policy_delta(float(before_delta))
                    existing = conn.execute(
                        """
                        SELECT id FROM behaviour_policy_deltas
                        WHERE target_key = ? AND context_scope = ?
                        ORDER BY active DESC, id DESC
                        LIMIT 1;
                        """,
                        (normalized_key, normalized_scope),
                    ).fetchone()
                    if existing is not None:
                        delta_id = int(existing["id"])
                        conn.execute(
                            """
                            UPDATE behaviour_policy_deltas
                            SET delta = ?,
                                active = 1,
                                reverted_at = NULL,
                                source_event_id = NULL,
                                updated_at = ?
                            WHERE id = ?;
                            """,
                            (bounded_prev, ts, delta_id),
                        )
                    else:
                        uid = (before_delta_uid or "").strip() or f"pd_{uuid.uuid4().hex[:16]}"
                        insert_cur = conn.execute(
                            """
                            INSERT INTO behaviour_policy_deltas (
                                delta_uid, target_key, context_scope, delta, source_event_id,
                                active, created_at, updated_at, reverted_at
                            ) VALUES (?, ?, ?, ?, NULL, 1, ?, ?, NULL);
                            """,
                            (uid, normalized_key, normalized_scope, bounded_prev, ts, ts),
                        )
                        delta_id = int(insert_cur.lastrowid or 0)

                    delta_row = conn.execute(
                        "SELECT * FROM behaviour_policy_deltas WHERE id = ?;",
                        (delta_id,),
                    ).fetchone()
                    restored_delta = (
                        self._row_to_policy_delta(delta_row) if delta_row is not None else None
                    )

                event_row = conn.execute(
                    "SELECT * FROM learning_events WHERE id = ?;",
                    (int(event_id),),
                ).fetchone()
                conn.execute("COMMIT;")
                return (
                    self._row_to_record(event_row) if event_row is not None else None,
                    restored_delta,
                )
            except Exception:
                conn.execute("ROLLBACK;")
                raise

    def count_events(self, *, active_only: bool = False) -> int:
        query = (
            "SELECT COUNT(*) FROM learning_events WHERE reverted_at IS NULL;"
            if active_only
            else "SELECT COUNT(*) FROM learning_events;"
        )
        with self.database.connect() as conn:
            row = conn.execute(query).fetchone()
        return int(row[0]) if row is not None else 0

    def get_active_policy_delta(
        self,
        target_key: str,
        context_scope: str = "global",
    ) -> PolicyDeltaRecord | None:
        normalized_key = normalize_policy_target_key(target_key)
        normalized_scope = normalize_context_scope(context_scope)
        with self.database.connect() as conn:
            row = conn.execute(
                """
                SELECT * FROM behaviour_policy_deltas
                WHERE active = 1 AND target_key = ? AND context_scope = ?
                ORDER BY id DESC
                LIMIT 1;
                """,
                (normalized_key, normalized_scope),
            ).fetchone()
        return self._row_to_policy_delta(row) if row is not None else None

    def list_active_policy_deltas(
        self,
        *,
        context_scope: str | None = None,
        limit: int = 200,
    ) -> list[PolicyDeltaRecord]:
        clamped_limit = min(max(1, int(limit)), 1000)
        clauses = ["active = 1"]
        params: list[object] = []
        if context_scope is not None:
            clauses.append("context_scope = ?")
            params.append(normalize_context_scope(context_scope))
        params.append(clamped_limit)
        with self.database.connect() as conn:
            rows = conn.execute(
                f"""
                SELECT * FROM behaviour_policy_deltas
                WHERE {" AND ".join(clauses)}
                ORDER BY updated_at DESC, id DESC
                LIMIT ?;
                """,
                tuple(params),
            ).fetchall()
        return [self._row_to_policy_delta(row) for row in rows]

    def upsert_policy_delta(
        self,
        *,
        target_key: str,
        context_scope: str = "global",
        delta: float,
        source_event_id: int | None = None,
        delta_uid: str | None = None,
        now_iso: str | None = None,
    ) -> tuple[PolicyDeltaRecord | None, PolicyDeltaRecord]:
        """Insert or update an active bounded delta (`[-0.5, +0.5]`) inside one ACID transaction."""
        normalized_key = normalize_policy_target_key(target_key)
        if not normalized_key:
            raise ValueError("target_key must not be empty")
        normalized_scope = normalize_context_scope(context_scope)
        bounded_delta = clamp_policy_delta(delta)
        ts = now_iso or _utc_now_iso()

        with self.database.connect() as conn:
            conn.execute("BEGIN IMMEDIATE;")
            try:
                existing = conn.execute(
                    """
                    SELECT * FROM behaviour_policy_deltas
                    WHERE active = 1 AND target_key = ? AND context_scope = ?
                    ORDER BY id DESC
                    LIMIT 1;
                    """,
                    (normalized_key, normalized_scope),
                ).fetchone()
                previous_record = (
                    self._row_to_policy_delta(existing) if existing is not None else None
                )

                if existing is not None:
                    row_id = int(existing["id"])
                    conn.execute(
                        """
                        UPDATE behaviour_policy_deltas
                        SET delta = ?,
                            source_event_id = COALESCE(?, source_event_id),
                            updated_at = ?
                        WHERE id = ?;
                        """,
                        (bounded_delta, source_event_id, ts, row_id),
                    )
                else:
                    uid = (delta_uid or "").strip() or f"pd_{uuid.uuid4().hex[:16]}"
                    cur = conn.execute(
                        """
                        INSERT INTO behaviour_policy_deltas (
                            delta_uid, target_key, context_scope, delta, source_event_id,
                            active, created_at, updated_at, reverted_at
                        ) VALUES (?, ?, ?, ?, ?, 1, ?, ?, NULL);
                        """,
                        (
                            uid,
                            normalized_key,
                            normalized_scope,
                            bounded_delta,
                            source_event_id,
                            ts,
                            ts,
                        ),
                    )
                    row_id = int(cur.lastrowid or 0)

                updated_row = conn.execute(
                    "SELECT * FROM behaviour_policy_deltas WHERE id = ?;",
                    (row_id,),
                ).fetchone()
                conn.execute("COMMIT;")
                assert updated_row is not None
                return previous_record, self._row_to_policy_delta(updated_row)
            except Exception:
                conn.execute("ROLLBACK;")
                raise

    def link_policy_delta_source_event(self, delta_id: int, source_event_id: int) -> None:
        with self.database.connect() as conn:
            conn.execute("BEGIN IMMEDIATE;")
            try:
                conn.execute(
                    "UPDATE behaviour_policy_deltas SET source_event_id = ? WHERE id = ?;",
                    (int(source_event_id), int(delta_id)),
                )
                conn.execute("COMMIT;")
            except Exception:
                conn.execute("ROLLBACK;")
                raise

    @staticmethod
    def _row_to_record(row: sqlite3.Row) -> LearningEventRecord:
        return LearningEventRecord(
            id=int(row["id"]),
            event_uid=str(row["event_uid"]),
            feedback_type=str(row["feedback_type"]),  # type: ignore[arg-type]
            target_domain=str(row["target_domain"]),  # type: ignore[arg-type]
            source=str(row["source"]),
            signal_summary=str(row["signal_summary"]),
            extracted_key=row["extracted_key"],
            extracted_value=row["extracted_value"],
            polarity=float(row["polarity"]),
            confidence=float(row["confidence"]),
            classifier_method=str(row["classifier_method"]),  # type: ignore[arg-type]
            applied=bool(int(row["applied"])),
            before_state=json.loads(str(row["before_state_json"])),
            after_state=json.loads(str(row["after_state_json"])),
            context=json.loads(str(row["context_json"])),
            created_at=str(row["created_at"]),
            reverted_at=row["reverted_at"],
        )

    @staticmethod
    def _row_to_policy_delta(row: sqlite3.Row) -> PolicyDeltaRecord:
        return PolicyDeltaRecord(
            id=int(row["id"]),
            delta_uid=str(row["delta_uid"]),
            target_key=str(row["target_key"]),
            context_scope=str(row["context_scope"]),
            delta=clamp_policy_delta(float(row["delta"])),
            source_event_id=(
                int(row["source_event_id"]) if row["source_event_id"] is not None else None
            ),
            active=bool(int(row["active"])),
            created_at=str(row["created_at"]),
            updated_at=str(row["updated_at"]),
            reverted_at=row["reverted_at"],
        )


__all__ = ["LearningAuditStore"]
