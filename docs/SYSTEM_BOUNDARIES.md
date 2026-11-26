# ECHO — System Boundaries & Component Specifications

This document defines the exact ownership boundaries, contracts, dependencies, and isolation rules for all 18 architectural components of ECHO. No component may bypass another's boundary or absorb unrelated responsibilities.

---

## Summary Boundary Matrix

| # | Component | Runtime | Primary Owner Of | Explicitly Excludes |
| :--- | :--- | :--- | :--- | :--- |
| 2.1 | Desktop Application | Swift (`EchoApp`) | App lifecycle, menus, settings UI, sidecar launch orchestration | Rendering math, behaviour rules, AI reasoning |
| 2.2 | Character Rendering | Swift (`EchoPresence`) | Drawing character layers/textures at Retina scale | AI logic, window placement policy, state decisions |
| 2.3 | Animation System | Swift (`EchoPresence`) | Animation state machine, blending, micro-motions, lip/glow sync | Behaviour selection, screen coordinates |
| 2.4 | Movement System | Swift (`EchoPresence`) | Window kinematics, springs, multi-display clamping, drag physics | Deciding *why* to move, rendering frames |
| 2.5 | Behaviour Engine | Swift (`EchoBehaviour`) | Authoritative behaviour selection, priorities, cooldowns, guardrails | Drawing, raw LLM calls, tool execution |
| 2.6 | Neural Behaviour Model | Python (`behaviour_nn`) | Feature encoding, PyTorch inference, training, evaluation, versioning | Direct character control, online self-modification |
| 2.7 | Cognitive Engine | Python (`cognitive`) | LLM routing, prompt assembly, conversation reasoning, NLU | Autonomous desktop idle loops, file execution |
| 2.8 | Memory Engine | Python (`memory`) | 5-type structured memory CRUD, lifecycle, dedup, expiration | External document parsing/chunking (RAG) |
| 2.9 | RAG Engine | Python (`rag`) | Document ingestion, chunking, embeddings, hybrid search, citations | User preference overrides, episodic state |
| 2.10 | Rapid Learning Engine | Python (`learning`) | Feedback interpretation, preference/rule updates, policy deltas, undo | Retraining PyTorch weights, raw LLM fine-tuning |
| 2.11 | Personality Engine | Python + Swift Snapshot | Trait profile, consistency, prompt & behaviour baseline biases | High-frequency transient energy/mood fluctuations |
| 2.12 | Internal State System | Swift (`EchoBehaviour`) | Bounded dynamic state (`energy`, `focus`, etc.), homeostatic drift | Long-term personality config, claims of consciousness |
| 2.13 | Perception Engine | Swift (`EchoPlatform`) + Sanitizer | Permission-gated App/AX/ScreenCaptureKit + local Vision OCR | Unprompted continuous recording, tool execution |
| 2.14 | Voice Engine | Swift (`EchoPlatform`) + Python Adapters | Mic capture, VAD, barge-in, STT/TTS routing, audio envelopes | Behaviour decisions, cognitive reasoning |
| 2.15 | Agent & Task Engine | Python (`agents`) | Task lifecycle, planning, decomposition, verification, reporting | Character animation, OS window rendering |
| 2.16 | Tool System | Python (`tools`) + Swift Executors | Tool registry, schemas, sandboxing, execution, audit logging | Unchecked shell/GUI actions, planning strategy |
| 2.17 | Security & Permission System | Swift + Python Gate | TCC status, Keychain secrets, approval policies, risk-tier enforcement | UI styling, business logic |
| 2.18 | Storage System | Local Filesystem + SQLite + Keychain | Persistence engines, migrations, backup/retention policies | Semantic interpretation of stored records |

---

## Detailed Component Specifications

