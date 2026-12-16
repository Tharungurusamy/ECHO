# ECHO — Complete System Architecture

> **Status:** Verified v1.0 Implemented Architecture (`PHASE-A`–`PHASE-P` Completed, `ADR-001`–`ADR-072`)  
> **Verified Environment:** macOS 26.6 (Apple Silicon M5, 24 GiB RAM), Swift 6.3.3, SwiftPM, Command Line Tools (no full Xcode), isolated Python `3.12.16` backend (`uv`) + SQLite `3.51.0`/`3.54.1` (`WAL` + `FTS5`, schemas `v1`–`v9`)

---

## 1. Architecture Design Objective

ECHO is a persistent macOS desktop entity uniting visual embodiment, autonomous behaviour, custom neural decision scoring, provider-agnostic LLM cognition, typed persistent memory, hybrid RAG, rapid reversible learning, voice, opt-in perception, and permission-gated desktop tools.

This architecture optimizes for four engineering constraints:

1. **Solo-Developer Maintainability:** Two local OS processes at maturity (`Echo.app` in Swift + `echo_core` in Python), zero distributed infrastructure (no Docker, Kafka, Redis, or external DB servers), and local file-backed persistence (`SQLite`, JSON/TOML, Keychain).
2. **Incremental Phase Execution:** Macro Phase 1 (Desktop Body & Visual Foundation, decomposed in [ROADMAP.md](ROADMAP.md) as `PHASE-A`, `PHASE-B`, and `PHASE-C`) and Macro Phase 2 (`PHASE-D` Behaviour Engine) run entirely inside a single native macOS binary (`Echo.app`) with zero Python dependency. The Python intelligence sidecar (`echo_core`) attaches cleanly in `PHASE-F`/`PHASE-E`+ over a versioned local IPC contract.
3. **Strict Decoupling:** Rendering never blocks on AI inference; the Behaviour Engine never invokes an LLM for idle motion; the Neural Network never executes system actions directly; Rapid Learning never mutates neural network weights mid-session.
4. **Local Privacy & Safety by Default:** Sensitive permissions (Accessibility, ScreenCaptureKit, Microphone, Tool Execution) are isolated in explicit macOS/security gates and off by default.

---

## 2. High-Level Dual-Runtime Topology

```mermaid
flowchart TB
    subgraph MacApp["Echo.app (Swift 6 / AppKit Native Process)"]
        AppShell["Desktop Application & Lifecycle (EchoApp)"]
        Presence["Presence: Window, Renderer, Animation, Movement (EchoPresence)"]
        Behaviour["Behaviour Engine & Internal State (EchoBehaviour)"]
        Platform["Platform Adapters: Display, Cursor, Audio, AX, SCKit (EchoPlatform)"]
        BridgeClient["IPC Client & Sidecar Supervisor (EchoBridge)"]
        LocalUI["Secondary SwiftUI Surfaces (Settings, Chat Popover, Approvals)"]
    end

    subgraph Sidecar["echo_core (Managed Python 3.11+ Sidecar, Phase 3+)"]
        Server["FastAPI / Uvicorn ASGI Server (UDS)"]
        NN["Neural Behaviour Model (PyTorch)"]
        Cognitive["Cognitive Engine & LLM Router"]
        Memory["5-Tier Memory Engine"]
        RAG["Hybrid RAG Engine"]
        Learning["Rapid Learning Engine"]
        Personality["Personality Engine"]
        Agent["Agent & Tool Runtime + Security Gate"]
    end

    subgraph Storage["Local Persistence (Application Support / Keychain)"]
        SQLite[("SQLite 3.51 + FTS5 + Vector Index")]
        ModelStore["Versioned NN Checkpoints (.pt / manifest)"]
        Keychain["macOS Keychain (API Keys / Tokens)"]
        Files["User Config, Logs, Audit Trail"]
    end

    Platform --> Behaviour
    Behaviour --> Presence
    AppShell --> Presence
    AppShell --> LocalUI
    LocalUI <--> BridgeClient
    Behaviour <--> BridgeClient
    Platform <--> BridgeClient
    BridgeClient <-->|"Unix Domain Socket (HTTP/SSE + WS)"| Server

    Server --> NN
    Server --> Cognitive
    Server --> Learning
    Server --> Personality
    Server --> Agent
    Cognitive <--> Memory
    Cognitive <--> RAG
    Cognitive <--> Personality
    Learning --> Memory
    Learning --> Behaviour
    Agent --> Cognitive
    Agent --> Platform

    Memory --> SQLite
    RAG --> SQLite
    Learning --> SQLite
    Agent --> SQLite
    NN --> ModelStore
    Cognitive --> Keychain
    AppShell --> Files
```

