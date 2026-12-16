"""SQLite persistence & strict non-content sanitization for perception audit logs (`PHASE-M M4`)."""

from __future__ import annotations

import uuid
from dataclasses import dataclass
from datetime import UTC, datetime

from echo_core.logging_utils import redact_secrets
from echo_core.storage.sqlite import SQLiteDatabase

VALID_PERCEPTION_TIERS: frozenset[str] = frozenset(
    {"tier0", "tier1", "tier2", "tier2_multimodal"}
)
VALID_AUDIT_OUTCOMES: frozenset[str] = frozenset(
    {
        "captured",
        "blocked_by_user_setting",
        "blocked_by_consent",
        "blocked_by_denylist",
        "blocked_by_tcc",
        "unavailable",
        "timed_out",
    }
)


def _utc_now_iso() -> str:
    return datetime.now(UTC).isoformat(timespec="milliseconds").replace("+00:00", "Z")


def _sanitize_app_name(raw: str | None) -> str | None:
    if raw is None:
        return None
    collapsed = " ".join(raw.splitlines()).strip()
    if not collapsed:
        return None
    redacted = redact_secrets(collapsed)
    return redacted[:80]


def _sanitize_bundle_id(raw: str | None) -> str | None:
    if raw is None:
        return None
    cleaned = raw.strip().lower()
    if not cleaned:
        return None
    return cleaned[:120]


@dataclass(frozen=True, slots=True)
class PerceptionAuditRecord:
    """Strictly non-content perception access audit record."""

    event_id: str
    timestamp: str
    tier: str
    app_name: str | None
    bundle_identifier: str | None
    outcome: str
    used_multimodal_image: bool
    redaction_count: int


class PerceptionAuditStore:
    """Stores and queries strictly non-content perception audit events in SQLite v8."""

    def __init__(self, database: SQLiteDatabase, *, max_rows: int = 2000) -> None:
        self.database = database
        self.max_rows = max(50, int(max_rows))

    def record_event(
        self,
        *,
        tier: str,
        outcome: str,
        event_id: str | None = None,
        timestamp: str | None = None,
        app_name: str | None = None,
        bundle_identifier: str | None = None,
        used_multimodal_image: bool = False,
        redaction_count: int = 0,
    ) -> PerceptionAuditRecord:
        normalized_tier = tier.strip().lower()
        if normalized_tier not in VALID_PERCEPTION_TIERS:
            raise ValueError(f"Unsupported perception tier: {tier!r}")
        normalized_outcome = outcome.strip().lower()
        if normalized_outcome not in VALID_AUDIT_OUTCOMES:
            raise ValueError(f"Unsupported perception audit outcome: {outcome!r}")

        resolved_id = (event_id or "").strip().lower() or str(uuid.uuid4())
        resolved_ts = (timestamp or "").strip() or _utc_now_iso()
        safe_app_name = _sanitize_app_name(app_name)
        safe_bundle = _sanitize_bundle_id(bundle_identifier)
        safe_multimodal = bool(used_multimodal_image)
        safe_redactions = max(0, int(redaction_count))

        with self.database.connect() as conn:
            conn.execute(
                """
                INSERT INTO perception_audit_events (
                    event_id,
                    timestamp,
                    tier,
                    app_name,
                    bundle_identifier,
                    outcome,
                    used_multimodal_image,
                    redaction_count
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(event_id) DO NOTHING;
                """,
                (
                    resolved_id,
                    resolved_ts,
                    normalized_tier,
                    safe_app_name,
                    safe_bundle,
                    normalized_outcome,
                    1 if safe_multimodal else 0,
                    safe_redactions,
                ),
            )
            # Prune oldest rows beyond bounded retention cap.
            conn.execute(
                """
                DELETE FROM perception_audit_events
                WHERE id NOT IN (
                    SELECT id FROM perception_audit_events
                    ORDER BY timestamp DESC, id DESC
                    LIMIT ?
                );
                """,
                (self.max_rows,),
            )

        return PerceptionAuditRecord(
            event_id=resolved_id,
            timestamp=resolved_ts,
            tier=normalized_tier,
            app_name=safe_app_name,
            bundle_identifier=safe_bundle,
            outcome=normalized_outcome,
            used_multimodal_image=safe_multimodal,
            redaction_count=safe_redactions,
        )

    def list_events(self, *, limit: int = 50) -> tuple[list[PerceptionAuditRecord], int]:
        clamped = max(1, min(int(limit), 500))
        with self.database.connect() as conn:
            total_row = conn.execute(
                "SELECT COUNT(*) FROM perception_audit_events;"
            ).fetchone()
            total_count = int(total_row[0]) if total_row is not None else 0
            rows = conn.execute(
                """
                SELECT
                    event_id,
                    timestamp,
                    tier,
                    app_name,
                    bundle_identifier,
                    outcome,
                    used_multimodal_image,
                    redaction_count
                FROM perception_audit_events
                ORDER BY timestamp DESC, id DESC
                LIMIT ?;
                """,
                (clamped,),
            ).fetchall()

        records = [
            PerceptionAuditRecord(
                event_id=str(row["event_id"]),
                timestamp=str(row["timestamp"]),
                tier=str(row["tier"]),
                app_name=str(row["app_name"]) if row["app_name"] is not None else None,
                bundle_identifier=(
                    str(row["bundle_identifier"])
                    if row["bundle_identifier"] is not None
                    else None
                ),
                outcome=str(row["outcome"]),
                used_multimodal_image=bool(row["used_multimodal_image"]),
                redaction_count=int(row["redaction_count"]),
            )
            for row in rows
        ]
        return records, total_count