### 2.1 Desktop Application (`EchoApp`)
- **Purpose:** Top-level macOS host integrating system lifecycle, status menu, secondary UI windows, and runtime supervision.
- **Owns:** `NSApplicationDelegate`, `NSStatusItem` menu bar controls, Settings/Chat/Inspector/Approval SwiftUI windows, launch-at-login registration, wiring between Swift modules.
- **Does NOT Own:** Character drawing, behaviour scoring, memory storage, LLM prompting, or direct tool logic.
- **Inputs:** User menu actions, global hotkeys, SwiftUI form edits, `EchoBridge` status events.
- **Outputs:** Lifecycle commands (`start`, `pause`, `hide`, `quit`), configuration updates, user messages/approvals.
- **Dependencies:** `EchoPresence`, `EchoBehaviour`, `EchoPlatform`, `EchoBridge`, AppKit, SwiftUI.
- **Communication:** Direct Swift async/Combine/Observation calls within process; triggers `EchoBridge` startup/shutdown.
- **Maintained Data:** App-level UI preferences (`UserDefaults`: scale, opacity, window level, launch-at-login, active display policy).
- **Interacts With:** All Swift modules; indirectly `echo_core` via `EchoBridge`.

### 2.2 Character Rendering System (`EchoPresence.Renderer`)
- **Purpose:** Renders ECHO's visual body cleanly onto a transparent macOS surface.
- **Owns:** `CharacterRenderer` protocol implementation (`CALayer`/Metal or `SKView`), Retina `@2x` scaling, opacity, visual rigs/layers, idle frame-rate throttling.
- **Does NOT Own:** Window coordinates, behaviour decisions, animation state logic, or AI state.
- **Inputs:** `AnimationPose` (joint/layer transforms, expression parameters, audio amplitude, visibility/scale settings).
- **Outputs:** Composited pixels in the transparent `NSView`; hit-mask geometry (`hitTest(point)`).
- **Dependencies:** AppKit, QuartzCore / MetalKit (or SpriteKit).
- **Communication:** Synchronous main-thread render frame updates driven by `AnimationSystem` / display link.
- **Maintained Data:** Loaded visual assets, GPU/layer caches, current rendered pose snapshot.
- **Interacts With:** `Desktop Application` (view hosting), `Animation System`, `Movement System` (bounds/hit-mask).

### 2.3 Animation System (`EchoPresence.Animation`)
- **Purpose:** Converts high-level animation intents into smooth, interruptible frame-by-frame visual poses.
- **Owns:** Animation state machine (`idle`, `look`, `walk`, `sleep`, `listen`, `think`, `talk`, `react`), blend curves, procedural micro-motions (blink, breathing, cursor gaze offset), interruption transitions.
- **Does NOT Own:** Why a state was chosen (`BehaviourEngine`), screen position (`MovementSystem`), or audio capture.
- **Inputs:** `AnimationIntent` from `BehaviourEngine`, velocity vector from `MovementSystem`, cursor relative offset, audio RMS/viseme stream from `VoiceEngine`.
- **Outputs:** `AnimationPose` per display frame; animation-completed callbacks.
- **Dependencies:** `Character Rendering System`, `CADisplayLink` / `NSView.displayLink`.
- **Communication:** In-process Swift actors/main-actor state updates.
- **Maintained Data:** Active animation state, blend weights, phase timers, interruption blend buffer.
- **Interacts With:** `Behaviour Engine`, `Movement System`, `Character Rendering System`, `Voice Engine`.

### 2.4 Movement System (`EchoPresence.Movement`)
- **Purpose:** Controls where ECHO sits and how it physically traverses the macOS desktop.
- **Owns:** Borderless `NSPanel` origin updates, spring/easing kinematics, acceleration/deceleration, velocity calculation, `NSScreen.visibleFrame` clamping, multi-display transitions, drag-and-drop settle physics.
- **Does NOT Own:** Autonomous decision to wander (`BehaviourEngine`), character pixel rendering, or OS window titles.
- **Inputs:** `MovementTarget` (`destination`, `maxSpeed`, `style`), user drag events, `didChangeScreenParametersNotification`.
- **Outputs:** `NSWindow` frame updates, instantaneous velocity vector (to `AnimationSystem`), arrival/blocked events (to `BehaviourEngine`).
- **Dependencies:** AppKit (`NSPanel`, `NSScreen`).
- **Communication:** Main-actor display-link ticks and Swift async callbacks.
- **Maintained Data:** Position, velocity, target waypoint, active screen ID, drag state.
- **Interacts With:** `Desktop Application`, `Behaviour Engine`, `Animation System`, `Platform Adapters`.

