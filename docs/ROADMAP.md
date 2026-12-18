# ECHO — Master Development Roadmap

> **Source of Truth:** Derived directly from [ARCHITECTURE.md](ARCHITECTURE.md), [SYSTEM_BOUNDARIES.md](SYSTEM_BOUNDARIES.md), [DATA_FLOW.md](DATA_FLOW.md), [TECH_STACK.md](TECH_STACK.md), [PROJECT_STRUCTURE.md](PROJECT_STRUCTURE.md), and [ARCHITECTURAL_DECISIONS.md](ARCHITECTURAL_DECISIONS.md).  
> **Status Vocabulary:** `PLANNED` | `READY` | `IN PROGRESS` | `BLOCKED` | `REVIEW` | `COMPLETED`

---

## 1. Execution Sequence & Dependency Note

```mermaid
flowchart LR
    A["PHASE-A: Desktop Foundation"] --> B["PHASE-B: Character Visuals"]
    B --> C["PHASE-C: Movement System"]
    C --> D["PHASE-D: Behaviour Engine"]
    D --> F["PHASE-F: AI Backend Foundation"]
    F --> E["PHASE-E: Custom Behaviour NN"]
    F --> G["PHASE-G: Cognitive Engine & LLM"]
    G --> H["PHASE-H: Memory Engine"]
    H --> I["PHASE-I: RAG Engine"]
    H --> J["PHASE-J: Rapid Learning"]
    D --> J
    J --> K["PHASE-K: Personality & Internal State"]
    G --> K
    G --> L["PHASE-L: Voice"]
    D --> M["PHASE-M: Perception"]
    G --> M
    H --> N["PHASE-N: Agent & Tool System"]
    I --> N
    M --> N
    E --> O["PHASE-O: Advanced Learning"]
    J --> O
    K --> P["PHASE-P: Integration & Optimization"]
    L --> P
    N --> P
    O --> P
```

### Architectural Sequence Clarifications (Resolved in Step 3 & Step 4)
1. **Macro Phase 1 Mapping (`PHASE-A` + `PHASE-B` + `PHASE-C`):** In Step 1 and Step 4, "Phase 1 (Desktop Foundation / Body & Visual Foundation)" spans the complete desktop entity baseline—windowing, multi-display, settings, rendering, initial animations, initial movement, and cursor interaction. In this roadmap, that scope is cleanly executed across **`PHASE-A` (`A1`–`A5`)**, **`PHASE-B` (`B1`–`B5`)**, and **`PHASE-C` (`C1`–`C5`)**.
2. **Phase F (`AI Backend Foundation`) executes before Phase E (`Custom Neural Behaviour Model`):** Per `ARCHITECTURE.md` and `ADR-001/003`, live NN inference runs inside the Python `echo_core` sidecar over the Swift↔Python Unix Domain Socket (`EchoBridge`). Therefore, `PHASE-F` must establish `echo_core` and `EchoBridge` before `PHASE-E` integrates live NN scoring into `EchoBehaviour`.
3. **Internal State Seed (`PHASE-D`) vs Full Homeostatic State & Personality (`PHASE-K`):** Per `ADR-005`, `InternalState` lives inside Swift `EchoBehaviour`. `PHASE-D` introduces the minimal bounded state struct required by deterministic utility scoring, while `PHASE-K` expands it with `PersonalityEngine` trait baselines, persistence, and Cognitive/Rapid-Learning integration.
4. **CLT-Only Environment (`Swift 6.3.3`, no Xcode/`XCTest`):** `PHASE-A` establishes the SwiftPM + `bundle-app.sh` (`codesign`) + `Testing.framework` (`swift test`) pipeline immediately so all macOS phases are buildable and testable.

---

## 2. Phase Overview & Progress Table

