"""SQLite WAL bootstrap, migration runner & telemetry repository (`PHASE-F F1`)."""

from __future__ import annotations

import json
import os
import sqlite3
from collections.abc import Callable
from contextlib import contextmanager
from dataclasses import dataclass
from datetime import UTC, datetime
from pathlib import Path
from typing import Any, Iterator

from echo_core.config import EchoCoreConfig


@dataclass(frozen=True, slots=True)
class MigrationSpec:
    """Single deterministic forward schema migration applied atomically inside a transaction."""

    version: int
    name: str
    upgrade: Callable[[sqlite3.Connection], None]


def _apply_v1_initial_telemetry(conn: sqlite3.Connection) -> None:
    conn.execute(
        """
        CREATE TABLE IF NOT EXISTS telemetry (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            trace_id TEXT NOT NULL,
            recorded_at TEXT NOT NULL,
            source TEXT NOT NULL,
            category TEXT NOT NULL,
            chosen_behaviour TEXT NOT NULL,
            priority_tier INTEGER NOT NULL,
            payload_json TEXT NOT NULL,
            outcome TEXT NOT NULL
        );
        """
    )
    conn.execute(
        """
        CREATE INDEX IF NOT EXISTS idx_telemetry_recorded_at
        ON telemetry(recorded_at DESC);
        """
    )