### Why Dual-Runtime (Swift Shell + Python Sidecar)?
- **Swift 6 + AppKit** is non-negotiable for macOS desktop craft: transparent borderless `NSPanel`, per-pixel/bounding-box click-through, multi-display `NSScreen.visibleFrame` clamping, `NSView.displayLink` frame pacing, `AVAudioEngine`, `AXUIElement`, `ScreenCaptureKit`, and Keychain access.
- **Python 3.11+** is the pragmatic choice for PyTorch training/inference, local embeddings, document parsing, and multi-provider LLM/agent orchestration.
- **Process Isolation:** Embedding CPython inside Swift (`PythonKit`) ties the 60/120 Hz desktop UI to Python's GIL, packaging conflicts, and native crashes. Running `echo_core` as a supervised local sidecar lets `Echo.app` stay responsive and gracefully fall back to local Swift behaviour if `echo_core` restarts or is disabled.
- **CLT Environment Alignment:** Step 1 verified that only Apple Command Line Tools (`Swift 6.3.3`, `Testing.framework`, `codesign`, `sqlite3 3.51.0`) are installed—no full Xcode (`xcodebuild` / `XCTest` absent) and CLT Python is `3.9.6`. Therefore, `Echo.app` builds via **SwiftPM + a bundle/codesign shell script** and tests via **Swift Testing**, while `echo_core` will use an isolated Python 3.11+ environment (e.g., `uv`) starting in Phase 3.

---

## 3. Swift ↔ Python Communication Architecture

### Evaluated Alternatives
| Option | Latency | Streaming & Push | Security / Auth | Debugging | Verdict |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **HTTP/SSE + WebSocket over Unix Domain Socket (UDS)** | Sub-ms local IPC | Native SSE for LLM tokens; WS `/v1/events` for async push | OS filesystem permissions (`0600` socket inside user dir); no open TCP ports | `curl --unix-socket` + standard JSON logs | **Selected** |
| Localhost TCP HTTP (`127.0.0.1:PORT`) | Low | SSE + WS | Requires per-boot bearer token; exposed to other local user processes / port conflicts | Easy (`curl`) | Rejected as primary (higher exposure & port collisions) |
| Raw NDJSON over `stdin`/`stdout` pipes | Sub-ms | Manual framing/multiplexing | Process-private | Harder to inspect ad hoc; couples stdout logging | Rejected (fragile multiplexing & log pollution) |
| gRPC over UDS | Sub-ms | Bidirectional streams | OS file permissions | Protobuf build tooling adds solo-dev friction | Deferred (unnecessary overhead vs Pydantic/Codable JSON) |

### Conceptual Communication Design
- **Transport:** FastAPI + Uvicorn bound to `~/Library/Application Support/ECHO/run/echo.sock` (`chmod 0700` parent directory, `0600` socket).
- **Channels:**
  1. **Typed Request/Response (`POST /v1/...`):** Deterministic operations—`POST /v1/behaviour/score`, `POST /v1/memory/query`, `POST /v1/rag/search`, `POST /v1/learning/feedback`, `POST /v1/agent/approve`.
  2. **Server-Sent Events (`POST /v1/cognitive/chat`):** Streams incremental text tokens, tool-call proposals, and source citations back to Swift UI and Voice TTS.
  3. **Persistent Event Stream (`WS /v1/events`):** Low-latency server-to-app notifications—Rapid Learning policy updates pushed to Swift `BehaviourEngine`, Agent task progress events, and perception-on-demand requests.
- **Lifecycle Supervision (`EchoBridge`):**
  - `Echo.app` spawns `echo_core` via `Foundation.Process`, passing `--uds <path>`, `--ppid <swift_pid>`, and `--data-dir <app_support>`.
  - `echo_core` runs a parent-watchdog loop (`kill(ppid, 0)`): if `Echo.app` crashes or is force-quit, the sidecar shuts down cleanly so no orphan Python process leaks RAM.
  - On graceful quit, `Echo.app` calls `POST /v1/system/shutdown` (or sends `SIGTERM` with a 3s grace period before `SIGKILL`).
  - **Degraded Mode:** If `echo_core` is stopped or crashes (auto-restarted with exponential backoff up to a retry cap), `BehaviourEngine` immediately sets NN weight to `0.0` and relies on local Swift heuristics + internal state until `/v1/health` recovers.

---

## 4. Behaviour Decision Architecture

ECHO strictly separates **who proposes**, **who decides**, and **who animates**:

