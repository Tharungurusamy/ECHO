"""SQLite ACID persistence for `TaskRecord` and `TaskStepRecord` (`PHASE-N N1`)."""

from __future__ import annotations

import json
import sqlite3
import uuid
from collections.abc import Mapping, Sequence
from datetime import UTC, datetime
from typing import Any

from echo_core.agents.state_machine import TaskStateMachine
from echo_core.agents.types import (
    TaskRecord,
    TaskStatus,
    TaskStepDraft,
    TaskStepRecord,
    TaskStepStatus,
)
from echo_core.logging_utils import redact_secrets
from echo_core.storage.sqlite import SQLiteDatabase
from echo_core.tools.audit import sanitize_audit_value
from echo_core.tools.types import RiskTier


class TaskNotFoundError(KeyError):
    """Raised when querying or mutating a missing task id."""

    def __init__(self, task_id: str) -> None:
        super().__init__(f"Task '{task_id}' was not found.")
        self.task_id = task_id


class TaskStepNotFoundError(KeyError):
    """Raised when querying or mutating a missing task step id."""

    def __init__(self, step_id: str) -> None:
        super().__init__(f"TaskStep '{step_id}' was not found.")
        self.step_id = step_id


def _utc_now_iso() -> str:
    return datetime.now(UTC).isoformat(timespec="milliseconds").replace("+00:00", "Z")


_SENSITIVE_EXEC_KEYS: frozenset[str] = frozenset(
    {
        "api_key",
        "apikey",
        "authorization",
        "cookie",
        "credential",
        "password",
        "passwd",
        "secret",
        "token",
        "approval_token",
    }
)


def _sanitize_execution_args(
    value: Any,
    *,
    key_hint: str | None = None,
    max_len: int = 512_000,
) -> Any:
    """Scrub secrets from executable tool arguments while preserving multi-line payloads."""
    if key_hint is not None:
        normalized_key = key_hint.strip().lower()
        if normalized_key in _SENSITIVE_EXEC_KEYS or any(
            marker in normalized_key for marker in ("secret", "password", "token", "api_key")
        ):
            return "[REDACTED]"

    if isinstance(value, str):
        cleaned = redact_secrets(value)
        if len(cleaned) <= max_len:
            return cleaned
        return cleaned[: max_len - 3] + "..."
    if isinstance(value, Mapping):
        return {
            str(k): _sanitize_execution_args(v, key_hint=str(k), max_len=max_len)
            for k, v in list(value.items())[:32]
        }
    if isinstance(value, Sequence) and not isinstance(value, (bytes, bytearray)):
        return [_sanitize_execution_args(item, max_len=max_len) for item in list(value)[:24]]
    if isinstance(value, (int, float, bool)) or value is None:
        return value
    return _sanitize_execution_args(str(value), max_len=max_len)