_V2_MEMORY_DDL_STATEMENTS: tuple[str, ...] = (
    """
    CREATE TABLE IF NOT EXISTS session_turns (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        session_id TEXT NOT NULL,
        role TEXT NOT NULL CHECK (role IN ('system', 'user', 'assistant')),
        content TEXT NOT NULL,
        token_count INTEGER NOT NULL DEFAULT 0 CHECK (token_count >= 0),
        source TEXT NOT NULL DEFAULT 'chat',
        confidence REAL NOT NULL DEFAULT 1.0 CHECK (confidence >= 0.0 AND confidence <= 1.0),
        importance REAL NOT NULL DEFAULT 0.5 CHECK (importance >= 0.0 AND importance <= 1.0),
        created_at TEXT NOT NULL,
        last_accessed_at TEXT NOT NULL,
        expires_at TEXT,
        superseded_by INTEGER REFERENCES session_turns(id) ON DELETE SET NULL,
        user_pinned INTEGER NOT NULL DEFAULT 0 CHECK (user_pinned IN (0, 1)),
        metadata_json TEXT NOT NULL DEFAULT '{}'
    );
    """,
    """
    CREATE INDEX IF NOT EXISTS idx_session_turns_session_created
    ON session_turns(session_id, created_at ASC, id ASC);
    """,
    """
    CREATE INDEX IF NOT EXISTS idx_session_turns_expires
    ON session_turns(expires_at);
    """,
    """
    CREATE TABLE IF NOT EXISTS episodic_memories (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        summary TEXT NOT NULL,
        context_tags_json TEXT NOT NULL DEFAULT '[]',
        source TEXT NOT NULL,
        confidence REAL NOT NULL DEFAULT 0.7 CHECK (confidence >= 0.0 AND confidence <= 1.0),
        importance REAL NOT NULL DEFAULT 0.5 CHECK (importance >= 0.0 AND importance <= 1.0),
        created_at TEXT NOT NULL,
        last_accessed_at TEXT NOT NULL,
        expires_at TEXT,
        superseded_by INTEGER REFERENCES episodic_memories(id) ON DELETE SET NULL,
        user_pinned INTEGER NOT NULL DEFAULT 0 CHECK (user_pinned IN (0, 1)),
        metadata_json TEXT NOT NULL DEFAULT '{}'
    );
    """,
    """
    CREATE INDEX IF NOT EXISTS idx_episodic_active
    ON episodic_memories(superseded_by, expires_at, importance DESC);
    """,
    """
    CREATE INDEX IF NOT EXISTS idx_episodic_accessed
    ON episodic_memories(last_accessed_at DESC);
    """,
    """
    CREATE TABLE IF NOT EXISTS semantic_memories (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        subject TEXT NOT NULL,
        fact TEXT NOT NULL,
        category TEXT NOT NULL DEFAULT 'general',
        source TEXT NOT NULL,
        confidence REAL NOT NULL DEFAULT 0.8 CHECK (confidence >= 0.0 AND confidence <= 1.0),
        importance REAL NOT NULL DEFAULT 0.6 CHECK (importance >= 0.0 AND importance <= 1.0),
        created_at TEXT NOT NULL,
        last_accessed_at TEXT NOT NULL,
        expires_at TEXT,
        superseded_by INTEGER REFERENCES semantic_memories(id) ON DELETE SET NULL,
        user_pinned INTEGER NOT NULL DEFAULT 0 CHECK (user_pinned IN (0, 1)),
        metadata_json TEXT NOT NULL DEFAULT '{}'
    );
    """,
    """
    CREATE INDEX IF NOT EXISTS idx_semantic_subject_category
    ON semantic_memories(subject, category);
    """,
    """
    CREATE INDEX IF NOT EXISTS idx_semantic_active
    ON semantic_memories(superseded_by, expires_at, importance DESC);
    """,
    """
    CREATE TABLE IF NOT EXISTS preference_memories (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        scope TEXT NOT NULL DEFAULT 'global',
        pref_key TEXT NOT NULL,
        pref_value TEXT NOT NULL,
        priority INTEGER NOT NULL DEFAULT 0,
        source TEXT NOT NULL,
        confidence REAL NOT NULL DEFAULT 1.0 CHECK (confidence >= 0.0 AND confidence <= 1.0),
        importance REAL NOT NULL DEFAULT 0.8 CHECK (importance >= 0.0 AND importance <= 1.0),
        created_at TEXT NOT NULL,
        last_accessed_at TEXT NOT NULL,
        expires_at TEXT,
        superseded_by INTEGER REFERENCES preference_memories(id) ON DELETE SET NULL,
        user_pinned INTEGER NOT NULL DEFAULT 1 CHECK (user_pinned IN (0, 1)),
        metadata_json TEXT NOT NULL DEFAULT '{}'
    );
    """,
    """
    CREATE INDEX IF NOT EXISTS idx_preference_scope_key
    ON preference_memories(scope, pref_key, priority DESC);
    """,
    """
    CREATE TABLE IF NOT EXISTS procedural_memories (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        title TEXT NOT NULL,
        trigger_pattern TEXT NOT NULL,
        steps_json TEXT NOT NULL DEFAULT '[]',
        success_count INTEGER NOT NULL DEFAULT 0 CHECK (success_count >= 0),
        failure_count INTEGER NOT NULL DEFAULT 0 CHECK (failure_count >= 0),
        last_verified_at TEXT,
        source TEXT NOT NULL,
        confidence REAL NOT NULL DEFAULT 0.7 CHECK (confidence >= 0.0 AND confidence <= 1.0),
        importance REAL NOT NULL DEFAULT 0.6 CHECK (importance >= 0.0 AND importance <= 1.0),
        created_at TEXT NOT NULL,
        last_accessed_at TEXT NOT NULL,
        expires_at TEXT,
        superseded_by INTEGER REFERENCES procedural_memories(id) ON DELETE SET NULL,
        user_pinned INTEGER NOT NULL DEFAULT 0 CHECK (user_pinned IN (0, 1)),
        metadata_json TEXT NOT NULL DEFAULT '{}'
    );
    """,
    """
    CREATE INDEX IF NOT EXISTS idx_procedural_trigger
    ON procedural_memories(trigger_pattern);
    """,
    """
    CREATE VIRTUAL TABLE IF NOT EXISTS episodic_memories_fts USING fts5(
        summary,
        context_tags_json,
        content='episodic_memories',
        content_rowid='id',
        tokenize='unicode61'
    );
    """,
    """
    CREATE TRIGGER IF NOT EXISTS episodic_memories_ai
    AFTER INSERT ON episodic_memories BEGIN
        INSERT INTO episodic_memories_fts(rowid, summary, context_tags_json)
        VALUES (new.id, new.summary, new.context_tags_json);
    END;
    """,
    """
    CREATE TRIGGER IF NOT EXISTS episodic_memories_ad
    AFTER DELETE ON episodic_memories BEGIN
        INSERT INTO episodic_memories_fts(
            episodic_memories_fts, rowid, summary, context_tags_json
        )
        VALUES ('delete', old.id, old.summary, old.context_tags_json);
    END;
    """,
    """
    CREATE TRIGGER IF NOT EXISTS episodic_memories_au
    AFTER UPDATE ON episodic_memories BEGIN
        INSERT INTO episodic_memories_fts(
            episodic_memories_fts, rowid, summary, context_tags_json
        )
        VALUES ('delete', old.id, old.summary, old.context_tags_json);
        INSERT INTO episodic_memories_fts(rowid, summary, context_tags_json)
        VALUES (new.id, new.summary, new.context_tags_json);
    END;
    """,
    """
    CREATE VIRTUAL TABLE IF NOT EXISTS semantic_memories_fts USING fts5(
        subject,
        fact,
        category,
        content='semantic_memories',
        content_rowid='id',
        tokenize='unicode61'
    );
    """,
    """
    CREATE TRIGGER IF NOT EXISTS semantic_memories_ai
    AFTER INSERT ON semantic_memories BEGIN
        INSERT INTO semantic_memories_fts(rowid, subject, fact, category)
        VALUES (new.id, new.subject, new.fact, new.category);
    END;
    """,
    """
    CREATE TRIGGER IF NOT EXISTS semantic_memories_ad
    AFTER DELETE ON semantic_memories BEGIN
        INSERT INTO semantic_memories_fts(semantic_memories_fts, rowid, subject, fact, category)
        VALUES ('delete', old.id, old.subject, old.fact, old.category);
    END;
    """,
    """
    CREATE TRIGGER IF NOT EXISTS semantic_memories_au
    AFTER UPDATE ON semantic_memories BEGIN
        INSERT INTO semantic_memories_fts(semantic_memories_fts, rowid, subject, fact, category)
        VALUES ('delete', old.id, old.subject, old.fact, old.category);
        INSERT INTO semantic_memories_fts(rowid, subject, fact, category)
        VALUES (new.id, new.subject, new.fact, new.category);
    END;
    """,
)