### 2.5 Behaviour Engine (`EchoBehaviour`)
- **Purpose:** The authoritative governor of what ECHO physically does at every moment.
- **Owns:** Priority hierarchy, cooldowns, minimum dwell times, candidate masking, hybrid utility scoring, hysteresis, interruption/resume stack, `InternalState` module.
- **Does NOT Own:** Pixel rendering, LLM conversations, PyTorch training, or desktop tool execution.
- **Inputs:** Platform signals (cursor proximity, idle duration, active app category), `InternalState`, `PersonalitySnapshot`, Rapid Learning policy deltas, optional NN advisory scores, active interaction/task status.
- **Outputs:** Validated `BehaviourDirective` (to `MovementSystem` & `AnimationSystem`), behaviour decision telemetry logs (to `Storage` / `NN` dataset pipeline).
- **Dependencies:** `InternalState`, `EchoBridge` (optional NN/learning sync).
- **Communication:** Swift async actor loop (2–10 Hz or event-triggered) emitting directives to main-actor `EchoPresence`.
- **Maintained Data:** Current behaviour, dwell timer, cooldown map, interruption stack, active policy delta cache.
- **Interacts With:** `Movement`, `Animation`, `Neural Behaviour Model`, `Rapid Learning`, `Personality`, `Voice`, `Agent`.

### 2.6 Neural Behaviour Model (`echo_core.behaviour_nn`)
- **Purpose:** Provides learned, data-driven behaviour score recommendations from context features.
- **Owns:** Feature encoder/scaler, PyTorch MLP model definition, inference wrapper, offline training/validation scripts, model manifest & evaluation metrics.
- **Does NOT Own:** Final behaviour authority, hard safety constraints, online real-time gradient updates, or LLM prompting.
- **Inputs:** `BehaviourContextFeatures` snapshot from `BehaviourEngine`; offline curated + telemetry datasets for training.
- **Outputs:** Ranked behaviour probability/score vector + model confidence & version ID.
- **Dependencies:** PyTorch, `feature_schema.json`, `Storage` (model artifacts & telemetry logs).
- **Communication:** `POST /v1/behaviour/score` over UDS (or optional future CoreML export in Swift).
- **Maintained Data:** Versioned `.pt` checkpoints, normalization stats, training metrics.
- **Interacts With:** `Behaviour Engine`, `Storage System`, `Rapid Learning` (consumes offline evaluation logs).

### 2.7 Cognitive Engine (`echo_core.cognitive`)
- **Purpose:** Handles natural-language understanding, conversation, reasoning, summarization, and task decomposition.
- **Owns:** `LLMProvider` abstraction, model-tier routing, system/context prompt assembly, streaming response controller, structured output parsing, rate-limit/retry handling.
- **Does NOT Own:** Autonomous desktop idle loops, long-term storage implementation, direct tool execution, or character animations.
- **Inputs:** User text/transcript, `Memory` recall bundle, `RAG` grounded chunks, `Personality` prompt directives, sanitized `Perception` context, available `Tool` schemas.
- **Outputs:** Streamed response tokens, structured memory-extraction candidates, feedback-detection signals, structured plan/tool calls (to `Agent Engine`), cognitive status (`thinking`, `responding`).
- **Dependencies:** `LLMProvider` SDKs, `Memory Engine`, `RAG Engine`, `Personality Engine`, `Security` (Keychain API keys).
- **Communication:** FastAPI SSE streaming over UDS to `EchoApp` / `VoiceEngine`; in-process Python async calls to Memory/RAG/Agent.
- **Maintained Data:** Active turn prompt metadata, token/latency accounting.
- **Interacts With:** `Memory`, `RAG`, `Personality`, `Rapid Learning`, `Voice`, `Perception`, `Agent`.

### 2.8 Memory Engine (`echo_core.memory`)
- **Purpose:** Durable, structured, user-controllable persistence of ECHO's experiences, facts, preferences, and procedures.
- **Owns:** Schemas & lifecycle for Short-Term, Episodic, Semantic, Preference, and Procedural memory; deduplication, superseding/corrections, importance decay, expiration, user inspection/deletion APIs.
- **Does NOT Own:** External document chunking/parsing (`RAG`), neural network weights, or behavioural rule enforcement (`BehaviourEngine`).
- **Inputs:** Explicit "remember/forget" commands, extracted memory candidates from `CognitiveEngine`, preference/correction updates from `RapidLearning`, procedure outcomes from `AgentEngine`.
- **Outputs:** Ranked memory slices for prompt assembly; user-visible memory records for the Inspector UI.
- **Dependencies:** `Storage System` (SQLite + FTS5 + local embeddings for episodic/semantic recall).
- **Communication:** In-process Python async API + UDS endpoints (`/v1/memory/*`) for the Swift Inspector UI.
- **Maintained Data:** SQLite tables per memory tier with `source`, `confidence`, `importance`, timestamps, and `superseded_by` links.
- **Interacts With:** `Cognitive Engine`, `Rapid Learning Engine`, `Agent Engine`, `Desktop App` (Inspector UI).

