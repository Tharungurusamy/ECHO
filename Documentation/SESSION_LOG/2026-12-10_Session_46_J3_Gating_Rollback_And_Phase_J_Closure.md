# Session 46 — `PHASE-J` Milestone `J3` & Phase Closure: Confidence Gating, Rollback UI & NN Immutability (`2026-12-10`)

- **Operator:** `ECHO Principal Agent` (`Single-Agent Operating Policy`)
- **Milestone:** `PHASE-J` Milestone `J3` (`ADR-050`, closes `PHASE-J`)
- **Status:** `COMPLETED & VERIFIED`

## Changes Implemented
- `backend/echo_core/learning/{policy.py,store.py,__init__.py}` & `backend/echo_core/memory/repository.py`: Added `ConfidenceGateConfig` (`1800s` repetition decay + `< 0.40` noise rejection), `rollback_learning_event`, `rollback_policy_delta_state`, and `clear_superseded`.
- `backend/echo_core/server/{schemas.py,app.py}`: Added `POST /v1/learning/events/{event_id}/rollback` (`404` on unknown ID, unconditional WS revert broadcast).
- `Sources/EchoBridge/{BridgeDTOs.swift,UDSClient.swift}`: Added `BridgeLearningEventsListResponse`, `BridgeLearningRollbackResponse`, `fetchLearningEvents`, and `rollbackLearningEvent`.
- `Sources/EchoApp/UI/{LearningHistoryViewModel.swift,LearningHistoryView.swift,LearningHistoryWindowController.swift}`, `StatusBarController.swift`, & `AppDelegate.swift`: Added lazy `"What ECHO Learned…"` window with domain/reverted filters, gating status pills, active delta capsules, and one-click **Undo**.
- Tests added across `backend/tests/test_learning_gating_and_rollback.py` (`+3`), `Tests/EchoBridgeTests/EchoBridgeJ3Tests.swift` (`+1`), and `Tests/EchoAppTests/EchoAppJ3Tests.swift` (`+2`).

## Verification Results
- **Ruff:** `All checks passed!`
- **Swift Build & Tests:** `179/179` tests across `30` suites passed in `12.954s` (`0` warnings)
- **Pytest:** `77/77` passed in `7.36s` (`2` third-party PyTorch/FastAPI notices)
- **Bundle & Signature:** `CODESIGN_STRICT_OK` (`dist/Echo.app`)
- **Boundary Audit:** `BOUNDARY_CLEAN`