| Order | Phase ID | Phase Name | Dependencies | Milestones | Status |
| :---: | :--- | :--- | :--- | :--- | :--- |
| 1 | `PHASE-A` | Desktop Foundation | None | `A1`–`A14` | `COMPLETED` (`A1`–`A14` verified; Macro Phase 1 desktop shell, tray/settings, adaptive `15 FPS` idle pacing, & memory governance closed) |
| 2 | `PHASE-B` | Character Visual System | `PHASE-A` | `B1`–`B5` | `COMPLETED` (`B1`–`B4` absorbed by `A3`–`A5`/`A8`/`A14`; `B5.1`–`B5.4` verified, `114/114` tests) |
| 3 | `PHASE-C` | Movement System | `PHASE-B` | `C1`–`C5` | `COMPLETED` (`C1`–`C5` absorbed by `A6`–`A7` & `A14` adaptive idle pacing) |
| 4 | `PHASE-D` | Behaviour Engine | `PHASE-C` | `D1`–`D4` | `COMPLETED` (`D1`–`D4` verified, `128/128` tests, `0` warnings, `CODESIGN_OK`) |
| 5 | `PHASE-F` | AI Backend Foundation | `PHASE-D` | `F1`–`F4` | `COMPLETED` (`F1`–`F4` verified, `136/136` Swift + `11/11` `pytest` + Ruff clean, `0` warnings, `CODESIGN_OK`) |
| 6 | `PHASE-E` | Custom Neural Behaviour Model | `PHASE-D`, `PHASE-F` | `E1`–`E4` | `COMPLETED` (`E1`–`E4` verified, `143/143` Swift + `20/20` `pytest` + Ruff clean, `0` warnings, `CODESIGN_OK`) |
| 7 | `PHASE-G` | Cognitive Engine & LLM | `PHASE-F`, `PHASE-D` | `G1`–`G4` | `COMPLETED` (`G1`–`G4` verified, `ADR-036`–`ADR-039`) |
| 8 | `PHASE-H` | Memory Engine | `PHASE-F`, `PHASE-G` | `H1`–`H4` | `COMPLETED` (`H1`–`H4` verified, `ADR-040`–`ADR-043`) |
| 9 | `PHASE-I` | RAG Engine | `PHASE-H` | `I1`–`I4` | `COMPLETED` (`I1`–`I4` verified, `ADR-044`–`ADR-047`) |
| 10 | `PHASE-J` | Rapid Learning | `PHASE-D`, `PHASE-H` | `J1`–`J3` | `COMPLETED` (`J1`–`J3` verified, `ADR-048`–`ADR-050`) |
| 11 | `PHASE-K` | Personality & Internal State | `PHASE-D`, `PHASE-G`, `PHASE-J` | `K1`–`K3` | `COMPLETED` (`K1`–`K3` verified, `ADR-051`–`ADR-053`) |
| 12 | `PHASE-L` | Voice | `PHASE-B`, `PHASE-D`, `PHASE-G` | `L1`–`L4` | `COMPLETED` (`L1`–`L4` verified, `ADR-054`–`ADR-057`) |
| 13 | `PHASE-M` | Perception | `PHASE-A`, `PHASE-D`, `PHASE-G` | `M1`–`M4` | `COMPLETED` (`M1`–`M4` verified, `ADR-058`–`ADR-061`) |
| 14 | `PHASE-N` | Agent & Tool System | `PHASE-G`, `PHASE-H`, `PHASE-I`, `PHASE-M` | `N1`–`N4` | `COMPLETED` (`N1`–`N4` verified, `ADR-062`–`ADR-065`) |
| 15 | `PHASE-O` | Advanced Learning | `PHASE-E`, `PHASE-J` | `O1`–`O3` | `COMPLETED` (`O1`–`O3` verified, `ADR-066`–`ADR-068`) |
| 16 | `PHASE-P` | Integration & Optimization | `PHASE-K`–`PHASE-O` | `P1`–`P4` | `COMPLETED` (`P1`–`P4` verified, `ADR-069`–`ADR-072`, `v1.0` + `DL-1`–`DL-4` + `V2.1`–`V2.4`) |

---

## 3. Detailed Phase Definitions

