# Milestone Report: `PHASE-H` Milestone `H2` — Short-Term & Preference Memory + Explicit CRUD APIs (`2026-12-06`)

- **Status:** `COMPLETED & VERIFIED` (`ADR-041`)
- **Objective:** Deliver durable Short-Term working memory, scoped Preference memory, unified `/v1/memory/*` CRUD endpoints, and deterministic prompt injection / turn continuity inside `/v1/cognitive/chat`.
- **Files Created / Modified:**
  - Created: [`backend/echo_core/memory/short_term.py`](../../backend/echo_core/memory/short_term.py), [`preferences.py`](../../backend/echo_core/memory/preferences.py), [`backend/tests/test_memory_short_term_and_preferences.py`](../../backend/tests/test_memory_short_term_and_preferences.py) (`+3` tests).
  - Modified: [`backend/echo_core/memory/{__init__.py,repository.py}`](../../backend/echo_core/memory/repository.py) (`update_record`, `UNSET` sentinel, optional `session_id` filter on `list_session_turns`), [`backend/echo_core/server/{schemas.py,app.py}`](../../backend/echo_core/server/app.py) (`GET /v1/memory`, `POST /v1/memory`, `PATCH /v1/memory/{memory_type}/{record_id}`, `DELETE /v1/memory/{memory_type}/{record_id}`, `POST /v1/memory/short-term/clear`, `/v1/health` `memory` subsystem, and `/v1/cognitive/chat` session/preference wiring).
- **Verification Results:**
  - `./scripts/verify.sh && codesign --verify --deep --strict "dist/Echo.app"`: **`160/160` Swift tests (`24` suites in `9.921s`, `0` warnings)**, Ruff **`All checks passed!`**, **`39/39` `pytest` (`5.29s`)**, **`CODESIGN_STRICT_OK`**.
  - Live UDS `echo.sock` `/v1/memory/*` smoke test (`POST` -> `GET` -> `PATCH` -> `DELETE`) passed (`LIVE_UDS_MEMORY_CRUD_OK: 1`).
- **Next Sequential Milestone:** **`H3` — Episodic & Semantic Extraction, Deduplication & Conflict Resolution** (awaiting user approval).