def _apply_v2_memory_engine_schemas(conn: sqlite3.Connection) -> None:
    """Create the 5-type Memory Engine tables and synced FTS5 virtual tables (`PHASE-H H1`)."""
    for statement in _V2_MEMORY_DDL_STATEMENTS:
        conn.execute(statement)


_V3_RAG_DDL_STATEMENTS: tuple[str, ...] = (
    """
    CREATE TABLE IF NOT EXISTS rag_sources (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        source_key TEXT NOT NULL UNIQUE,
        path TEXT NOT NULL UNIQUE,
        collection TEXT NOT NULL DEFAULT 'default',
        media_type TEXT NOT NULL CHECK (media_type IN ('markdown', 'text', 'pdf')),
        sha256 TEXT NOT NULL,
        mtime_ns INTEGER NOT NULL,
        file_size INTEGER NOT NULL CHECK (file_size >= 0),
        chunk_count INTEGER NOT NULL DEFAULT 0 CHECK (chunk_count >= 0),
        ingested_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        metadata_json TEXT NOT NULL DEFAULT '{}'
    );
    """,
    """
    CREATE INDEX IF NOT EXISTS idx_rag_sources_collection
    ON rag_sources(collection, path);
    """,
    """
    CREATE TABLE IF NOT EXISTS rag_chunks (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        chunk_uid TEXT NOT NULL UNIQUE,
        source_id INTEGER NOT NULL REFERENCES rag_sources(id) ON DELETE CASCADE,
        collection TEXT NOT NULL DEFAULT 'default',
        chunk_index INTEGER NOT NULL CHECK (chunk_index >= 0),
        section TEXT NOT NULL DEFAULT '',
        page_number INTEGER CHECK (page_number IS NULL OR page_number >= 1),
        token_count INTEGER NOT NULL CHECK (token_count >= 0),
        char_start INTEGER NOT NULL CHECK (char_start >= 0),
        char_end INTEGER NOT NULL CHECK (char_end >= 0),
        content TEXT NOT NULL,
        content_sha256 TEXT NOT NULL,
        metadata_json TEXT NOT NULL DEFAULT '{}',
        created_at TEXT NOT NULL
    );
    """,
    """
    CREATE INDEX IF NOT EXISTS idx_rag_chunks_source_idx
    ON rag_chunks(source_id, chunk_index);
    """,
    """
    CREATE INDEX IF NOT EXISTS idx_rag_chunks_collection
    ON rag_chunks(collection, source_id);
    """,
)


