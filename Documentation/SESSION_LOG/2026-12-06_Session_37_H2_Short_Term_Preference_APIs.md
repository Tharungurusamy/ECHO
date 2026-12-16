# Session 37 — `PHASE-H` Milestone `H2`: Short-Term & Preference Memory + `/v1/memory/*` CRUD (`2026-12-06`)

- **Operating Mode:** `ECHO Principal Agent` (Single-Agent Operating Policy; zero second agent, zero Swarm).
- **What Changed:**
  - Added `ShortTermMemory` (`short_term.py`: RAM deque window, cold-start SQLite reload, `close_and_compact_session`) & `PreferenceMemory` (`preferences.py`: scoped override precedence, `build_prompt_context_block`).
  - Added `update_record` & `UNSET` sentinel in `repository.py`; added Pydantic schemas + `GET/POST/PATCH/DELETE /v1/memory/*` + `POST /v1/memory/short-term/clear` + `/v1/cognitive/chat` preference & session-turn persistence in `schemas.py` & `app.py`.
  - Added `3` comprehensive tests in `test_memory_short_term_and_preferences.py`.
- **Lessons Learned / Fixes:** Kept `Echo.app` & `/v1/cognitive/chat` strictly backwards-compatible when 0 preferences are saved (`build_prompt_context_block` returns `None`) and when `session_id` is omitted, while fixing the `ModelTierRouter(transport=...)` constructor signature in our new integration test.
- **Verification:** `./scripts/verify.sh && codesign --verify --deep --strict "dist/Echo.app"` (`160/160` Swift in `9.921s`, `0` warnings, Ruff clean, `39/39` `pytest` in `5.29s`, `CODESIGN_STRICT_OK`) + live `echo.sock` `/v1/memory` CRUD (`LIVE_UDS_MEMORY_CRUD_OK: 1`).
- **Next Steps:** Await user approval for **`PHASE-H` Milestone `H3`**.