### 2.9 RAG Engine (`echo_core.rag`)
- **Purpose:** Retrieves grounded context from user-provided documents, notes, and knowledge collections.
- **Owns:** File watchers/ingestion, format parsers, normalization, chunking, metadata tagging, local embedding generation, FTS5 + vector indexing, hybrid search (RRF), relevance thresholding, citation formatting.
- **Does NOT Own:** User preference memory, conversational short-term history, or LLM generation.
- **Inputs:** User-selected directories/files/notes, search queries from `CognitiveEngine` or `AgentEngine`.
- **Outputs:** Ranked `GroundedChunk` items with similarity scores, metadata, and exact source citations.
- **Dependencies:** `Storage System` (SQLite FTS5 + vector index), local embedding model.
- **Communication:** In-process Python async API + UDS endpoints (`/v1/rag/*`) for document management UI.
- **Maintained Data:** Document registry (`sha256`, `mtime`), chunks, FTS5 index, vector embeddings.
- **Interacts With:** `Cognitive Engine`, `Agent Engine`, `Storage System`, `Desktop App`.

### 2.10 Rapid Learning Engine (`echo_core.learning`)
- **Purpose:** Enables fast, bounded, reversible adaptation to user feedback without retraining neural networks.
- **Owns:** Feedback classifier, confidence evaluator, preference/rule synthesizer, bounded `BehaviourPolicyDelta` generator, learning impact audit log, rollback mechanism.
- **Does NOT Own:** PyTorch model training, raw conversation history, or final safety gating.
- **Inputs:** Explicit user corrections, preference statements, implicit signals (immediate behaviour dismissal/interruption), task success/failure outcomes.
- **Outputs:** Updates to `PreferenceMemory`, live `BehaviourPolicyDelta` pushes over WebSocket to `BehaviourEngine`, reversible audit records.
- **Dependencies:** `Memory Engine`, `Storage System`, `EchoBridge` (event push).
- **Communication:** Python async calls + `WS /v1/events` push to Swift `BehaviourEngine`.
- **Maintained Data:** `learning_events` table (before/after state, confidence, provenance, `reverted_at`).
- **Interacts With:** `Cognitive Engine`, `Memory Engine`, `Behaviour Engine`, `Agent Engine`, `Desktop App` (undo UI).

### 2.11 Personality Engine (`echo_core.personality` + Swift Snapshot)
- **Purpose:** Maintains ECHO's consistent behavioural tendencies and communication voice.
- **Owns:** Trait dimensions (`curiosity`, `humor`, `playfulness`, `sociability`, `confidence`, `patience`, `calmness`, `initiative`), preset/custom profiles, translation of traits into (a) LLM system style directives and (b) Swift `InternalState` baseline priors.
- **Does NOT Own:** Fast-changing energy/focus fluctuations (`InternalState`) or feedback conflict resolution (`RapidLearning`).
- **Inputs:** User personality config, bounded style overrides from `RapidLearning`.
- **Outputs:** `PersonalityStylePrompt` (to `CognitiveEngine`), `PersonalityBehaviourPriors` (synced to Swift `BehaviourEngine`).
- **Dependencies:** `Storage System` (config JSON/SQLite).
- **Communication:** In-process Python API + synced snapshot to Swift on startup/update.
- **Maintained Data:** Trait values `[0,1]`, tone guidelines, boundary rules.
- **Interacts With:** `Cognitive Engine`, `Behaviour Engine`, `Internal State System`, `Rapid Learning`.

