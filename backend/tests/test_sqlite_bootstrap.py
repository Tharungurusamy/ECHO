"""Tests for SQLite WAL configuration, idempotent migrations & telemetry storage (`F1`)."""

from __future__ import annotations

import sqlite3
import stat
from pathlib import Path

import pytest

from echo_core.config import EchoCoreConfig
from echo_core.storage.sqlite import MigrationSpec, SQLiteDatabase


def test_sqlite_wal_foreign_keys_permissions_and_idempotent_migrations(tmp_path: Path) -> None:
    cfg = EchoCoreConfig(data_dir=tmp_path / "echo_data")
    db = SQLiteDatabase.from_config(cfg)

    first_applied = db.run_migrations()
    assert first_applied == [1, 2, 3, 4, 5, 6, 7, 8, 9]

    second_applied = db.run_migrations()
    assert second_applied == []

    summary = db.pragmas_summary()
    assert summary["journal_mode"] == "wal"
    assert summary["foreign_keys"] == 1
    assert summary["migrations"] == [1, 2, 3, 4, 5, 6, 7, 8, 9]

    assert db.db_path.exists()
    assert stat.S_IMODE(db.db_path.parent.stat().st_mode) == 0o700
    assert stat.S_IMODE(db.db_path.stat().st_mode) == 0o600


def test_sqlite_telemetry_roundtrip_and_sql_injection_safety(tmp_path: Path) -> None:
    cfg = EchoCoreConfig(data_dir=tmp_path / "echo_telemetry")
    db = SQLiteDatabase.from_config(cfg)
    assert db.run_migrations() == [1, 2, 3, 4, 5, 6, 7, 8, 9]

    row_id = db.record_telemetry(
        trace_id="trace-001",
        source="swift_behaviour",
        category="browser",
        chosen_behaviour="sit",
        priority_tier=10,
        payload={"energy": 0.72, "note": "'; DROP TABLE telemetry; --"},
        outcome="applied",
    )
    assert row_id == 1

    # Re-running migrations preserves stored telemetry rows cleanly.
    assert db.run_migrations() == []

    recent = db.list_recent_telemetry(limit=10)
    assert len(recent) == 1
    assert recent[0]["trace_id"] == "trace-001"
    assert recent[0]["chosen_behaviour"] == "sit"
    assert recent[0]["payload"]["note"] == "'; DROP TABLE telemetry; --"


def test_sqlite_failed_migration_rolls_back_cleanly(tmp_path: Path) -> None:
    def _v1_ok(conn: sqlite3.Connection) -> None:
        conn.execute("CREATE TABLE IF NOT EXISTS items (id INTEGER PRIMARY KEY);")

    def _v2_fail(conn: sqlite3.Connection) -> None:
        conn.execute("INSERT INTO items (id) VALUES (1);")
        raise RuntimeError("Simulated migration failure")

    db_path = tmp_path / "rollback.db"
    db = SQLiteDatabase(
        db_path=db_path,
        migrations=(
            MigrationSpec(version=1, name="create_items", upgrade=_v1_ok),
            MigrationSpec(version=2, name="failing_step", upgrade=_v2_fail),
        ),
    )

    with pytest.raises(RuntimeError, match="Simulated migration failure"):
        db.run_migrations()

    summary = db.pragmas_summary()
    assert summary["migrations"] == [1]
    with db.connect() as conn:
        count = int(conn.execute("SELECT COUNT(*) FROM items;").fetchone()[0])
    assert count == 0