def _apply_v3_rag_schemas(conn: sqlite3.Connection) -> None:
    """Create normalized RAG source registry and chunk tables (`PHASE-I I1`)."""
    for statement in _V3_RAG_DDL_STATEMENTS:
        conn.execute(statement)


_V4_RAG_DUAL_INDEX_DDL_STATEMENTS: tuple[str, ...] = (
    """
    CREATE VIRTUAL TABLE IF NOT EXISTS rag_chunks_fts USING fts5(
        section,
        content,
        content='rag_chunks',
        content_rowid='id',
        tokenize='unicode61'
    );
    """,
    """
    CREATE TRIGGER IF NOT EXISTS rag_chunks_ai AFTER INSERT ON rag_chunks BEGIN
        INSERT INTO rag_chunks_fts(rowid, section, content)
        VALUES (new.id, COALESCE(new.section, ''), new.content);
    END;
    """,
    """
    CREATE TRIGGER IF NOT EXISTS rag_chunks_ad AFTER DELETE ON rag_chunks BEGIN
        INSERT INTO rag_chunks_fts(rag_chunks_fts, rowid, section, content)
        VALUES ('delete', old.id, COALESCE(old.section, ''), old.content);
    END;
    """,
    """
    CREATE TRIGGER IF NOT EXISTS rag_chunks_au AFTER UPDATE ON rag_chunks BEGIN
        INSERT INTO rag_chunks_fts(rag_chunks_fts, rowid, section, content)
        VALUES ('delete', old.id, COALESCE(old.section, ''), old.content);
        INSERT INTO rag_chunks_fts(rowid, section, content)
        VALUES (new.id, COALESCE(new.section, ''), new.content);
    END;
    """,
    """
    INSERT INTO rag_chunks_fts(rag_chunks_fts) VALUES ('rebuild');
    """,
    """
    CREATE TABLE IF NOT EXISTS rag_chunk_vectors (
        chunk_id INTEGER PRIMARY KEY REFERENCES rag_chunks(id) ON DELETE CASCADE,
        source_id INTEGER NOT NULL REFERENCES rag_sources(id) ON DELETE CASCADE,
        collection TEXT NOT NULL,
        model_id TEXT NOT NULL,
        dims INTEGER NOT NULL CHECK (dims > 0),
        embedding BLOB NOT NULL,
        norm REAL NOT NULL DEFAULT 1.0,
        updated_at TEXT NOT NULL
    );
    """,
    """
    CREATE INDEX IF NOT EXISTS idx_rag_chunk_vectors_source
    ON rag_chunk_vectors(source_id, chunk_id);
    """,
    """
    CREATE INDEX IF NOT EXISTS idx_rag_chunk_vectors_collection
    ON rag_chunk_vectors(collection, model_id);
    """,
)


def _apply_v4_rag_dual_index_schemas(conn: sqlite3.Connection) -> None:
    """Create content-synced FTS5 index and vector BLOB table (`PHASE-I I2`)."""
    for statement in _V4_RAG_DUAL_INDEX_DDL_STATEMENTS:
        conn.execute(statement)


