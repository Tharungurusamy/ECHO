"""Tests for 5-type Memory Engine schema v2 migrations, FTS5 recall & lifecycle CRUD (`H1`)."""

from __future__ import annotations

import math
from datetime import UTC, datetime, timedelta
from pathlib import Path

import pytest

from echo_core.config import EchoCoreConfig
from echo_core.memory import MemoryRepository
from echo_core.storage.sqlite import DEFAULT_MIGRATIONS, SQLiteDatabase


def test_v1_to_v2_forward_migration_preserves_telemetry_and_is_idempotent(tmp_path: Path) -> None:
    cfg = EchoCoreConfig(data_dir=tmp_path / "echo_mem_mig")
    v1_db = SQLiteDatabase.from_config(cfg, migrations=(DEFAULT_MIGRATIONS[0],))
    assert v1_db.run_migrations() == [1]
    v1_db.record_telemetry(
        trace_id="pre-h1-trace",
        source="swift_behaviour",
        category="coding",
        chosen_behaviour="idle",
        priority_tier=5,
        payload={"ok": True},
        outcome="applied",
    )

    v2_db = SQLiteDatabase.from_config(cfg, migrations=DEFAULT_MIGRATIONS[:2])
    assert v2_db.run_migrations() == [2]
    assert v2_db.run_migrations() == []

    summary = v2_db.pragmas_summary()
    assert summary["journal_mode"] == "wal"
    assert summary["foreign_keys"] == 1
    assert summary["migrations"] == [1, 2]

    # Pre-existing telemetry remains intact across v1 -> v2 upgrade.
    recent = v2_db.list_recent_telemetry(limit=10)
    assert len(recent) == 1
    assert recent[0]["trace_id"] == "pre-h1-trace"

    with v2_db.connect() as conn:
        tables = {
            str(row[0])
            for row in conn.execute(
                "SELECT name FROM sqlite_master WHERE type IN ('table', 'view');"
            ).fetchall()
        }
    for expected in (
        "session_turns",
        "episodic_memories",
        "semantic_memories",
        "preference_memories",
        "procedural_memories",
        "episodic_memories_fts",
        "semantic_memories_fts",
    ):
        assert expected in tables


def test_all_five_memory_stores_crud_bounds_and_disk_persistence(tmp_path: Path) -> None:
    cfg = EchoCoreConfig(data_dir=tmp_path / "echo_mem_crud")
    db = SQLiteDatabase.from_config(cfg)
    db.run_migrations()
    repo = MemoryRepository(db)
    t0 = datetime(2026, 12, 6, 12, 0, tzinfo=UTC)

    turn = repo.create_session_turn(
        session_id="sess-alpha",
        role="user",
        content="Remember I prefer concise Swift diffs.",
        token_count=9,
        importance=1.7,  # Clamped to 1.0
        now=t0,
    )
    assert turn.importance == 1.0

    epi = repo.create_episodic(
        summary="Pair-programmed G4 popover UI anchored near ECHO.",
        context_tags=("swiftui", "appkit", "popover"),
        confidence=0.85,
        importance=0.75,
        now=t0,
    )
    sem = repo.create_semantic(
        subject="User OS",
        fact="Runs macOS 26.6 on Apple Silicon M5.",
        category="environment",
        confidence=-0.5,  # Clamped to 0.0
        importance=0.9,
        now=t0,
    )
    assert sem.confidence == 0.0

    pref = repo.create_preference(
        scope="coding",
        pref_key="reply_style",
        pref_value="concise",
        priority=10,
        now=t0,
    )
    proc = repo.create_procedural(
        title="Verify ECHO Release",
        trigger_pattern="after editing swift or backend",
        steps=("Run ./scripts/verify.sh", "Verify codesign --strict"),
        success_count=3,
        last_verified_at=t0,
        now=t0,
    )

    with pytest.raises(ValueError, match="finite"):
        repo.create_semantic(subject="Bad", fact="NaN test", confidence=math.nan, now=t0)
    with pytest.raises(ValueError, match="non-empty"):
        repo.create_episodic(summary="   ", now=t0)

    # Re-open SQLite handle from disk to confirm durable ACID persistence.
    reopened_db = SQLiteDatabase.from_config(EchoCoreConfig(data_dir=cfg.data_dir))
    reopened_repo = MemoryRepository(reopened_db)
    assert reopened_repo.list_session_turns("sess-alpha", now=t0)[0].id == turn.id
    assert reopened_repo.get_episodic(epi.id) is not None
    assert reopened_repo.get_semantic(sem.id) is not None
    assert reopened_repo.get_preference(pref.id) is not None
    reopened_proc = reopened_repo.get_procedural(proc.id)
    assert reopened_proc is not None
    assert reopened_proc.steps == ("Run ./scripts/verify.sh", "Verify codesign --strict")

    assert reopened_repo.touch_accessed("semantic", sem.id, at=t0 + timedelta(minutes=5)) is True
    touched = reopened_repo.get_semantic(sem.id)
    assert touched is not None and touched.last_accessed_at > sem.last_accessed_at


