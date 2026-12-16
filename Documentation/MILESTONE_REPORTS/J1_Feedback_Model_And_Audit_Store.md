# Milestone Report — `PHASE-J` Milestone `J1`: Feedback Model, Classifier & `learning_events` Audit Store

- **Date Completed:** `2026-12-09`
- **Decision Reference:** `ADR-048`
- **Status:** `COMPLETED & VERIFIED`

---

## 1. Deliverables & Architecture

1. **SQLite `v5` Audit Schema & Repository ([sqlite.py](../../backend/echo_core/storage/sqlite.py), [store.py](../../backend/echo_core/learning/store.py)):**
   - Added idempotent migration `v5` creating `learning_events` (`event_uid`, `feedback_type` checked against `'explicit_correction' | 'explicit_preference' | 'implicit_dismissal' | 'task_outcome'`, `target_domain`, `polarity` `[-1, 1]`, `confidence` `[0, 1]`, `classifier_method`, `applied`, `before_state_json`, `after_state_json`, `context_json`, `created_at`, `reverted_at`).
   - Implemented transactional `LearningAuditStore` (`record_event`, `get_event`, `list_events`, `mark_reverted`, `count_events`).
2. **Hybrid `FeedbackInterpreter` ([interpreter.py](../../backend/echo_core/learning/interpreter.py), [types.py](../../backend/echo_core/learning/types.py)):**
   - Deterministic rule layer classifying explicit desktop behaviour constraints (`cursor_gaze`, `wander`, `greet`), explicit communication/style preferences (`response_brevity`, `response_detail`, `formatting_style`, `style_avoidance`, `response_language`), explicit factual corrections (`semantic` domain), and task outcomes (`task_outcome`), paired with secret/chatter filtering.
   - Optional `ModelTier.FAST` structured LLM fallback for nuanced natural phrasing (`interpret_text_async`) — skipped cleanly offline or on chatter/questions.
   - Curated phrase benchmark achieved **`1.0` (`14/14`) precision** with zero secret leakage.
3. **Pure-Swift Implicit Feedback Detector & Presence Capture ([FeedbackSignals.swift](../../Sources/EchoBehaviour/FeedbackSignals.swift), [EchoBehaviorController.swift](../../Sources/EchoPresence/Behavior/EchoBehaviorController.swift)):**
   - Implemented pure-Swift `ImplicitFeedbackDetector` (`Foundation`-only) tracking mobile/proactive actions (`.wander`, `.lookAround`, `.greet`) and emitting bounded negative `.implicitDismissal` signals on short-window user drags, interrupted wandering, or dismissed proactive prompts without mutating `BehaviourMLP` or `UtilityScorer` weights.
4. **UDS Endpoints ([schemas.py](../../backend/echo_core/server/schemas.py), [app.py](../../backend/echo_core/server/app.py)):**
   - Exposed `POST /v1/learning/interpret` (text or desktop signals) and `GET /v1/learning/events`.

---

## 2. Verification Results

- `"./scripts/verify.sh"`:
  - Swift Build & Tests: **`169/169` tests across `24` suites in `13.205s`**, **`0` warnings** (`+1` `EchoBehaviourE4Tests`, `+1` `EchoBehaviorTests`)
  - Ruff Lint: **`All checks passed!`**
  - Python `pytest`: **`70 passed, 2 warnings in 7.20s`** (`+4` in `test_learning_feedback_and_audit.py`; verified `BehaviourMLP` `v0.1.0` `manifest.json` & `model.pt` SHA-256 unchanged)
- `codesign --verify --deep --strict "dist/Echo.app"`: **`CODESIGN_STRICT_OK`**
- Module Boundary Audit: **`BOUNDARY_CLEAN`** (`BEHAVIOUR_EXIT=1`, `PRESENCE_EXIT=1`)