_V5_LEARNING_DDL_STATEMENTS: tuple[str, ...] = (
    """
    CREATE TABLE IF NOT EXISTS learning_events (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        event_uid TEXT NOT NULL UNIQUE,
        feedback_type TEXT NOT NULL CHECK (
            feedback_type IN (
                'explicit_correction',
                'explicit_preference',
                'implicit_dismissal',
                'task_outcome'
            )
        ),
        target_domain TEXT NOT NULL CHECK (
            target_domain IN ('preference', 'semantic', 'behaviour', 'task', 'none')
        ),
        source TEXT NOT NULL,
        signal_summary TEXT NOT NULL,
        extracted_key TEXT,
        extracted_value TEXT,
        polarity REAL NOT NULL DEFAULT 0.0 CHECK (polarity >= -1.0 AND polarity <= 1.0),
        confidence REAL NOT NULL CHECK (confidence >= 0.0 AND confidence <= 1.0),
        classifier_method TEXT NOT NULL CHECK (
            classifier_method IN ('deterministic_rule', 'llm_fast', 'desktop_detector')
        ),
        applied INTEGER NOT NULL DEFAULT 0 CHECK (applied IN (0, 1)),
        before_state_json TEXT NOT NULL DEFAULT '{}',
        after_state_json TEXT NOT NULL DEFAULT '{}',
        context_json TEXT NOT NULL DEFAULT '{}',
        created_at TEXT NOT NULL,
        reverted_at TEXT
    );
    """,
    """
    CREATE INDEX IF NOT EXISTS idx_learning_events_type_created
    ON learning_events(feedback_type, created_at DESC);
    """,
    """
    CREATE INDEX IF NOT EXISTS idx_learning_events_domain_reverted
    ON learning_events(target_domain, reverted_at);
    """,
    """
    CREATE INDEX IF NOT EXISTS idx_learning_events_created
    ON learning_events(created_at DESC, id DESC);
    """,
)


def _apply_v5_learning_events_schemas(conn: sqlite3.Connection) -> None:
    """Create auditable Rapid Learning `learning_events` table (`PHASE-J J1`)."""
    for statement in _V5_LEARNING_DDL_STATEMENTS:
        conn.execute(statement)


_V6_POLICY_DELTAS_DDL_STATEMENTS: tuple[str, ...] = (
    """
    CREATE TABLE IF NOT EXISTS behaviour_policy_deltas (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        delta_uid TEXT NOT NULL UNIQUE,
        target_key TEXT NOT NULL,
        context_scope TEXT NOT NULL DEFAULT 'global',
        delta REAL NOT NULL,
        source_event_id INTEGER REFERENCES learning_events(id) ON DELETE SET NULL,
        active INTEGER NOT NULL DEFAULT 1 CHECK (active IN (0, 1)),
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        reverted_at TEXT
    );
    """,
    """
    CREATE INDEX IF NOT EXISTS idx_policy_deltas_active_target_scope
    ON behaviour_policy_deltas(active, target_key, context_scope);
    """,
    """
    CREATE INDEX IF NOT EXISTS idx_policy_deltas_source_event
    ON behaviour_policy_deltas(source_event_id);
    """,
)


def _apply_v6_policy_deltas_schemas(conn: sqlite3.Connection) -> None:
    """Create bounded `behaviour_policy_deltas` table (`PHASE-J J2`)."""
    for statement in _V6_POLICY_DELTAS_DDL_STATEMENTS:
        conn.execute(statement)


_V7_PERSONALITY_DDL_STATEMENTS: tuple[str, ...] = (
    """
    CREATE TABLE IF NOT EXISTS personality_state (
        id INTEGER PRIMARY KEY CHECK (id = 1),
        preset TEXT NOT NULL DEFAULT 'balanced',
        name TEXT NOT NULL DEFAULT 'Balanced',
        curiosity REAL NOT NULL DEFAULT 0.55,
        humor REAL NOT NULL DEFAULT 0.45,
        playfulness REAL NOT NULL DEFAULT 0.50,
        sociability REAL NOT NULL DEFAULT 0.50,
        confidence REAL NOT NULL DEFAULT 0.60,
        patience REAL NOT NULL DEFAULT 0.60,
        calmness REAL NOT NULL DEFAULT 0.55,
        initiative REAL NOT NULL DEFAULT 0.45,
        updated_at TEXT NOT NULL
    );
    """,
)


def _apply_v7_personality_schemas(conn: sqlite3.Connection) -> None:
    """Create persisted singleton `personality_state` table (`PHASE-K K1`)."""
    for statement in _V7_PERSONALITY_DDL_STATEMENTS:
        conn.execute(statement)