```text
Inputs (Cursor/Idle, Internal State, Personality, Active Task, Rapid Learning Deltas, [Optional NN Scores])
   │
   ▼
[1. Hard Priority & Safety Gate] ──(Voice active / Dragging / Quiet Mode / Typing suppression)──▶ Immediate Override
   │ (if autonomous slot available)
   ▼
[2. Feasibility & Cooldown Mask] ──(Removes behaviours violating min-dwell, cooldowns, display bounds, settings)
   │
   ▼
[3. Hybrid Utility Scorer]
   Score(b) = w_base * BaseRuleUtility(b, state, personality)
            + w_nn   * ValidatedNNScore(b, context)        [0 if offline or low confidence]
            + clamp(RapidLearningDelta(b, context), -0.5, +0.5)
   │
   ▼
[4. Hysteresis & Transition Validator] ──(Requires delta > switchThreshold over current behaviour)
   │
   ▼
BehaviourDirective (action, targetPoint, intensity, interruptionPolicy, decisionTraceId)
   ├──▶ MovementSystem (locomotion, clamping, springs)
   ├──▶ AnimationSystem (rig blend, gaze, expression)
   └──▶ Telemetry Buffer (logs context + scores + outcome for offline NN/learning evaluation)
```

### Key Invariants
- **Non-Bypassability:** The Neural Behaviour Model never triggers movement, window placement, or desktop tools directly. Even a `1.0` NN score is discarded if masked in Stage 1 or 2.
- **Interruption & Resume Stack:** When a high-priority interaction (`listen`, `dragged`, `task_notify`) interrupts an autonomous behaviour (`wander`, `sleep`), the Behaviour Engine records a lightweight interruption frame so it can either resume cleanly or decay naturally afterward without erratic snapping.
- **Zero-LLM Autonomous Loop:** Stage 1–4 runs natively in Swift in <1 ms on a controlled tick (e.g., 2–10 Hz decision evaluation, decoupled from 60 Hz rendering).

---

## 5. Custom Neural Network Behaviour Model

- **Role:** Purely advisory contextual behaviour scorer (`context -> probability distribution / scores over K discrete behaviours`).
- **Initial Architecture:** **Compact Tabular MLP** in PyTorch (`Input (~28–36 dims) -> Linear(64) -> LayerNorm -> SiLU -> Dropout(0.1) -> Linear(64) -> LayerNorm -> SiLU -> Linear(K)`). Under 15,000 parameters—fast, low-variance, and appropriate for low-dimensional structured state.
- **Feature Vector (`feature_schema.json`, strictly versioned):**
  - *Temporal/User Activity:* normalized idle duration, keyboard/mouse activity recency bucket, cyclic time-of-day ($\sin/\cos$).
  - *Spatial:* cursor proximity bucket, distance from screen edge, current display type.
  - *Internal State & Personality:* 6 continuous `[0,1]` state variables + key personality priors.
  - *Behaviour History:* one-hot previous behaviour, normalized dwell time, recent interruption count.
  - *Task/Context:* current interaction mode (idle/chat/voice/task), authorized app category one-hot (coding, browser, media, unknown).