### `PHASE-A` — Desktop Foundation
- **Objective:** Establish a verified SwiftPM-built, ad-hoc signed `Echo.app` macOS application with a transparent borderless `NSPanel`, multi-display bounds management, menu bar controls, and persisted settings.
- **Why Necessary:** Every visual, behavioural, and permissioned capability depends on a stable, unobtrusive AppKit host with a consistent bundle identifier and verified CLT build/test pipeline.
- **Dependencies:** None (pure Swift 6 + macOS SDK + Command Line Tools).
- **Scope:** SwiftPM manifest, `.app` bundle/codesign scripts, `NSApplicationDelegate`, `NSStatusItem`, borderless transparent `NSPanel`, hit-testing, `NSScreen` multi-display clamping, basic settings storage and SwiftUI settings window.
- **Milestones:** `A1`, `A2`, `A3`, `A4`, `A5` (see [MILESTONES.md](MILESTONES.md)).
- **Key Tasks:** Initialize Git & SwiftPM package; build `bundle-app.sh` & `verify.sh`; wire status menu & lifecycle; implement click-through transparent `NSPanel`; implement multi-display frame clamping & monitor-change handling; implement `SettingsStore` & Settings window.
- **Deliverables:** Runnable `Echo.app`, `EchoApp`, `EchoPresence` (window/display), `EchoPlatform` (settings/display), `scripts/bundle-app.sh`, `scripts/verify.sh`, `Tests/EchoPresenceTests`, `Tests/EchoPlatformTests`.
- **Testing:** `swift test` (Swift Testing) for bundle/settings/display-bounds math + manual desktop verification across Spaces and monitors.
- **Acceptance Criteria:** `Echo.app` launches cleanly from Finder/CLI, shows menu bar controls, passes clicks through transparent regions, clamps within `visibleFrame` across display changes, and passes all `swift test` cases.
- **Risks:** Space in workspace path (`ai agent`), macOS 26 window compositor/Spaces quirks, missing `XCTest` in CLT.
- **Completion Gate:** All `A1`–`A5` marked `COMPLETED`, `verify.sh` passes, and `TESTING.md` records zero regressions.

### `PHASE-B` — Character Visual System
- **Objective:** Deliver a polished, Retina-crisp 2D character rendering pipeline and composable animation state machine separated from behaviour and movement logic.
- **Why Necessary:** Provides the expressive physical body (`EchoPresence`) that later phases (`Movement`, `Behaviour`, `Voice`, `Agents`) drive via clean intents without visual pop or high idle battery draw.
- **Dependencies:** `PHASE-A`.
- **Scope:** Benchmark `CALayer`/MetalKit vs `SpriteKit` behind `CharacterRenderer`; build layered 2D rig/asset loader; implement `AnimationController` (blending + interruption); implement core autonomous loops (`idle`, `breathing`, `blink`, `look_around`) and expressive states (`sit`, `sleep`, `greet`, `listen`, `think`, `talk`).
- **Milestones:** `B1`, `B2`, `B3`, `B4`, `B5`.
- **Key Tasks:** Run Phase 1 renderer/power spike (`ADR-008`); define `CharacterRenderer` & `AnimationPose`; build layered asset loader; build interruptible animation state machine; implement core and expressive animation states.
- **Deliverables:** `CharacterRenderer`, chosen rendering backend, layered 2D visual assets, `AnimationController`, animation unit tests.
- **Testing:** Swift Testing for animation state transitions, blend progress, and interruption rules + Activity Monitor idle energy/CPU check.
- **Acceptance Criteria:** Crisp `@2x` transparency on light/dark wallpapers, smooth interruptible transitions, idle CPU <1–2% when static, zero dependency on `EchoBehaviour` or Python.
- **Risks:** Transparent `SKView` energy overhead or compositor artifacts; premature asset complexity.
- **Completion Gate:** `B1`–`B5` `COMPLETED`, `ADR-008` finalized, Activity Monitor metrics logged in `TESTING.md`.

### `PHASE-C` — Movement System
- **Objective:** Implement smooth, intentional, display-aware desktop movement, cursor awareness, and movement–animation synchronization.
- **Why Necessary:** Without spring-smoothed kinematics, velocity-synced gait, and safe cursor rules, ECHO feels like a jittering or intrusive desktop toy.
- **Dependencies:** `PHASE-B`.
- **Scope:** `NSView.displayLink` motion loop, spring/easing kinematics, `walk`/`run` speeds, facing/turning transitions, `visibleFrame` edge clamping, multi-display traversal, cursor proximity gaze (with deadzones), drag-and-drop relocation, movement interruption.
- **Milestones:** `C1`, `C2`, `C3`, `C4`, `C5`.
- **Key Tasks:** Implement `MovementController` & spring physics; synchronize velocity with `walk`/`run` animation & facing; add hover gaze & drag-settle physics; support cross-monitor waypoints & instant stop-on-interrupt; run Macro Phase 1 integration, idle CPU/energy optimization, and final acceptance verification.
- **Deliverables:** `EchoPresence/Movement`, kinematics & multi-display traversal tests, Macro Phase 1 integration & performance sign-off.
- **Testing:** Deterministic physics convergence & boundary clamping unit tests + multi-display manual drag/walk tests + Activity Monitor energy/CPU verification.
- **Acceptance Criteria:** Smooth 60+ Hz motion without sliding feet, reliable Dock/Menu Bar avoidance, instant interruption on click/drag, zero cursor-chasing annoyance, low idle CPU/energy impact across Macro Phase 1.
- **Risks:** Display-link stalls on monitor sleep/disconnect; fighting user mouse input during drag.
- **Completion Gate:** `C1`–`C5` `COMPLETED` and all Macro Phase 1 (`PHASE-A` + `PHASE-B` + `PHASE-C`) acceptance criteria signed off.