_V8_PERCEPTION_AUDIT_DDL_STATEMENTS: tuple[str, ...] = (
    """
    CREATE TABLE IF NOT EXISTS perception_audit_events (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        event_id TEXT NOT NULL UNIQUE,
        timestamp TEXT NOT NULL,
        tier TEXT NOT NULL,
        app_name TEXT,
        bundle_identifier TEXT,
        outcome TEXT NOT NULL,
        used_multimodal_image INTEGER NOT NULL DEFAULT 0 CHECK (used_multimodal_image IN (0, 1)),
        redaction_count INTEGER NOT NULL DEFAULT 0 CHECK (redaction_count >= 0)
    );
    """,
    """
    CREATE INDEX IF NOT EXISTS idx_perception_audit_timestamp
        ON perception_audit_events(timestamp DESC, id DESC);
    """,
)


def _apply_v8_perception_audit_schemas(conn: sqlite3.Connection) -> None:
    """Create non-content `perception_audit_events` table (`PHASE-M M4`)."""
    for statement in _V8_PERCEPTION_AUDIT_DDL_STATEMENTS:
        conn.execute(statement)


_V9_AGENT_TASKS_AND_TOOL_AUDIT_DDL_STATEMENTS: tuple[str, ...] = (
    """
    CREATE TABLE IF NOT EXISTS tasks (
        id TEXT PRIMARY KEY,
        goal TEXT NOT NULL,
        status TEXT NOT NULL CHECK (
            status IN (
                'planning',
                'awaiting_approval',
                'running',
                'verifying',
                'completed',
                'failed',
                'cancelled'
            )
        ),
        current_step_index INTEGER NOT NULL DEFAULT 0 CHECK (current_step_index >= 0),
        error_message TEXT,
        result_summary TEXT,
        metadata_json TEXT NOT NULL DEFAULT '{}',
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        completed_at TEXT
    );
    """,
    """
    CREATE INDEX IF NOT EXISTS idx_tasks_status_updated
        ON tasks(status, updated_at DESC);
    """,
    """
    CREATE TABLE IF NOT EXISTS task_steps (
        id TEXT PRIMARY KEY,
        task_id TEXT NOT NULL REFERENCES tasks(id) ON DELETE CASCADE,
        step_index INTEGER NOT NULL CHECK (step_index >= 0),
        title TEXT NOT NULL,
        tool_name TEXT,
        tool_args_json TEXT NOT NULL DEFAULT '{}',
        risk_tier INTEGER NOT NULL DEFAULT 0 CHECK (risk_tier BETWEEN 0 AND 3),
        status TEXT NOT NULL CHECK (
            status IN (
                'pending',
                'awaiting_approval',
                'running',
                'verifying',
                'completed',
                'failed',
                'cancelled',
                'skipped'
            )
        ),
        output_json TEXT,
        error_message TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        UNIQUE(task_id, step_index)
    );
    """,
    """
    CREATE INDEX IF NOT EXISTS idx_task_steps_task_order
        ON task_steps(task_id, step_index ASC);
    """,
    """
    CREATE TABLE IF NOT EXISTS tool_audit_log (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        audit_id TEXT NOT NULL UNIQUE,
        task_id TEXT REFERENCES tasks(id) ON DELETE SET NULL,
        step_id TEXT REFERENCES task_steps(id) ON DELETE SET NULL,
        tool_name TEXT NOT NULL,
        risk_tier INTEGER NOT NULL CHECK (risk_tier BETWEEN 0 AND 3),
        arguments_summary_json TEXT NOT NULL DEFAULT '{}',
        outcome TEXT NOT NULL CHECK (
            outcome IN (
                'validated',
                'rejected_unregistered',
                'rejected_invalid_args',
                'rejected_blocked',
                'executed',
                'failed'
            )
        ),
        error_code TEXT,
        error_message TEXT,
        approval_token_id TEXT,
        duration_ms REAL,
        created_at TEXT NOT NULL
    );
    """,
    """
    CREATE INDEX IF NOT EXISTS idx_tool_audit_task_created
        ON tool_audit_log(task_id, created_at DESC, id DESC);
    """,
)