- **Training & Dataset Bootstrapping:**
  1. **Phase 3 Bootstrap Dataset:** Programmatic scenario generator + curated golden scenarios labeled with desired behavioural norms (e.g., *"active typing + close cursor -> remain calm/idle, never chase"*).
  2. **Real Telemetry Augmentation:** Logged `(feature_vector, chosen_behaviour, user_reaction_signal)` tuples exported from SQLite (opt-in/local only), filtered for quality.
  3. **Training & Validation:** Stratified train/val/edge-case split using Cross-Entropy (or temperature-scaled soft labels), checking both top-1 accuracy and **safety-constraint violation rate** (how often the raw NN ranks a forbidden behaviour #1 before masking).
- **Inference & Versioning:**
  - Initially served in Python `echo_core` (`torch.inference_mode()` on CPU—faster than MPS kernel launch overhead for a tiny batch=1 MLP).
  - Model bundle directory (`models/behaviour/vX.Y.Z/`) stores weights, normalization statistics, `feature_schema.json` (with SHA-256 schema hash), and `metrics.json`. Swift and Python verify matching schema hashes at startup.
  - *Future Option:* Export validated `.pt` to **CoreML** (`.mlpackage`) once features stabilize so Stage 3 scoring runs in-process inside Swift.

---

## 6. Cognitive Engine & LLM Architecture

- **Provider Abstraction (`LLMProvider`):** Unified async interface supporting `stream_chat`, `generate_structured` (JSON schema validated via Pydantic), `tool_turn`, and `count_tokens` / `health`. Adapters swap between cloud APIs (Gemini, Anthropic, OpenAI) and local Apple Silicon runners (`MLX` / `llama.cpp` server) via configuration.
- **Model Tier Routing:**
  - *Fast Tier:* Intent classification, feedback detection, memory extraction/summarization, query rewriting.
  - *Reasoning Tier:* Multi-turn conversation, nuanced explanation, task planning/decomposition, tool selection.
- **Tasks That NEVER Require an LLM:**
  - Idle animations, eye blinking, cursor gaze tracking, desktop wandering, window clamping, hit-testing.
  - Behaviour utility scoring (handled by Swift rules + PyTorch MLP).
  - Basic keyword/vector lookup, memory CRUD/deletion, audio VAD, OCR (`Vision`), and deterministic permission enforcement.
- **Resilience:** Request timeouts, exponential backoff on `429`/`5xx`, stream cancellation when user interrupts (`barge-in` or Esc), API keys stored exclusively in **macOS Keychain** (passed securely or fetched by authorized backend accessor).

---

## 7. Memory & RAG Architecture

### Why Memory and RAG Are Separate Systems (Sharing Storage Primitives)
Memory stores **relational, temporal, user-specific state** (facts about the user, corrections, preferences, procedures) with strict mutability, contradiction resolution, and expiration. RAG stores **external/reference knowledge** (documents, notes, PDFs, codebases) optimized for chunking, immutable source attribution, and re-indexing. Conflating them risks a random PDF overriding a user preference or polluting episodic recall.

### 5-Type Memory Model (SQLite-Backed)
| Memory Type | Purpose | Structure & Lifecycle |
| :--- | :--- | :--- |
| **Short-Term** | Active conversation & task working context | In-RAM ring buffer + `session_turns` table; sliding window + summary compaction on session close. |
| **Episodic** | Meaningful interactions & events | Timestamped summary + participants + emotional/task outcome + embedding; importance-weighted retention & decay. |
| **Semantic** | Durable facts & entities | Subject-predicate-object / concise statements + `confidence`, `source`, `superseded_by` chain for corrections. |
| **Preference** | Explicit & learned user preferences | Structured key/scope/value + provenance + priority flag; highest weight in Cognitive & Behaviour assembly; user-editable. |
| **Procedural** | Verified task workflows & recipes | Trigger pattern + ordered validated steps + success/failure counters + `last_verified_at`. |

### 14-Stage Hybrid RAG Pipeline
1. **Source Ingestion** (watched folders / user-added files / saved notes) →
2. **Parsing** (Markdown, plain text, PDF, structured text) →
3. **Normalization** (UTF-8 cleanup, whitespace, section headers) →
4. **Chunking** (structure-aware recursive chunking with overlap + parent section metadata) →
5. **Metadata Tagging** (`source_id`, `path`, `mtime`, `sha256`, `section`, `page`, `collection`) →
6. **Embeddings** (local Apple Silicon embedding model, e.g. `bge-small` / `nomic` quantized or ONNX/PyTorch MPS) →
7. **Indexing** (SQLite `chunks` + `chunks_fts` FTS5 table + local vector index) →
8. **Query Expansion / Routing** (decide whether RAG is needed) →
9. **Hybrid Search** (BM25 via FTS5 + Cosine Vector Similarity merged with Reciprocal Rank Fusion) →
10. **Relevance Scoring** (threshold filtering + optional lightweight cross-encoder reranker) →
11. **Context Assembly** (token-budgeted packing alongside Memory Engine items) →
12. **LLM Grounding** (system instruction separating verified sources from speculation) →
13. **Source Attribution** (clickable file/section citations returned to UI) →
14. **Evaluation** (offline retrieval test set: Recall@K, MRR, citation accuracy).

---

## 8. Rapid Learning, Personality & Internal State

### Rapid Learning Engine (Fast, Reversible, Non-NN)
Rapid Learning operates on **explicit preferences, structured rules, and bounded behaviour policy deltas**—never by gradient-updating the PyTorch model online.

Pipeline: **Capture Feedback** (explicit correction, preference statement, immediate user dismissal/interruption, task outcome) → **Interpret & Classify** → **Confidence Gate** → **Create/Update Target** (`PreferenceMemory` or `BehaviourPolicyDelta`) → **Validate Safety Bounds** → **Push Live Delta via WS** → **Record Audit Entry (`learning_events`)** → **Support One-Click / Command Rollback**.

- *Implemented First (Phase 5):* Explicit corrections, style preferences, per-app proactivity rules, immediate interruption penalties, full undo log.
- *Postponed:* Contextual bandits and offline policy optimization over accumulated feedback logs.

### Personality vs. Internal State (Separate Modules)
- **`PersonalityEngine` (Slow / Configured):** Holds stable traits (`curiosity`, `humor`, `playfulness`, `sociability`, `confidence`, `patience`, `calmness`, `initiative` in `[0,1]`) configured by the user. Shapes LLM communication tone and sets homeostatic baselines for internal state.
- **`InternalState` (Fast / Dynamic, inside `EchoBehaviour`):** Holds bounded `[0.0, 1.0]` behavioural variables (`energy`, `engagement`, `curiosity`, `focus`, `playfulness`, `calmness`). Decays smoothly toward personality-informed baselines, reacts to interactions/rest (`sleep` restores `energy`), and persists checkpoints across restarts. **Explicit design rule:** Internal state is strictly a mechanical behaviour-modulation signal, never presented as sentience or genuine emotion.

---

## 9. Perception, Voice & Agent Systems

### Perception Engine (Tiered & Privacy-First)
- **Tier 0 (Passive Metadata, No Extra TCC):** `NSWorkspace.frontmostApplication` + `CGEventSource` idle seconds.
- **Tier 1 (Accessibility, Explicit Opt-In):** `AXUIElement` reads active window title or selected text *only* when user invokes ECHO or enables context-assist.
- **Tier 2 (On-Demand Screen Snapshot, Explicit Opt-In):** Single-frame `ScreenCaptureKit` capture → local `Vision` (`VNRecognizeTextRequest`) OCR first → optional multimodal LLM send only for the active prompt. **Never** continuous background recording; enforces an explicit denylist (Keychain Access, password managers, banking/private windows). Captured frames live only in volatile memory unless explicitly saved by user.

### Voice Engine
- **Swift Audio Layer (`EchoPlatform/Voice`):** `AVAudioEngine` handles mic stream, voice activity detection (VAD), barge-in interruption (speaking while ECHO talks immediately cancels TTS playback + LLM stream), playback, and real-time audio amplitude envelopes forwarded to `AnimationSystem` (`listen` / `talk` modulation).
- **STT / TTS Adapters:** Abstracted behind `STTProvider` / `TTSProvider` so local (`Speech` framework / `whisper.cpp` / `AVSpeechSynthesizer` / local neural TTS) and cloud streaming options can be swapped cleanly. Activation starts with hotkey / click-to-talk before considering optional local wake-word (`SoundAnalysis`).

### Agent & Tool System
- **Components:** `TaskManager` → `Planner` (Cognitive Engine) → `TaskStateMachine` (`pending`, `awaiting_approval`, `running`, `verifying`, `completed`, `failed`, `cancelled`) → `ToolRegistry` & `ToolSelector` → `PermissionSystem` → `ExecutionEngine` → `Verifier` → `Reporter`.
- **Risk Tiers & Mandatory Approval:**
  - *Tier 0 (Read-Only):* File search/read inside allowed paths, system status — auto-allowed if configured.
  - *Tier 1 (Reversible Local Write):* Creating notes, moving files to Trash/staging — configurable auto or confirm.
  - *Tier 2 (External / Destructive):* Permanent delete, shell commands outside sandbox, network writes, sending messages — **always requires explicit Swift UI confirmation**.
  - *Tier 3 (GUI Automation):* Accessibility clicking/typing — strictly opt-in, scoped, and step-confirmed.

---

## 10. Architectural Rules

1. **Separation of Concerns:** UI/Presence renders; Behaviour decides; NN scores; Cognitive reasons; Memory/RAG store & retrieve; Learning adapts deltas; Agents execute with permission.
2. **Contract-First Communication:** All cross-module and Swift↔Python calls use versioned schemas (`Codable` ↔ `Pydantic`).
3. **Incremental Delivery:** Early phases must remain shippable and testable without future-phase stubs pretending to work.
4. **Testability:** Pure domain logic (`EchoBehaviour`, `Memory`, `Learning`, `ToolPolicy`) is tested deterministically without UI or live LLM calls (`Swift Testing` + `pytest`).
5. **Reversibility:** Both architectural choices (via protocol boundaries) and rapid learning updates (via audit logs) are reversible.
6. **Privacy & Security by Default:** Zero silent surveillance, secrets in Keychain only, UDS `0600` permissions, explicit approval for destructive tools.
7. **Desktop Performance:** Idle CPU/GPU near zero (frame-rate throttling when static); UI thread never blocks on IPC or disk I/O.