### `PHASE-D` — Behaviour Engine
- **Objective:** Build ECHO's authoritative Swift Behaviour Engine (`EchoBehaviour`) separating *what ECHO decides to do* from *how it moves and animates*.
- **Why Necessary:** Establishes deterministic guardrails, priorities, cooldowns, hysteresis, and the telemetry contract before introducing an advisory neural network or LLM.
- **Dependencies:** `PHASE-C`.
- **Scope:** Behaviour state/directive model, 4-stage decision pipeline, hard user-activity/typing safety gates, cooldowns & min-dwell timers, interruption/resume stack, deterministic utility scorer + minimal `InternalState` seed, telemetry log buffer, live SwiftUI debug inspector.
- **Milestones:** `D1`, `D2`, `D3`, `D4`.
- **Key Tasks:** Model `BehaviourDirective` & priority tiers; build `BehaviourController` + cooldown/hysteresis engine; add minimal `InternalState` & telemetry logging; create debug inspector & invariant tests.
- **Deliverables:** `Sources/EchoBehaviour`, `Tests/EchoBehaviourTests`, `Resources/Config/default_behaviour.json`, debug inspector panel.
- **Testing:** Deterministic invariant tests (typing suppression, cooldown enforcement, hysteresis anti-flicker, interruption/resume stack).
- **Acceptance Criteria:** ECHO behaves calmly and coherently over multi-hour desktop use with zero LLM/Python dependencies; user interaction always preempts autonomous idling.
- **Risks:** Behaviour oscillation (flickering) or overly aggressive cursor reactions.
- **Completion Gate:** `D1`–`D4` `COMPLETED`, telemetry schema verified for `PHASE-E`.

### `PHASE-F` — AI Backend Foundation *(Executes Before `PHASE-E`)*
- **Objective:** Establish the managed Python 3.11+ sidecar (`echo_core`), SQLite storage bootstrap, FastAPI/Uvicorn UDS server, Swift `EchoBridge` client, and graceful degraded fallback.
- **Why Necessary:** Provides the isolated local runtime, persistent SQLite foundation, and `EchoBridge` IPC required by the Neural Behaviour Model (`PHASE-E`), Cognitive Engine (`PHASE-G`), Memory (`PHASE-H`), RAG (`PHASE-I`), Learning (`PHASE-J`), and Agents (`PHASE-N`).
- **Dependencies:** `PHASE-D`.
- **Scope:** `uv`/Python 3.11+ backend scaffold, configuration & rotating redacted logs, SQLite WAL migration runner, FastAPI over `echo.sock` (`0600`) + `WS /v1/events` + `--ppid` watchdog, Swift `EchoBridge` Process supervisor & typed client, degraded-mode fallback.
- **Milestones:** `F1`, `F2`, `F3`, `F4`.
- **Key Tasks:** Provision `backend/` with `uv` & Pydantic config; implement UDS FastAPI server & SQLite base; implement Swift `EchoBridge` client/supervisor; verify crash recovery and Swift fallback.
- **Deliverables:** `backend/echo_core/server`, `backend/echo_core/storage`, `Sources/EchoBridge`, `Tests/EchoBridgeTests`, `backend/tests`.
- **Testing:** `pytest` endpoint/watchdog/migration tests + `swift test` bridge serialization, timeout, and offline fallback tests.
- **Acceptance Criteria:** `Echo.app` cleanly starts/monitors/stops `echo_core` over `0600` UDS; killing `echo_core` triggers clean fallback + recovery without freezing `Echo.app`.
- **Risks:** CLT Python `3.9.6` accidental invocation; orphan Python processes; socket permission/path length limits (`ai agent` space).
- **Completion Gate:** `F1`–`F4` `COMPLETED`, `verify.sh` runs both `swift test` and `pytest`.