class TaskStore:
    """Manages SQLite persistence and state transitions for agent tasks and steps."""

    def __init__(self, database: SQLiteDatabase) -> None:
        self.database = database

    def create_task(
        self,
        *,
        goal: str,
        steps: Sequence[TaskStepDraft] = (),
        metadata: dict[str, Any] | None = None,
        task_id: str | None = None,
    ) -> TaskRecord:
        cleaned_goal = goal.strip()
        if not cleaned_goal:
            raise ValueError("Task goal must not be empty.")
        resolved_task_id = (task_id or "").strip().lower() or str(uuid.uuid4())
        now = _utc_now_iso()
        safe_metadata = sanitize_audit_value(dict(metadata or {}))
        if not isinstance(safe_metadata, dict):
            safe_metadata = {}

        with self.database.connect() as conn:
            conn.execute(
                """
                INSERT INTO tasks (
                    id,
                    goal,
                    status,
                    current_step_index,
                    error_message,
                    result_summary,
                    metadata_json,
                    created_at,
                    updated_at,
                    completed_at
                ) VALUES (?, ?, ?, 0, NULL, NULL, ?, ?, ?, NULL);
                """,
                (
                    resolved_task_id,
                    cleaned_goal[:1000],
                    TaskStatus.PLANNING.value,
                    json.dumps(safe_metadata, ensure_ascii=False, sort_keys=True),
                    now,
                    now,
                ),
            )
            for idx, step in enumerate(steps):
                resolved_step_id = (step.step_id or "").strip().lower() or str(uuid.uuid4())
                safe_title = step.title.strip()[:240]
                if not safe_title:
                    raise ValueError(f"Step {idx} title must not be empty.")
                safe_args = _sanitize_execution_args(dict(step.tool_args))
                if not isinstance(safe_args, dict):
                    safe_args = {}
                tier = RiskTier(int(step.risk_tier))
                conn.execute(
                    """
                    INSERT INTO task_steps (
                        id,
                        task_id,
                        step_index,
                        title,
                        tool_name,
                        tool_args_json,
                        risk_tier,
                        status,
                        output_json,
                        error_message,
                        created_at,
                        updated_at
                    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, NULL, NULL, ?, ?);
                    """,
                    (
                        resolved_step_id,
                        resolved_task_id,
                        idx,
                        safe_title,
                        step.tool_name.strip() if step.tool_name else None,
                        json.dumps(safe_args, ensure_ascii=False, sort_keys=True),
                        int(tier),
                        TaskStepStatus.PENDING.value,
                        now,
                        now,
                    ),
                )
            record = self._fetch_task_conn(conn, resolved_task_id)
            assert record is not None
            return record

    def get_task(self, task_id: str) -> TaskRecord | None:
        with self.database.connect() as conn:
            return self._fetch_task_conn(conn, task_id)

    def list_tasks(
        self,
        *,
        status: TaskStatus | None = None,
        limit: int = 50,
    ) -> tuple[list[TaskRecord], int]:
        clamped = max(1, min(int(limit), 200))
        with self.database.connect() as conn:
            if status is not None:
                total_row = conn.execute(
                    "SELECT COUNT(*) FROM tasks WHERE status = ?;",
                    (status.value,),
                ).fetchone()
                rows = conn.execute(
                    """
                    SELECT * FROM tasks
                    WHERE status = ?
                    ORDER BY updated_at DESC, created_at DESC
                    LIMIT ?;
                    """,
                    (status.value, clamped),
                ).fetchall()
            else:
                total_row = conn.execute("SELECT COUNT(*) FROM tasks;").fetchone()
                rows = conn.execute(
                    """
                    SELECT * FROM tasks
                    ORDER BY updated_at DESC, created_at DESC
                    LIMIT ?;
                    """,
                    (clamped,),
                ).fetchall()

            total_count = int(total_row[0]) if total_row is not None else 0
            records = [self._hydrate_task_row(conn, row) for row in rows]
        return records, total_count

    def transition_task(
        self,
        task_id: str,
        to_status: TaskStatus,
        *,
        current_step_index: int | None = None,
        error_message: str | None = None,
        result_summary: str | None = None,
    ) -> TaskRecord:
        now = _utc_now_iso()
        safe_error = (
            redact_secrets(" ".join(error_message.splitlines()).strip())[:500]
            if error_message
            else None
        )
        safe_result = (
            redact_secrets(" ".join(result_summary.splitlines()).strip())[:2000]
            if result_summary
            else None
        )

        with self.database.connect() as conn:
            existing = self._fetch_task_conn(conn, task_id)
            if existing is None:
                raise TaskNotFoundError(task_id)
            TaskStateMachine.assert_task_transition(existing.status, to_status)

            next_index = (
                max(0, int(current_step_index))
                if current_step_index is not None
                else existing.current_step_index
            )
            completed_at = (
                now
                if TaskStateMachine.is_terminal_task_status(to_status)
                else existing.completed_at
            )
            conn.execute(
                """
                UPDATE tasks
                SET status = ?,
                    current_step_index = ?,
                    error_message = COALESCE(?, error_message),
                    result_summary = COALESCE(?, result_summary),
                    updated_at = ?,
                    completed_at = ?
                WHERE id = ?;
                """,
                (
                    to_status.value,
                    next_index,
                    safe_error,
                    safe_result,
                    now,
                    completed_at,
                    task_id,
                ),
            )
            updated = self._fetch_task_conn(conn, task_id)
            assert updated is not None
            return updated

    def set_current_step_index(self, task_id: str, step_index: int) -> TaskRecord:
        now = _utc_now_iso()
        safe_idx = max(0, int(step_index))
        with self.database.connect() as conn:
            existing = self._fetch_task_conn(conn, task_id)
            if existing is None:
                raise TaskNotFoundError(task_id)
            conn.execute(
                "UPDATE tasks SET current_step_index = ?, updated_at = ? WHERE id = ?;",
                (safe_idx, now, task_id),
            )
            updated = self._fetch_task_conn(conn, task_id)
            assert updated is not None
            return updated

    def transition_step(
        self,
        step_id: str,
        to_status: TaskStepStatus,
        *,
        output: dict[str, Any] | None = None,
        error_message: str | None = None,
    ) -> TaskStepRecord:
        now = _utc_now_iso()
        safe_error = (
            redact_secrets(" ".join(error_message.splitlines()).strip())[:500]
            if error_message
            else None
        )
        safe_output_json: str | None = None
        if output is not None:
            safe_output = sanitize_audit_value(dict(output), max_len=1000)
            safe_output_json = json.dumps(safe_output, ensure_ascii=False, sort_keys=True)

        with self.database.connect() as conn:
            row = conn.execute(
                "SELECT * FROM task_steps WHERE id = ?;",
                (step_id,),
            ).fetchone()
            if row is None:
                raise TaskStepNotFoundError(step_id)
            current = self._row_to_step(row)
            TaskStateMachine.assert_step_transition(current.status, to_status)

            conn.execute(
                """
                UPDATE task_steps
                SET status = ?,
                    output_json = COALESCE(?, output_json),
                    error_message = COALESCE(?, error_message),
                    updated_at = ?
                WHERE id = ?;
                """,
                (
                    to_status.value,
                    safe_output_json,
                    safe_error,
                    now,
                    step_id,
                ),
            )
            refreshed = conn.execute(
                "SELECT * FROM task_steps WHERE id = ?;",
                (step_id,),
            ).fetchone()
            assert refreshed is not None
            return self._row_to_step(refreshed)

    def _fetch_task_conn(self, conn: sqlite3.Connection, task_id: str) -> TaskRecord | None:
        row = conn.execute("SELECT * FROM tasks WHERE id = ?;", (task_id,)).fetchone()
        if row is None:
            return None
        return self._hydrate_task_row(conn, row)

    def _hydrate_task_row(
        self,
        conn: sqlite3.Connection,
        row: sqlite3.Row,
    ) -> TaskRecord:
        task_id = str(row["id"])
        step_rows = conn.execute(
            """
            SELECT * FROM task_steps
            WHERE task_id = ?
            ORDER BY step_index ASC;
            """,
            (task_id,),
        ).fetchall()
        steps = tuple(self._row_to_step(step_row) for step_row in step_rows)
        metadata_raw = json.loads(str(row["metadata_json"] or "{}"))
        return TaskRecord(
            id=task_id,
            goal=str(row["goal"]),
            status=TaskStatus(str(row["status"])),
            current_step_index=int(row["current_step_index"]),
            error_message=str(row["error_message"]) if row["error_message"] is not None else None,
            result_summary=(
                str(row["result_summary"]) if row["result_summary"] is not None else None
            ),
            metadata=metadata_raw if isinstance(metadata_raw, dict) else {},
            created_at=str(row["created_at"]),
            updated_at=str(row["updated_at"]),
            completed_at=str(row["completed_at"]) if row["completed_at"] is not None else None,
            steps=steps,
        )

    @staticmethod
    def _row_to_step(row: sqlite3.Row) -> TaskStepRecord:
        args_raw = json.loads(str(row["tool_args_json"] or "{}"))
        output_raw = (
            json.loads(str(row["output_json"])) if row["output_json"] is not None else None
        )
        return TaskStepRecord(
            id=str(row["id"]),
            task_id=str(row["task_id"]),
            step_index=int(row["step_index"]),
            title=str(row["title"]),
            tool_name=str(row["tool_name"]) if row["tool_name"] is not None else None,
            tool_args=args_raw if isinstance(args_raw, dict) else {},
            risk_tier=RiskTier(int(row["risk_tier"])),
            status=TaskStepStatus(str(row["status"])),
            output=output_raw if isinstance(output_raw, dict) else None,
            error_message=str(row["error_message"]) if row["error_message"] is not None else None,
            created_at=str(row["created_at"]),
            updated_at=str(row["updated_at"]),
        )
