"""Bounded Rapid Learning routing & PolicyDeltaEngine (`PHASE-J J2`).

Translates interpreted `FeedbackEvent` signals into:
- Clamped `BehaviourPolicyDelta` modifiers (`[-0.5, +0.5]`) scoped by desktop context (`behaviour`)
- Active `PreferenceMemory` overrides (`preference`) taking effect on subsequent cognitive turns
- New `SemanticMemory` facts superseding non-pinned conflicting rows via `superseded_by`

All state transitions record complete `before_state` / `after_state` audit snapshots inside
`LearningAuditStore`.
"""

from __future__ import annotations

import re
from collections.abc import Sequence
from dataclasses import dataclass, replace
from datetime import UTC, datetime
from typing import Any

from echo_core.learning.store import LearningAuditStore
from echo_core.learning.types import (
    FeedbackEvent,
    LearningEventRecord,
    PolicyDeltaRecord,
    clamp_policy_delta,
    normalize_context_scope,
    normalize_policy_target_key,
)
from echo_core.memory.preferences import PreferenceMemory
from echo_core.memory.repository import MemoryRepository
from echo_core.memory.types import PreferenceMemoryRecord, SemanticMemoryRecord
from echo_core.storage.sqlite import SQLiteDatabase

_SWITCHED_FROM_TO_RE = re.compile(
    r"\b(?:switched|moved|changed|migrated)\b.*\bfrom\s+([^,.!?;]+?)\s+to\s+([^.!?;]+)",
    re.IGNORECASE,
)
_WORD_RE = re.compile(r"[a-z0-9]+")
_CODING_PHRASE_RE = re.compile(
    r"\b(?:while|during|when)\s+(?:coding|programming|working|focusing|in\s+ide)\b",
    re.IGNORECASE,
)
_EXPLICIT_DELTA_STEP_SCALE = 0.55
_IMPLICIT_DELTA_STEP_SCALE = 0.35

_SEMANTIC_KEY_TO_CATEGORY: dict[str, str] = {
    "name": "user_profile",
    "city": "user_profile",
    "role": "user_profile",
    "timezone": "user_profile",
    "editor": "workspace",
    "language": "workspace",
    "framework": "workspace",
    "os": "workspace",
}


def _tokens(text: str) -> set[str]:
    return {tok for tok in _WORD_RE.findall(text.lower()) if len(tok) >= 2}


def _infer_context_scope(event: FeedbackEvent) -> str:
    ctx = event.context
    for field_name in ("context_scope", "app_category", "context_category", "category", "scope"):
        raw = ctx.get(field_name)
        if isinstance(raw, str) and raw.strip():
            return normalize_context_scope(raw)
    if _CODING_PHRASE_RE.search(event.signal_summary):
        return "development"
    return "global"


def _parse_utc_timestamp(ts_str: str | None) -> datetime:
    if not ts_str:
        return datetime.now(tz=UTC)
    cleaned = ts_str.strip()
    if cleaned.endswith("Z"):
        cleaned = f"{cleaned[:-1]}+00:00"
    parsed = datetime.fromisoformat(cleaned)
    return parsed if parsed.tzinfo is not None else parsed.replace(tzinfo=UTC)


@dataclass(frozen=True, slots=True)
class ConfidenceGateConfig:
    """Confidence and repetition gating bounds protecting against noisy signals (`J3`)."""

    min_noise_confidence: float = 0.40
    min_explicit_confidence: float = 0.65
    min_implicit_auto_confidence: float = 0.90
    required_repetitions: int = 2
    repetition_window_seconds: float = 1800.0


@dataclass(frozen=True, slots=True)
class PolicyRollbackResult:
    """Result of rolling back an audited learning event (`J3`)."""

    reverted: bool
    already_reverted: bool
    event_record: LearningEventRecord
    restored_delta: PolicyDeltaRecord | None = None
    broadcast_delta_update: bool = False