### 2.12 Internal State System (`EchoBehaviour.InternalState`)
- **Decision — Placement:** **Integrated as an explicit, bounded sub-module inside `EchoBehaviour` (Swift)** rather than a separate backend service or merged into `PersonalityEngine`.
- **Why:** Variables like `energy`, `engagement`, `curiosity`, `focus`, `playfulness`, and `calmness` update continuously with tick decay, cursor interaction, and rest (`sleep`). Keeping them in Swift gives zero-latency access to the Behaviour Engine while keeping them cleanly separated from slow-changing `Personality` traits.
- **Owns:** `[0.0, 1.0]` clamped state vector, homeostatic drift curves toward personality baselines, interaction/rest deltas, checkpoint persistence across restarts.
- **Does NOT Own:** Personality trait definitions, long-term memory, or claims of real emotion/consciousness.
- **Inputs:** Interaction events, current behaviour (`sleep` restores energy), `PersonalityBehaviourPriors`.
- **Outputs:** Current state snapshot (to `BehaviourEngine`, `NN` feature vector, optional `CognitiveEngine` tone hint).
- **Dependencies:** `BehaviourEngine`, local state checkpoint file.
- **Communication:** Synchronous Swift actor state.
- **Maintained Data:** 6 bounded floats + last-updated timestamp.
- **Interacts With:** `Behaviour Engine`, `Personality Engine`, `Neural Behaviour Model`, `Cognitive Engine`.

### 2.13 Perception Engine (`EchoPlatform.Perception`)
- **Purpose:** Supplies strictly permission-gated desktop context on demand.
- **Owns:** Tier 0 (`NSWorkspace` active app + idle timer), Tier 1 (`AXUIElement` window title/selected text on trigger), Tier 2 (`ScreenCaptureKit` single-shot + local `Vision` OCR), sensitive-app denylist, PII/secret redaction filter.
- **Does NOT Own:** Continuous background screen recording, raw image archival, or autonomous GUI actuation.
- **Inputs:** TCC permission state, explicit user/agent context request, privacy toggle settings.
- **Outputs:** Minimized, sanitized `PerceptionContext` (app category, truncated window title, OCR text, or single user-approved frame).
- **Dependencies:** `Security & Permission System`, `AppKit`, `ApplicationServices`, `ScreenCaptureKit`, `Vision`.
- **Communication:** Swift module emitting sanitized DTOs over `EchoBridge` only when authorized.
- **Maintained Data:** Ephemeral in-RAM context only (no unprompted disk retention); denylist config.
- **Interacts With:** `Security System`, `Behaviour Engine` (Tier 0 only), `Cognitive Engine`, `Agent Engine`, `Presence` (visible "perceiving" indicator).

### 2.14 Voice Engine (`EchoPlatform.Voice` + `echo_core.voice`)
- **Purpose:** Enables bidirectional spoken interaction synchronized with character animations.
- **Owns:** `AVAudioEngine` capture/playback, VAD, barge-in detection, `STTProvider` / `TTSProvider` abstractions, audio envelope extraction for visual lip/glow sync.
- **Does NOT Own:** Cognitive response generation, behaviour arbitration, or permanent audio recording storage.
- **Inputs:** Mic audio stream, hotkey/click-to-talk trigger, streamed LLM text chunks, interruption signals.
- **Outputs:** Transcribed text (to `CognitiveEngine`), synthesized speech audio, `listen`/`talk` amplitude events (to `AnimationSystem`), `voiceActive` priority signal (to `BehaviourEngine`).
- **Dependencies:** `AVFoundation`, `Speech` (if local Apple STT), optional local/cloud TTS/STT backends, `Security` (Mic/Speech TCC).
- **Communication:** Real-time audio callbacks on audio queue → Swift main actor animation envelopes + `EchoBridge` text/audio streams.
- **Maintained Data:** Ephemeral audio ring buffers (discarded immediately after transcription/playback).
- **Interacts With:** `Desktop App`, `Behaviour Engine`, `Animation System`, `Cognitive Engine`, `Security System`.

