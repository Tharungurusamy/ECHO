"""Tests for `PHASE-J J3`: confidence/repetition gating, rollback round-trips & WS reversion."""

from __future__ import annotations

import hashlib
import sqlite3
from pathlib import Path

from fastapi.testclient import TestClient

from echo_core.config import EchoCoreConfig
from echo_core.learning import (
    DesktopFeedbackInput,
    FeedbackEvent,
    FeedbackInterpreter,
    LearningAuditStore,
    PolicyDeltaEngine,
)
from echo_core.memory import MemoryRepository, PreferenceMemory
from echo_core.server.app import create_app
from echo_core.storage.sqlite import SQLiteDatabase


def test_confidence_repetition_gate_decays_single_signal_and_blocks_noise(
    tmp_path: Path,
) -> None:
    db = SQLiteDatabase(tmp_path / "j3_gate.sqlite3")
    db.run_migrations()
    engine = PolicyDeltaEngine(db)
    interpreter = FeedbackInterpreter()

    # 1. Repeated very low-confidence noise never hard-locks a policy delta.
    for idx in range(5):
        noise = FeedbackEvent(
            feedback_type="implicit_dismissal",
            target_domain="behaviour",
            source="desktop_signal",
            signal_summary=f"Ambiguous brush #{idx}",
            extracted_key="wander",
            polarity=-0.6,
            confidence=0.25,
            context={"context_category": "browser"},
        )
        res = engine.apply_event(noise, now_iso=f"2026-12-10T10:0{idx}:00Z")
        assert res.applied is False
        assert res.skipped_reason == "low_confidence_noise"
    assert engine.list_active_deltas() == []

    # 2. Single ambiguous implicit dismissal (`confidence=0.65`) decays outside 30m window.
    sig1 = interpreter.interpret_desktop_signal(
        DesktopFeedbackInput(
            cue_kind="dragged_shortly_after_autonomous_action",
            related_behaviour="wander",
            elapsed_seconds=1.1,
            context_category="coding",
            confidence=0.65,
            polarity=-0.7,
        )
    )
    res_old = engine.apply_event(sig1, now_iso="2026-12-10T10:00:00Z")
    assert res_old.applied is False
    assert res_old.skipped_reason == "pending_repetition"
    assert engine.list_active_deltas() == []

    # 40 minutes later (> 1800s window), a lone dismissal still sees decayed prior & remains gated.
    sig2 = interpreter.interpret_desktop_signal(
        DesktopFeedbackInput(
            cue_kind="dragged_shortly_after_autonomous_action",
            related_behaviour="wander",
            elapsed_seconds=1.1,
            context_category="coding",
            confidence=0.65,
            polarity=-0.7,
        )
    )
    res_decayed = engine.apply_event(sig2, now_iso="2026-12-10T10:40:00Z")
    assert res_decayed.applied is False
    assert res_decayed.skipped_reason == "pending_repetition"
    assert res_decayed.event_record.after_state["decayed_prior_signals"] == 1
    assert engine.list_active_deltas() == []

    # 3. Agreeing repetition within window (5 mins later) passes gate & applies delta cleanly!
    sig3 = interpreter.interpret_desktop_signal(
        DesktopFeedbackInput(
            cue_kind="wander_interrupted_by_user",
            related_behaviour="wander",
            elapsed_seconds=0.8,
            context_category="coding",
            confidence=0.68,
            polarity=-0.7,
        )
    )
    res_passed = engine.apply_event(sig3, now_iso="2026-12-10T10:45:00Z")
    assert res_passed.applied is True
    assert res_passed.event_record.after_state["gate_status"] == "passed_repetition"
    assert res_passed.policy_delta is not None
    assert res_passed.policy_delta.target_key == "wander"
    assert res_passed.policy_delta.context_scope == "development"
    assert -0.5 <= res_passed.policy_delta.delta < 0.0


