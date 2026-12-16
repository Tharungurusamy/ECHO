# Session 45 — `PHASE-J` Milestone `J2`: Preference Updates, Bounded `BehaviourPolicyDelta` & Live `WS` Push (`2026-12-09`)

- **Operator:** `ECHO Principal Agent` (`Single-Agent Operating Policy`)
- **Milestone:** `PHASE-J` Milestone `J2` (`ADR-049`)
- **Status:** `COMPLETED & VERIFIED`

## Changes Implemented
- `backend/echo_core/storage/sqlite.py`: Added idempotent `v6` migration (`behaviour_policy_deltas`).
- `backend/echo_core/learning/{__init__.py,types.py,store.py,policy.py}`: Added `PolicyDeltaRecord`, `clamp_policy_delta` (`[-0.5, +0.5]`), context-scope/target-key normalization, ACID delta persistence, and `PolicyDeltaEngine` routing `behaviour`, `semantic` (`superseded_by` sparing `user_pinned`), and `preference` updates with full `before_state`/`after_state` audit logging.
- `backend/echo_core/server/{schemas.py,app.py}`: Exposed `POST /v1/learning/apply`, `GET /v1/learning/deltas`, and `WS /v1/events` `learning.policy_delta_updated` broadcast.
- `Sources/EchoBehaviour/PolicyDeltas.swift`: Added pure-Swift `BehaviourPolicyDelta` and `BehaviourPolicyDeltaStore`.
- `Sources/EchoPresence/Behavior/EchoBehaviorController.swift`: Wired context-scoped `policyDeltaStore`, Stage 3 `UtilityScorer` `learningDeltas`, propensity multipliers, and `allowsCursorGaze` after Stage 1–2 safety gates.
- `Sources/EchoBridge/{BridgeDTOs.swift,UDSClient.swift}` & `Sources/EchoApp/AppDelegate.swift`: Wired `BridgePolicyDelta`, `fetchPolicyDeltas`, `applyLearningFeedback`, `handleSidecarEvent` live WS push, startup delta sync, gaze suppression, and implicit signal forwarding.
- Tests added across `EchoBehaviourJ2Tests.swift`, `EchoBehaviorJ2Tests.swift`, `EchoBridgeJ2Tests.swift`, `EchoAppJ2Tests.swift`, and `backend/tests/test_learning_policy_deltas_and_ws.py` (`+4` Python, `+7` Swift).

## Verification Results
- **Ruff:** `All checks passed!`
- **Swift Build & Tests:** `176/176` tests across `28` suites passed in `13.611s` (`0` warnings)
- **Pytest:** `74/74` passed in `7.11s` (`2` third-party PyTorch/FastAPI notices)
- **Bundle & Signature:** `CODESIGN_STRICT_OK` (`dist/Echo.app`)
- **Boundary Audit:** `BOUNDARY_CLEAN`