### 2.15 Agent & Task Engine (`echo_core.agents`)
- **Purpose:** Orchestrates multi-step user-requested tasks safely from plan to verified completion.
- **Owns:** `TaskManager`, `TaskStateMachine`, `Planner` coordination with `CognitiveEngine`, `ToolSelector`, execution sequencing, `Verifier`, progress `Reporter`.
- **Does NOT Own:** Low-level tool implementations, OS permission prompts, or character animation rendering.
- **Inputs:** User task goal, available tool manifest, `Memory`/`RAG`/`Perception` context, user approval responses.
- **Outputs:** Stepwise tool invocations (to `ToolSystem`), approval requests (to `DesktopApp`), task status events (`running`, `awaiting_approval`, `completed`, `failed` to `BehaviourEngine`), final task summary.
- **Dependencies:** `Cognitive Engine`, `Tool System`, `Security System`, `Memory Engine` (procedural recall/recording).
- **Communication:** Python async state machine emitting `WS /v1/events` progress & approval payloads over `EchoBridge`.
- **Maintained Data:** `tasks` and `task_steps` SQLite tables.
- **Interacts With:** `Cognitive Engine`, `Tool System`, `Security System`, `Behaviour Engine`, `Desktop App`.

### 2.16 Tool System (`echo_core.tools` + Swift Executors)
- **Purpose:** Provides a schema-validated, sandboxed registry of concrete capabilities.
- **Owns:** `ToolRegistry`, Pydantic input/output schemas, risk-tier metadata, path/domain allowlist validators, isolated executors (filesystem, app launch/AppleScript/AX, controlled browser), structured execution audit logs.
- **Does NOT Own:** Multi-step planning (`Agent Engine`) or user approval UI (`Desktop App` / `Security`).
- **Inputs:** Validated `ToolCallRequest` + `ApprovalToken` (for Tier 2/3 tools).
- **Outputs:** Typed `ToolResult` (success/error, stdout/data, side-effect summary) and immutable audit record.
- **Dependencies:** `Security & Permission System`, `Storage System`, `EchoPlatform` (for macOS-native actions).
- **Communication:** Python async tool runner; macOS-native tools delegate via `EchoBridge` to `EchoPlatform`.
- **Maintained Data:** `tool_audit_log` SQLite table.
- **Interacts With:** `Agent Engine`, `Security System`, `EchoPlatform`, `Storage System`.

### 2.17 Security & Permission System (Cross-Cutting Gate)
- **Purpose:** Enforces privacy, credential hygiene, TCC compliance, and human-in-the-loop safety boundaries.
- **Owns:** TCC permission inspection/onboarding (`Accessibility`, `ScreenCaptureKit`, `Microphone`, `Speech`), macOS Keychain secret storage, risk-tier approval policy engine, path/app denylists, UDS file permission (`0600`) enforcement.
- **Does NOT Own:** Tool execution or UI layout.
- **Inputs:** Tool risk metadata, perception requests, API key saves, user approval/denial clicks.
- **Outputs:** `Allow` / `Deny` / `RequireConfirmation(prompt)` verdicts, short-lived `ApprovalToken`s, redacted logs.
- **Dependencies:** macOS `Security.framework` (Keychain), TCC APIs, local policy config.
- **Communication:** Synchronous policy checks before every perception read or tool call.
- **Maintained Data:** Keychain items, user permission preferences, security audit trail.
- **Interacts With:** `Perception`, `Voice`, `Tool System`, `Agent Engine`, `Cognitive Engine` (keys), `Desktop App` (approval prompts).

### 2.18 Storage System (Local Persistence Layer)
- **Purpose:** Provides reliable, inspectable, backed-up local persistence across all components.
- **Owns:** SQLite (`WAL` mode, schema migrations) under `~/Library/Application Support/ECHO/`, vector index files, `models/` artifact layout, structured rotating logs, export/reset utilities.
- **Does NOT Own:** Business rules for memory importance, RAG chunking logic, or ML training logic.
- **Inputs:** Typed repository writes/queries from Memory, RAG, Learning, Agents, Telemetry, Settings.
- **Outputs:** Query results, migration status, disk usage metrics, clean backup/delete operations.
- **Dependencies:** `sqlite3` (3.51.0 verified on host), filesystem, Keychain.
- **Communication:** Repository interfaces within Swift (`UserDefaults`/JSON) and Python (`aiosqlite` / `sqlite3`).
- **Maintained Data:** `echo.db` (Memory, Tasks, Learning, Audit, Telemetry), `rag.db` + vector index, `models/`, `logs/`.
- **Interacts With:** `Desktop App`, `Memory`, `RAG`, `Rapid Learning`, `Neural Behaviour Model`, `Agent/Tool`, `Internal State`.