def test_rollback_restores_exact_prior_behaviour_preference_and_semantic_state(
    tmp_path: Path,
) -> None:
    db = SQLiteDatabase(tmp_path / "j3_rollback.sqlite3")
    db.run_migrations()
    repo = MemoryRepository(db)
    prefs = PreferenceMemory(repo)
    engine = PolicyDeltaEngine(db, repository=repo, preference_memory=prefs)
    audit = LearningAuditStore(db)

    # Seed baseline Preference & Semantic memories
    base_pref = prefs.set_preference(
        pref_key="response_brevity",
        pref_value="Provide balanced medium-length answers",
        scope="global",
    )
    base_sem = repo.create_semantic(
        subject="user.editor",
        fact="User's editor is VS Code",
        category="workspace",
    )

    # Apply stacked behaviour deltas E1 -> E2
    e1 = engine.apply_event(
        FeedbackEvent(
            feedback_type="explicit_preference",
            target_domain="behaviour",
            source="chat_turn",
            signal_summary="Wander slightly less in browser",
            extracted_key="wander",
            polarity=-0.5,
            confidence=0.90,
            context={"app_category": "browser"},
        )
    )
    e2 = engine.apply_event(
        FeedbackEvent(
            feedback_type="explicit_preference",
            target_domain="behaviour",
            source="chat_turn",
            signal_summary="Wander even less in browser",
            extracted_key="wander",
            polarity=-0.9,
            confidence=0.95,
            context={"app_category": "browser"},
        )
    )
    assert e1.policy_delta is not None and e2.policy_delta is not None
    first_delta_val = e1.policy_delta.delta
    assert e2.policy_delta.delta == -0.5

    # Undo E2 -> exact prior E1 float delta restored!
    rb_e2 = engine.rollback_learning_event(e2.event_record.id)
    assert rb_e2.reverted is True
    assert rb_e2.broadcast_delta_update is True
    assert rb_e2.restored_delta is not None
    assert abs(rb_e2.restored_delta.delta - first_delta_val) < 1e-6

    # Undo E1 -> no active delta remains!
    rb_e1 = engine.rollback_learning_event(e1.event_record.id)
    assert rb_e1.reverted is True
    assert rb_e1.broadcast_delta_update is True
    assert rb_e1.restored_delta is None
    assert audit.list_active_policy_deltas() == []

    # Apply Preference override P2 & verify rollback restores exact prior P1 cleanly
    e_pref = engine.apply_event(
        FeedbackEvent(
            feedback_type="explicit_preference",
            target_domain="preference",
            source="chat_turn",
            signal_summary="Keep answers ultra concise",
            extracted_key="response_brevity",
            extracted_value="Keep answers concise and brief",
            polarity=0.92,
            confidence=0.95,
        )
    )
    assert e_pref.preference_record is not None
    assert [p.id for p in prefs.list_preferences()] == [e_pref.preference_record.id]

    rb_pref = engine.rollback_learning_event(e_pref.event_record.id)
    assert rb_pref.reverted is True
    restored_prefs = prefs.list_preferences()
    assert len(restored_prefs) == 1
    assert restored_prefs[0].id == base_pref.id
    assert restored_prefs[0].pref_value == base_pref.pref_value

    # Apply Semantic correction S2 & verify rollback restores exact prior S1 cleanly
    e_sem = engine.apply_event(
        FeedbackEvent(
            feedback_type="explicit_correction",
            target_domain="semantic",
            source="chat_turn",
            signal_summary="My editor is Neovim",
            extracted_key="editor",
            extracted_value="Neovim",
            polarity=0.0,
            confidence=0.92,
        )
    )
    assert e_sem.semantic_record is not None
    assert base_sem.id in e_sem.superseded_semantic_ids

    rb_sem = engine.rollback_learning_event(e_sem.event_record.id)
    assert rb_sem.reverted is True
    restored_sem = repo.list_active_semantic(limit=50)
    assert [s.id for s in restored_sem] == [base_sem.id]
    with sqlite3.connect(db.db_path) as conn:
        sup = conn.execute(
            "SELECT superseded_by FROM semantic_memories WHERE id = ?;",
            (base_sem.id,),
        ).fetchone()
    assert sup is not None and sup[0] is None


def test_rollback_endpoint_broadcasts_ws_reversion_and_preserves_nn_checksums(
    tmp_path: Path,
) -> None:
    manifest_path = (
        Path(__file__).resolve().parents[1] / "models" / "behaviour" / "v0.1.0" / "manifest.json"
    )
    model_path = (
        Path(__file__).resolve().parents[1] / "models" / "behaviour" / "v0.1.0" / "model.pt"
    )
    manifest_before = hashlib.sha256(manifest_path.read_bytes()).hexdigest()
    model_before = hashlib.sha256(model_path.read_bytes()).hexdigest()

    app = create_app(EchoCoreConfig(data_dir=tmp_path / "j3_ws_undo"))
    with TestClient(app) as client:
        # Non-existent rollback returns 404
        missing = client.post("/v1/learning/events/99999/rollback")
        assert missing.status_code == 404

        with client.websocket_connect("/v1/events") as ws:
            welcome = ws.receive_json()
            assert welcome["type"] == "system.connected"

            applied = client.post(
                "/v1/learning/apply",
                json={
                    "text": "Stop following my cursor while coding",
                    "source": "chat_turn",
                    "context": {"app_category": "coding"},
                },
            )
            assert applied.status_code == 200
            event_id = applied.json()["events"][0]["id"]

            ws_apply = ws.receive_json()
            assert ws_apply["type"] == "learning.policy_delta_updated"
            assert len(ws_apply["payload"]["active_deltas"]) == 1

            undo = client.post(f"/v1/learning/events/{event_id}/rollback")
            assert undo.status_code == 200
            undo_data = undo.json()
            assert undo_data["reverted"] is True
            assert undo_data["already_reverted"] is False
            assert undo_data["event"]["reverted_at"] is not None
            assert undo_data["active_deltas"] == []

            ws_revert = ws.receive_json()
            assert ws_revert["type"] == "learning.policy_delta_updated"
            assert ws_revert["payload"]["active_deltas"] == []

            # Repeating rollback is cleanly idempotent
            undo_again = client.post(f"/v1/learning/events/{event_id}/rollback")
            assert undo_again.status_code == 200
            assert undo_again.json()["reverted"] is False
            assert undo_again.json()["already_reverted"] is True

    assert hashlib.sha256(manifest_path.read_bytes()).hexdigest() == manifest_before
    assert hashlib.sha256(model_path.read_bytes()).hexdigest() == model_before
