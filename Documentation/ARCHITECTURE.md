# ECHO — System Architecture Reference

> Verified against `Package.swift`, `Sources/`, `backend/echo_core/`, and [`docs/ARCHITECTURE.md`](../docs/ARCHITECTURE.md).

## 1. Dual-Runtime Process Boundary

ECHO runs as two coordinated local OS processes on macOS (`arm64` Apple Silicon M5 verified):

1. **`Echo.app` (Swift 6 / AppKit / SpriteKit / SwiftUI native process):**
   - Owns desktop windowing (`DesktopPanel`), transparent SpriteKit character rig (`EchoCharacterNode`), 6-channel animation (`CharacterAnimationCoordinator`), `CADisplayLink` locomotion, pointer interaction, adaptive FPS (`15 FPS` idle / `60 FPS` responsive), `EchoBehaviorController`, Settings, Behaviour Inspector, and lazy floating `ChatPopoverController`.
   - Never embeds Python (`PythonKit` prohibited) so UI responsiveness stays isolated from Python crashes or restarts.
2. **`echo_core` (Isolated Python `3.12.16` sidecar managed by `SidecarSupervisor`):**
   - Launched asynchronously from `backend/.venv`, binds pre-chmod `0600` Unix Domain Socket `echo.sock` inside `data_dir/run/`, enforces `--ppid` orphan termination (`<2 s`), and communicates exclusively over local UDS (zero TCP listening ports).

## 2. Swift Module Dependency Graph & Ownership

```
EchoPlatform (Foundation + Security.framework)
EchoBehaviour (Foundation + CoreGraphics ONLY)
EchoBridge (Foundation + Darwin POSIX sockets + EchoBehaviour)
EchoPresence (AppKit + SpriteKit + SQLite3 + EchoBehaviour)
EchoApp (AppKit + SwiftUI + EchoPresence + EchoBehaviour + EchoBridge + EchoPlatform)
```

- **Strict Direction Invariants:**
  - `EchoBehaviour`: zero UI imports, zero TCC, zero `URLSession`, zero `/v1/cognitive`.
  - `EchoPresence`: zero `EchoBridge`, zero `EchoPlatform`, zero `URLSession`, zero `/v1/cognitive`.
  - `EchoBehaviorController` → `BehaviorEvent` → `AppDelegate` → `CharacterAnimationCoordinator` unidirectional separation remains intact.

## 3. Intelligence, Cognitive & 5-Type Memory Architecture (`echo_core`)

- **`echo_core.storage.sqlite` (`SQLiteDatabase`):** `WAL` mode, `PRAGMA foreign_keys = ON`, `0600` file permissions, transactional `BEGIN IMMEDIATE` `MigrationSpec` runner (`v1` telemetry + `v2` 5-type memory engine & FTS5 triggers).
- **`echo_core.memory` (`H1`):**
  - `session_turns` (Short-Term), `episodic_memories` + `episodic_memories_fts`, `semantic_memories` + `semantic_memories_fts`, `preference_memories`, and `procedural_memories`.
  - All records carry provenance (`source`), clamped `[0.0, 1.0]` `confidence` & `importance`, UTC `created_at` / `last_accessed_at` / `expires_at`, self-referential `superseded_by` (`ON DELETE SET NULL`), and `user_pinned`.
- **`echo_core.behaviour_nn` (`E1`–`E4`):** Frozen 32-feature / 10-class `BehaviourMLP` (`10,346` params, `v0.1.0` SHA-256 verified bundle), `<1 ms` CPU scoring via `/v1/behaviour/score`, bounded by Stage 1 `HardSafetyGate` & Stage 2 `FeasibilityMask`.
- **`echo_core.cognitive` (`G1`–`G3`):** `LLMProvider` (`OpenAICompatibleProvider` via `httpx`), `ModelTierRouter` (`fast`/`reasoning`), deterministic `PromptAssembler`, SSE `/v1/cognitive/chat`, and bounded retry + `<200 ms` cooperative `/cancel`.
- **`echo_core.rag` (`I1`–`I4`):** Offline `.md`/`.txt`/`.pdf` ingestion, SQLite `v3`–`v4` `FTS5` + `LocalEmbedder` cosine dual index, RRF + MMR `HybridRetriever`, `RagQueryRouter`, `RagEvaluator`, and clickable `file://` citations.
- **`echo_core.learning` (`J1`–`J3`) & `echo_core.personality` (`K1`–`K3`):** SQLite `v5`–`v7` `LearningAuditStore`, `PolicyDeltaEngine` (`[-0.5, +0.5]`), exact rollback, 8D `PersonalityEngine`, and 6-var homeostatic `InternalState` with `0600` checkpoints.
- **`echo_core.voice` (`L1`–`L4`) & `echo_core.perception` (`M1`–`M4`):** `AVAudioEngine` + VAD + `⌥Space` push-to-talk + STT/TTS + `<150 ms` barge-in, plus TCC-gated `PerceptionGate` + `PerceptionDenylist` + `SecretRedactor` + single-shot `ScreenCaptureKit`/`Vision` OCR + metadata-only SQLite `v8` audit.
- **`echo_core.security`, `tools` & `agents` (`N1`–`N4`) + `bandits` (`O1`–`O3`):** SQLite `v9` tasks/tool audit, `SecurityGate` (`realpath`/domain/allowlist containment & single-use HMAC `ApprovalToken`s via Swift `ApprovalSheetView`), `Planner`/`ExecutionEngine`/`Verifier`, desktop simulator, offline `DisjointLinUCBBandit`, and opt-in `ShadowPolicyScorer`.