def _apply_v9_agent_tasks_and_audit_schemas(conn: sqlite3.Connection) -> None:
    """Create `tasks`, `task_steps`, and `tool_audit_log` tables (`PHASE-N N1`)."""
    for statement in _V9_AGENT_TASKS_AND_TOOL_AUDIT_DDL_STATEMENTS:
        conn.execute(statement)


DEFAULT_MIGRATIONS: tuple[MigrationSpec, ...] = (
    MigrationSpec(
        version=1,
        name="initial_telemetry_base",
        upgrade=_apply_v1_initial_telemetry,
    ),
    MigrationSpec(
        version=2,
        name="memory_engine_v1_schemas",
        upgrade=_apply_v2_memory_engine_schemas,
    ),
    MigrationSpec(
        version=3,
        name="rag_ingestion_and_chunks_v1",
        upgrade=_apply_v3_rag_schemas,
    ),
    MigrationSpec(
        version=4,
        name="rag_fts5_and_vector_v1",
        upgrade=_apply_v4_rag_dual_index_schemas,
    ),
    MigrationSpec(
        version=5,
        name="learning_events_v1",
        upgrade=_apply_v5_learning_events_schemas,
    ),
    MigrationSpec(
        version=6,
        name="behaviour_policy_deltas_v1",
        upgrade=_apply_v6_policy_deltas_schemas,
    ),
    MigrationSpec(
        version=7,
        name="personality_state_v1",
        upgrade=_apply_v7_personality_schemas,
    ),
    MigrationSpec(
        version=8,
        name="perception_audit_log_v1",
        upgrade=_apply_v8_perception_audit_schemas,
    ),
    MigrationSpec(
        version=9,
        name="agent_tasks_and_tool_registry_v1",
        upgrade=_apply_v9_agent_tasks_and_audit_schemas,
    ),
)