@dataclass(frozen=True, slots=True)
class PolicyApplicationResult:
    """Outcome of routing a single interpreted `FeedbackEvent` (`J2`)."""

    applied: bool
    domain: str
    event_record: LearningEventRecord
    policy_delta: PolicyDeltaRecord | None = None
    preference_record: PreferenceMemoryRecord | None = None
    semantic_record: SemanticMemoryRecord | None = None
    superseded_semantic_ids: tuple[int, ...] = ()
    skipped_reason: str | None = None


@dataclass(frozen=True, slots=True)
class PolicyApplicationBatchResult:
    """Aggregate result for applying one or more feedback events (`J2`)."""

    results: tuple[PolicyApplicationResult, ...]
    updated_deltas: tuple[PolicyDeltaRecord, ...]


class PolicyDeltaEngine:
    """Deterministic `J2`/`J3` adapter for gated feedback and full undo rollback."""

    def __init__(
        self,
        database: SQLiteDatabase,
        *,
        audit_store: LearningAuditStore | None = None,
        repository: MemoryRepository | None = None,
        preference_memory: PreferenceMemory | None = None,
        gate_config: ConfidenceGateConfig | None = None,
    ) -> None:
        self.database = database
        self.audit_store = audit_store or LearningAuditStore(database)
        self.repository = repository or MemoryRepository(database)
        self.preference_memory = preference_memory or PreferenceMemory(self.repository)
        self.gate_config = gate_config or ConfidenceGateConfig()

    def apply_event(
        self,
        event: FeedbackEvent,
        *,
        now_iso: str | None = None,
    ) -> PolicyApplicationResult:
        """Gate and route one `FeedbackEvent` into bounded behaviour delta or memory stores."""
        if event.target_domain not in {"behaviour", "preference", "semantic"}:
            reason = (
                "task_domain_deferred" if event.target_domain == "task" else "no_target_domain"
            )
            persisted = self.audit_store.record_event(
                replace(event, applied=False),
                now_iso=now_iso,
            )
            return PolicyApplicationResult(
                applied=False,
                domain=event.target_domain,
                event_record=persisted,
                skipped_reason=reason,
            )

        gate_allowed, gate_reason, gate_meta = self._evaluate_confidence_gate(
            event,
            now_iso=now_iso,
        )
        if not gate_allowed:
            persisted = self.audit_store.record_event(
                replace(event, applied=False, after_state=gate_meta),
                now_iso=now_iso,
            )
            return PolicyApplicationResult(
                applied=False,
                domain=event.target_domain,
                event_record=persisted,
                skipped_reason=gate_reason,
            )

        if event.target_domain == "behaviour":
            return self._apply_behaviour_event(event, now_iso=now_iso, gate_meta=gate_meta)
        if event.target_domain == "preference":
            return self._apply_preference_event(event, now_iso=now_iso, gate_meta=gate_meta)
        return self._apply_semantic_event(event, now_iso=now_iso, gate_meta=gate_meta)

    def rollback_learning_event(
        self,
        event_id: int,
        *,
        now_iso: str | None = None,
    ) -> PolicyRollbackResult:
        """Revert an audited learning event and restore exact prior SQLite state (`J3`)."""
        record = self.audit_store.get_event(event_id)
        if record is None:
            raise LookupError(f"Learning event {event_id} not found")
        if record.reverted_at is not None:
            return PolicyRollbackResult(
                reverted=False,
                already_reverted=True,
                event_record=record,
                broadcast_delta_update=False,
            )

        ts = now_iso or datetime.now(tz=UTC).strftime("%Y-%m-%dT%H:%M:%S.%fZ")
        if not record.applied:
            reverted_rec = self.audit_store.mark_reverted(
                record.id,
                reverted_at=ts,
                deactivate_linked_delta=False,
            )
            assert reverted_rec is not None
            return PolicyRollbackResult(
                reverted=True,
                already_reverted=False,
                event_record=reverted_rec,
                broadcast_delta_update=False,
            )

        if record.target_domain == "behaviour":
            target_key = str(
                record.before_state.get("target_key")
                or record.extracted_key
                or record.context.get("related_behaviour")
                or ""
            )
            context_scope = str(
                record.before_state.get("context_scope")
                or _infer_context_scope(
                    FeedbackEvent(
                        feedback_type=record.feedback_type,
                        target_domain=record.target_domain,
                        source=record.source,
                        signal_summary=record.signal_summary,
                        confidence=record.confidence,
                        context=record.context,
                    )
                )
            )
            raw_before = record.before_state.get("delta")
            before_delta = float(raw_before) if isinstance(raw_before, (int, float)) else None
            before_uid = (
                str(record.before_state["delta_uid"])
                if isinstance(record.before_state.get("delta_uid"), str)
                else None
            )
            reverted_rec, restored_delta = self.audit_store.rollback_policy_delta_state(
                event_id=record.id,
                target_key=target_key,
                context_scope=context_scope,
                before_delta=before_delta,
                before_delta_uid=before_uid,
                reverted_at=ts,
            )
            assert reverted_rec is not None
            return PolicyRollbackResult(
                reverted=True,
                already_reverted=False,
                event_record=reverted_rec,
                restored_delta=restored_delta,
                broadcast_delta_update=True,
            )

        if record.target_domain == "preference":
            created_pref_id = record.after_state.get("preference_id")
            expected_id = int(created_pref_id) if isinstance(created_pref_id, int) else None
            if expected_id is not None:
                self.repository.delete_memory("preference", expected_id)
            for prev in record.before_state.get("previous", []):
                if isinstance(prev, dict) and isinstance(prev.get("id"), int):
                    self.repository.clear_superseded(
                        "preference",
                        memory_id=int(prev["id"]),
                        expected_superseded_by=expected_id,
                    )
            reverted_rec = self.audit_store.mark_reverted(
                record.id,
                reverted_at=ts,
                deactivate_linked_delta=False,
            )
            assert reverted_rec is not None
            return PolicyRollbackResult(
                reverted=True,
                already_reverted=False,
                event_record=reverted_rec,
            )

        if record.target_domain == "semantic":
            created_sem_id = record.after_state.get("semantic_id")
            expected_id = int(created_sem_id) if isinstance(created_sem_id, int) else None
            if expected_id is not None:
                self.repository.delete_memory("semantic", expected_id)
            for prev in record.before_state.get("superseded_semantic", []):
                if isinstance(prev, dict) and isinstance(prev.get("id"), int):
                    self.repository.clear_superseded(
                        "semantic",
                        memory_id=int(prev["id"]),
                        expected_superseded_by=expected_id,
                    )
            reverted_rec = self.audit_store.mark_reverted(
                record.id,
                reverted_at=ts,
                deactivate_linked_delta=False,
            )
            assert reverted_rec is not None
            return PolicyRollbackResult(
                reverted=True,
                already_reverted=False,
                event_record=reverted_rec,
            )

        reverted_rec = self.audit_store.mark_reverted(
            record.id,
            reverted_at=ts,
            deactivate_linked_delta=False,
        )
        assert reverted_rec is not None
        return PolicyRollbackResult(
            reverted=True,
            already_reverted=False,
            event_record=reverted_rec,
        )

    def _evaluate_confidence_gate(
        self,
        event: FeedbackEvent,
        *,
        now_iso: str | None,
    ) -> tuple[bool, str | None, dict[str, Any]]:
        """Require high confidence or repeated agreeing signals within decay window (`J3`)."""
        if event.confidence < self.gate_config.min_noise_confidence:
            return (
                False,
                "low_confidence_noise",
                {
                    "gate_status": "rejected_noise",
                    "confidence": event.confidence,
                    "min_required": self.gate_config.min_noise_confidence,
                },
            )

        is_implicit = event.feedback_type == "implicit_dismissal"
        direct_threshold = (
            self.gate_config.min_implicit_auto_confidence
            if is_implicit
            else self.gate_config.min_explicit_confidence
        )
        if event.confidence >= direct_threshold:
            return True, None, {"gate_status": "direct_confidence"}

        norm_key = normalize_policy_target_key(
            event.extracted_key or str(event.context.get("related_behaviour") or "")
        )
        norm_scope = _infer_context_scope(event)
        ref_dt = _parse_utc_timestamp(now_iso)
        window = max(1.0, float(self.gate_config.repetition_window_seconds))
        sign = -1 if event.polarity < 0 else 1

        prior_events = self.audit_store.list_events(
            target_domain=event.target_domain,
            include_reverted=False,
            limit=200,
        )
        in_window_matches = 0
        decayed_matches = 0
        for prior in prior_events:
            if prior.applied:
                continue
            prior_key = normalize_policy_target_key(
                prior.extracted_key or str(prior.context.get("related_behaviour") or "")
            )
            if prior_key != norm_key:
                continue
            prior_scope = _infer_context_scope(
                FeedbackEvent(
                    feedback_type=prior.feedback_type,
                    target_domain=prior.target_domain,
                    source=prior.source,
                    signal_summary=prior.signal_summary,
                    confidence=prior.confidence,
                    context=prior.context,
                )
            )
            if prior_scope != norm_scope:
                continue
            prior_sign = -1 if prior.polarity < 0 else 1
            if prior_sign != sign:
                continue
            elapsed = (ref_dt - _parse_utc_timestamp(prior.created_at)).total_seconds()
            age_seconds = max(0.0, elapsed)
            if age_seconds <= window:
                in_window_matches += 1
            else:
                decayed_matches += 1

        total_agreeing = in_window_matches + 1
        required = max(1, int(self.gate_config.required_repetitions))
        if total_agreeing < required:
            return (
                False,
                "pending_repetition",
                {
                    "gate_status": "pending_repetition",
                    "target_key": norm_key,
                    "context_scope": norm_scope,
                    "repetition_count": total_agreeing,
                    "required_repetitions": required,
                    "decayed_prior_signals": decayed_matches,
                    "window_seconds": window,
                },
            )

        return (
            True,
            None,
            {
                "gate_status": "passed_repetition",
                "repetition_count": total_agreeing,
                "required_repetitions": required,
                "decayed_prior_signals": decayed_matches,
            },
        )

    def apply_events(
        self,
        events: Sequence[FeedbackEvent],
        *,
        now_iso: str | None = None,
    ) -> PolicyApplicationBatchResult:
        results: list[PolicyApplicationResult] = []
        updated_deltas: list[PolicyDeltaRecord] = []
        for event in events:
            res = self.apply_event(event, now_iso=now_iso)
            results.append(res)
            if res.policy_delta is not None:
                updated_deltas.append(res.policy_delta)
        return PolicyApplicationBatchResult(
            results=tuple(results),
            updated_deltas=tuple(updated_deltas),
        )

    def list_active_deltas(
        self,
        *,
        context_scope: str | None = None,
        limit: int = 200,
    ) -> list[PolicyDeltaRecord]:
        return self.audit_store.list_active_policy_deltas(
            context_scope=context_scope,
            limit=limit,
        )

    def _apply_behaviour_event(
        self,
        event: FeedbackEvent,
        *,
        now_iso: str | None,
        gate_meta: dict[str, Any] | None = None,
    ) -> PolicyApplicationResult:
        raw_key = event.extracted_key or str(event.context.get("related_behaviour") or "")
        target_key = normalize_policy_target_key(raw_key)
        if not target_key:
            persisted = self.audit_store.record_event(
                replace(event, applied=False),
                now_iso=now_iso,
            )
            return PolicyApplicationResult(
                applied=False,
                domain="behaviour",
                event_record=persisted,
                skipped_reason="missing_behaviour_target_key",
            )

        context_scope = _infer_context_scope(event)
        existing = self.audit_store.get_active_policy_delta(target_key, context_scope)
        previous_delta = existing.delta if existing is not None else 0.0

        step_scale = (
            _IMPLICIT_DELTA_STEP_SCALE
            if event.feedback_type == "implicit_dismissal"
            else _EXPLICIT_DELTA_STEP_SCALE
        )
        step_delta = clamp_policy_delta(event.polarity * step_scale)
        new_delta = clamp_policy_delta(previous_delta + step_delta)

        before_state: dict[str, Any] = {
            "target_key": target_key,
            "context_scope": context_scope,
            "delta": previous_delta if existing is not None else None,
            "delta_uid": existing.delta_uid if existing is not None else None,
        }
        _, saved_delta = self.audit_store.upsert_policy_delta(
            target_key=target_key,
            context_scope=context_scope,
            delta=new_delta,
            now_iso=now_iso,
        )
        after_state: dict[str, Any] = {
            "target_key": saved_delta.target_key,
            "context_scope": saved_delta.context_scope,
            "delta": saved_delta.delta,
            "delta_uid": saved_delta.delta_uid,
            **(gate_meta or {}),
        }

        persisted_event = self.audit_store.record_event(
            replace(
                event,
                applied=True,
                before_state=before_state,
                after_state=after_state,
            ),
            now_iso=now_iso,
        )
        self.audit_store.link_policy_delta_source_event(saved_delta.id, persisted_event.id)
        linked_delta = replace(saved_delta, source_event_id=persisted_event.id)
        return PolicyApplicationResult(
            applied=True,
            domain="behaviour",
            event_record=persisted_event,
            policy_delta=linked_delta,
        )

    def _apply_preference_event(
        self,
        event: FeedbackEvent,
        *,
        now_iso: str | None,
        gate_meta: dict[str, Any] | None = None,
    ) -> PolicyApplicationResult:
        pref_key = (event.extracted_key or "communication_style").strip().lower()
        pref_value = (event.extracted_value or event.signal_summary).strip()
        scope = _infer_context_scope(event)
        if not pref_value:
            persisted = self.audit_store.record_event(
                replace(event, applied=False),
                now_iso=now_iso,
            )
            return PolicyApplicationResult(
                applied=False,
                domain="preference",
                event_record=persisted,
                skipped_reason="empty_preference_value",
            )

        existing = [
            item
            for item in self.preference_memory.list_preferences(scope=scope, limit=200)
            if item.pref_key == pref_key
        ]
        before_state: dict[str, Any] = {
            "scope": scope,
            "pref_key": pref_key,
            "previous": [
                {"id": item.id, "pref_value": item.pref_value}
                for item in existing
            ],
        }
        created = self.preference_memory.set_preference(
            pref_key=pref_key,
            pref_value=pref_value,
            scope=scope,
            priority=10,
            source="rapid_learning_preference",
            confidence=max(0.85, event.confidence),
            importance=0.90,
            user_pinned=True,
            supersede_existing=True,
            metadata={"learning_event_uid": event.event_uid},
            now=now_iso,
        )
        after_state: dict[str, Any] = {
            "preference_id": created.id,
            "scope": created.scope,
            "pref_key": created.pref_key,
            "pref_value": created.pref_value,
            **(gate_meta or {}),
        }
        persisted_event = self.audit_store.record_event(
            replace(
                event,
                applied=True,
                before_state=before_state,
                after_state=after_state,
            ),
            now_iso=now_iso,
        )
        return PolicyApplicationResult(
            applied=True,
            domain="preference",
            event_record=persisted_event,
            preference_record=created,
        )

    def _apply_semantic_event(
        self,
        event: FeedbackEvent,
        *,
        now_iso: str | None,
        gate_meta: dict[str, Any] | None = None,
    ) -> PolicyApplicationResult:
        raw_key = (event.extracted_key or "user_fact").strip().lower()
        raw_value = (event.extracted_value or "").strip()
        if not raw_value:
            persisted = self.audit_store.record_event(
                replace(event, applied=False),
                now_iso=now_iso,
            )
            return PolicyApplicationResult(
                applied=False,
                domain="semantic",
                event_record=persisted,
                skipped_reason="empty_semantic_value",
            )

        category = _SEMANTIC_KEY_TO_CATEGORY.get(raw_key, "general")
        subject = f"user.{raw_key}" if raw_key != "user_fact" else "user.fact"
        fact_text = (
            f"User's {raw_key} is {raw_value}"
            if raw_key in _SEMANTIC_KEY_TO_CATEGORY
            else raw_value
        )

        active_semantic = self.repository.list_active_semantic(limit=300, now=now_iso)
        conflicting = self._find_conflicting_semantic(
            event=event,
            raw_key=raw_key,
            subject=subject,
            active_rows=active_semantic,
        )
        before_state: dict[str, Any] = {
            "superseded_semantic": [
                {
                    "id": item.id,
                    "subject": item.subject,
                    "fact": item.fact,
                    "category": item.category,
                }
                for item in conflicting
            ]
        }
        created = self.repository.create_semantic(
            subject=subject,
            fact=fact_text,
            category=category,
            source="rapid_learning_correction",
            confidence=max(0.85, event.confidence),
            importance=0.85,
            user_pinned=False,
            metadata={"learning_event_uid": event.event_uid, "extracted_key": raw_key},
            now=now_iso,
        )
        superseded_ids: list[int] = []
        for old in conflicting:
            if self.repository.supersede_memory("semantic", old_id=old.id, new_id=created.id):
                superseded_ids.append(old.id)

        after_state: dict[str, Any] = {
            "semantic_id": created.id,
            "subject": created.subject,
            "fact": created.fact,
            "category": created.category,
            "superseded_ids": superseded_ids,
            **(gate_meta or {}),
        }
        persisted_event = self.audit_store.record_event(
            replace(
                event,
                applied=True,
                before_state=before_state,
                after_state=after_state,
            ),
            now_iso=now_iso,
        )
        return PolicyApplicationResult(
            applied=True,
            domain="semantic",
            event_record=persisted_event,
            semantic_record=created,
            superseded_semantic_ids=tuple(superseded_ids),
        )

    @staticmethod
    def _find_conflicting_semantic(
        *,
        event: FeedbackEvent,
        raw_key: str,
        subject: str,
        active_rows: Sequence[SemanticMemoryRecord],
    ) -> list[SemanticMemoryRecord]:
        matches: list[SemanticMemoryRecord] = []
        switched_match = _SWITCHED_FROM_TO_RE.search(event.signal_summary)
        replaced_terms = _tokens(switched_match.group(1)) if switched_match else set()
        new_terms = _tokens(event.extracted_value or "")

        for row in active_rows:
            if row.user_pinned:
                continue
            row_subj_lower = row.subject.strip().lower()
            row_fact_tokens = _tokens(f"{row.subject} {row.fact}")

            if row_subj_lower == subject:
                matches.append(row)
                continue
            if raw_key in _SEMANTIC_KEY_TO_CATEGORY and raw_key in row_fact_tokens:
                matches.append(row)
                continue
            if replaced_terms and (replaced_terms & row_fact_tokens):
                matches.append(row)
                continue
            # Explicit negation ("Not X, use Y" / "I moved to Y") sharing >= 2 tokens.
            stop_words = {"not", "actually", "sorry", "no", "correction", "fyi"}
            summary_tokens = _tokens(event.signal_summary) - stop_words
            has_overlap = len(summary_tokens & row_fact_tokens) >= 2
            already_matches_new = bool(new_terms and new_terms.issubset(row_fact_tokens))
            if raw_key == "user_fact" and has_overlap and not already_matches_new:
                matches.append(row)
        return matches


__all__ = [
    "ConfidenceGateConfig",
    "PolicyApplicationBatchResult",
    "PolicyApplicationResult",
    "PolicyDeltaEngine",
    "PolicyRollbackResult",
]