def test_supersede_cascade_fts5_lexical_search_and_expiration_sweep(tmp_path: Path) -> None:
    cfg = EchoCoreConfig(data_dir=tmp_path / "echo_mem_lifecycle")
    db = SQLiteDatabase.from_config(cfg)
    db.run_migrations()
    repo = MemoryRepository(db)

    t0 = datetime(2026, 12, 6, 12, 0, tzinfo=UTC)
    expired_at = t0 + timedelta(minutes=30)
    later = t0 + timedelta(hours=2)

    old_fact = repo.create_semantic(
        subject="Editor",
        fact="Primary editor is VS Code.",
        category="tooling",
        importance=0.6,
        now=t0,
    )
    new_fact = repo.create_semantic(
        subject="Editor",
        fact="Primary editor is Xcode and Antigravity.",
        category="tooling",
        importance=0.8,
        now=t0 + timedelta(minutes=5),
    )
    assert repo.supersede_memory("semantic", old_id=old_fact.id, new_id=new_fact.id) is True

    expired_epi = repo.create_episodic(
        summary="Temporary build failure in sandbox.",
        context_tags=("sandbox",),
        expires_at=expired_at,
        user_pinned=False,
        now=t0,
    )
    pinned_expired_pref = repo.create_preference(
        pref_key="quiet_hours",
        pref_value="22:00-07:00",
        expires_at=expired_at,
        user_pinned=True,
        now=t0,
    )
    expired_turn = repo.create_session_turn(
        session_id="sess-expire",
        role="assistant",
        content="Ephemeral turn content",
        expires_at=expired_at,
        now=t0,
    )
    assert expired_turn.id > 0

    # Active queries at `later` exclude superseded and expired rows.
    active_semantic = repo.list_active_semantic(now=later)
    assert [item.id for item in active_semantic] == [new_fact.id]
    assert repo.list_active_episodic(now=later) == []
    assert repo.list_session_turns("sess-expire", include_expired=False, now=later) == []

    # FTS5 lexical search finds active semantic record and excludes superseded + expired hits,
    # even with punctuation / FTS operator tokens in user query.
    hits = repo.search_lexical("Xcode OR NOT: Antigravity*", now=later)
    assert len(hits) == 1
    assert hits[0].memory_type == "semantic"
    assert hits[0].record_id == new_fact.id

    assert repo.search_lexical("Temporary sandbox", now=later) == []

    # Deleting superseding row safely sets old_fact.superseded_by = NULL via ON DELETE SET NULL!
    assert repo.delete_memory("semantic", new_fact.id) is True
    restored_old = repo.get_semantic(old_fact.id)
    assert restored_old is not None and restored_old.superseded_by is None
    assert repo.search_lexical("VS Code", now=later)[0].record_id == old_fact.id

    # Expiration sweep deletes expired unpinned records while preserving user-pinned rows.
    sweep_preserve = repo.sweep_expired(now=later, preserve_pinned=True)
    assert sweep_preserve.deleted_by_table["episodic_memories"] == 1
    assert sweep_preserve.deleted_by_table["session_turns"] == 1
    assert sweep_preserve.deleted_by_table["preference_memories"] == 0
    assert repo.get_episodic(expired_epi.id) is None
    assert repo.get_preference(pinned_expired_pref.id) is not None

    # Hard sweep (preserve_pinned=False) removes pinned expired preference cleanly.
    sweep_force = repo.sweep_expired(now=later, preserve_pinned=False)
    assert sweep_force.deleted_by_table["preference_memories"] == 1
    assert repo.get_preference(pinned_expired_pref.id) is None
