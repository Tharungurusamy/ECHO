# Session 48 — `PHASE-K` Milestone `K2`: Full Homeostatic `InternalState` (6 Variables, Drift & Checkpoint Persistence)

- **Date:** `2026-12-10`
- **Role:** `ECHO Principal Agent` (`echo_principal_engineer`)
- **Milestone:** `PHASE-K` / `K2` (`ADR-052`)
- **Status:** `COMPLETED & VERIFIED`

## 1. Summary of Changes

1. Expanded `Sources/EchoBehaviour/InternalState.swift` (`InternalState` & `InternalStateConfiguration`) from 3 variables to 6 homeostatic `[0.0, 1.0]` variables (`energy`, `engagement`, `curiosity`, `focus`, `playfulness`, `calmness`), adding safe backward-compatible legacy 3-field `Codable` decoding, `updatingBaselines(from:)`, `updateConfiguration(_:)`, `restore(state:)`, `applyOfflineCatchUpDecay(to:)`, and updated `advance`/`applyStimulus` curves while preserving `FeatureEncoder` `v1` SHA-256 unchanged.
2. Created `Sources/EchoBehaviour/InternalStateCheckpoint.swift` (`InternalStateCheckpoint`, `InternalStateCheckpointStore`) persisting JSON atomically under `0700`/`0600` permissions and applying elapsed-time offline catch-up decay on relaunch.
3. Extended `Sources/EchoBehaviour/BehaviourConfigLoader.swift` (`baselineFocus`, `baselinePlayfulness`, `baselineCalmness`) and `Sources/EchoBehaviour/BehaviourArbitrator.swift` (`initialState`, `updateInternalStateConfiguration`, `restoreInternalState`).
4. Wired `internalStateCheckpointURL`, launch catch-up restore, throttled saves, pre-`reset` shutdown persistence, and `applyPersonalityPriors(_:)` baseline drift sync into `Sources/EchoPresence/Behavior/EchoBehaviorController.swift` and `Sources/EchoApp/AppDelegate.swift` (also closing `learningHistoryWindowController` on quit).
5. Updated `Sources/EchoApp/UI/BehaviourInspectorView.swift` to display `Focus`, `Playfulness`, and `Calmness` alongside `Energy`, `Engagement`, and `Curiosity` under the existing non-sentience note.
6. Added `Tests/EchoBehaviourTests/EchoBehaviourK2Tests.swift` (`+3`) and `Tests/EchoPresenceTests/EchoBehaviorK2Tests.swift` (`+1`), and added `typingAgeProvider: { 10.0 }` to the `F4` mock `EchoActivityMonitor` fixture in `Tests/EchoAppTests/EchoAppTests.swift`.

## 2. Verification Observed

- `./scripts/verify.sh && codesign --verify --deep --strict "dist/Echo.app"` -> exit `0`
- Swift Testing: **`187 tests in 32 suites passed after 15.412 seconds`** (`0` Swift warnings)
- Python `pytest`: **`80 passed, 2 warnings in 7.45s`**
- Ruff: **`All checks passed!`**
- Strict codesign: **`CODESIGN_STRICT_OK`**
- Module boundaries: **`BOUNDARY_CLEAN`** (`BEHAVIOUR_EXIT=1`, zero `EchoBridge`/`EchoPlatform`/`/v1/cognitive` leaks)

## 3. Next Step

- Await explicit user approval before starting **`PHASE-K` Milestone `K3` — Personality & State User Controls & Cross-System Evaluation**.