### `PHASE-E` — Custom Neural Behaviour Model
- **Objective:** Design, train, evaluate, version, and integrate ECHO's custom PyTorch neural network as an advisory behaviour scorer inside `EchoBehaviour`.
- **Why Necessary:** Delivers genuine trained ML behavioural intelligence cleanly decoupled from LLM chat and strictly constrained by Swift safety guardrails.
- **Dependencies:** `PHASE-D`, `PHASE-F`.
- **Scope:** Versioned `feature_schema.json` (SHA-256 hash), behaviour label set, synthetic + golden scenario dataset generator, PyTorch Tabular MLP training/validation/calibration pipeline, immutable model bundle serialization, UDS `/v1/behaviour/score` endpoint, Swift advisory integration & guardrail tests.
- **Milestones:** `E1`, `E2`, `E3`, `E4`.
- **Key Tasks:** Freeze v1 feature schema & build dataset generator/validator; implement & train PyTorch MLP with accuracy/calibration eval; build versioned model loader & UDS inference endpoint; wire advisory scores into `EchoBehaviour` Stage 3.
- **Deliverables:** `backend/echo_core/behaviour_nn`, `models/behaviour/v0.1.0/`, updated `EchoBehaviour` advisory adapter, training/eval report.
- **Testing:** Schema hash mismatch failure tests, dataset validation tests, holdout accuracy & pre-mask safety violation checks, Swift fallback when NN offline.
- **Acceptance Criteria:** Inference <5 ms over UDS; invalid/high-risk NN outputs are blocked by `EchoBehaviour`; disabling `echo_core` reverts cleanly to Swift rules.
- **Risks:** Synthetic data bias; feature drift between Swift encoder and Python trainer.
- **Completion Gate:** `E1`–`E4` `COMPLETED` with reproducible training script and recorded eval metrics.

### `PHASE-G` — Cognitive Engine & LLM
- **Objective:** Build provider-agnostic conversational intelligence, streaming response delivery, and lightweight native chat interaction synced with character animations.
- **Why Necessary:** Gives ECHO natural-language understanding, reasoning, and explanation capabilities while keeping non-conversational desktop behaviours free of LLM calls.
- **Dependencies:** `PHASE-F`, `PHASE-D`.
- **Scope:** `LLMProvider` interface + first cloud provider adapter, macOS Keychain secret storage, model tier routing (`fast`/`reasoning`), prompt assembler, SSE token streaming, timeouts/retries/cancellation, minimal SwiftUI chat popover wired to `listen`/`think`/`talk`.
- **Milestones:** `G1`, `G2`, `G3`, `G4`.
- **Key Tasks:** Build `LLMProvider` & Keychain accessor; implement conversation context & SSE endpoint; add timeout/retry/cancellation handling; build SwiftUI chat popover + behaviour animation hooks.
- **Deliverables:** `backend/echo_core/cognitive`, Keychain adapter in `EchoPlatform`, chat popover in `EchoApp`.
- **Testing:** Mock-provider streaming, cancellation, rate-limit retry, and malformed-payload tests (`pytest` + `swift test`).
- **Acceptance Criteria:** Tokens stream smoothly into UI; cancelling mid-stream aborts cleanly; zero LLM calls occur during idle desktop cycles.
- **Risks:** API key leakage in logs; UI stalls on network errors.
- **Completion Gate:** `G1`–`G4` `COMPLETED`, Keychain audit verified.

### `PHASE-H` — Memory Engine
- **Objective:** Implement durable, inspectable, user-controllable 5-type memory (Short-Term, Episodic, Semantic, Preference, Procedural).
- **Why Necessary:** Transforms ECHO from a stateless assistant into a persistent companion that remembers facts, past interactions, preferences, and successful workflows across restarts.
- **Dependencies:** `PHASE-F`, `PHASE-G`.
- **Scope:** SQLite schemas & migrations, repository layer with source/confidence/importance/expiration, Short-Term & Preference CRUD, Cognitive extraction for Episodic/Semantic + deduplication + `superseded_by` resolution, Procedural records, Memory Inspector UI (`view`/`edit`/`forget`).
- **Milestones:** `H1`, `H2`, `H3`, `H4`.
- **Key Tasks:** Implement SQLite memory tables & migrations; build Short-Term & Preference services; add Episodic/Semantic extraction, dedup & superseding; add Procedural schema + Swift Memory Inspector UI.
- **Deliverables:** `backend/echo_core/memory`, SQLite migrations, Memory Inspector view in `EchoApp`.
- **Testing:** Migration, dedup, contradiction-superseding, expiration, and hard-deletion tests.
- **Acceptance Criteria:** Facts and preferences survive app restarts; corrections supersede stale facts cleanly; user deletion permanently removes targeted records.
- **Risks:** Storing noisy/trivial chat turns; conflicting facts remaining active simultaneously.
- **Completion Gate:** `H1`–`H4` `COMPLETED`, inspector CRUD verified end-to-end.