class SQLiteDatabase:
    """Local ACID SQLite manager with WAL mode, foreign keys, `0600` perms, and migrations."""

    def __init__(
        self,
        db_path: Path,
        migrations: tuple[MigrationSpec, ...] = DEFAULT_MIGRATIONS,
    ) -> None:
        self.db_path = db_path.expanduser().resolve()
        self.migrations = tuple(sorted(migrations, key=lambda spec: spec.version))

    @classmethod
    def from_config(
        cls,
        config: EchoCoreConfig,
        migrations: tuple[MigrationSpec, ...] = DEFAULT_MIGRATIONS,
    ) -> SQLiteDatabase:
        config.ensure_directories()
        assert config.db_path is not None
        return cls(db_path=config.db_path, migrations=migrations)

    def _ensure_parent_and_permissions(self) -> None:
        self.db_path.parent.mkdir(parents=True, exist_ok=True)
        os.chmod(self.db_path.parent, 0o700)
        if self.db_path.exists():
            os.chmod(self.db_path, 0o600)

    @contextmanager
    def connect(self) -> Iterator[sqlite3.Connection]:
        """Open a SQLite connection configured with WAL mode, foreign keys, and 5s busy timeout."""
        self._ensure_parent_and_permissions()
        conn = sqlite3.connect(self.db_path, timeout=5.0, isolation_level=None)
        try:
            conn.row_factory = sqlite3.Row
            conn.execute("PRAGMA foreign_keys = ON;")
            conn.execute("PRAGMA journal_mode = WAL;")
            conn.execute("PRAGMA synchronous = NORMAL;")
            conn.execute("PRAGMA busy_timeout = 5000;")
            if self.db_path.exists():
                os.chmod(self.db_path, 0o600)
            yield conn
        finally:
            conn.close()

    def run_migrations(self) -> list[int]:
        """Apply pending migrations inside `BEGIN IMMEDIATE` transactions idempotently."""
        applied_now: list[int] = []
        with self.connect() as conn:
            conn.execute(
                """
                CREATE TABLE IF NOT EXISTS schema_migrations (
                    version INTEGER PRIMARY KEY,
                    name TEXT NOT NULL,
                    applied_at TEXT NOT NULL
                );
                """
            )
            existing_rows = conn.execute(
                "SELECT version FROM schema_migrations ORDER BY version ASC;"
            ).fetchall()
            applied_versions = {int(row["version"]) for row in existing_rows}

            for spec in self.migrations:
                if spec.version in applied_versions:
                    continue
                timestamp = datetime.now(tz=UTC).isoformat()
                conn.execute("BEGIN IMMEDIATE;")
                try:
                    spec.upgrade(conn)
                    conn.execute(
                        """
                        INSERT INTO schema_migrations (version, name, applied_at)
                        VALUES (?, ?, ?);
                        """,
                        (spec.version, spec.name, timestamp),
                    )
                    conn.execute("COMMIT;")
                    applied_now.append(spec.version)
                except Exception:
                    conn.execute("ROLLBACK;")
                    raise
        return applied_now

    def pragmas_summary(self) -> dict[str, Any]:
        """Inspect live `journal_mode`, `foreign_keys`, and applied migration versions."""
        with self.connect() as conn:
            journal_mode = conn.execute("PRAGMA journal_mode;").fetchone()[0]
            foreign_keys = int(conn.execute("PRAGMA foreign_keys;").fetchone()[0])
            versions = [
                int(row["version"])
                for row in conn.execute(
                    "SELECT version FROM schema_migrations ORDER BY version ASC;"
                ).fetchall()
            ]
        return {
            "journal_mode": str(journal_mode).lower(),
            "foreign_keys": foreign_keys,
            "migrations": versions,
        }

    def record_telemetry(
        self,
        *,
        trace_id: str,
        source: str,
        category: str,
        chosen_behaviour: str,
        priority_tier: int,
        payload: dict[str, Any],
        outcome: str,
        recorded_at: str | None = None,
    ) -> int:
        """Persist one coarse behaviour/runtime telemetry record using parameterized SQL."""
        timestamp = recorded_at or datetime.now(tz=UTC).isoformat()
        payload_json = json.dumps(payload, sort_keys=True)
        with self.connect() as conn:
            conn.execute("BEGIN IMMEDIATE;")
            try:
                cursor = conn.execute(
                    """
                    INSERT INTO telemetry (
                        trace_id,
                        recorded_at,
                        source,
                        category,
                        chosen_behaviour,
                        priority_tier,
                        payload_json,
                        outcome
                    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?);
                    """,
                    (
                        trace_id,
                        timestamp,
                        source,
                        category,
                        chosen_behaviour,
                        int(priority_tier),
                        payload_json,
                        outcome,
                    ),
                )
                row_id = int(cursor.lastrowid or 0)
                conn.execute("COMMIT;")
                return row_id
            except Exception:
                conn.execute("ROLLBACK;")
                raise

    def list_recent_telemetry(
        self,
        limit: int = 20,
        *,
        category: str | None = None,
    ) -> list[dict[str, Any]]:
        """Read recent telemetry records in descending order safely."""
        clamped = min(max(1, int(limit)), 500)
        with self.connect() as conn:
            if category is not None:
                rows = conn.execute(
                    """
                    SELECT id, trace_id, recorded_at, source, category,
                           chosen_behaviour, priority_tier, payload_json, outcome
                    FROM telemetry
                    WHERE category = ?
                    ORDER BY id DESC
                    LIMIT ?;
                    """,
                    (category.strip(), clamped),
                ).fetchall()
            else:
                rows = conn.execute(
                    """
                    SELECT id, trace_id, recorded_at, source, category,
                           chosen_behaviour, priority_tier, payload_json, outcome
                    FROM telemetry
                    ORDER BY id DESC
                    LIMIT ?;
                    """,
                    (clamped,),
                ).fetchall()
        return [
            {
                "id": int(row["id"]),
                "trace_id": str(row["trace_id"]),
                "recorded_at": str(row["recorded_at"]),
                "source": str(row["source"]),
                "category": str(row["category"]),
                "chosen_behaviour": str(row["chosen_behaviour"]),
                "priority_tier": int(row["priority_tier"]),
                "payload": json.loads(str(row["payload_json"])),
                "outcome": str(row["outcome"]),
            }
            for row in rows
        ]
