"""SQLite `tool_audit_log` persistence and secret scrubbing (`PHASE-N N1`)."""

from __future__ import annotations

import json
import uuid
from collections.abc import Mapping, Sequence
from dataclasses import dataclass
from datetime import UTC, datetime
from enum import StrEnum
from typing import Any

from echo_core.logging_utils import redact_secrets
from echo_core.storage.sqlite import SQLiteDatabase
from echo_core.tools.types import RiskTier

_SENSITIVE_ARG_KEYS: frozenset[str] = frozenset(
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


class ToolAuditOutcome(StrEnum):
    """Recorded lifecycle outcomes inside `tool_audit_log`."""

    VALIDATED = "validated"
    REJECTED_UNREGISTERED = "rejected_unregistered"
    REJECTED_INVALID_ARGS = "rejected_invalid_args"
    REJECTED_BLOCKED = "rejected_blocked"
    EXECUTED = "executed"
    FAILED = "failed"


def _utc_now_iso() -> str:
    return datetime.now(UTC).isoformat(timespec="milliseconds").replace("+00:00", "Z")


def sanitize_audit_value(value: Any, *, key_hint: str | None = None, max_len: int = 240) -> Any:
    """Scrub secret keys/tokens and bound string sizes before SQLite serialization."""
    if key_hint is not None:
        normalized_key = key_hint.strip().lower()
        if normalized_key in _SENSITIVE_ARG_KEYS or any(
            marker in normalized_key for marker in ("secret", "password", "token", "api_key")
        ):
            return "[REDACTED]"

    if isinstance(value, str):
        cleaned = redact_secrets(" ".join(value.splitlines()).strip())
        if len(cleaned) <= max_len:
            return cleaned
        return cleaned[: max_len - 3] + "..."
    if isinstance(value, Mapping):
        return {
            str(k): sanitize_audit_value(v, key_hint=str(k), max_len=max_len)
            for k, v in list(value.items())[:32]
        }
    if isinstance(value, Sequence) and not isinstance(value, (bytes, bytearray)):
        return [sanitize_audit_value(item, max_len=max_len) for item in list(value)[:24]]
    if isinstance(value, (int, float, bool)) or value is None:
        return value
    return sanitize_audit_value(str(value), max_len=max_len)


@dataclass(frozen=True, slots=True)
class ToolAuditRecord:
    """Single row stored in SQLite `tool_audit_log`."""

    audit_id: str
    task_id: str | None
    step_id: str | None
    tool_name: str
    risk_tier: RiskTier
    arguments_summary: dict[str, Any]
    outcome: ToolAuditOutcome
    error_code: str | None
    error_message: str | None
    approval_token_id: str | None
    duration_ms: float | None
    created_at: str


class ToolAuditLogger:
    """Writes secret-scrubbed tool validation & execution entries into SQLite v9."""

    def __init__(self, database: SQLiteDatabase, *, max_rows: int = 5000) -> None:
        self.database = database
        self.max_rows = max(50, int(max_rows))

    def record_event(
        self,
        *,
        tool_name: str,
        risk_tier: RiskTier,
        outcome: ToolAuditOutcome,
        arguments: Mapping[str, Any] | None = None,
        task_id: str | None = None,
        step_id: str | None = None,
        error_code: str | None = None,
        error_message: str | None = None,
        approval_token_id: str | None = None,
        duration_ms: float | None = None,
        audit_id: str | None = None,
        created_at: str | None = None,
    ) -> ToolAuditRecord:
        resolved_tier = RiskTier(int(risk_tier))
        resolved_outcome = ToolAuditOutcome(outcome)
        resolved_id = (audit_id or "").strip().lower() or str(uuid.uuid4())
        resolved_ts = (created_at or "").strip() or _utc_now_iso()
        resolved_tool = tool_name.strip()[:120] or "<empty>"
        safe_args = sanitize_audit_value(dict(arguments or {}))
        if not isinstance(safe_args, dict):
            safe_args = {"raw": str(safe_args)}
        safe_error_msg = (
            redact_secrets(" ".join(error_message.splitlines()).strip())[:320]
            if error_message
            else None
        )
        safe_error_code = error_code.strip()[:80] if error_code else None
        safe_duration = float(duration_ms) if duration_ms is not None else None

        with self.database.connect() as conn:
            conn.execute(
                """
                INSERT INTO tool_audit_log (
                    audit_id,
                    task_id,
                    step_id,
                    tool_name,
                    risk_tier,
                    arguments_summary_json,
                    outcome,
                    error_code,
                    error_message,
                    approval_token_id,
                    duration_ms,
                    created_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
                """,
                (
                    resolved_id,
                    task_id,
                    step_id,
                    resolved_tool,
                    int(resolved_tier),
                    json.dumps(safe_args, ensure_ascii=False, sort_keys=True),
                    resolved_outcome.value,
                    safe_error_code,
                    safe_error_msg,
                    approval_token_id,
                    safe_duration,
                    resolved_ts,
                ),
            )
            conn.execute(
                """
                DELETE FROM tool_audit_log
                WHERE id NOT IN (
                    SELECT id FROM tool_audit_log
                    ORDER BY created_at DESC, id DESC
                    LIMIT ?
                );
                """,
                (self.max_rows,),
            )

        return ToolAuditRecord(
            audit_id=resolved_id,
            task_id=task_id,
            step_id=step_id,
            tool_name=resolved_tool,
            risk_tier=resolved_tier,
            arguments_summary=safe_args,
            outcome=resolved_outcome,
            error_code=safe_error_code,
            error_message=safe_error_msg,
            approval_token_id=approval_token_id,
            duration_ms=safe_duration,
            created_at=resolved_ts,
        )

    def list_events(
        self,
        *,
        task_id: str | None = None,
        limit: int = 50,
    ) -> tuple[list[ToolAuditRecord], int]:
        clamped = max(1, min(int(limit), 500))
        with self.database.connect() as conn:
            if task_id:
                total_row = conn.execute(
                    "SELECT COUNT(*) FROM tool_audit_log WHERE task_id = ?;",
                    (task_id,),
                ).fetchone()
                rows = conn.execute(
                    """
                    SELECT audit_id, task_id, step_id, tool_name, risk_tier,
                           arguments_summary_json, outcome, error_code,
                           error_message, approval_token_id, duration_ms, created_at
                    FROM tool_audit_log
                    WHERE task_id = ?
                    ORDER BY created_at DESC, id DESC
                    LIMIT ?;
                    """,
                    (task_id, clamped),
                ).fetchall()
            else:
                total_row = conn.execute(
                    "SELECT COUNT(*) FROM tool_audit_log;"
                ).fetchone()
                rows = conn.execute(
                    """
                    SELECT audit_id, task_id, step_id, tool_name, risk_tier,
                           arguments_summary_json, outcome, error_code,
                           error_message, approval_token_id, duration_ms, created_at
                    FROM tool_audit_log
                    ORDER BY created_at DESC, id DESC
                    LIMIT ?;
                    """,
                    (clamped,),
                ).fetchall()

        total_count = int(total_row[0]) if total_row is not None else 0
        records: list[ToolAuditRecord] = []
        for row in rows:
            parsed_args = json.loads(str(row["arguments_summary_json"] or "{}"))
            records.append(
                ToolAuditRecord(
                    audit_id=str(row["audit_id"]),
                    task_id=str(row["task_id"]) if row["task_id"] is not None else None,
                    step_id=str(row["step_id"]) if row["step_id"] is not None else None,
                    tool_name=str(row["tool_name"]),
                    risk_tier=RiskTier(int(row["risk_tier"])),
                    arguments_summary=parsed_args if isinstance(parsed_args, dict) else {},
                    outcome=ToolAuditOutcome(str(row["outcome"])),
                    error_code=(
                        str(row["error_code"]) if row["error_code"] is not None else None
                    ),
                    error_message=(
                        str(row["error_message"]) if row["error_message"] is not None else None
                    ),
                    approval_token_id=(
                        str(row["approval_token_id"])
                        if row["approval_token_id"] is not None
                        else None
                    ),
                    duration_ms=(
                        float(row["duration_ms"]) if row["duration_ms"] is not None else None
                    ),
                    created_at=str(row["created_at"]),
                )
            )
        return records, total_count