### `PHASE-I` — RAG Engine
- **Objective:** Implement local hybrid retrieval-augmented generation over user-selected documents, notes, and collections with source attribution.
- **Why Necessary:** Grounds ECHO's answers in the user's real files and notes without polluting Memory schemas or shipping entire document collections to cloud LLMs.
- **Dependencies:** `PHASE-H`.
- **Scope:** Ingestion & file-hash registry, Markdown/text/PDF parsing, normalization, structure-aware chunking, local M5 embeddings, SQLite FTS5 + `VectorIndex` (benchmark `sqlite-vec` vs `LanceDB`), RRF hybrid search, budgeted context assembly with citations, RAG UI & Recall@K eval suite.
- **Milestones:** `I1`, `I2`, `I3`, `I4`.
- **Key Tasks:** Build ingestion/parsing/chunking pipeline; benchmark & implement local embedder + FTS5/vector store; build RRF hybrid retriever + grounded prompt citations; add collection UI & retrieval eval suite.
- **Deliverables:** `backend/echo_core/rag`, RAG collection UI in `EchoApp`, benchmark & Recall@K report.
- **Testing:** Incremental re-index on file change, hybrid retrieval ranking tests, citation presence & threshold filtering tests.
- **Acceptance Criteria:** Answers cite exact file/section sources; unmodified files aren't re-embedded; retrieval runs locally within latency budget.
- **Risks:** Chunk boundary loss; slow PDF parsing or oversized index on large folders.
- **Completion Gate:** `I1`–`I4` `COMPLETED`, vector index ADR finalized.

### `PHASE-J` — Rapid Learning
- **Objective:** Enable fast, bounded, reversible adaptation from explicit user corrections, preferences, and implicit interaction signals without retraining the neural network.
- **Why Necessary:** Users expect immediate adaptation when they say *"be concise"* or *"don't follow my cursor right now"*—with full transparency and undo control.
- **Dependencies:** `PHASE-D`, `PHASE-H`.
- **Scope:** Feedback capture & classification, confidence gate, `PreferenceMemory` & bounded `BehaviourPolicyDelta` (`[-0.5, +0.5]`) updates, live `WS /v1/events` push to `EchoBehaviour`, `learning_events` audit log, one-click/command rollback UI.
- **Milestones:** `J1`, `J2`, `J3`.
- **Key Tasks:** Build feedback schema, classifier & audit store; implement policy delta & preference synthesis + WebSocket push; add rollback UI & regression tests.
- **Deliverables:** `backend/echo_core/learning`, `EchoBehaviour` policy-delta receiver, Learning History/Undo UI.
- **Testing:** Feedback-to-delta tests, clamp enforcement (`[-0.5, +0.5]`), exact-state rollback tests.
- **Acceptance Criteria:** User corrections take effect on the next turn/tick and revert cleanly via Undo without affecting NN weights.
- **Risks:** Over-fitting to one-off sarcastic/ambiguous remarks (mitigated by confidence threshold + rollback).
- **Completion Gate:** `J1`–`J3` `COMPLETED`.

