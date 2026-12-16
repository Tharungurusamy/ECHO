# Milestone Completion Report: `PHASE-K` Milestone `K2` — Full Homeostatic `InternalState` (6 Variables, Drift & Checkpoint Persistence)

- **Milestone:** `PHASE-K` / `K2`
- **Status:** `COMPLETED & VERIFIED` (`2026-12-10`)
- **Decision Record:** `ADR-052`
- **Baseline:** `187/187` Swift tests (`32` suites in `15.412s`, `0` Swift warnings) · `80/80` Python `pytest` (`7.45s`) · Ruff `All checks passed!` · `CODESIGN_STRICT_OK` · `BOUNDARY_CLEAN` · `FeatureEncoder` `v1` SHA-256 unchanged

---

## 1. Objectives & Delivered Architecture

1. **6-Variable Homeostatic `InternalState` (`Sources/EchoBehaviour/InternalState.swift`):**
   - Expanded `InternalState` & `InternalStateConfiguration` from 3 fields to all 6 normalized `[0.0, 1.0]` variables: `energy`, `engagement`, `curiosity`, `focus`, `playfulness`, and `calmness`.
   - Implemented safe backward-compatible `init(from:)` decoding so legacy 3-field `InternalState` JSON decodes cleanly with missing fields defaulted and clamped via `BehaviourValueNormalizer.clampUnit`.
   - Added `updatingBaselines(from priors: PersonalityBehaviourPriors)` to anchor homeostatic drift baselines dynamically to active `K1` personality traits, alongside `updateConfiguration(_:)`, `restore(state:)`, `applyOfflineCatchUpDecay(to:)`, and updated `advance(to:activeBehaviour:)` & `applyStimulus(_:at:)` dynamics (sleep recovery, sustained interaction energy cost, long-idle curiosity rise, workFocus/focus & expressive calmness/playfulness evolution).
   - Preserved `FeatureEncoder` (`v1` 32-feature SHA-256 contract) untouched so `BehaviourMLP v0.1.0` compatibility remains exact.

2. **Atomic `0700`/`0600` Checkpoint Persistence & Catch-Up Decay (`Sources/EchoBehaviour/InternalStateCheckpoint.swift`):**
   - Created `InternalStateCheckpoint` & `InternalStateCheckpointStore` writing atomic JSON inside a `0700` parent directory with `0600` file permissions and restoring elapsed offline catch-up decay cleanly across relaunches (verified over an 8-hour gap).

3. **Arbitrator, Config, Controller, AppDelegate & Inspector Wiring:**
   - Extended `BehaviourConfigLoader.InternalStateSection` (`baselineFocus`, `baselinePlayfulness`, `baselineCalmness`) and `BehaviourArbitrator` (`initialState`, `updateInternalStateConfiguration`, `restoreInternalState`).
   - Wired optional `internalStateCheckpointURL` into `EchoBehaviorController` (`Sources/EchoPresence/Behavior/EchoBehaviorController.swift`): restores decayed state at launch, persists checkpoints periodically during ticks, saves checkpoint **before** `arbitrator.reset(at:)` in `shutdown()`, and updates baselines live inside `applyPersonalityPriors(_:)`.
   - Passed `internalStateCheckpointURL` (beside `memoryStorageURL` / `SQLiteMemoryStore.defaultStorageURL()`) in `AppDelegate` (`Sources/EchoApp/AppDelegate.swift`) and ensured `learningHistoryWindowController` closes on termination.
   - Added `Focus`, `Playfulness`, and `Calmness` bars to `BehaviourInspectorView` (`Sources/EchoApp/UI/BehaviourInspectorView.swift`) under the existing explicit non-sentience disclaimer.

---

## 2. Verification Summary

- `./scripts/verify.sh && codesign --verify --deep --strict "dist/Echo.app"` exited `0`:
  - **Swift Testing (`32` suites, `187/187` passed in `15.412s`, `0` Swift compiler warnings):**
    - `EchoBehaviourK2Tests` (`+3`): `sixVariableClampingAndLegacyDecode`, `homeostaticDriftAndActivityDynamics` (`500`-tick `[0, 1]` invariant stress simulation & personality baseline drift), and `checkpointSaveAndEightHourCatchUpDecay` (8-hour offline gap catch-up decay + `0600` store).
    - `EchoBehaviorK2Tests` (`+1`): `controllerCheckpointSurvivesRelaunchAndTracksPersonalityBaselines` (live `EchoBehaviorController` shutdown/relaunch restore & `applyPersonalityPriors` baseline sync).
    - Stabilized `F4` mock `EchoActivityMonitor` fixture in `Tests/EchoAppTests/EchoAppTests.swift` with `typingAgeProvider: { 10.0 }` to eliminate host keyboard flakiness during automated verification.
  - **Python `pytest`:** `80 passed, 2 warnings in 7.45s` (PyTorch/FastAPI third-party warnings only).
  - **Ruff:** `All checks passed!`.
  - **App Bundle & Codesign:** `CODESIGN_STRICT_OK`.
  - **Module Boundary Check:** `BOUNDARY_CLEAN` (`EchoBehaviour` pure `Foundation` + `CoreGraphics`; zero `EchoBridge`/`EchoPlatform`/`/v1/cognitive` leaks in `EchoPresence`).

---

## 3. Next Milestone

- **`PHASE-K` Milestone `K3` — Personality & State User Controls & Cross-System Evaluation** (awaiting explicit user approval).
