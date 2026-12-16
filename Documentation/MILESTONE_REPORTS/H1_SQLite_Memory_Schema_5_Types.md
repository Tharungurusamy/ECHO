# Milestone Report: `PHASE-H` Milestone `H1` — SQLite Memory Schema (5 Types) & Lifecycle Repository (`2026-12-06`)

- **Status:** `COMPLETED & VERIFIED` (`ADR-040`)
- **Objective:** Establish normalized versioned SQLite schemas, content-synced FTS5 virtual tables, ACID repository CRUD, and transactional expiration sweep for ECHO's 5-type Memory Engine inside `echo_core`.
- **Files Created / Modified:**
  - Modified: [`backend/echo_core/storage/sqlite.py`](../../backend/echo_core/storage/sqlite.py) — Added `_V2_MEMORY_DDL_STATEMENTS`, `_apply_v2_memory_engine_schemas`, and `MigrationSpec(version=2, name="memory_engine_v1_schemas", ...)` creating `session_turns`, `episodic_memories`, `semantic_memories`, `preference_memories`, `procedural_memories`, `episodic_memories_fts`, `semantic_memories_fts`, and `ai`/`ad`/`au` sync triggers inside atomic `BEGIN IMMEDIATE` execution.
  - Created: [`backend/echo_core/memory/__init__.py`](../../backend/echo_core/memory/__init__.py), [`types.py`](../../backend/echo_core/memory/types.py), [`repository.py`](../../backend/echo_core/memory/repository.py) — Typed immutable records, strict `[0.0, 1.0]` / finite clamping, UTC `Z` timestamp normalization, `superseded_by` (`ON DELETE SET NULL`) self-referential lifecycle management, punctuation-safe FTS5 BM25 `search_lexical`, `touch_accessed`, `set_user_pinned`, `delete_memory`, and transactional `sweep_expired` (sparing `user_pinned = 1` by default).
  - Created / Modified Tests: [`backend/tests/test_memory_schema_and_repository.py`](../../backend/tests/test_memory_schema_and_repository.py) (`+3` tests) and [`backend/tests/test_sqlite_bootstrap.py`](../../backend/tests/test_sqlite_bootstrap.py) (`[1]` -> `[1, 2]`).
- **Verification Results:**
  - `./scripts/verify.sh && codesign --verify --deep --strict "dist/Echo.app"`:
    - Swift Build & Test: **`160/160` tests across `24` suites passed in `9.752s`** (`0` compiler warnings)
    - Python Ruff: **`All checks passed!`**
    - Python `pytest`: **`36 passed, 2 warnings in 5.33s`** (the 2 pre-existing upstream torch/starlette warnings)
    - Bundle signing: **`CODESIGN_STRICT_OK`**
  - Live sidecar SQLite check: `python -m echo_core.server` created `db/echo.db` with `LIVE_SIDECAR_MIGRATIONS: [1, 2]` and all 5 memory + FTS5 tables verified cleanly.
- **Next Sequential Milestone:** **`H2` — Short-Term & Preference Memory + Explicit `/v1/memory/*` CRUD APIs** (awaiting user approval).