### `PHASE-K` — Personality & Internal State
- **Objective:** Unify ECHO's consistent personality traits with its bounded homeostatic internal state across behaviour, conversation, and learning.
- **Why Necessary:** Gives ECHO coherent character continuity rather than flat responses or disconnected state sliders, while keeping non-sentience boundaries explicit.
- **Dependencies:** `PHASE-D`, `PHASE-G`, `PHASE-J`.
- **Scope:** `PersonalityEngine` (8 trait dimensions, presets/custom profiles, style prompt generation), full 6-variable homeostatic `InternalState` in Swift (drift toward personality priors, `sleep`/rest recovery, checkpoint persistence), user trait & state controls, coherence evaluation.
- **Milestones:** `K1`, `K2`, `K3`.
- **Key Tasks:** Implement `PersonalityEngine` & trait sync; upgrade Swift `InternalState` with baseline drift & persistence; add user personality controls & cross-system evaluation.
- **Deliverables:** `backend/echo_core/personality`, enhanced `EchoBehaviour.InternalState`, Personality settings UI.
- **Testing:** Bounds clamping (`[0,1]`), homeostatic convergence, checkpoint restore, and prompt-tone consistency checks.
- **Acceptance Criteria:** Trait changes visibly shape both behavioural tendencies and conversational tone without overriding safety/user preferences.
- **Risks:** Personality prompt clashing with Rapid Learning verbosity/style rules (resolved by preference precedence).
- **Completion Gate:** `K1`–`K3` `COMPLETED`.

### `PHASE-L` — Voice
- **Objective:** Add bidirectional voice interaction (`AVAudioEngine`, STT, TTS, barge-in interruption) synchronized with `listen` and `talk` character animations.
- **Why Necessary:** Enables hands-free natural communication grounded in the desktop entity's physical presence.
- **Dependencies:** `PHASE-B`, `PHASE-D`, `PHASE-G`.
- **Scope:** Mic TCC permission & `AVAudioEngine` pipeline, VAD & push-to-talk/hotkey activation, `STTProvider` integration, `TTSProvider` integration, barge-in playback/stream cancellation, audio-amplitude animation sync, error handling.
- **Milestones:** `L1`, `L2`, `L3`, `L4`.
- **Key Tasks:** Build `AVAudioEngine` capture/VAD & TCC flow; integrate `STTProvider` + Cognitive turn; integrate `TTSProvider` + barge-in cancellation; wire amplitude envelopes to `AnimationController`.
- **Deliverables:** `EchoPlatform/Voice`, optional `echo_core/voice`, voice animation modulation.
- **Testing:** Mock audio-buffer state machine tests (start, silence timeout, barge-in, mic denied) + live macOS mic/speaker verification.
- **Acceptance Criteria:** Speaking while ECHO talks interrupts TTS + LLM stream cleanly within ~150 ms; audio denied degrades cleanly to text.
- **Risks:** Feedback loop (mic picking up ECHO's own TTS speaker output without AEC/VAD tuning).
- **Completion Gate:** `L1`–`L4` `COMPLETED`.

### `PHASE-M` — Perception
- **Objective:** Implement strictly permission-gated, privacy-first desktop awareness (`NSWorkspace`, `AXUIElement`, on-demand `ScreenCaptureKit` + local `Vision` OCR).
- **Why Necessary:** Lets ECHO understand what the user is working on *only when permitted*, without continuous surveillance or premature cloud image uploads.
- **Dependencies:** `PHASE-A`, `PHASE-D`, `PHASE-G`.
- **Scope:** Perception security gate & TCC onboarding, sensitive-app denylist, Tier 0 (`NSWorkspace` + idle), Tier 1 (`AXUIElement` window title/selection + secret redaction), Tier 2 (single-frame `ScreenCaptureKit` + local `Vision` OCR + opt-in multimodal), visible perceiving indicator.
- **Milestones:** `M1`, `M2`, `M3`, `M4`.
- **Key Tasks:** Build TCC gate & denylist; implement Tier 0/1 adapters + redactor; implement Tier 2 on-demand capture + `Vision` OCR; wire visual indicator & ephemeral buffer audit.
- **Deliverables:** `EchoPlatform/Perception`, `EchoPlatform/Security` redactor, visual indicator in `EchoPresence`.
- **Testing:** Permission-denied tests, denylist blocking tests, secret-pattern redaction unit tests, zero-disk-retention verification.
- **Acceptance Criteria:** Zero screen/AX access when toggled off or for denylisted apps; visual indicator always visible during Tier 1/2 reads.
- **Risks:** TCC bundle-signature invalidation across rebuilds; `AXUIElement` quirks in Electron/custom apps.
- **Completion Gate:** `M1`–`M4` `COMPLETED`.

### `PHASE-N` — Agent & Tool System
- **Objective:** Build a safe, schema-validated, human-approved task execution system separated from character behaviour and rendering.
- **Why Necessary:** Enables ECHO to perform genuinely useful multi-step desktop/file tasks without allowing LLM errors or prompt injections to execute unapproved destructive actions.
- **Dependencies:** `PHASE-G`, `PHASE-H`, `PHASE-I`, `PHASE-M`.
- **Scope:** Task data model & `TaskStateMachine` (`SQLite`), `ToolRegistry` with Pydantic schemas & risk tiers (`0–3`), `SecurityGate` allowlists & native Swift approval sheet (`Tier 2/3`), `Planner`/`ExecutionEngine`/`Verifier`/`Reporter`, initial safe toolset (file search/read, approved file organization, controlled app/browser actions), task status behaviour cues.
- **Milestones:** `N1`, `N2`, `N3`, `N4`.
- **Key Tasks:** Build Task state machine & `ToolRegistry`; implement `SecurityGate` & Swift confirmation UI; build Planner/Executor/Verifier loop; implement & test initial toolset + audit logging.
- **Deliverables:** `backend/echo_core/agents`, `echo_core/tools`, `echo_core/security`, Swift Approval UI.
- **Testing:** Policy-gate rejection tests, mandatory confirmation bypass attempts, tool failure/rollback recovery, full `tool_audit_log` assertions.
- **Acceptance Criteria:** Tier 2/3 actions cannot execute without a live Swift UI `ApprovalToken`; character shows `working`/`awaiting_approval` cleanly.
- **Risks:** Prompt injection via RAG/Perception triggering unintended tools (mitigated by strict schema + confirmation gate).
- **Completion Gate:** `N1`–`N4` `COMPLETED`.

### `PHASE-O` — Advanced Learning
- **Objective:** Experiment offline with contextual bandits / RL over accumulated interaction telemetry and integrate improvements only under strict safety evaluation.
- **Why Necessary:** Allows ECHO's behaviour model to improve from real-world experience safely—*after* core utility, supervised NN, and rapid learning are already stable.
- **Dependencies:** `PHASE-E`, `PHASE-J`.
- **Scope:** Desktop-behaviour simulator, reward function design (respecting unobtrusiveness), offline replay dataset builder, contextual bandit / offline RL experiments, safety-violation & regret evaluation, shadow-mode A/B logging before opt-in activation.
- **Milestones:** `O1`, `O2`, `O3`.
- **Key Tasks:** Build simulator & reward spec; train & evaluate contextual bandit/offline RL policies; run shadow-mode comparison behind `EchoBehaviour` gates.
- **Deliverables:** `backend/echo_core/behaviour_nn/bandits/`, evaluation reports, shadow-mode comparator.
- **Testing:** Offline counterfactual evaluation, reward-hacking stress tests, shadow-mode divergence checks.
- **Acceptance Criteria:** Candidate policy outperforms baseline without increasing user dismissals or violating `EchoBehaviour` safety masks.
- **Risks:** Reward hacking (e.g., over-seeking attention); distribution shift.
- **Completion Gate:** `O1`–`O3` `COMPLETED` (non-blocking for core ECHO utility).

### `PHASE-P` — Integration & Optimization
- **Objective:** Validate the complete end-to-end system across all 8 data-flow scenarios, optimize Apple Silicon resource usage, and harden privacy/security/UI polish.
- **Why Necessary:** Ensures the combined 15 phases behave as one cohesive, low-energy, trustworthy macOS product rather than loosely tested subsystems.
- **Dependencies:** `PHASE-K`–`PHASE-O`.
- **Scope:** End-to-end scenario suite (Scenarios A–H), regression suite across Swift & Python, M5 CPU/Energy/RAM/GPU profiling, reliability & long-run soak tests, security/TCC/privacy audit, UI/animation/behaviour polish, documentation sync & final review.
- **Milestones:** `P1`, `P2`, `P3`, `P4`.
- **Key Tasks:** Build Scenario A–H E2E suite; profile & tune idle CPU/RAM/sidecar latency; execute security & privacy audit; polish UI/behaviours & finalize docs.
- **Deliverables:** Automated E2E harness, performance benchmark report, security audit checklist, finalized docs.
- **Testing:** Full `verify.sh` + E2E scenarios + 4-hour soak test + Activity Monitor energy audit.
- **Acceptance Criteria:** All Scenarios A–H pass end-to-end, idle energy impact is minimal, zero unapproved permissions/leaks, all docs reflect reality.
- **Risks:** Cross-subsystem latency spikes or memory leaks during long desktop sessions.
- **Completion Gate:** `P1`–`P4` `COMPLETED` and final system review approved.
