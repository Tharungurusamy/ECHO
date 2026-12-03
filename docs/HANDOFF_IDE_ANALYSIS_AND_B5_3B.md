# ECHO — Exhaustive IDE Analysis, Chronological PDF & ChatGPT History, Master Plan & `B5.3B` Session Handoff

> **Status:** `Stage B5.3B` Completed & Verified (`112/112` tests across `16` suites, `0` warnings, `CODESIGN_OK`) · `Stage B5.4` Not Started (Awaiting User Approval)
> **Generated:** 2026-12-03
> **Workspace:** `/Users/tharun/projects/ai agent`
> **Host Environment:** macOS `26.6` (`25G72`), Apple M5 (`arm64`, 24 GiB RAM), Apple Command Line Tools `26.6` (`Swift 6.3.3`, `SwiftPM 6.3.3`, `MacOSX26.5.sdk`, `Testing.framework`, `/usr/bin/codesign`, `/usr/bin/sqlite3 3.51.0`, CLT Python `3.9.6`; no `xcodebuild` / `XCTest`)
> **Git `HEAD`:** `b252ee6 (HEAD -> main, origin/main) Implement ECHO Phase 1 foundation (Milestones A1-A12)`

---

## Table of Contents

- [1. Executive Summary & Current Checkpoint (`B5.3B` Verified + `.agents/rules/echo-workflow.md`)](#1-executive-summary--current-checkpoint-b53b-verified--agentsrulesecho-workflowmd)
  - [1.1 Purpose & Scope of This Handoff](#11-purpose--scope-of-this-handoff)
  - [1.2 Current Session Checkpoint (`Stage B5.3B` Completion)](#12-current-session-checkpoint-stage-b53b-completion)
  - [1.3 Directly Observed Verification Results (`./scripts/verify.sh`)](#13-directly-observed-verification-results-scriptsverifysh)
  - [1.4 Persistent Workspace Rules (`.agents/rules/echo-workflow.md`)](#14-persistent-workspace-rules-agentsrulesecho-workflowmd)
- [2. Authoritative Master Plan (`PHASE-A`–`PHASE-P`, `A1`–`P4`), Architecture, `ADR-001`–`ADR-022` & Invariants](#2-authoritative-master-plan-phase-aphase-p-a1p4-architecture-adr-001adr-022--invariants)
  - [2.1 Dual-Runtime Topology & Tech Stack (`ADR-001`, `ADR-002`, `ADR-003`, `ADR-009`)](#21-dual-runtime-topology--tech-stack-adr-001-adr-002-adr-003-adr-009)
  - [2.2 Target 18-Component Ownership Summary (`docs/SYSTEM_BOUNDARIES.md`)](#22-target-18-component-ownership-summary-docssystem_boundariesmd)
  - [2.3 Eight End-to-End Operational Scenarios (`docs/DATA_FLOW.md`)](#23-eight-end-to-end-operational-scenarios-docsdata_flowmd)
  - [2.4 Runtime Data Layout (Outside Repository)](#24-runtime-data-layout-outside-repository)
  - [2.5 All Architectural Decision Records (`ADR-001` through `ADR-022`)](#25-all-architectural-decision-records-adr-001-through-adr-022)
  - [2.6 Privacy, Offline, Architecture & Animation/Behavior Invariants](#26-privacy-offline-architecture--animationbehavior-invariants)
  - [2.7 Full Master Roadmap (`PHASE-A` through `PHASE-P`, 64 Milestones + `B5.1–B5.4`)](#27-full-master-roadmap-phase-a-through-phase-p-64-milestones--b51b54)
- [3. Complete `A1`–`B5.3B` Implementation & Verification Record (plus This Session's `B5.3B` Changes & `git status`)](#3-complete-a1b53b-implementation--verification-record-plus-this-sessions-b53b-changes--git-status)
  - [3.1 Pre-Code Design & Milestones `A1`–`A14` (`90/90` Tests)](#31-pre-code-design--milestones-a1a14-9090-tests)
  - [3.2 Phase `B5` Expressive Character States (`B5.1`–`B5.3B`, `90 -> 112` Tests)](#32-phase-b5-expressive-character-states-b51b53b-90---112-tests)
  - [3.3 This Session's `B5.3B` Code & Test Changes (Detailed)](#33-this-sessions-b53b-code--test-changes-detailed)
  - [3.4 Exact Test Suite Breakdown (`16` Suites / `112` Tests Verified)](#34-exact-test-suite-breakdown-16-suites--112-tests-verified)
  - [3.5 Exact `git status -s` Layer Breakdown & Documentation Lag](#35-exact-git-status--s-layer-breakdown--documentation-lag)
- [4. All 10 ChatGPT Share Links (8 Unique Conversations) & `e1007ea9` Antigravity Transcript Analysis](#4-all-10-chatgpt-share-links-8-unique-conversations--e1007ea9-antigravity-transcript-analysis)
  - [4.1 Master Chronological Inventory & Duplicate Map (10 Share URLs / 8 Unique Chats)](#41-master-chronological-inventory--duplicate-map-10-share-urls--8-unique-chats)
  - [4.2 Root Cause of the Roadmap Naming Split (`PHASE-A`–`PHASE-P` vs `Phase A–D`)](#42-root-cause-of-the-roadmap-naming-split-phase-aphase-p-vs-phase-ad)
  - [4.3 Conversation-by-Conversation Deep Breakdown (`ChatGPT #1`–`#8`)](#43-conversation-by-conversation-deep-breakdown-chatgpt-18)
  - [4.4 Prior Antigravity Chat (`e1007ea9-48c6-4d12-98d7-f5ff4af0d2ca`) Deep Breakdown](#44-prior-antigravity-chat-e1007ea9-48c6-4d12-98d7-f5ff4af0d2ca-deep-breakdown)
  - [4.5 Missing PDF Artifacts — Complete Recovery Index](#45-missing-pdf-artifacts--complete-recovery-index)
- [5. Properly Ordered Reconstruction of the 116-Page PDF (Scrambled Blocks → Chronological Eras 1–6, Gaps, Truncations & Conflicts)](#5-properly-ordered-reconstruction-of-the-116-page-pdf-scrambled-blocks--chronological-eras-16-gaps-truncations--conflicts)
  - [5.1 Scrambled Physical Layout vs. True Chronological Order](#51-scrambled-physical-layout-vs-true-chronological-order)
  - [5.2 Detailed Chronological Walkthrough (Eras 1–6: Every Document, Spec, Metric & Guardrail)](#52-detailed-chronological-walkthrough-eras-16-every-document-spec-metric--guardrail)
  - [5.3 Complete Inventory of Truncations, Verbatim Duplicates & Missing Documents](#53-complete-inventory-of-truncations-verbatim-duplicates--missing-documents)
  - [5.4 Roadmap, Numbering & Direction Conflicts Inside the PDF & Mapping to `PHASE-A`–`PHASE-P`](#54-roadmap-numbering--direction-conflicts-inside-the-pdf--mapping-to-phase-aphase-p)
- [6. Next Steps Awaiting Approval (`Stage B5.4`, Git Checkpoints, `PHASE-F`)](#6-next-steps-awaiting-approval-stage-b54-git-checkpoints-phase-f)

---

## 1. Executive Summary & Current Checkpoint (`B5.3B` Verified + `.agents/rules/echo-workflow.md`)

### 1.1 Purpose & Scope of This Handoff
This document is the single self-contained source of truth for continuing **Project ECHO** in Antigravity IDE / Antigravity 2.0. It reconciles and preserves:
1. The **authoritative 16-phase / 64-milestone architecture and roadmap** (`PHASE-A` through `PHASE-P`, `ADR-001`–`ADR-022`, invariants, and 18-component boundaries) against the repository's actual source code and `git status`.
2. The complete ground-truth implementation and verification record from **`A1` through `B5.3B`** (`112/112` tests across `16` suites, `0` warnings, `CODESIGN_OK`), including the work completed in this session to finish **`Stage B5.3B`** and install **`.agents/rules/echo-workflow.md`**.
3. A complete, turn-by-turn extraction of **all 10 ChatGPT share URLs (8 unique conversations + 2 duplicate re-shares)** fetched directly via live SSR JSON payloads (`?mweb_fallback=1`), plus the **`2,029`-line prior Antigravity transcript (`e1007ea9-48c6-4d12-98d7-f5ff4af0d2ca`)**, including the Dec 2 medical/fitness app fork discussion, the checkpoint rewind at line `1681`, the mid-step `B5.3B` stop at line `2029`, and the **recovery of all 10 artifacts missing or truncated in the PDF**.
4. A **chronologically reordered, page-by-page reconstruction** of the scrambled **116-page `Untitled document.pdf`** (`1,059,330` bytes, `167,421` extracted characters, MD5 `e2535dff17fc59353b1b21a3e747eeaf`), mapping its 4 scrambled physical blocks into **6 true chronological eras**, cataloging every truncation (`…`), verbatim duplicate, missing artifact, and roadmap naming conflict.
5. Exact next steps awaiting explicit user approval (**Git checkpoints**, **`Stage B5.4`**, and **`PHASE-F`**).

### 1.2 Current Session Checkpoint (`Stage B5.3B` Completion)
When the prior Antigravity session (`e1007ea9`) halted mid-step on `2026-12-03` at `09:38:15 IST` (`L2029`), it had applied partial `Stage B5.3B` edits to `BehaviorTypes.swift` and `EchoBehaviorController.swift`, leaving `swift build` failing (`error: switch must be exhaustive` in `CharacterAnimationCoordinator.swift`).

In this session:
- **Completed `Stage B5.3B` (Policy-Gated Expressive Sessions in Behavior)** cleanly while preserving `e1007ea9`'s valid controller/type additions:
  - Wired `.listeningStarted`, `.thinkingStarted`, `.talkingStarted(intensity:)`, `.talkingIntensityUpdated(intensity:)`, and `.expressiveSessionEnded(immediate:)` in `Sources/EchoPresence/Animation/CharacterAnimationCoordinator.swift` (`L1105–L1122`).
  - Wired `.listeningStarted`, `.thinkingStarted`, `.talkingStarted`, `.talkingIntensityUpdated` (intentional pacing no-op `break`), and `.expressiveSessionEnded` in `Sources/EchoApp/AppDelegate.swift` (`L200–L210`).
  - Added `3` comprehensive `B5.3B` unit and integration tests (`2` in `Tests/EchoPresenceTests/EchoBehaviorTests.swift` `L605–L791`, `1` in `Tests/EchoAppTests/EchoAppTests.swift` `L844–L889`), bringing the verified test count from `109/109` (`B5.3A`) to **`112/112`**.
- **Created `.agents/rules/echo-workflow.md`** (`trigger: always_on`) to enforce stage-gating, doc-to-code reconciliation, structured completion reports, and `./scripts/verify.sh` verification.
- **Strictly preserved stage boundaries:** Did **not** start `Stage B5.4` (no preview UI controls, no live GUI walkthrough, and no `docs/CURRENT_PHASE.md` / `ROADMAP.md` / `MILESTONES.md` edits).

### 1.3 Directly Observed Verification Results (`./scripts/verify.sh`)
- **Command:** `./scripts/verify.sh` → exited `0` (`=== All ECHO verification checks passed ===`)
- **Build:** `swift build` complete (`2.04s`), **`0` compiler warnings**
- **Tests:** **`112/112` tests across `16` suites passed in `1.528s`** (`0` failures, `0` skipped; up from `109` in `B5.3A`)
- **Bundle & Code Signing:** Built `dist/Echo.app` (`2.04s`); `codesign --verify --deep --strict dist/Echo.app` returned **`CODESIGN_OK`**

### 1.4 Persistent Workspace Rules (`.agents/rules/echo-workflow.md`)
Created at `/Users/tharun/projects/ai agent/.agents/rules/echo-workflow.md` with `trigger: always_on` so both Antigravity IDE and Antigravity 2.0 automatically follow three mandatory rules:
1. **One Milestone / Stage at a Time:**
   - Never start the next milestone or stage without explicit user approval.
   - Check `docs/CURRENT_PHASE.md`, `docs/ROADMAP.md`, and `git status` against actual source code before proposing or implementing changes (noting that `PHASE-B` `B5.1`–`B5.3B` are implemented in `Sources/` ahead of `docs/` sync).
2. **Mandatory Completion Report After Finishing Every Step or Stage:**
   - Always deliver a complete, structured report covering:
     1. Implementation summary & status
     2. Exact files created and modified
     3. Architecture / boundary compliance (preserve `EchoBehaviorController` → `BehaviorEvent` → `AppDelegate` → `CharacterAnimationCoordinator` separation, privacy/offline boundaries, and `A1`–`A14` invariants)
     4. Tests added and exact verification results (`./scripts/verify.sh`, test counts, compiler warnings, and `codesign --verify --deep --strict dist/Echo.app`)
     5. Remaining limitations / out-of-scope confirmation and exact next step awaiting approval
3. **Build & Test Verification:**
   - Run `./scripts/verify.sh` (not just `swift test`, because CLT-only macOS requires `-F` and `-rpath` flags for `Testing.framework`) after edits and report only directly observed results.
   - Quote paths in shell commands because the workspace directory (`ai agent`) contains a space.

---

## 2. Authoritative Master Plan (`PHASE-A`–`PHASE-P`, `A1`–`P4`), Architecture, `ADR-001`–`ADR-022` & Invariants

### 2.1 Dual-Runtime Topology & Tech Stack (`ADR-001`, `ADR-002`, `ADR-003`, `ADR-009`)
ECHO is architected as **two local OS processes** at maturity—zero Docker, Kafka, Redis, or external DB servers—keeping early phases pure Swift 6:

1. **`Echo.app` (Swift 6 / AppKit Native Process — Active Now):**
   - **`EchoApp`:** Entrypoint (`main.swift`), `AppDelegate`, `AppConfiguration`, `AppLifecycleTracker`, `ApplicationMenuBuilder`, `StatusBarController`, `SettingsWindowController` / `SettingsView` / `SettingsViewModel` (SwiftUI via `NSHostingController`), and future Chat Popover & Approval Sheets.
   - **`EchoPresence`:** Transparent borderless `NSPanel` (`DesktopPanel`), `DesktopContentView`, `DesktopWindowController`, `ScreenGeometry`, SpriteKit rendering (`DesktopRenderer`, `SpriteKitRenderView`, `EchoRenderScene`, `RenderPacingPolicy`), layered 2D rig (`EchoCharacterNode`), channel-arbitrated animation (`CharacterAnimationCoordinator`), `CADisplayLink` movement (`EchoMovementController`), pointer interaction (`EchoInteractionController`), autonomous behavior (`EchoBehaviorController`), passive context (`EchoContextMonitor`), coarse activity (`EchoActivityMonitor`), personality/emotional state (`PersonalityCoordinator`, `EmotionalStateEngine`), local SQLite memory (`MemoryCoordinator`, `SQLiteMemoryStore`, `MemoryCandidateEngine`), and persistent preferences (`SettingsStore`).
   - *(Planned Swift Targets in `PROJECT_STRUCTURE.md` / `MILESTONES.md`):*
     - **`EchoPlatform`:** Currently folded under `EchoPresence` for `ScreenGeometry`/`Settings`/`Context`/`Activity`; planned separation for Voice (`AVAudioEngine`, `STTProvider`, `TTSProvider`), Perception (`AXUIElement`, `ScreenCaptureKit`, `Vision` OCR, `SecretRedactor`), and `KeychainStore`.
     - **`EchoBehaviour`:** Currently implemented as `EchoPresence/Behavior/`; planned to expand with `InternalState`, 4-stage `UtilityScorer`, `BehaviourPolicyDelta` receiver, telemetry buffer, and live debug inspector (`PHASE-D`, `PHASE-E`, `PHASE-J`, `PHASE-K`).
     - **`EchoBridge`:** Planned UDS HTTP/SSE + WebSocket client and `Foundation.Process` sidecar supervisor (`PHASE-F`).

2. **`echo_core` (Managed Python 3.11+ Sidecar — Planned in `PHASE-F`):**
   - Isolated `uv` virtual environment (`backend/.venv`, Python 3.11–3.13; never CLT Python `3.9.6`).
   - FastAPI + Uvicorn + Pydantic v2 bound to `~/Library/Application Support/ECHO/run/echo.sock` (`0700` parent dir, `0600` socket).
   - Endpoints: typed `POST /v1/...` RPCs, `POST /v1/cognitive/chat` (SSE token streaming), `WS /v1/events` (Rapid Learning delta push, Agent approvals, perception triggers), `GET /v1/health`, `POST /v1/system/shutdown`, plus `--ppid` parent-watchdog self-termination.
   - Hosts: `behaviour_nn` (PyTorch Tabular MLP, CPU `torch.inference_mode()` `<5 ms`), `cognitive` (`LLMProvider` fast/reasoning tiers), `memory` (5-tier Python engine), `rag` (hybrid BM25 + vector RRF), `learning` (Rapid Learning), `personality`, `security`, `tools`, and `agents`.
   - **Degraded Mode Guarantee:** If `echo_core` crashes, restarts (exponential backoff), or is disabled, `Echo.app` sets NN weight to `0.0` and continues running locally in Swift without UI stalls.

### 2.2 Target 18-Component Ownership Summary (`docs/SYSTEM_BOUNDARIES.md`)

| # | Component | Runtime | Primary Owner Of | Explicitly Excludes |
| :---: | :--- | :--- | :--- | :--- |
| 2.1 | Desktop Application | Swift (`EchoApp`) | Lifecycle, menus, settings/secondary UI, sidecar launch orchestration | Rendering math, behaviour rules, AI reasoning |
| 2.2 | Character Rendering | Swift (`EchoPresence`) | Transparent Retina `SKView`/`SKScene`, layered nodes, idle FPS pacing | Window placement policy, behaviour selection |
| 2.3 | Animation System | Swift (`EchoPresence`) | Channel/priority arbitration, blending, micro-motions, expressions | Why a state is chosen, screen coordinates |
| 2.4 | Movement System | Swift (`EchoPresence`) | `NSPanel` kinematics, `CADisplayLink`, clamping, drag physics | Autonomous wander decisions, pixel rendering |
| 2.5 | Behaviour Engine | Swift (`EchoBehaviour` / `Behavior`) | Authoritative selection, priorities, cooldowns, guardrails, `InternalState` | Drawing, raw LLM calls, tool execution |
| 2.6 | Neural Behaviour Model | Python (`behaviour_nn`) | Feature encoding, PyTorch MLP inference/training/eval/manifest | Direct character control, online weight updates |
| 2.7 | Cognitive Engine | Python (`cognitive`) | `LLMProvider` routing, prompt assembly, SSE streaming, NLU | Idle desktop loops, direct tool execution |
| 2.8 | Memory Engine | Python (`memory`) / Swift (`A12–A14`) | Structured memory CRUD, dedup, superseding, expiration, review queue | External doc parsing/chunking (RAG) |
| 2.9 | RAG Engine | Python (`rag`) | Ingestion, chunking, local embeddings, FTS5+vector RRF, citations | User preference overrides, episodic state |
| 2.10 | Rapid Learning Engine | Python (`learning`) | Feedback classification, `PreferenceMemory`, `BehaviourPolicyDelta`, undo | Retraining PyTorch weights, LLM fine-tuning |
| 2.11 | Personality Engine | Python + Swift Snapshot | Trait profiles, presets, tone directives, baseline priors | High-frequency transient fluctuations |
| 2.12 | Internal State System | Swift (`EchoBehaviour`) | `[0,1]` bounded dynamic vars (`energy`, `focus`, etc.), homeostatic drift | Long-term config, claims of consciousness |
| 2.13 | Perception Engine | Swift (`EchoPlatform`) | TCC-gated Tier 0–2 (`NSWorkspace`, `AXUIElement`, single-shot `ScreenCaptureKit` + `Vision` OCR) | Continuous recording, tool execution |
| 2.14 | Voice Engine | Swift + Python Adapters | `AVAudioEngine`, VAD, barge-in, `STTProvider`/`TTSProvider`, audio envelopes | Behaviour decisions, cognitive reasoning |
| 2.15 | Agent & Task Engine | Python (`agents`) | `TaskStateMachine`, `Planner`, `ExecutionEngine`, `Verifier`, `Reporter` | Low-level tool execution, OS rendering |
| 2.16 | Tool System | Python + Swift Executors | `ToolRegistry`, Pydantic schemas, allowlists, `tool_audit_log` | Unchecked shell/GUI actions, planning |
| 2.17 | Security & Permission | Swift + Python Gate | TCC status, Keychain secrets, risk-tier gates, `ApprovalToken`, `0600` UDS | UI styling, business logic |
| 2.18 | Storage System | Local FS + SQLite + Keychain | SQLite WAL migrations, vector index, `models/`, rotating redacted logs | Semantic interpretation of stored records |

### 2.3 Eight End-to-End Operational Scenarios (`docs/DATA_FLOW.md`)
- **Scenario A — Idle Desktop Behaviour:** Tier 0 signals (`EchoPlatform`) + Swift `InternalState` drift + optional `/v1/behaviour/score` (0 weight if offline) → 4-stage `EchoBehaviour` pipeline → `EchoPresence` movement/animation + local telemetry. Zero LLM calls.
- **Scenario B — User Interaction (Text/Click):** Click/hotkey → instant `<16 ms` `listen`/`greet` priority override → popover text → SSE `POST /v1/cognitive/chat` → `think` → Memory/RAG/Personality assembly → streamed `talk` response → `attentive_idle`.
- **Scenario C — Explicit Remember:** Cognitive detects intent → routes facts to `SemanticMemory` (`superseded_by` on conflicts) and style preferences to `PreferenceMemory` via Rapid Learning → SQLite WAL commit → Memory Inspector reflects live.
- **Scenario D — Grounded Question:** Parallel `Memory` recall (episodic/semantic/preferences) + `RAG` hybrid search (SQLite `FTS5` BM25 + Cosine Vector merged via RRF) → token-budgeted prompt → cited reply.
- **Scenario E — User Correction:** Explicit/implicit feedback → `RapidLearningEngine` updates `SemanticMemory` / `PreferenceMemory` / bounded `BehaviourPolicyDelta [-0.5, +0.5]` → logs `before/after` in `learning_events` → pushes via `WS /v1/events` for next-tick effect → 1-click Undo.
- **Scenario F — Controlled Agent Task:** Planner decomposes goal → Tier 0 read-only steps execute within allowlists → Tier 1/2/3 steps pause in `awaiting_approval` → `WS /v1/events` triggers native Swift approval sheet → `POST /v1/agent/approve` issues `ApprovalToken` → execute + `Verifier` + `tool_audit_log` + optional `ProceduralMemory`.
- **Scenario G — Voice Interaction:** Push-to-talk/hotkey → Mic TCC check → `AVAudioEngine` + VAD (`listen` pulse) → `STTProvider` → `CognitiveEngine` (`think`) → sentence-chunked `TTSProvider` (`talk` amplitude) → VAD barge-in stops audio & cancels SSE stream.
- **Scenario H — Opt-In Perception:** Toggle + TCC check → Bundle-ID denylist gate → Tier 1 `AXUIElement` title/selection (with secret redaction) or Tier 2 single-shot `ScreenCaptureKit` → local `Vision` OCR first → volatile RAM buffers freed immediately → persistent "perceiving" indicator.

### 2.4 Runtime Data Layout (Outside Repository)
Currently active in `Echo.app`:
- `~/Library/Application Support/ECHO/memory/echo_memory.sqlite3` (`0700` dir, `0600` file, WAL + `PRAGMA foreign_keys = ON`, Schema `v3`).
- `UserDefaults` (`com.echo.desktop`, key `echo.desktop.settings.v1`).

Planned full `PHASE-F+` layout (`docs/PROJECT_STRUCTURE.md`):
```text
~/Library/Application Support/ECHO/
├── config/               # User preferences, personality profile, allowlists
├── db/
│   ├── echo.db           # SQLite WAL: memory, learning_events, tasks, tool_audit, telemetry
│   └── rag.db            # SQLite WAL + FTS5 + vector index data
├── models/               # Active & archived Behaviour NN bundles (vX.Y.Z/)
├── run/
│   └── echo.sock         # chmod 0600 Unix Domain Socket (ephemeral per run)
└── logs/                 # Rotating structured logs (redacted of secrets/PII)
```

### 2.5 All Architectural Decision Records (`ADR-001` through `ADR-022`)

| ADR | Title | Status | Core Decision & Rationale |
| :---: | :--- | :--- | :--- |
| **`ADR-001`** | Dual-Runtime Architecture | Accepted (Sidecar in Phase 3 / `PHASE-F`) | Keep desktop presence & real-time `BehaviourEngine` in Swift 6 (`Echo.app`); isolate ML/LLM/Memory/RAG/Learning/Agents in managed Python 3.11+ sidecar (`echo_core`). Avoids `PythonKit` GIL/ABI crashes. |
| **`ADR-002`** | SwiftPM + `.app` Bundling + Swift Testing | Accepted (Verified) | No Xcode/`XCTest` in CLT-only macOS `26.6`; build via SwiftPM (`Package.swift`), test via `Testing.framework` (`-F`/`-rpath`), assemble & ad-hoc `codesign` `Echo.app` via `scripts/bundle-app.sh`. |
| **`ADR-003`** | Unix Domain Socket IPC | Accepted (Phase 3+) | FastAPI/Uvicorn over `echo.sock` (`0600`, `0700` dir) using JSON POST + SSE + `WS /v1/events`. OS-enforced local access, no TCP port collisions, `curl --unix-socket` debuggability. |
| **`ADR-004`** | Authoritative Swift Behaviour Engine + Advisory NN | Accepted | `EchoBehaviour` owns the 4-stage pipeline (Hard Rules → Feasibility Mask → Hybrid Utility + NN + Rapid Learning Delta → Hysteresis). PyTorch MLP outputs advisory scores only; masked behaviors are never executed. |
| **`ADR-005`** | `InternalState` Inside `EchoBehaviour` | Accepted | Transient bounded state (`energy`, `engagement`, `curiosity`, `focus`, `playfulness`, `calmness`) lives in Swift `EchoBehaviour` and drifts toward `PersonalityEngine` priors, avoiding IPC chatter. |
| **`ADR-006`** | Separate Memory & Hybrid RAG over SQLite | Accepted | Separate 5-type structured Memory from unstructured RAG over `SQLite 3.51` (`WAL` + `FTS5`) + abstracted `VectorIndex` (`sqlite-vec` vs `LanceDB`), preventing PDFs from overriding user preferences. |
| **`ADR-007`** | Rapid Learning via Reversible Rules & Deltas | Accepted | Adapt via `PreferenceMemory` & bounded `BehaviourPolicyDelta` (`[-0.5, +0.5]`) logged in `learning_events` with 1-click undo; never mutate NN weights online. |
| **`ADR-008`** | SpriteKit Rendering Surface (`SKView` + `SKScene`) | Accepted (Implemented `A3`) | Use `SpriteKitRenderView` (`allowsTransparency = true`) + `EchoRenderScene` (`.clear` bg, `(0.5, 0.5)` anchor) inside `DesktopRenderer`, decoupled from `DesktopWindowController`. |
| **`ADR-009`** | Isolated Python 3.11+ Runtime | Accepted (Phase 3+) | Never invoke CLT Python `3.9.6`; provision `uv`-managed Python 3.11–3.13 inside `backend/`. |
| **`ADR-010`** | Risk-Tiered Agent Execution & Approval Gates | Accepted | `ToolRegistry` enforces Tiers `0–3` (`ReadOnly` to `GUIAutomation`); Tiers `2–3` strictly require live native Swift UI `ApprovalToken`. |
| **`ADR-011`** | Macro Phase 1 Scope Alignment & Decomposition | Accepted | Preserves `PHASE-A`, `PHASE-B`, `PHASE-C` as execution stages of Macro Phase 1; decomposes responsibilities across `EchoApp`, `EchoPresence`, and `EchoPlatform`. |
| **`ADR-012`** | Layered Procedural/Vector Rigging | Accepted (Implemented `A4`) | Hierarchical 2D rig (`root → body → head → eyes/visor → limbs → shadow`) via procedural/vector SpriteKit nodes for crisp `@2x` scaling and swappable visual layers. |
| **`ADR-013`** | Per-Channel SpriteKit Animation Arbitration | Accepted (Implemented `A5`) | Channel arbitration (`body`, `head`, `face`, `arms`, `legs`, `shadow`) with `AnimationPriority` and keyed `SKAction`s; cancels schedules cleanly on `pause()`. |
| **`ADR-014`** | Time-Based Desktop Movement Engine | Accepted (Implemented `A6`) | `EchoMovementController` uses `MovementKinematics` braking-envelope solver paced by `NSView.displayLink` (`CADisplayLink`, active only while moving), emitting `MovementEvent`s to animation. |
| **`ADR-015`** | Direct Pointer Interaction & Bounds-Scoped Hit-Testing | Accepted (Implemented `A7`) | Window-scoped `NSTrackingArea` + `hitTest(_:)` silhouette pass-through (`acceptsFirstMouse = true`), global-coordinate dragging, movement preemption on `mouseDown`, zero `CGEventTap`/TCC. |
| **`ADR-016`** | Autonomous Presence State Machine & Coalesced Scheduling | Accepted (Implemented `A8`) | `EchoBehaviorController` + pure `WanderTargetPlanner` using a single coalesced `Timer` (zero idle polling), `postInteractionCooldown`, interaction preemption → `.observing`, `.microBehaviour` ambient cues. |
| **`ADR-017`** | Privacy-First Passive Desktop Context Awareness | Accepted (Implemented `A9`) | `EchoContextMonitor` subscribes only to `NSWorkspace` notifications; extracts only `localizedName`, `bundleIdentifier`, and layer-0 fullscreen bounds (no `AXUIElement`, URLs, titles, or network). |
| **`ADR-018`** | Coarse System Activity Awareness & Unified Policy Resolution | Accepted (Implemented `A10`) | `EchoActivityMonitor` samples `CGEventSource` scalar inactivity (5s timer) + `NSWorkspace` sleep/wake/session notifications; `PresencePolicyResolver` merges context + activity conservatively. |
| **`ADR-019`** | Personality System, Gradual Emotional Simulation & Variation | Accepted (Implemented `A11`) | 7 normalized traits, 4 presets (`.balanced`, `.calm`, `.playful`, `.curious`), 4D `EmotionalStateEngine` (`valence`, `energy`, `calmness`, `engagement`) with half-life decay & spam damping, bounded policy multipliers (`1.0` at `.balanced`), `reactionIntensity` `[0.70, 1.30]`. |
| **`ADR-020`** | Local Persistent Memory Architecture | Accepted (Implemented `A12`) | System `SQLite3` (`3.51.0`) under Application Support (`0700`/`0600`, WAL, FK ON, `user_version = 2`), corruption quarantine, provenance dedup/conflict `.contradicts` links, deterministic retrieval, JSON export/import. |
| **`ADR-021`** | Deterministic Intelligent Memory Candidate Pipeline | Accepted (Implemented `A13`) | 9-file pipeline under `Sources/EchoPresence/Memory/Intelligence/` (`processText(_:dryRun:)`), rejects control chars & sensitive categories (health/politics/religion/ethnicity/sexual orientation/credentials), submits `.derivedSummary` via `MemoryCoordinator`. |
| **`ADR-022`** | Phase A Product Closure, Adaptive Pacing & Memory Review | Accepted & Verified (`A14`, 2026-11-28) | Bounded `EchoSettings`/`SettingsStore`; `RenderPacingPolicy` (`15 FPS` idle / `60 FPS` active + `0.35s` `Task` settling guard); Schema `v3` `memory_review_queue` + `performTransaction(_:)` + `MemoryStoreStatus`; `StatusBarController` + lazy 3-tab `SettingsView`; `~53%` sustained idle CPU drop (`8.00% -> 3.74%`). |

### 2.6 Privacy, Offline, Architecture & Animation/Behavior Invariants

#### Privacy & Offline Boundaries (Verified in Code)
- **Zero Network Calls (`A1`–`B5.3B`):** No `URLSession`, socket, telemetry upload, or LLM calls exist anywhere in `Sources/`.
- **Zero Invasive TCC Permissions in Phase 1:** No `AXUIElement`, no `ScreenCaptureKit`, no `CGEventTap` keylogging, no `NSEvent` global monitors, no microphone/camera capture, no clipboard/file reading.
- **Metadata-Only Context (`A9`):** `EchoContextMonitor` reads only `NSWorkspace` frontmost app `localizedName`, `bundleIdentifier`, and optional `CGWindowListCopyWindowInfo` layer-0 display bounds (`ownerPID == frontmostPID`, never `kCGWindowName`).
- **Scalar-Only Activity (`A10`):** `EchoActivityMonitor` reads only `CGEventSource.secondsSinceLastEventType` scalar seconds plus public `NSWorkspace` sleep/wake/session notifications.
- **Memory & Candidate Safety (`A12`–`A14`):**
  - `SQLiteMemoryStore` lives in `~/Library/Application Support/ECHO/memory/echo_memory.sqlite3` (`0700` dir, `0600` file, WAL mode, `PRAGMA foreign_keys = ON`).
  - `Memory/Intelligence/` has **zero direct SQLite access**—all reads/writes go through `MemoryCoordinator`.
  - Sensitive statements (health, politics, religion, ethnicity, sexual orientation, credentials/secrets)—including mixed statements—are rejected and redacted (`redactedSummary`).
  - Pending review queue (`memory_review_queue`) is **non-evicting** at capacity (`maxPendingReviewItems = 200`), and `.supersedeMatched` requires `explicitUserConfirmed == true` plus target unmodified/non-deleted validation.

#### Module Separation & Control-Flow Invariants
- **Canonical Event Flow:**
  `EchoBehaviorController` → emits `BehaviorEvent` → `AppDelegate` routes & invokes `CharacterAnimationCoordinator.handleBehaviorEvent(_:)` → returns `accepted: Bool` → `AppDelegate` calls `behaviorController.reconcileEventDispatch(event, accepted: accepted)` and `synchronizeRenderPacing(immediate:)`.
- **Decoupled Siblings:** `EchoBehaviorController`, `EchoMovementController`, `EchoInteractionController`, and `CharacterAnimationCoordinator` never import or directly call each other's internals in `AppDelegate`-owned dispatch; `EchoBehaviorController` only queries weak refs to `windowController`/`movementController`/`interactionController` for bounds, cancel, and interaction state checks.
- **Authority Precedence (`PresencePolicyResolver`):**
  1. Hidden window (`!isWindowVisible`) → `.paused`, animations paused.
  2. Active user interaction (`isUserInteracting`) → `.observing` dominates autonomous behaviors.
  3. Activity lock/sleep (`.sleeping > .locked > .away > .idle > .active > .unknown`) → `.paused` + `suspendsAnimationLoops` on sleep.
  4. Context (`ContextBehaviorPolicy`) & Activity (`ActivityBehaviorPolicy`) combine conservatively (`min` wander multiplier, `max` idle multiplier, `&&` capability gates).
  5. Personality (`PersonalityBehaviorPolicy`) modulates conservatively only when permitted.

#### Animation, Pacing & Expressive Session Invariants (`A5`–`B5.3B`)
- **6 Rig Channels (`AnimationChannel`):** `.body`, `.head`, `.face`, `.arms`, `.legs`, `.shadow`.
- **6 Priority Tiers (`AnimationPriority`):** `.ambientIdle (10)` < `.microBehaviour (20)` < `.postureSustained (25)` < `.responsive (50)` < `.high (80)` < `.critical (100)`.
- **Atomic Channel Acquisition:** `acquireChannels(for:actionKey:)` verifies all requested channels can preempt (`request.priority > existing.priority || (== && existing.isInterruptible)`) before evicting any occupant.
- **B5 Posture & Expressive Ownership:**
  - `.postureSit` (`20`, interruptible): owns `[.body, .legs, .arms, .shadow]`; leaves `.head`/`.face` free for cursor gaze and blinks.
  - `.postureSleep` (`25`, interruptible): owns all 6 channels; suppresses idle blinks and head micro-moves.
  - `.expressiveGreet` (`50`, interruptible): owns all 6 channels (`~1.04s`); resets state before `onGreetCompleted` and restores suspended `.sitting` or `.idle`.
  - `.expressiveListen` (`50`, interruptible): owns `[.body, .head, .arms, .legs, .shadow]`; leaves `.face` free for natural blinking.
  - `.expressiveThink` (`50`, interruptible): owns all 6 channels; locks head/face and positions arm/eyes safely inside visor.
  - `.expressiveTalk` (`50`, **non-interruptible**, `isInterruptible: false`): owns `[.face, .head, .arms]` (preserving seated `.body`/`.legs`/`.shadow` when started from `.sitting`!). Resists `.tapTriggered` (`50`, interruptible) and unsolicited behavior postures/greetings, while yielding to `.interactionPickedUp` (`80`, drag) and `pause()`/`stop()`.
- **Talk Coalescing (`B5.2B`):** `clampTalkIntensity` handles `NaN`/`Infinity` → `0.0` and clamps `[0.0, 1.0]`; `talkIntensityDeadband = 0.04`; `talkMinUpdateInterval = 0.055s` (`~18 Hz` visual ceiling) with immediate silence (`0.0`) boundary bypass and O(1) `pendingTalkIntensity` coalescing.
- **Render Pacing (`RenderPacingPolicy`):**
  - `.paused`: system sleeping or window hidden.
  - `.responsive` (`60 FPS`): adaptive disabled, hovering, interacting, moving, wandering, **any `.transitioning(...)`**, `.expressiveGreet`, `.expressiveTalk`, or tap/pickedUp/locomotion animations.
  - `.lowPowerIdle` (`15 FPS`): stationary `.idle`, settled `.postureSit`, `.postureSleep`, `.expressiveListen`, and `.expressiveThink`.
  - Demotion `60 -> 15 FPS` is debounced by a `0.35s` cancellable `@MainActor Task` (`renderDemotionTask`), and `.talkingIntensityUpdated` intentionally skips pacing recalculation (`break`) to prevent FPS/timer churn.

### 2.7 Full Master Roadmap (`PHASE-A` through `PHASE-P`, 64 Milestones + `B5.1–B5.4`)

> **Authoritative Execution Order (`docs/ROADMAP.md`):** `PHASE-A` → `PHASE-B` → `PHASE-C` → `PHASE-D` → **`PHASE-F` (before `E`)** → `PHASE-E` → `PHASE-G` → `PHASE-H` → `PHASE-I` → `PHASE-J` → `PHASE-K` → `PHASE-L` → `PHASE-M` → `PHASE-N` → `PHASE-O` → `PHASE-P`.
> **Macro Phase 1 (`A`+`B`+`C`) Note (`ADR-011`):** In practice, `A1`–`A14` absorbed `B1–B4`, `C1–C5`, `D1–D2` (partial), `K` (partial seed), `H` (Swift SQLite foundation), and `M` (Tier 0 context/activity). After `A14`, execution pivoted to `B5` (`B5.1–B5.3B` complete in code, `B5.4` remaining) before `PHASE-F`.

| Phase / ID | Title | Dependencies | Planned Deliverables | True Ground-Truth Status |
| :--- | :--- | :--- | :--- | :--- |
| **`PHASE-A`** | **Desktop Foundation** | None | `Echo.app`, `EchoPresence`, `SettingsStore`, `verify.sh`, `bundle-app.sh` | **`COMPLETED` (`A1`–`A14`, `90/90` tests)** |
| `A1` | Repo, SwiftPM Build, `.app` Bundling & Swift Testing | None | `Package.swift`, `scripts/*.sh`, `EchoApp` shell (`5/5`) | `COMPLETED` (2026-11-25, committed `HEAD`) |
| `A2` | Transparent Desktop Window Foundation | `A1` | `DesktopPanel`, `DesktopContentView`, `ScreenGeometry`, `DesktopWindowController` (`9/9`) | `COMPLETED` (2026-11-25, committed `HEAD`) |
| `A3` | Rendering Surface & Renderer Foundation | `A2` | `DesktopRenderer`, `SpriteKitRenderView`, `EchoRenderScene`, `ADR-008` (`15/15`) | `COMPLETED` (2026-11-25, committed `HEAD`) |
| `A4` | Character Visual Foundation & Modular Rig | `A3` | `EchoCharacterNode`, head/face/torso/limbs/shadow (`19/19`) | `COMPLETED` (2026-11-25, committed `HEAD`) |
| `A5` | Character Animation Engine & Natural Idle | `A4` | `CharacterAnimationCoordinator`, channel/priority arbitration, blink/breathe/micro-moves (`24/24`) | `COMPLETED` (2026-11-25, committed `HEAD`) |
| `A6` | Desktop Movement Engine & Navigation | `A5` | `EchoMovementController`, `MovementKinematics`, `CADisplayLink`, multi-display (`31/31`) | `COMPLETED` (2026-11-25, committed `HEAD`) |
| `A7` | Direct Pointer Interaction, Drag & Gaze | `A6` | `EchoInteractionController`, `NSTrackingArea`, `hitTest` pass-through, drag/tap (`36/36`) | `COMPLETED` (2026-11-25, committed `HEAD`) |
| `A8` | Autonomous Presence & Behavior State Machine | `A7` | `EchoBehaviorController`, `WanderTargetPlanner`, coalesced timer (`43/43`) | `COMPLETED` (2026-11-25, committed `HEAD`) |
| `A9` | Passive Desktop Context Awareness | `A8` | `EchoContextMonitor`, `DesktopContextClassifier`, `ContextBehaviorPolicy` (`48/48`) | `COMPLETED` (2026-11-25, committed `HEAD`) |
| `A10` | Activity, Attention & Idle Awareness | `A9` | `EchoActivityMonitor`, `ActivityClassifier`, `PresencePolicyResolver` (`55/55`) | `COMPLETED` (2026-11-26, committed `HEAD`) |
| `A11` | Personality, Emotional Simulation & Depth | `A10` | `PersonalityCoordinator`, `EmotionalStateEngine`, `PersonalityBehaviorPolicy` (`61/61`) | `COMPLETED` (2026-11-26, committed `HEAD`) |
| `A12` | Persistent Memory & Experience Storage | `A11` | `SQLiteMemoryStore` (`v2`), `MemoryCoordinator`, retrieval/lifecycle/export (`67/67`) | `COMPLETED` (2026-11-26, committed `HEAD`) |
| `A13` | Intelligent Memory Candidate Engine | `A12` | `Sources/EchoPresence/Memory/Intelligence/` (9 files), `ADR-021` (`75/75`) | `COMPLETED` (2026-11-26, **staged, uncommitted**) |
| `A14` | Phase A Closure, Adaptive Pacing & Memory Hardening | `A13` | Stages `2A`–`2D`: `SettingsStore`, `RenderPacingPolicy`, Schema `v3`, `StatusBarController`, `SettingsView`, `15 FPS` benchmark (`90/90`) | `COMPLETED` (2026-11-28, **staged + unstaged docs/Stage 2D**) |
| **`PHASE-B`** | **Character Visual System** | `PHASE-A` | `CharacterRenderer`, layered rig, `AnimationController`, core & expressive states | **`IN PROGRESS` (`B1`–`B4` absorbed; `B5.1`–`B5.3B` done in code)** |
| `B1` | `CharacterRenderer` Protocol & Backend Spike | `A5` | `SpriteKit` vs `CALayer` (`ADR-008`) | `ABSORBED / COMPLETED` in `A3` (`DesktopRenderer`, `ADR-008`) |
| `B2` | Layered 2D Character Rig & Asset Pipeline | `B1` | Layered procedural rig (`EchoCharacterNode`) | `ABSORBED / COMPLETED` in `A4` (`ADR-012`) |
| `B3` | `AnimationController` State Machine & Blending | `B2` | Channel/priority `CharacterAnimationCoordinator` + adaptive pacing | `ABSORBED / COMPLETED` in `A5` & `A14` (`RenderPacingPolicy`) |
| `B4` | Core Autonomous Animations (`idle`, `breathe`, `blink`, `look`) | `B3` | Natural idle loops & micro-moves | `ABSORBED / COMPLETED` in `A5` & `A8` |
| `B5` | Expressive & Posture Animations | `B4` | `sit`, `sleep`, `greet`, `listen`, `think`, `talk` + preview UI | **Split into `B5.1`–`B5.4` (`B5.1`–`B5.3B` COMPLETE; `B5.4` OPEN)** |
| `B5.1` | Sustained Postures (`sit`, `sleep`) & Neutral Exit | `A14` | `enterSit`, `enterSleep`, `exitPostureToIdle`, preemption/stress tests (`95/95`) | **`COMPLETED` in code (unstaged; docs lag)** |
| `B5.2A` | Reactive Expressions (`greet`, `listen`, `think`) | `B5.1` | `greet`, `enterListen`, `enterThink`, `exitExpressiveToIdle`, `suspendedPosture` (`100/100`) | **`COMPLETED` in code (unstaged; docs lag)** |
| `B5.2B` | Parameterized Speech (`talk(intensity:)`) | `B5.2A` | `startTalking`, `updateTalkingIntensity` coalescing/deadband, seated talk (`105/105`) | **`COMPLETED` in code (unstaged; docs lag)** |
| `B5.3A` | Autonomous Postures & Greetings in Behavior | `B5.2B` | Autonomous sit/away-sleep, wake/visibility greet, `AppDelegate` reconcile (`109/109`) | **`COMPLETED` in code (unstaged; docs lag)** |
| `B5.3B` | Policy-Gated Expressive Sessions in Behavior | `B5.3A` | `beginListening`/`beginThinking`/`startTalking`/`endExpressiveSession`, timeouts, rollback (`112/112`) | **`COMPLETED & VERIFIED` this session (unstaged)** |
| `B5.4` | Preview Controls, Live Visual Inspection & `B5` Closure | `B5.3B` | Menu/Settings preview triggers, live GUI inspection of all states, `docs/` sync | **`NOT STARTED` (Next awaiting approval)** |
| **`PHASE-C`** | **Movement System** | `PHASE-B` | `MovementController`, gait sync, cursor interaction, multi-display, macro perf | **`ABSORBED / COMPLETED` in `A6`–`A7`, `A14`** |
| `C1` | `MovementController`, Display-Link & Spring Kinematics | `B5` | `EchoMovementController`, `MovementKinematics`, `CADisplayLink` | `ABSORBED / COMPLETED` in `A6` |
| `C2` | Locomotion Modes (`walk`, `run`), Turning & Sync | `C1` | `locomotionWalk` + `setFacingDirection` hysteresis | `ABSORBED / COMPLETED` in `A6` (`run` deferred/optional) |
| `C3` | Cursor Interaction (Hover Gaze, Drag, Awareness) | `C2` | `EchoInteractionController`, `NSTrackingArea`, drag settle, gaze | `ABSORBED / COMPLETED` in `A7` |
| `C4` | Movement Interruption & Multi-Display Transitions | `C3`, `A4` | `cancel()`, negative-coord multi-screen, disconnect recovery | `ABSORBED / COMPLETED` in `A6`–`A7`, `A14` |
| `C5` | Macro Phase 1 Integration & Idle Energy Optimization | `C4` | `15 FPS` adaptive pacing (`53%` CPU drop), live soak & sign-off | `ABSORBED / COMPLETED` in `A14` (Stage `2A`/`2D`) |
| **`PHASE-D`** | **Behaviour Engine** | `PHASE-C` | `EchoBehaviour` module, 4-stage pipeline, telemetry, debug inspector | **`PARTIAL` (`A8`–`A11` built foundation; full `D1`–`D4` open)** |
| `D1` | Behaviour State Model, Priority & Hard Safety Gates | `C4` | Separate `Sources/EchoBehaviour`, `BehaviourDirective`, typing/focus gates | `PARTIAL` (`EchoPresence/Behavior` exists; typing gate & module split open) |
| `D2` | `BehaviourController`, Cooldowns, Dwell, Hysteresis & Stack | `D1` | 2–5 Hz loop, feasibility mask, hysteresis, interruption/resume stack | `PARTIAL` (cooldowns/dwell/session rollback exist; full stack & hysteresis open) |
| `D3` | Deterministic Utility Scorer, `InternalState` Seed & Telemetry | `D2` | `InternalState` (`energy`, `engagement`, `curiosity`), `UtilityScorer`, JSONL telemetry | `PLANNED` (4D `EmotionalStateEngine` exists in `A11`) |
| `D4` | Configurability (`default_behaviour.json`), Debug Inspector & Suite | `D3` | JSON config loader, `BehaviourInspectorView`, invariant stress suite | `PLANNED` |
| **`PHASE-F`** | **AI Backend Foundation *(Executes Before `PHASE-E`)*** | `PHASE-D` | `backend/` (`echo_core`), UDS server, `EchoBridge`, degraded fallback | **`PLANNED` (Prompt drafted in PDF pp. 16–21; unstarted)** |
| `F1` | Isolated Python 3.11+ (`uv`), Config, Logging & SQLite Bootstrap | `PHASE-D` | `backend/pyproject.toml`, `echo_core/config.py`, WAL migrations, `pytest` | `PLANNED` |
| `F2` | FastAPI/Uvicorn over `echo.sock` (`0600`), Health & `--ppid` Watchdog | `F1` | `/v1/health`, `/v1/system/shutdown`, `WS /v1/events`, parent-PID watchdog | `PLANNED` |
| `F3` | Swift `EchoBridge` Client & Sidecar Supervisor | `F2` | `Sources/EchoBridge`, `SidecarSupervisor`, `UDSClient`, `verify.sh` runs `pytest` | `PLANNED` |
| `F4` | Degraded Mode Fallback, Backoff Restart & Integration Tests | `F3` | Exponential backoff, circuit breaker, `BackendConnectionState` UI, crash tests | `PLANNED` |
| **`PHASE-E`** | **Custom Neural Behaviour Model *(After `PHASE-F`)*** | `PHASE-D`, `PHASE-F` | `feature_schema.json`, PyTorch MLP, UDS `/v1/behaviour/score`, Swift guardrails | **`PLANNED`** |
| `E1` | Versioned Feature Schema, Labels & Bootstrap Dataset | `PHASE-D`, `PHASE-F` | SHA-256 `feature_schema.json` (28–36 dims), synthetic + golden dataset validator | `PLANNED` |
| `E2` | PyTorch Tabular MLP, Training, Validation & Calibration | `E1` | `BehaviourMLP` (`<15K` params), `train.py`, `eval.py` (ECE, pre-mask violations) | `PLANNED` |
| `E3` | Model Serialization, Versioning & `/v1/behaviour/score` | `E2` | `models/behaviour/v0.1.0/`, `torch.inference_mode()` CPU `<5 ms` UDS endpoint | `PLANNED` |
| `E4` | Swift `BehaviourEngine` Advisory Integration & Guardrails | `E3` | Swift `FeatureEncoder`, `RemoteNNScoreProvider` (25 ms timeout), adversarial tests | `PLANNED` |
| **`PHASE-G`** | **Cognitive Engine & LLM** | `PHASE-F`, `PHASE-D` | `LLMProvider`, Keychain, SSE streaming, chat popover + `listen`/`think`/`talk` | **`PLANNED`** |
| `G1` | `LLMProvider` Interface, Keychain Secrets & Model Routing | `PHASE-F` | `KeychainStore`, `LLMProvider` (`fast`/`reasoning` tiers), first cloud adapter | `PLANNED` |
| `G2` | Conversation Context, Prompt Assembly & SSE Token Streaming | `G1` | `PromptAssembler`, `POST /v1/cognitive/chat` SSE, zero idle LLM invariant | `PLANNED` |
| `G3` | Error Handling, Timeouts, Rate Limits & Cancellation | `G2` | Transient `429`/`5xx` backoff, cooperative request cancellation (`<200 ms`) | `PLANNED` |
| `G4` | Native Chat/Command Popover UI & Animation Hooks | `G3`, `PHASE-D` | `ChatPopoverController`, edge-repositioning, `listen -> think -> talk -> idle` (`B5.3B` ready) | `PLANNED` |
| **`PHASE-H`** | **Memory Engine** | `PHASE-F`, `PHASE-G` | Python 5-type Memory + FTS5 + Cognitive extraction + Inspector UI | **`PLANNED` (Swift SQLite `v3` foundation exists from `A12–A14`)** |
| `H1` | SQLite Memory Schema (5 Types) & Lifecycle Repository | `PHASE-F` | `session_turns`, `episodic`, `semantic`, `preference`, `procedural` + FTS5 | `PLANNED` |
| `H2` | Short-Term & Preference Memory + Explicit CRUD APIs | `H1`, `PHASE-G` | In-RAM sliding window + `/v1/memory/*` CRUD + prompt injection | `PLANNED` |
| `H3` | Episodic/Semantic Extraction, Dedup & Conflict Resolution | `H2` | Fast-tier `MemoryExtractor`, salience gate, `superseded_by` chain | `PLANNED` |
| `H4` | Procedural Memory, Memory Inspector UI & Recall Integration | `H3` | `ProceduralMemory`, unified recall ranking, SwiftUI `MemoryInspectorView` | `PLANNED` |
| **`PHASE-I`** | **RAG Engine** | `PHASE-H` | Ingestion, local M5 embeddings, FTS5+vector RRF, grounded citations, eval | **`PLANNED`** |
| `I1` | Source Ingestion, Parsing, Normalization & Chunking | `PHASE-H` | `SourceRegistry` (`sha256`/`mtime`), `.md`/`.txt`/`.pdf` parsers, structure chunker | `PLANNED` |
| `I2` | Local Apple Silicon Embeddings & Dual Indexing Benchmark | `I1` | Benchmark `sqlite-vec` vs `LanceDB`, `LocalEmbedder`, FTS5 + `VectorIndex` | `PLANNED` |
| `I3` | Hybrid Search (BM25 + Vector RRF), Filtering & Citations | `I2` | RRF merge, relevance gate/MMR, `RAGContextPacker`, clickable source citations | `PLANNED` |
| `I4` | RAG Collection UI, Cognitive Grounding & Eval Suite | `I3` | `KnowledgeCollectionsView`, query routing, offline `Recall@K`/`MRR` suite | `PLANNED` |
| **`PHASE-J`** | **Rapid Learning** | `PHASE-D`, `PHASE-H` | Feedback classifier, `BehaviourPolicyDelta [-0.5,+0.5]`, WS push, undo | **`PLANNED`** |
| `J1` | Feedback Model, Classifier & `learning_events` Audit Store | `PHASE-D`, `PHASE-H` | `FeedbackEvent`, `FeedbackInterpreter`, `learning_events` (`before`/`after`) | `PLANNED` |
| `J2` | Preference Updates, Policy Deltas & Live `WS` Push | `J1` | `PolicyDeltaEngine`, `superseded_by` routing, `WS /v1/events` live push | `PLANNED` |
| `J3` | Confidence Gating, Rollback UI & Non-Destabilization Tests | `J2` | Repetition gate, `rollback_learning_event`, `LearningHistoryView`, NN checksum invariant | `PLANNED` |
| **`PHASE-K`** | **Personality & Internal State** | `PHASE-D`, `PHASE-G`, `PHASE-J` | 8-dim `PersonalityEngine`, 6-var homeostatic `InternalState`, controls UI | **`PLANNED` (7-trait / 4D-emotion Swift seed in `A11`)** |
| `K1` | `PersonalityEngine` Trait Model & Cognitive Style Integration | `PHASE-G`, `PHASE-J` | 8 `[0,1]` traits, `PersonalityPromptTranslator` (yields to `PreferenceMemory`) | `PLANNED` |
| `K2` | Full Homeostatic `InternalState` (6 Vars, Drift, Checkpoints) | `K1`, `PHASE-D` | `energy`, `engagement`, `curiosity`, `focus`, `playfulness`, `calmness` + restart decay | `PLANNED` |
| `K3` | Personality & State User Controls & Cross-System Eval | `K2` | `PersonalitySettingsView` sliders/presets, non-sentience note, coherence checks | `PLANNED` |
| **`PHASE-L`** | **Voice** | `PHASE-B`, `PHASE-D`, `PHASE-G` | `AVAudioEngine`, VAD, `STTProvider`, `TTSProvider`, barge-in, amplitude sync | **`PLANNED`** |
| `L1` | `AVAudioEngine`, Mic TCC Permissions, VAD & Hotkey | `PHASE-B`, `PHASE-D` | `NSMicrophoneUsageDescription`, `AudioSessionEngine`, RMS/VAD, push-to-talk | `PLANNED` |
| `L2` | `STTProvider`, Streaming Transcription & Cognitive Wiring | `L1`, `PHASE-G` | `STTProvider` (Apple `Speech`/Whisper), partial transcripts, noise guard | `PLANNED` |
| `L3` | `TTSProvider`, Audio Playback & Barge-In Interruption | `L2` | `TTSProvider`, sentence-chunked playback, `<150 ms` VAD barge-in cancellation | `PLANNED` |
| `L4` | Audio-Driven `listen`/`talk` Animations & Route Recovery | `L3` | Lock-free RMS envelopes driving `B5.2B` `updateTalkingIntensity`, AirPods hot-swap | `PLANNED` |
| **`PHASE-M`** | **Perception** | `PHASE-A`, `PHASE-D`, `PHASE-G` | TCC gate, denylist, Tier 0–2 (`NSWorkspace`/`AX`/`ScreenCaptureKit`+`Vision`), indicator | **`PLANNED` (Tier 0 app/idle already in `A9`–`A10`)** |
| `M1` | Perception Security Gate, TCC Onboarding & Denylist | `PHASE-A`, `PHASE-D` | `PerceptionGate`, default-off toggles, Keychain/banking/private-tab denylist | `PLANNED` |
| `M2` | Tier 0/1 Context (`NSWorkspace` + `AXUIElement` + Redaction) | `M1` | `AppContextProvider`, on-trigger `AXContextReader`, `SecretRedactor` | `PLANNED` |
| `M3` | Tier 2 On-Demand `ScreenCaptureKit` & Local `Vision` OCR | `M2` | Single-shot `SCScreenshotManager`, `VNRecognizeTextRequest`, volatile RAM only | `PLANNED` |
| `M4` | Visual "Perceiving" Indicator, Multimodal Opt-In & Audit | `M3`, `PHASE-G` | On-character lens/glow badge, opt-in cropped image send, privacy audit log | `PLANNED` |
| **`PHASE-N`** | **Agent & Tool System** | `PHASE-G`, `PHASE-H`, `PHASE-I`, `PHASE-M` | `TaskStateMachine`, `ToolRegistry` (`0–3`), `SecurityGate`, Approval UI, safe tools | **`PLANNED`** |
| `N1` | Task Data Model, `TaskStateMachine` & `ToolRegistry` | `PHASE-G`, `PHASE-H` | SQLite `tasks`/`task_steps`/`tool_audit_log`, Pydantic schemas, RiskTiers `0–3` | `PLANNED` |
| `N2` | `SecurityGate`, Allowlists & Native Swift Approval Sheet | `N1` | `realpath` containment, `WS` approval request → `ApprovalSheetView` → `ApprovalToken` | `PLANNED` |
| `N3` | `Planner`, `ToolSelector`, `ExecutionEngine`, `Verifier`, `Reporter` | `N2`, `PHASE-I`, `PHASE-M` | Multi-step loop, post-condition checks, failure recovery, character status cues | `PLANNED` |
| `N4` | Initial Safe Tools & End-to-End Task Execution | `N3` | `fs.search`, `fs.read_excerpt`, `rag.query`, `fs.organize`, `app.open`, `browser.open_url` | `PLANNED` |
| **`PHASE-O`** | **Advanced Learning *(Post-Core Enhancement)*** | `PHASE-E`, `PHASE-J` | Desktop simulator, offline contextual bandits/RL, shadow-mode A/B | **`PLANNED`** |
| `O1` | Desktop-Behaviour Simulator, Reward Spec & Replay Dataset | `PHASE-E`, `PHASE-J` | Multi-objective unobtrusiveness reward spec, telemetry replay builder | `PLANNED` |
| `O2` | Contextual Bandit / Offline RL Experiments & Safety Eval | `O1` | LinUCB/neural bandit, counterfactual reward, entropy, pre-mask violation checks | `PLANNED` |
| `O3` | Controlled Shadow-Mode & Opt-In Policy Integration | `O2` | Shadow comparison logging, opt-in toggle behind `EchoBehaviour` Stage 1–4 gates | `PLANNED` |
| **`PHASE-P`** | **Integration & Optimization** | `PHASE-K`–`PHASE-O` | Scenarios A–H E2E, M5 profiling, 4h soak test, security audit, final docs | **`PLANNED`** |
| `P1` | End-to-End Scenario Integration Suite (`A`–`H`) & Regression | `PHASE-K`–`PHASE-O` | Automated `Swift Testing` + `pytest` E2E harness over Scenarios A–H | `PLANNED` |
| `P2` | Apple Silicon M5 Profiling & 4-Hour Soak Test | `P1` | CPU/Energy/RAM/GPU/UDS latency profiling, allocation cleanup | `PLANNED` |
| `P3` | Privacy, Security & TCC Boundary Audit | `P1` | Keychain/UDS `0600`/denylist/prompt-injection adversarial regression | `PLANNED` |
| `P4` | UI/Behaviour Polish, Documentation Sync & Final Review | `P2`, `P3` | Popover/settings polish, full `docs/` reconciliation, final `verify.sh` sign-off | `PLANNED` |

---

## 3. Complete `A1`–`B5.3B` Implementation & Verification Record (plus This Session's `B5.3B` Changes & `git status`)

### 3.1 Pre-Code Design & Milestones `A1`–`A14` (`90/90` Tests)
- **Steps 1–4 (2026-11-25):** Environment audit, full system architecture (`ARCHITECTURE.md`, `SYSTEM_BOUNDARIES.md`, `DATA_FLOW.md`, `TECH_STACK.md`, `PROJECT_STRUCTURE.md`, `ARCHITECTURAL_DECISIONS.md`), 16-phase/64-milestone roadmap (`ROADMAP.md`, `MILESTONES.md`), and Macro Phase 1 technical design (`ADR-011`).
- **`A1` (`5/5`):** SwiftPM `Package.swift` (`.macOS(.v15)`), `Resources/Info.plist.template` (`com.echo.desktop`), `scripts/{bundle-app.sh,run-dev.sh,verify.sh}`, `Sources/EchoApp/{main,AppConfiguration,AppLifecycle,ApplicationMenuBuilder,AppDelegate}.swift`, `Tests/EchoAppTests/EchoAppTests.swift`.
- **`A2` (`9/9`):** `Sources/EchoPresence/{DesktopWindowConfiguration,ScreenGeometry,DesktopContentView,DesktopPanel,DesktopWindowController}.swift`, `Tests/EchoPresenceTests/DesktopWindowTests.swift` (`layer=3` non-activating borderless `NSPanel`, `240x240`, `visibleFrame` clamping).
- **`A3` (`15/15`):** `Sources/EchoPresence/Rendering/{RenderingConfiguration,EchoRenderScene,SpriteKitRenderView,DesktopRenderer}.swift`, `Tests/EchoPresenceTests/DesktopRendererTests.swift` (`cornerAlpha == 0`, `centerAlpha > 200`).
- **`A4` (`19/19`):** `Sources/EchoPresence/Character/{CharacterAppearanceConfiguration,CharacterHeadNode,CharacterFaceNode,CharacterTorsoNode,CharacterLimbNode,CharacterShadowNode,EchoCharacterNode}.swift`, `Tests/EchoPresenceTests/EchoCharacterTests.swift` (replaced `TemporaryTestObjectNode`).
- **`A5` (`24/24`):** `Sources/EchoPresence/Animation/{AnimationConfiguration,AnimationTypes,CharacterAnimationActions,CharacterAnimationCoordinator}.swift`, `Tests/EchoPresenceTests/CharacterAnimationTests.swift` (channel arbitration, breathing, blinking, micro-moves).
- **`A6` (`31/31`):** `Sources/EchoPresence/Movement/{MovementConfiguration,MovementTypes,MovementKinematics,EchoMovementController}.swift`, `Tests/EchoPresenceTests/EchoMovementTests.swift` (`CADisplayLink`, negative multi-monitor coords, facing hysteresis).
- **`A7` (`36/36`):** `Sources/EchoPresence/Interaction/{InteractionTypes,EchoInteractionController}.swift`, `Tests/EchoPresenceTests/EchoInteractionTests.swift` (silhouette `hitTest`, `NSTrackingArea` gaze, drag preemption, tap reaction).
- **`A8` (`43/43`):** `Sources/EchoPresence/Behavior/{BehaviorTypes,WanderTargetPlanner,EchoBehaviorController}.swift`, `Tests/EchoPresenceTests/EchoBehaviorTests.swift` (single coalesced timer, resting/wandering/settling/observing/paused).
- **`A9` (`48/48`):** `Sources/EchoPresence/Context/{ContextTypes,DesktopContextClassifier,EchoContextMonitor}.swift` + `Behavior/ContextBehaviorPolicy.swift`, `Tests/EchoPresenceTests/EchoContextTests.swift`.
- **`A10` (`55/55`):** `Sources/EchoPresence/Activity/{ActivityTypes,ActivityClassifier,EchoActivityMonitor}.swift` + `Behavior/{ActivityBehaviorPolicy,PresencePolicyResolver}.swift`, `Tests/EchoPresenceTests/{EchoActivityTests,PresencePolicyResolverTests}.swift`.
- **`A11` (`61/61`):** `Sources/EchoPresence/Personality/{PersonalityTypes,PersonalityCoordinator}.swift` + `Personality/EmotionalState/{EmotionalTypes,EmotionalStateEngine}.swift` + `Behavior/PersonalityBehaviorPolicy.swift`, `Tests/EchoPresenceTests/EchoPersonalityTests.swift`.
- **`A12` (`67/67` — `HEAD b252ee6`):** `Sources/EchoPresence/Memory/{MemoryTypes,MemoryRepository,SQLiteMemoryStore,MemoryRetrievalService,MemoryLifecyclePolicy,MemoryCoordinator}.swift`, `Tests/EchoPresenceTests/EchoMemoryTests.swift` (Schema `v1->v2`, WAL, `0700`/`0600`, export/import).
- **`A13` (`75/75` — Staged):** `Sources/EchoPresence/Memory/Intelligence/` (`9` files: `MemoryIntelligenceTypes`, `MemoryTextNormalizer`, `MemoryStatementSegmenter`, `MemorySignalAnalyzer`, `MemoryCategoryClassifier`, `MemoryCandidateScorer`, `MemoryCandidateEligibilityPolicy`, `MemoryDuplicateAnalyzer`, `MemoryCandidateEngine`), `Tests/EchoPresenceTests/EchoMemoryCandidateEngineTests.swift`.
- **`A14` (`90/90` — Staged + Stage 2D Unstaged):**
  - *Stage 2A (`82/82`):* `Sources/EchoPresence/Settings/{EchoSettings,SettingsStore}.swift`, `Sources/EchoPresence/Rendering/RenderPacingPolicy.swift`, `DesktopWindowController` opacity/scale/origin restore, `SettingsStoreTests.swift`.
  - *Stage 2B (`86/86`):* Schema `v2 -> v3` (`memory_review_queue` with `ON DELETE SET NULL`), re-entrant `performTransaction(_:)`, non-evicting `200`-item pending queue, atomic review resolution, `MemoryStoreStatus`.
  - *Stage 2C (`89/89`):* `Sources/EchoApp/UI/{StatusBarController,SettingsViewModel,SettingsView,SettingsWindowController}.swift`, `AppDelegate` integration, 6h maintenance timer.
  - *Stage 2D (`90/90`):* Tap-completion `startIdle()` ordering fix, cancellable `0.35s` `@MainActor Task` `renderDemotionTask` settling guard, `120s` live CPU benchmark (`8.00% -> 3.74%` mean sustained CPU, `~53%` reduction).

### 3.2 Phase `B5` Expressive Character States (`B5.1`–`B5.3B`, `90 -> 112` Tests)
- **`B5.1` (`95/95`):** Added `ExpressivePostureState` (`.neutral`, `.sitting`, `.sleeping`), `.postureSit` (`.microBehaviour`, `[.body, .legs, .arms, .shadow]`), `.postureSleep` (`.postureSustained`, all 6 channels), `enterSit(immediate:)`, `enterSleep(immediate:)`, `exitPostureToIdle(immediate:)`, `RenderPacingPolicy` support for `.postureSit`/`.postureSleep` at `15 FPS` after `60 FPS` transition (`+4` `CharacterAnimationTests`, `+1` `DesktopRendererTests`).
- **`B5.2A` (`100/100`):** Added `.expressiveGreet`, `.expressiveListen`, `.expressiveThink`, `suspendedPosture`, `onGreetCompleted`, `greet(immediate:)`, `enterListen(immediate:)`, `enterThink(immediate:)`, `exitExpressiveToIdle(immediate:)`, `RenderPacingPolicy` support (`greet` `60 FPS`, settled `listen`/`think` `15 FPS`) (`+4` `CharacterAnimationTests`, `+1` `DesktopRendererTests`).
- **`B5.2B` (`105/105`):** Added `.expressiveTalk` (`.responsive`, non-interruptible, `[.face, .head, .arms]`), `TalkActivityBand` (`.silent`, `.calm`, `.energetic`), `clampTalkIntensity`, `startTalking(intensity:)`, `updateTalkingIntensity(_:)` (deadband `0.04`, interval `0.055s`, O(1) coalescing), `stopTalking(immediate:)`, seated-talk compatibility, `RenderPacingPolicy` keeps `.expressiveTalk` at `60 FPS` (`+4` `CharacterAnimationTests`, `+1` `DesktopRendererTests`).
- **`B5.3A` (`109/109`):** Added `BehaviorPostureDirective`, `BehaviorGreetingReason`, `BehaviorEvent.postureRequested` & `.greetingRequested`, autonomous sit probability/dwell (`sitProbability = 0.30`, `postureDwellDuration = 18.0s`), `.away` sleep (`awaySleepDelay = 30.0s`), cooldown-gated wake/visibility return greeting (`greetCooldown = 240.0s`, `greetReturnAbsenceDuration = 180.0s`), `handleGreetCompleted()`, `reconcileEventDispatch(_:accepted:)`, and `AppDelegate` routing (`+3` `EchoBehaviorTests`, `+1` `EchoAppTests`).
- **`B5.3B` (`112/112` — Completed & Verified This Session):** See §3.3 below for exact files, lines, behavior, and test coverage.

### 3.3 This Session's `B5.3B` Code & Test Changes (Detailed)
- **Preserved `e1007ea9` partial edits in `EchoPresence/Behavior/`:**
  - `Sources/EchoPresence/Behavior/BehaviorTypes.swift`: `BehaviorExpressionSessionState` (`.none`, `.listening`, `.thinking`, `.talking`), bounded timeouts (`maxListeningDuration = 45.0s`, `maxThinkingDuration = 60.0s`, `maxTalkingDuration = 120.0s`), and 5 `BehaviorEvent` cases (`.listeningStarted`, `.thinkingStarted`, `.talkingStarted(intensity:)`, `.talkingIntensityUpdated(intensity:)`, `.expressiveSessionEnded(immediate:)`).
  - `Sources/EchoPresence/Behavior/EchoBehaviorController.swift`: Policy-gated session APIs (`beginListening()`, `beginThinking()`, `startTalking(intensity:)`, `updateTalkingIntensity(_:)`, `stopTalking(immediate:)`, `endExpressiveSession(immediate:)`), `decisionTimer` timeout enforcement, atomic rollback (`SessionDispatchSnapshot` + `reconcileEventDispatch(_:accepted:)`), non-interruptible `.talking` tap resistance, and drag/pause preemption.
- **Completed Coordinator Dispatch (`Sources/EchoPresence/Animation/CharacterAnimationCoordinator.swift`, `L1105–L1122`):**
  - `.listeningStarted` → `enterListen(immediate: false)`
  - `.thinkingStarted` → `enterThink(immediate: false)`
  - `.talkingStarted(let intensity)` → `startTalking(intensity: intensity)`
  - `.talkingIntensityUpdated(let intensity)` → `updateTalkingIntensity(intensity)`
  - `.expressiveSessionEnded(let immediate)` → `guard isReactiveExpressionActive else { return false }; return exitExpressiveToIdle(immediate: immediate)` (preventing late session-end cleanup from overriding active drag/tap/walk/posture animations if already preempted).
- **Completed AppDelegate Wiring (`Sources/EchoApp/AppDelegate.swift`, `L200–L210`):**
  - Wired `.listeningStarted`, `.thinkingStarted`, `.talkingStarted`, and `.expressiveSessionEnded(let immediate)` to `synchronizeRenderPacing(immediate:)` when `accepted`.
  - Kept `.talkingIntensityUpdated` as an intentional pacing no-op (`break`) so rapid talking-intensity updates never cause FPS/timer churn.
- **Added 3 `B5.3B` Tests:**
  - `Tests/EchoPresenceTests/EchoBehaviorTests.swift` (`L605–L791`):
    - `listeningAndThinkingSessionsTimeoutSafetyAndCoordinatorDispatch` (policy gating, idempotency, wander cancellation, timeout expiry, listen → think → end seated restoration, coordinator rejection rollback, drag/lock preemption).
    - `talkingSessionClampingPolicyGateTapResistanceAndDragPreemption` (intensity clamping including `NaN`/out-of-range, re-entrant `startTalking`, tap resistance vs. drag preemption, posture/greet blocking during talk, seated restoration).
  - `Tests/EchoAppTests/EchoAppTests.swift` (`L844–L889`):
    - `appDelegateBehaviorExpressiveSessionsAndPacingIntegration` (end-to-end `AppDelegate` routing across `beginListening`, `beginThinking`, `startTalking`, `updateTalkingIntensity`, `stopTalking(immediate: true)`, and low-power `15 FPS` demotion).
- **Added Persistent Workspace Rule:** `.agents/rules/echo-workflow.md` (`trigger: always_on`).
- **Verification:** `./scripts/verify.sh` passed cleanly: `swift build` (`2.04s`, **`0` warnings**), **`112/112` tests across `16` suites passed in `1.528s`**, `dist/Echo.app` built (`2.04s`), and `codesign --verify --deep --strict dist/Echo.app` returned **`CODESIGN_OK`**.

### 3.4 Exact Test Suite Breakdown (`16` Suites / `112` Tests Verified)

| File | Suites | Tests | Milestones Covered |
| :--- | :---: | :---: | :--- |
| `Tests/EchoAppTests/EchoAppTests.swift` | 2 | 11 | `A1–A13` (5) + `A14` 2C/2D (4) + `B5.3A` (1) + `B5.3B` (1) |
| `Tests/EchoPresenceTests/CharacterAnimationTests.swift` | 1 | 17 | `A5` (5) + `B5.1` (4) + `B5.2A` (4) + `B5.2B` (4) |
| `Tests/EchoPresenceTests/DesktopRendererTests.swift` | 1 | 11 | `A3` (6) + `A14` 2A (2) + `B5.1` (1) + `B5.2A` (1) + `B5.2B` (1) |
| `Tests/EchoPresenceTests/DesktopWindowTests.swift` | 1 | 6 | `A2` (4) + `A14` 2A (2) |
| `Tests/EchoPresenceTests/EchoActivityTests.swift` | 1 | 4 | `A10` |
| `Tests/EchoPresenceTests/EchoBehaviorTests.swift` | 1 | 12 | `A8` (7) + `B5.3A` (3) + `B5.3B` (2) |
| `Tests/EchoPresenceTests/EchoCharacterTests.swift` | 1 | 4 | `A4` |
| `Tests/EchoPresenceTests/EchoContextTests.swift` | 1 | 5 | `A9` |
| `Tests/EchoPresenceTests/EchoInteractionTests.swift` | 1 | 5 | `A7` |
| `Tests/EchoPresenceTests/EchoMemoryCandidateEngineTests.swift` | 1 | 9 | `A13` (8) + `A14` 2B (1) |
| `Tests/EchoPresenceTests/EchoMemoryTests.swift` | 1 | 9 | `A12` (6) + `A14` 2B (3) |
| `Tests/EchoPresenceTests/EchoMovementTests.swift` | 1 | 7 | `A6` |
| `Tests/EchoPresenceTests/EchoPersonalityTests.swift` | 1 | 6 | `A11` |
| `Tests/EchoPresenceTests/PresencePolicyResolverTests.swift` | 1 | 3 | `A10` |
| `Tests/EchoPresenceTests/SettingsStoreTests.swift` | 1 | 3 | `A14` 2A |
| **Total** | **16** | **112** | **`A1`–`A14` + `B5.1`–`B5.3B`** |

### 3.5 Exact `git status -s` Layer Breakdown & Documentation Lag

`HEAD` (`b252ee6`) contains **`A1`–`A12` (`67` tests)**. Everything since `A12` sits in the working tree across **41 staged** (`A `, `M `, `AM`, `MM`), **20 unstaged** (` M`, `AM`, `MM`), and **2 untracked** (`??`) entries:

1. **Purely Staged (`A ` / `M ` — `29` files, from `A13` & `A14` Stages 2A–2C):**
   - `A ` (`17`): `Sources/EchoApp/UI/{SettingsView,SettingsViewModel,SettingsWindowController,StatusBarController}.swift`; `Sources/EchoPresence/Memory/Intelligence/*.swift` (`9` files); `Sources/EchoPresence/Settings/{EchoSettings,SettingsStore}.swift`; `Tests/EchoPresenceTests/{EchoMemoryCandidateEngineTests,SettingsStoreTests}.swift`.
   - `M ` (`12`): `Sources/EchoPresence/{DesktopPanel,DesktopWindowConfiguration,DesktopWindowController}.swift`; `Sources/EchoPresence/Memory/{MemoryCoordinator,MemoryLifecyclePolicy,MemoryRepository,MemoryTypes,SQLiteMemoryStore}.swift`; `Sources/EchoPresence/Rendering/{DesktopRenderer,RenderingConfiguration}.swift`; `Tests/EchoPresenceTests/{DesktopWindowTests,EchoMemoryTests}.swift`.
2. **Staged + Unstaged (`AM` / `MM` — `12` files, `A13`/`A14` staged + `A14 2D`/`B5.1–B5.3B` unstaged):**
   - `AM` (`1`): `Sources/EchoPresence/Rendering/RenderPacingPolicy.swift` (staged `A14 2A`, modified `B5.1–B5.2B`).
   - `MM` (`11`): `Sources/EchoApp/AppDelegate.swift`, `Tests/EchoAppTests/EchoAppTests.swift`, `Tests/EchoPresenceTests/DesktopRendererTests.swift`, plus `8` docs (`ARCHITECTURAL_DECISIONS.md`, `CHANGELOG.md`, `CURRENT_PHASE.md`, `MILESTONES.md`, `ROADMAP.md`, `SESSION_LOG.md`, `TASKS.md`, `TESTING.md` — staged up to `2C`, unstaged `2D` updates; still lagging behind `B5.1–B5.3B`).
3. **Purely Unstaged (` M` — `8` files, from `B5.1`–`B5.3B`):**
   - `Sources/EchoPresence/Animation/{AnimationConfiguration,AnimationTypes,CharacterAnimationActions,CharacterAnimationCoordinator}.swift`
   - `Sources/EchoPresence/Behavior/{BehaviorTypes,EchoBehaviorController}.swift`
   - `Tests/EchoPresenceTests/{CharacterAnimationTests,EchoBehaviorTests}.swift`
4. **Untracked (`??` — `2` entries, added in this session):**
   - `.agents/` (`.agents/rules/echo-workflow.md`)
   - `docs/HANDOFF_IDE_ANALYSIS_AND_B5_3B.md`

> **Documentation Lag Note:** `docs/CURRENT_PHASE.md`, `docs/ROADMAP.md`, `docs/MILESTONES.md`, `docs/SESSION_LOG.md`, `docs/CHANGELOG.md`, `docs/TASKS.md`, and `docs/TESTING.md` currently stop at `A14` (`90/90` tests) and do not yet record `B5.1–B5.3B` (`112/112` tests).

---

## 4. All 10 ChatGPT Share Links (8 Unique Conversations) & `e1007ea9` Antigravity Transcript Analysis

> **Verification Source:** Every URL, timestamp, turn count, user prompt, architectural decision, test count, and completion report below was directly extracted and verified from:
> 1. Live SSR JSON payloads (`?mweb_fallback=1`) of all **10 ChatGPT share URLs** (**8 unique conversations**, 2 duplicate re-shares), and
> 2. The complete prior Antigravity transcript at `/Users/tharun/.gemini/antigravity/brain/e1007ea9-48c6-4d12-98d7-f5ff4af0d2ca/.system_generated/logs/transcript.jsonl` (`2,029` lines) and `transcript_full.jsonl`.

### 4.1 Master Chronological Inventory & Duplicate Map (10 Share URLs / 8 Unique Chats)

| # | Share ID (URL) | Title | Turns | Active Window (UTC) | Duplicate / Re-share Of | PDF Coverage (`Untitled document.pdf`) | Key Role in ECHO History |
| :-: | :--- | :--- | :-: | :--- | :--- | :--- | :--- |
| **1** | `https://chatgpt.com/share/6b06f597-ebd4-83e8-a3a1-310fc6c3d9a4` | *Crazy AI Project Ideas* | 42 | `2026-11-25 12:22–12:35` *(shared 14:49)* | Unique | Listed on p. 21 only (unreadable by ChatGPT) | Origin of ECHO; 8 conceptual phases; pretrained LLM + trainable Behaviour Brain NN + Rapid Learning + RAG; Cursor → Antigravity shift; Steps 1 & 2 prompts |
| **2** | `https://chatgpt.com/share/6b06f5f7-6594-83ee-bd43-1c83f39bd444` | *Crazy AI Project Ideas (1)* | 26 | `2026-11-25 12:35–14:19` *(shared 14:51)* | Unique | Listed on p. 21 only (unreadable by ChatGPT) | Step 2 refinement; Step 3 (`PHASE-A`–`PHASE-P` roadmap); Step 4 (Phase 1 design); Milestones `A1`–`A6` (`A6` prompt at T26) |
| **3** | `https://chatgpt.com/share/6b082d9e-52f8-83ee-b126-9a5e96392e49` | *Continue Shared Conversation* | 33 | `2026-11-25 14:50 – 2026-11-26 05:28` *(shared 13:01)* | Unique | Listed on p. 21 only (unreadable by ChatGPT) | `A7` report → `A8` review → `A9` → `A10` → local training Q&A (M5 24 GB, Ollama, MLX, FAISS) → invented `Phase A–D` naming split → `A11` → `A12` prompt |
| **4** | `https://chatgpt.com/share/6b083058-132c-83ec-a577-44d19ac48ced` | *Continue ECHO Development* | 25 | `2026-11-26 13:01–13:08` *(shared 13:12)* | Unique | Listed on p. 21 only (unreadable by ChatGPT) | `A12` review (`67/67`); `A13` prompt; brief `A13–A22` → `B1–B10` detour corrected back to `Phase A / B / C / D` outline |
| **5** | `https://chatgpt.com/share/6b08534a-a9cc-83ec-85b5-da32c2d574ff` / `https://chatgpt.com/share/6b0e6fb1-9e3c-83ec-90c2-82986b54a9c8` | *Analyze All Phases* | 39 | `2026-11-26 13:14–15:40` *(re-shared 2026-12-01 06:56)* | **`6b0e6fb1` is a re-share of `6b08534a`** (identical T1–T39) | **pp. 21–87** *(plus duplicated refinement prompt pp. 79–81)* | Unverified `Phase A–D` reconstruction (pp. 21–67); `A13` report (`75/75`); `A14` Pre-Implementation Audit (`Option A` vs `Option B`); `A14 Stage 1` Plan → Review → Refined → Approved |
| **6** | `https://chatgpt.com/share/6b0d93eb-3a1c-83e8-9c1e-9d523b77e1c6` / `https://chatgpt.com/share/6b0e6fa2-7144-83e8-bbe5-352a848e8b98` | *Analyze Shared Conversation* | 36 | `2026-11-26 15:42 – 2026-11-29 04:51` *(re-shared 2026-12-01 06:56)* | **`6b0e6fa2` is a re-share of `6b0d93eb`** (identical T1–T36) | **pp. 1–21** *(Stage 2B report/review + Stage 2C prompt + Stage 2D review + PHASE-F prompt)* | `A14` Final Stage 1 → `Stage 2A` (`82/82`) → `Stage 2B` (`86/86`) → `Stage 2C` (`89/89`) → `Stage 2D` (`90/90`, `3.74%` vs `8.00%` CPU, `A14 CLOSED`) → unexecuted `PHASE-F` Step 1 prompt |
| **7** | `https://chatgpt.com/share/6b0e6fc1-b308-83ee-b8e0-a85a1974b46e` | *Analyze Both Conversations* | 38 | `2026-11-30 15:19–16:49` *(shared 2026-12-01 06:57)* | Unique | **pp. 87–116** *(B5.2 audit review → B5.2A → B5.2B → B5.3 audit → B5.3A prompt)* | Pivoted away from `PHASE-F` back to **`B5` Expressive States**; `B5` Audit → **`B5.1` (`95/95`)** → `B5.2` Audit → **`B5.2A` (`100/100`)** → **`B5.2B` (`105/105`)** → `B5.3` Audit → `B5.3A` prompt |
| **8** | `https://chatgpt.com/share/6b1041c5-ef7c-83ee-a546-eccf287b896a` | *Analyze Everything Explained* | 18 | `2026-12-01 06:57 – 2026-12-02 16:03` *(shared 16:05)* | Unique | Not in PDF (created from uploading the 116-page PDF) | User uploaded `Untitled document.pdf` on Dec 2; ChatGPT wrote a 10-part summary while flagging `PHASE-F vs Phase B` and `B5.3A` completion as unresolved due to zero repo access |

### 4.2 Root Cause of the Roadmap Naming Split (`PHASE-A`–`PHASE-P` vs `Phase A–D`)
When the user pasted ChatGPT share links into subsequent ChatGPT sessions (`#3` T1–T6, `#4` T1–T3/T18–T22, `#5` T1–T6, `#6` T1–T5, `#7` T1–T6, `#8` T1–T7), ChatGPT's share-reader plugin returned `"The output of this plugin was redacted."` or only the empty HTML shell. Because ChatGPT could not read `docs/ROADMAP.md` or earlier share links:
- In **`#3` (`6b082d9e` T19–T25)** and **`#5` (`6b08534a` T4–T11, PDF pp. 21–67)**, ChatGPT improvised a 4-phase naming scheme: **Phase A (`A1–A12`), Phase B (`B1–B5`: AI Infrastructure, Pretrained Model, RAG, Learning Pipeline, Fine-Tuning), Phase C (`C1–C5`: Agent/Reasoning/Tools), Phase D (Advanced Intelligence)**.
- In the actual repository (`docs/ROADMAP.md` created in Step 3 of `#2`), the authoritative scheme is **`PHASE-A` through `PHASE-P`**, where **`PHASE-B` = Character Visual & Expressive States (`B1–B5`)** and **`PHASE-F` = AI Backend Foundation**.
- Consequently, after `A14` closed, **`#6` T35** proposed `PHASE-F` (AI Backend), whereas **`#7` T11–T15** deliberately pivoted back to **`B5` Expressive Character States** (`B5.1 → B5.2A → B5.2B → B5.3A → B5.3B → B5.4`) before starting AI backend work.

### 4.3 Conversation-by-Conversation Deep Breakdown (`ChatGPT #1`–`#8`)

#### ChatGPT #1 — `6b06f597-ebd4-83e8-a3a1-310fc6c3d9a4` (*Crazy AI Project Ideas*)
- **Window:** `2026-11-25 12:22:28 – 12:35:32 UTC` (`42` turns)
- **Key User Questions & Prompts:**
  - **T01:** *"i want to make something crazy to make releated to ai or something"*
  - **T06:** *"1"* (selecting **Idea #1: AI Desktop Creature** out of 7 concepts: 1. AI Desktop Creature, 2. AI Civilization, 3. Brain OS, 4. Ghost, 5. AI Detective, 6. Dream Engine, 7. Future Me).
  - **T11:** *"ok wait for the ai agent should we train it or something"*
  - **T15:** *"so we can use neural network or something like that right"*
  - **T19:** *"and also rapid learning along with rag"*
  - **T23:** *"ya add everything architectur and everything in the prompt because i want it to be perfect"*
  - **T27:** *"i dont think the prompt should be like i want it to be like divided inot phases and has well structured explanation and everything so that anitgravity can understand"* (pivoting from a monolithic Cursor spec to a phased **Antigravity** handbook).
  - **T31:** *"no give mme like step by step thing"* (rejecting one giant prompt in favor of sequential Step 1, Step 2, ... prompts).
  - **T35:** *"i think it is not clearly explained"* (requesting a deeper, self-contained **Step 1** architectural discovery prompt).
  - **T39:** *"next"* (requesting **Step 2**).
- **Key Architectural Decisions:**
  1. **Product Identity (T09):** **Project ECHO** — a transparent, borderless macOS desktop entity (not a chatbot window) capable of living on desktop, moving (`walk`, `run`, `sit`, `sleep`), thinking, remembering, talking, perceiving, acting, and reacting.
  2. **Initial 8 Conceptual Phases (T10):** Phase 1 The Body → Phase 2 Behaviour Engine → Phase 3 The Brain → Phase 4 Memory → Phase 5 Voice → Phase 6 Perception → Phase 7 Hands → Phase 8 The Living Entity.
  3. **Training & AI Stack Decision (T13, T17, T21):** Do **not** train a foundation LLM from scratch. Combine a pretrained foundation model (language/reasoning) + **custom trainable `ECHO Behaviour Brain` neural network** (for behavioral state selection/timing/modulation) + **Rapid Learning** (single-interaction preference/feedback extraction without weight retraining) + **RAG** (long-term vector/knowledge retrieval separated from governed personal memory).
  4. **Prompts Generated:** **Step 1** (*Project understanding, technical discovery & architectural groundwork*, T37–T38) and **Step 2** (*Architecture Design & System Boundaries*, T40–T42).

#### ChatGPT #2 — `6b06f5f7-6594-83ee-bd43-1c83f39bd444` (*Crazy AI Project Ideas (1)*)
- **Window:** `2026-11-25 12:35:27 – 14:19:24 UTC` (`26` turns)
- **Key User Actions & Milestones:**
  - **T02:** User uploaded screenshot showing Antigravity completed Step 1 and created the 6 core architecture docs (`ARCHITECTURAL_DECISIONS.md`, `ARCHITECTURE.md`, `DATA_FLOW.md`, `PROJECT_STRUCTURE.md`, `SYSTEM_BOUNDARIES.md`, `TECH_STACK.md`).
  - **T03:** Generated **Step 2 Refinement** (*Architecture validation, refinement & finalization*).
  - **T05:** Generated **Step 3** (*Detailed Development Roadmap & Milestone Planning*), instructing Antigravity to produce `ROADMAP.md` and `MILESTONES.md` (`PHASE-A` through `PHASE-P`).
  - **T07:** Generated **Step 4** (*Phase 1: Desktop Foundation — Detailed Technical Design*, covering window, rendering, character rig, multi-monitor, cursor interaction, settings, and sub-milestones).
  - **T09–T11:** User uploaded screenshot at T10 showing Antigravity updated docs and paused for approval; ChatGPT issued **Step 5 — Begin Milestone A1** (*Application Bootstrap & macOS Lifecycle*).
  - **T12–T13:** User pasted **A1 report** (`verify.sh`, `swift build`, `swift test` `5/5`, `Echo.app` bundling/codesigning); ChatGPT approved A1 and issued **Step 6 — Milestone A2** (*Transparent Desktop Window Foundation*).
  - **T14–T17:** User pasted **A2 Final Report** (`9/9` tests); ChatGPT approved A2 and issued **Step 7 — Milestone A3** (*Rendering Surface & Renderer Foundation*).
  - **T18–T20:** Reviewed **A3** (`15/15` tests, transparent SpriteKit scene, debug test object, Retina scaling, hide-pause) and issued **Step 8 — Milestone A4** (*Character Visual Foundation & Modular Character Rig*).
  - **T21–T23:** Reviewed **A4** (`19/19` tests, modular articulated rig removing temp box) and issued **Step 9 — Milestone A5** (*Character Animation Engine & Natural Idle Behaviour*).
  - **T24–T26:** Reviewed **A5** (`24/24` tests, channel coordinator, priorities, breathing, blinking, head micro-movement) and issued **Step 10 — Milestone A6** (*Desktop Movement & Navigation Foundation*).

#### ChatGPT #3 — `6b082d9e-52f8-83ee-b126-9a5e96392e49` (*Continue Shared Conversation*)
- **Window:** `2026-11-25 14:50:33 – 2026-11-26 05:28:07 UTC` (`33` turns)
- **Key Continuity Failure (T01–T06):** User pasted links `#1` and `#2`; ChatGPT acknowledged it could not read their full contents from the share URLs alone.
- **Milestones Reviewed & Prompted:**
  - **T07–T10:** User pasted **A7 Final Report** (`36/36` tests across 7 suites, `ADR-015`, `EchoInteractionController`, `hitTest` pass-through, `7.0%` CPU, WindowServer `id=923`) + **A8 Implementation Prompt** (indicating A8 was already completed/in-progress). ChatGPT reviewed **A8** (`43/43` tests) and raised 6 scrutiny points (hover starvation, timer races, display transitions across mixed DPI, cooldown from interaction end vs start, time-averaged idle CPU vs `7.2%` snapshot, smooth idle restoration).
  - **T11–T14:** Proposed & prompted **Milestone A9 — Passive Desktop Context Awareness** (`A9.1–A9.3`).
  - **T15–T18:** Reviewed **A9 Final Report** (`48/48` tests across 9 suites, `CODESIGN_OK`, `ADR-017`, `NSWorkspace` bundle-ID classifier, zero `AXUIElement`/URL reading, `7.1%` CPU) and prompted **Milestone A10 — Activity, Attention & Idle Awareness**.
  - **T19–T25 (Crucial AI Strategy & Roadmap Split):**
    - **T19:** *"so from where are we going to train our bot"* → ChatGPT outlined a 5-layer intelligence stack (1. Pretrained Foundation Model, 2. Memory, 3. RAG, 4. Learning Engine, 5. Neural Specialization) running locally on the user's **Apple M5 (24 GB RAM)** Mac via **Ollama**, **Hugging Face**, **Apple MLX / MLX-LM**, and **FAISS** vector retrieval, evaluating small open-weight models (**Qwen, Llama, Gemma, Phi**).
    - **T24–T25:** *"so these are included in the phases right"* → Because it couldn't inspect `#2`'s `PHASE-A`–`PHASE-P` docs, ChatGPT summarized a **`Phase A (A1–A12) / Phase B (B1–B5) / Phase C (C1–C5) / Phase D (D1–D5)`** roadmap, marking **Phase B** as `B1 AI Infrastructure`, `B2 Pretrained AI Model`, `B3 RAG`, `B4 Learning Pipeline`, `B5 Neural Networks & LoRA Fine-Tuning`.
  - **T26–T29:** Reviewed **A10 Final Report** (`55/55` tests across 11 suites, `CGEventSource` scalar inactivity, `PresencePolicyResolver`, `6.1%` settled idle CPU, documented screen-lock limitation) — praising `PresencePolicyResolver` as the key unification — and prompted **Milestone A11 — Personality, Emotional Simulation & Behavioral Depth**.
  - **T30–T33:** Reviewed **A11 Final Report** (`61/61` tests across 12 suites, 7 traits, 4 emotional dimensions with exponential half-life decay, 4 presets, `8.4%` settled idle CPU) and prompted **Milestone A12 — Persistent Memory & Experience System**.

#### ChatGPT #4 — `6b083058-132c-83ec-a577-44d19ac48ced` (*Continue ECHO Development*)
- **Window:** `2026-11-26 13:01:35 – 13:08:09 UTC` (`25` turns)
- **Key Milestones & Roadmap Detour:**
  - **T01–T05:** Linked `#3` (`6b082d9e`); plugin redacted output, but ChatGPT recalled ECHO context from conversation history.
  - **T06–T07:** Reviewed **A12 Final Report** (`67/67` tests across 13 suites, native `SQLite3` `3.51.0` with `0700`/`0600` permissions, `v1->v2` migration, `.corrupt-<timestamp>` quarantine, `ADR-020`, `ZERO_NETWORK_REFERENCES`, `MemoryCoordinator`, `MemoryRetrievalService`, JSON export/import). Recommended a 5-part Cognitive Intelligence sequence next.
  - **T08–T11:** Generated **Milestone A13 — Intelligent Memory Candidate Engine** implementation prompt (deterministic pipeline, zero LLM/embeddings/network).
  - **T12–T25 (Roadmap Correction Exchange):**
    - **T12:** *"still how much steps more"* → ChatGPT proposed **A13–A22** (`10` milestones for V1).
    - **T14:** *"after that"* → ChatGPT proposed **C1–C30** (`Phase C`).
    - **T16:** *"there is no b section ??"* → ChatGPT admitted skipping Phase B and temporarily renamed `A13–A22` to **`B1–B10`**.
    - **T18–T25:** User pasted `#1` (`6b06f597`) and `#2` (`6b06f5f7`), saying *"check these chat also and say correctly"* and *"ok dont miss anything form these ok these are very important for this"*. ChatGPT's plugin failed (`shell only`), so it apologized for inventing `B1–B10`, reverted to the recovered **`Phase A (A1–A12) / Phase B (B1–B5 AI Brain) / Phase C (Agent) / Phase D (Advanced)`** outline, and asked the user to copy/upload the prior chats.

#### ChatGPT #5 — `6b08534a-a9cc-83ec-85b5-da32c2d574ff` / Duplicate `6b0e6fb1-9e3c-83ec-90c2-82986b54a9c8` (*Analyze All Phases*)
- **Window:** `2026-11-26 13:14:13 – 15:40:14 UTC` (`39` turns; re-shared `2026-12-01 06:56 UTC`; corresponds to **PDF pp. 21–87**)
- **Turns T01–T11 (PDF pp. 21–67):** User pasted all 4 links from `#1–#4` (`"analyse and give all the phases with detials"`). Unable to read them, ChatGPT produced the long **unverified `Phase A–D` reconstruction** (including shifted `A3–A10` numbering and `B5 = Fine-Tuning`, `C1–C5`, `D1–D4`).
- **Turns T12–T15:** User pasted **A13 Final Report** (`75/75` tests across 14 suites, `9` files in `Sources/EchoPresence/Memory/Intelligence/`, `EchoMemoryCandidateEngineTests.swift`, sensitive-content rejection + `"[redacted]"` scrubbing, `ADR-021`). ChatGPT updated Phase A to `A1–A13` and explicitly noted `A14` was unspecified.
- **Turns T16–T17 (PDF pp. 67–72):** Generated **A14 Pre-Implementation Architecture & Roadmap Reconciliation** read-only audit prompt.
- **Turns T18–T21:** User pasted the **A14 Pre-Implementation Audit Report** (missing from the PDF!). Key audit findings preserved here:
  - Total Swift codebase: **`10,220` lines across `61` `.swift` files** (`EchoApp`: 5 files / 369 lines; `EchoPresence`: 56 files / 9,851 lines); `75/75` tests across `14` suites; `CODESIGN_OK`; zero `AXUIElement`/`CGEventTap`/`URLSession`/`ScreenCaptureKit`/`AVAudioEngine`.
  - **Critical Roadmap Drift Discovered:** `A1–A13` absorbed major portions of `PHASE-B`, `PHASE-C`, `PHASE-D`, `PHASE-H`, `PHASE-K`, and `PHASE-M (Tier 0)` inside `EchoPresence`, while `NSStatusItem`, `SettingsStore`, SwiftUI Settings, `LSUIElement`, and `PHASE-B`–`PHASE-P` docs were out of sync.
  - ChatGPT chose **Option A (A14 Phase A closure: Settings, Menu Bar, Idle CPU Optimization, Review Queue Governance)** over Option B (`B5` visuals) and issued **A14 Stage 1 Planning Prompt**.
- **Turns T22–T31:** User accidentally uploaded the audit report thrice (`Pasted markdown(3)/(4)/(5).md`) before pasting the actual **Stage 1 Architecture Plan** at T32.
- **Turns T32–T39 (PDF pp. 72–87):**
  - **T32:** **A14 Stage 1 Architecture Plan** (`EchoSettings`, `SettingsStore`, `RenderPacingPolicy`, Schema `v3` `memory_review_queue`, `StatusBarController`, lazy `SettingsView`).
  - **T33–T35:** **Stage 1 Architecture Review** — approved direction in principle, but demanded changes before Stage 2A: (A) never silently evict unresolved `.pending` review items, (B) strict atomic `.approveAsNew` / `.supersedeMatched(explicitUserConfirmed:)` / `.dismiss` & stale target safety, (C) clean launch defaults vs persisted visibility/origin & accessory-mode Settings access.
  - **T36:** **Stage 1 Refinement** (incorporating all 6 refinements).
  - **T37–T39:** **Refined Stage 1 Approval Review** — approved Stage 1 with 1 watchpoint (do not falsely claim application-level adaptive pacing is live in Stage 2A before Stage 2C `AppDelegate` wiring).

#### ChatGPT #6 — `6b0d93eb-3a1c-83e8-9c1e-9d523b77e1c6` / Duplicate `6b0e6fa2-7144-83e8-bbe5-352a848e8b98` (*Analyze Shared Conversation*)
- **Window:** `2026-11-26 15:42:40 – 2026-11-29 04:51:00 UTC` (`36` turns; re-shared `2026-12-01 06:56 UTC`; corresponds to **PDF pp. 1–21** plus **missing Stage 2A/2C/2D artifacts**)
- **Turns T01–T10:** Linked `#5` (`6b08534a`); failed to open link; instructed Stage 1 finalization.
- **Turns T11–T12:** User pasted **A14 Final Stage 1 Architecture & Stage 2A Readiness Specification** (missing from PDF). ChatGPT approved **Stage 2A Implementation Authorization** with 4 safeguards (no double-applied scale, saved origin = window frame origin, hidden/sleep overrides interaction, no weakening of `A1–A13` tests).
- **Turns T13–T16 *(MISSING FROM PDF)* — A14 Stage 2A Final Report & Review:**
  - **Implemented (4 created, 7 modified):** Created `EchoSettings.swift`, `SettingsStore.swift`, `RenderPacingPolicy.swift`, `SettingsStoreTests.swift`; modified `DesktopWindowConfiguration.swift`, `DesktopPanel.swift`, `DesktopWindowController.swift` (opacity `[0.35, 1.0]`, center-anchored scale `[0.65, 1.50]`, `restoreWindowOrigin(_:)`), `RenderingConfiguration.swift` (`idlePreferredFramesPerSecond = 15`, `[5, 30]`), `DesktopRenderer.swift`, `DesktopWindowTests.swift`, `DesktopRendererTests.swift`.
  - **Verification:** `./scripts/verify.sh` passed **`82/82` tests across `15` suites in `0.630s`** (`+7` new tests), `0` warnings, `CODESIGN_OK`, live GUI check (`PID 12146`, `5.1%` CPU, `72000 KB` RSS, `CLEAN_QUIT_OK`).
  - **Review Verdict (T15):** **Stage 2A PASSED & CLOSED** (noting sustained 15 FPS CPU savings remain unverified until Stage 2C/2D); issued **Stage 2B Implementation Authorization**.
- **Turns T17–T20 (PDF pp. 1–13):** **A14 Stage 2B Final Report** (`86/86` tests across `15` suites in `0.688s`, Schema `v3` `memory_review_queue`, `maxPendingReviewItems = 200`, `7d` retention for resolved-only items, re-entrant `BEGIN IMMEDIATE` `performTransaction`, `9` modified files) → **Stage 2B Review** (PASSED) → **Stage 2C Authorization**.
- **Turns T21–T24 *(T22–T24 MISSING FROM PDF)* — Stage 2C Review:**
  - User first accidentally pasted Stage 2B report again (`T21`), then provided **Stage 2C Final Report** (full report preserved in `e1007ea9` `L1218`).
  - **Review Verdict (T23):** **Stage 2C APPROVED FOR CLOSURE** — **`89/89` tests across `16` suites passed in `0.828s`**, `0` warnings, `CODESIGN_OK`, live launch (`PID 14361`, `76384 KB` RSS, `CLEAN_QUIT_OK`), lazy 3-tab `SettingsView`, `StatusBarController` preserving `ApplicationMenuBuilder` 5-item contract, explicit `.ephemeralFallback`, and 6-hour maintenance timer.
- **Turns T25–T28 *(MISSING FROM PDF)* — Stage 2D Authorization:** Full authorization prompt specifying 120s Config A (Adaptive 15 FPS) vs Config B (Fixed 60 FPS) benchmarking at `T+5s, T+15s, T+30s, T+60s, T+120s`, live GUI walkthrough checklist, memory/lifecycle audit, and closure of all 8 `docs/` files (`ADR-022`, etc.).
- **Turns T29–T31 (PDF pp. 13–16):** **A14 Stage 2D Final Review** — **`90/90` tests across `16` suites**, `0` warnings, `CODESIGN_OK`, observed **`3.74%`** mean CPU (`15 FPS`: Run 1 `3.37%`, Run 2 post-fix `4.11%`) vs **`8.00%`** (`60 FPS`: Run 1 `8.10%`, Run 2 `7.89%`) = **`53.3%` observed CPU reduction**, 2 genuine bugs fixed (`onTapReactionCompleted` ordering + `Task`-based `renderDemotionTask`), **Verdict: `A14 — CLOSED`** (retaining caveats on 2 debug-build runs and missing XCUITest automation).
- **Turns T32–T36 (PDF pp. 16–21):** User asked `"give next one"`; ChatGPT acknowledged `B1–B5` vs `PHASE-F` naming distinction and generated **`ECHO — PHASE-F: AI Backend Foundation / Step 1 — Architecture Review, Repository Audit & Implementation Planning`** (read-only prompt; **never executed**).

#### ChatGPT #7 — `6b0e6fc1-b308-83ee-b8e0-a85a1974b46e` (*Analyze Both Conversations*)
- **Window:** `2026-11-30 15:19:40 – 16:49:57 UTC` (`38` turns; shared `2026-12-01 06:57 UTC`; **partially in PDF pp. 87–116**)
- **Turns T01–T16 (Strategic Pivot Away from `PHASE-F`):**
  - User pasted `6b0d93eb` and `6b08534a`; ChatGPT couldn't fetch link contents, so user supplied the Stage 2D Final Report + roadmap context.
  - ChatGPT **explicitly recommended NOT jumping to the AI brain (`PHASE-F`) yet**, and instead returning to finish **`B5 — Expressive Character States`** (`sit`, `sleep`, `greet`, `listen`, `think`, `talk` with intensity).
  - **T15:** Issued **Step 1 — `ECHO — Post-A14 Roadmap Continuation & B5 Specification`** (read-only audit prompt).
- **Turns T17–T19 *(MISSING FROM PDF)* — B5 Audit Review & Stage B5.1 Prompt:**
  - User uploaded Antigravity's `ECHO — B5 Architecture Audit & Implementation Specification` (`e1007ea9` `L1334`).
  - **T17:** ChatGPT approved starting **Stage B5.1 ONLY** (`sit`, `sleep`, posture-aware breathing, neutral restoration hardening, centralized action cleanup, 15 FPS settled pacing) while keeping `EchoBehaviorController`, `AppDelegate`, and UI untouched (deferring the proposed Animation Preview submenu to B5.3/B5.4).
  - **T19:** Issued full **Stage B5.1 Implementation** prompt.
- **Turns T20–T23 *(MISSING FROM PDF)* — Stage B5.1 Completion Report, Review & B5.2 Audit Prompt:**
  - **T20 (`B5.1 Completion Report`):**
    - `AnimationTypes.swift`: `.postureSit`, `.postureSleep`, `.postureSustained` (`rawValue: 25`), `ExpressivePostureState` (`.neutral`, `.sitting`, `.sleeping`).
    - `CharacterAnimationActions.swift`: centralized `ActionKey.allKeys`, `allAnimationTargets(on:)`, `removeAllManagedActions(on:)`, parameterized `startBreathing(...)`, hardened `resetToNeutral`, `restoreWakeVisuals`, `sit` (`sitBodyY = -19.0`, `±0.42 rad` legs, `±0.14 rad` arms, `1.08` shadow X, `0.40s`/`0.32s`), `sleep` (`sleepBodyY = -21.0`, `-0.05 rad` droop, `0.12` eye Y-scale, `0.55` eye/mouth alpha, `0.35` core alpha, `0.55s`/`0.35s`).
    - `CharacterAnimationCoordinator.swift`: `transitionGeneration` guard, `sit` claims `[.body, .legs, .arms, .shadow]` at `.microBehaviour` (`20`) leaving `.head`/`.face` free for gaze & blinking; `sleep` claims all 6 channels at `.postureSustained` (`25`); `postureBeforePause` restoration.
    - `RenderPacingPolicy.swift`: `60 FPS` transitions vs `15 FPS` settled `sit`/`sleep`.
    - **Verification:** `./scripts/verify.sh` passed **`95/95` tests across `16` suites in `1.435s`**, `0` warnings, `CODESIGN_OK`. (`+5` tests across `CharacterAnimationTests.swift` & `DesktopRendererTests.swift`).
  - **T22–T23:** **B5.1 Review** (ACCEPTED; noted live desktop visual validation not performed) + issued read-only **`B5.2 Architecture Audit & Implementation Specification`** prompt.
- **Turns T24–T26 (T25 partially in PDF pp. 87–88):** **B5.2 Architecture Audit Review** (rig occlusion & visor bounds verified; split into `B5.2A` and `B5.2B`) + **Stage B5.2A Implementation Authorization** (full prompt **missing from PDF**).
- **Turns T27–T30 (PDF pp. 88–91, missing B5.2B auth):**
  - **T27:** **Stage B5.2A Completion Report** (`.expressiveGreet` `[6 channels]`, `1.04s` default, `1.65–2.10 rad` wave; `.expressiveListen` `[.body, .head, .arms, .legs, .shadow]`, leaves `.face` unclaimed for blinking, `0.26s` entry; `.expressiveThink` `[6 channels]`, `0.30s` entry, `+0.48 rad` outward right arm avoiding `zPosition` torso occlusion; `suspendedPosture`; **`100/100` tests across `16` suites in `1.741s`**, `0` warnings, `CODESIGN_OK`).
  - **T28–T30:** **B5.2A Completion Review** (ACCEPTED; recorded 2 notes: `greetDuration` bounds `0.85–1.35s` vs audit's `0.95–1.15s`, and visual validation deferred) + **Stage B5.2B Implementation Authorization**.
- **Turns T31–T34 (PDF pp. 91–101):** **Stage B5.2B Completion Report** (`.expressiveTalk` `[.face, .head, .arms]` non-interruptible at `.responsive = 50` preserving A5 `future.talk` contract, `clampTalkIntensity` handling `NaN`/`±Inf`, `talkIntensityDeadband = 0.04`, `talkMinUpdateInterval = 0.055s` with injected monotonic clock & `O(1)` `pendingTalkIntensity` coalescer, persistent `TalkActivityBand` head/arm loops vs `0.065s` envelope tweens, seated talking compatibility, **`105/105` tests across `16` suites in `1.596s`**, 500-update stress test, `CODESIGN_OK`) → **B5.2B Review** (ACCEPTED) → **Stage B5.3 Architecture Audit** prompt.
- **Turns T35–T38 (PDF pp. 101–116):** **Stage B5.3 Architecture Audit** (`105/105` baseline, read-only, proposed 2 sub-stages `B5.3A` & `B5.3B`) → **B5.3 Audit Review** (ACCEPTED with 6 explicit refinements: conservative visible `.away` sleep, behavior intent != animation ownership, greeting deduplication, preserving `future.talk` non-interruptibility, no `B5.3B` APIs yet, no preview UI) + **Stage B5.3A Implementation Prompt**.

#### ChatGPT #8 — `6b1041c5-ef7c-83ee-a546-eccf287b896a` (*Analyze Everything Explained*)
- **Window:** `2026-12-01 06:57:53 – 2026-12-02 16:03:45 UTC` (`18` turns)
- **T01–T07 (`Dec 1`):** User pasted `6b0e6fa2`, `6b0e6fb1`, and `6b0e6fc1` (`"analyse everything and explaine from start to end explaine everything ok"`). ChatGPT identified their titles (`Analyze Shared Conversation`, `Analyze All Phases`, `Analyze Both Conversations`) but could not read their messages and asked the user to export PDFs.
- **T08–T18 (`Dec 2 16:01–16:03 UTC`):** User uploaded the single scrambled **116-page `Untitled document.pdf`**. ChatGPT produced a 10-part consolidated analysis (`Parts 1–10`), explicitly preserving the 5 core architectural rules (Authority Hierarchy, Memory Governance, Separation of Responsibilities, Performance, Privacy) and flagging **3 unresolved gaps** caused by lacking repository access:
  1. Whether `PHASE-F` replaces `Phase B (B1–B5)` or fits a broader original roadmap.
  2. Whether `B5.3A` was actually implemented (PDF stopped at the `B5.3A` prompt).
  3. Missing details from the two un-uploaded conversations (specifically `Phase C/D` definitions and earlier `B5.1`/`Stage 2A`/`Stage 2C` reports).

### 4.4 Prior Antigravity Chat (`e1007ea9-48c6-4d12-98d7-f5ff4af0d2ca`) Deep Breakdown

Total log: **`2,029` lines** (`2026-11-25T12:32:56Z` through `2026-12-03T04:08:15Z` / `09:38:15 IST`).

#### 1. Linear Foundation Execution (`L1–L1316`, `si=0..1316`, `Nov 25 – Nov 28, 2026`)
- **`L1–L89`:** Executed Steps 1–4 (created `docs/` architecture, `ROADMAP.md` `PHASE-A`–`PHASE-P`, `MILESTONES.md`, Phase 1 technical design).
- **`L90–L870`:** Implemented & verified **`A1` (`5/5`) → `A2` (`9/9`) → `A3` (`15/15`) → `A4` (`19/19`) → `A5` (`24/24`) → `A6` (`31/31`) → `A7` (`36/36`) → `A8` (`43/43`) → `A9` (`48/48`) → `A10` (`55/55`) → `A11` (`61/61`) → `A12` (`67/67`)**.
- **`L871–L893` (`2026-11-26 05:41–05:43 UTC`):** User requested `"push to this repo https://github.com/Tharungurusamy/ECHO.git"`. Antigravity committed `A1–A12` locally (`HEAD = b252ee6`, the only git commit in the repository) and configured remote `origin`, but push failed due to missing GitHub credentials.
- **`L894–L950`:** Implemented **`A13`** (`75/75` tests across `14` suites) — files & `A13` docs were staged (`git add`).
- **`L951–L1316`:** Executed **`A14`**: Pre-Implementation Audit (`L1004`/`L1015`) → Stage 1 Plan (`L1056`) → Refined Stage 1 (`L1063`) → Final Stage 1 (`L1072`) → Stage 2A (`L1109`, `82/82`) → Stage 2B (`L1168`, `86/86`) → Stage 2C (`L1218`, `89/89`) → Stage 2D (`L1316`, `90/90` tests across `16` suites, `3.74%` vs `8.00%` CPU, `A14 CLOSED`).

#### 2. Branch 1 — `B5` Expressive States Execution (`L1317–L1680`, `si=1317..1680`, `Nov 30, 2026 15:22–17:19 UTC`)
- **`L1317–L1334`:** `B5 Architecture Audit & Implementation Specification` (read-only audit identifying reset gaps, `ActionKey` cleanup, and pacing hazards).
- **`L1335–L1420`:** **Stage B5.1** implemented (`sit`, `sleep`, `95/95` tests across `16` suites).
- **`L1421–L1458`:** **Stage B5.2 Architecture Audit & Specification** (`41,198` chars; documented `zPosition` torso occlusion for arms and visor bounding constraints).
- **`L1459–L1515`:** **Stage B5.2A** implemented (`greet`, `listen`, `think`, `suspendedPosture`, `100/100` tests).
- **`L1516–L1584`:** **Stage B5.2B** implemented (`startTalking`, `updateTalkingIntensity`, `stopTalking`, `105/105` tests).
- **`L1585–L1605`:** **Stage B5.3 Architecture Audit** (read-only audit splitting `B5.3A` and `B5.3B`).
- **`L1606–L1680` *(MISSING FROM BOTH PDF & ALL CHATGPT CHATS)* — Stage B5.3A Completion Report:**
  - **Modified Files (allowlist only):** `BehaviorTypes.swift` (`BehaviorPostureDirective`, `BehaviorGreetingReason`, `.postureRequested`/`.greetingRequested`, bounded `BehaviorConfiguration`), `EchoBehaviorController.swift` (`activePostureIntent`, `isGreetingActive`, `lastGreetTimestamp`, `sitProbability = 0.30` modulated by `idleDurationMultiplier ∈ [0.75, 1.35]` capped `<= 0.55`, `postureDwellDuration = 18.0s`, visible `.away` sleep after `awaySleepDelay = 30.0s`, wake/return `greet` requiring `absenceSince >= 180.0s` + `greetCooldown = 240.0s`, `reconcileEventDispatch`, `handleGreetCompleted`), `CharacterAnimationCoordinator.swift` (kept `.ambientCueTriggered` `.idle`-only, routed `.postureRequested`/`.greetingRequested` while guarding `!= .animating(.expressiveTalk)`), `AppDelegate.swift` (routed events with acceptance reconciliation, synced `RenderPacingPolicy`, wired `onGreetCompleted`), `EchoBehaviorTests.swift` (+3 tests), `EchoAppTests.swift` (+1 integration test).
  - **Verification:** Focused suites (`37` tests in 4 suites, `0.915s`); full `./scripts/verify.sh` passed **`109/109` tests across `16` suites in `1.529s`**, `0` warnings, `CODESIGN_OK`.

#### 3. Checkpoint Rewind / Branch 2 — Medical App Question, PDF/Link Reconciliation & Partial `B5.3B` (`L1681–L2029`, `Dec 2–3, 2026`)
At **`L1681`** (`2026-12-02T15:38:10Z`), the conversation rewound/branched from `si=1316` (post-A14) back to `si=1317`, which is why the Dec 2–3 turns initially lacked awareness of Branch 1's `B5.1–B5.3A` reports until inspecting the workspace and links:

1. **Medical / Fitness App Question (`L1681–L1692`, `Dec 2 15:38–15:52 UTC`):**
   - **User (`L1681`):** *"i am planning on making a medical or something like a fitness app can we use echo for that"*
   - **Antigravity (`L1690`):** Explained ECHO transfers well for a **Mac desk-wellness companion** (reusing `A12–A13` routine memory, `A10` sedentary/break awareness, and `A2–A11`/`A14` companion UX), but **cannot** directly serve as an iOS/watchOS fitness tracker or clinical medical app out of the box because:
     1. `Package.swift` targets `.macOS(.v15)` with `AppKit`/`CGEventSource` (no iOS/watchOS, no `HealthKit`).
     2. `MemorySignalAnalyzer.swift` (`L30–40`) and `MemoryCandidateEligibilityPolicy.swift` (`L20–22`) explicitly reject `"sensitive.health_medical"` keywords (`"diagnosis"`, `"medication"`, `"blood pressure"`, `"diabetes"`, `"depression"`, `"anxiety"`, etc.) and scrub them to `"[redacted]"`.
     3. `ADR-020` relies on macOS `0700`/`0600` POSIX permissions + FileVault and unencrypted JSON export, whereas clinical/medical apps require app-level encryption (`CryptoKit`/`SQLCipher`), HIPAA/GDPR governance, audit trails, and medical non-diagnosis guardrails.
   - **User (`L1691`):** *"no we can use this for that right by modifieng it for the app i am not going to change this echo ok i am planning to finish it completly and then make a copy of it planning to modify it"*
   - **Antigravity (`L1692`):** Confirmed finishing ECHO completely first and then **copying/forking** it works well: `Memory/`, `Personality/`, `SpriteKit` character nodes, and the future `PHASE-F+` `echo_core` backend copy directly; in the fork, the user would replace the `sensitive.health_medical` rejection rule with consented health/fitness categories, swap `AppKit` for `SwiftUI` + `HealthKit` if targeting iOS/watchOS, and add `SQLCipher`/`CryptoKit` + HIPAA/audit controls if clinical.

2. **Replacing ChatGPT with Antigravity & Reconciling PDF + Links (`L1693–L1973`, `Dec 2–3`):**
   - **`L1693`:** User stated: *"ok now i am planning to use you insted of chatgpt for prompting and planning echo i have complete plan what can you do"*.
   - **`L1695`:** User uploaded the 116-page `Untitled_document.pdf` (*"this has complete plan along with some chatgpt link and the plan is somewhat shuffeled in it so organize it properly ok"*).
   - **`L1716`:** User asked Antigravity to cross-check `README.md` and project docs (`L1736` reconciled `PHASE-A`–`PHASE-P`).
   - **`L1737` & `L1745`:** User pasted links `6b1041c5`, `6b0e6fa2`, `6b0e6fb1`, and `6b0e6fc1`. Antigravity spawned 4 browser subagents (`bc0e4d1f`, `f0cea0cc`, `feb70c4f`, `0717ddb2`); `bc0e4d1f` finished cleanly, while the other 3 hit server restarts (`2026-12-02T16:27:58Z`, `2026-12-03T02:20:22Z`, `02:24:24Z`) and post-restart `webview_browser` regressions, though enough was captured in `e1007ea9/scratch/link1_dump.txt`–`link3_dump.txt` and `pdf_dump.txt` for Antigravity to synthesize the timeline (`L1969`, `L1973`). Context compacted at `L1830` (`Dec 3 02:53Z`).

3. **Final Action Before Current Session (`L1974–L2029`, `Dec 3 09:28–09:38 IST`):**
   - **`L1974`:** User asked *"so you have evrything right can we move forward"*.
   - **`L1986` (`09:29:52 IST`):** Antigravity ran `./scripts/verify.sh` on the working tree (`B5.3A` state: **`109/109` tests across `16` suites in `1.664s`**, `CODESIGN_OK`) and asked whether to begin `B5.3B` and whether to commit `A13–A14`/`B5.1–B5.3A` first.
   - **`L1987` (`09:30:50 IST`):** User replied *"see follow those steps and go one step at a time and give me reports after finishing each stepa"*.
   - **`L1988–L2029` (`09:30:50 – 09:38:15 IST`):** Antigravity started **`Stage B5.3B`**, completed Step 1 (`Audit B5.3A behavior and coordinator code`), started Step 2 (`Implement BehaviorTypes and controller sessions`), edited `Sources/EchoPresence/Behavior/BehaviorTypes.swift` (`L2017`) and `Sources/EchoPresence/Behavior/EchoBehaviorController.swift` (`L2018–L2029`), and **stopped mid-step at `L2029`**, leaving `CharacterAnimationCoordinator.swift`, `AppDelegate.swift`, and `B5.3B` tests incomplete (which were completed and verified in the current session).

### 4.5 Missing PDF Artifacts — Complete Recovery Index

| Artifact Missing / Truncated in 116-Page PDF | Where Full Content Was Recovered | Key Facts Restored |
| :--- | :--- | :--- |
| **A14 Pre-Implementation Audit Report** | ChatGPT `#5` (`6b08534a` T18) & `e1007ea9` `L1004`/`L1015` | `10,220` Swift LOC across `61` files; `75/75` tests; `PHASE-A`–`PHASE-P` drift; Option A vs Option B |
| **A14 Final Stage 1 Spec & Stage 2A Auth** | ChatGPT `#6` (`6b0d93eb` T11–T12) & `e1007ea9` `L1072` | 9 locked constraints + 4 Stage 2A safeguards |
| **A14 Stage 2A Final Report & Review** | ChatGPT `#6` (`6b0d93eb` T13–T15) & `e1007ea9` `L1109` | `EchoSettings`, `SettingsStore`, `RenderPacingPolicy`, `82/82` tests (`15` suites, `0.630s`) |
| **A14 Stage 2B Report §16+ (truncated p. 4)** | `e1007ea9` `L1168` | Complete `9`-file diff, `86/86` tests (`15` suites, `0.688s`), `CODESIGN_OK` |
| **A14 Stage 2C Final Report & Review** | `e1007ea9` `L1218` + ChatGPT `#6` (`6b0d93eb` T23) | `StatusBarController`, lazy 3-tab `SettingsView`, `.ephemeralFallback`, `89/89` tests (`16` suites, `0.828s`) |
| **A14 Stage 2D Authorization Prompt** | ChatGPT `#6` (`6b0d93eb` T28) | Exact 120s benchmark protocol, GUI checklist, `ADR-022` & 8-doc closure rules |
| **B5 Architecture Audit & B5.1 Auth/Report/Review** | `e1007ea9` `L1334`, `L1420` + ChatGPT `#7` (`6b0e6fc1` T17–T22) | `.postureSit` (`-19.0`), `.postureSleep` (`-21.0`), `.postureSustained = 25`, `ActionKey.allKeys`, **`95/95` tests** (`1.435s`) |
| **B5.2 Audit Prompt, Report & B5.2A Auth** | ChatGPT `#7` (`6b0e6fc1` T22, T25) & `e1007ea9` `L1458` | Visor bounds, arm `zPosition` occlusion fix, split into `B5.2A` + `B5.2B` |
| **B5.2B Implementation Authorization** | ChatGPT `#7` (`6b0e6fc1` T29) | Exact `clampTalkIntensity` truth table, `0.04` deadband, `0.055s` clock throttle, `A5` `future.talk` non-interruptibility |
| **B5.3A Completion Report** | **`e1007ea9` `L1680` ONLY** *(absent from both PDF & ChatGPT `#7`)* | `sitProbability = 0.30`, `18.0s` dwell, `30.0s` `.away` sleep delay, `180s` absence / `240s` greet cooldown, **`109/109` tests** (`16` suites, `1.529s`) |

---

## 5. Properly Ordered Reconstruction of the 116-Page PDF (Scrambled Blocks → Chronological Eras 1–6, Gaps, Truncations & Conflicts)

> **Source Verified:** `media_1796271801646_c3dd0dfe.pdf` (identical to `media_1796271887779_a17e83ee.pdf`, MD5 `e2535dff17fc59353b1b21a3e747eeaf`, `1,059,330` bytes, `116` pages, `167,421` extracted characters).

### 5.1 Scrambled Physical Layout vs. True Chronological Order

The 116-page PDF is not in chronological order. It was assembled from four scrambled blocks of ChatGPT threads, pasted markdown cards (`Pasted markdown(1).md`, `Pasted markdown(4).md`), and Antigravity completion/audit reports:

#### Physical Page Blocks (As Printed in the PDF)

| Physical Block | PDF Page Range | Actual Contents in Physical Order | True Chronological Era |
| :--- | :--- | :--- | :--- |
| **Block 1** | **pp. 1–21** *(mid-page)* | `A14 Stage 2B Final Report` → `A14 Stage 2B review` → `A14 Stage 2C Implementation Authorization` → `Pasted markdown(1).md` (`A14 Stage 2D Final Review`) → `give next one` (`PHASE-F` Step 1 Review Prompt) | **Era 4** (pp. 1–16) & **Era 5** (pp. 16–21) |
| **Block 2** | **pp. 21** *(mid)* **– 67** *(mid)* | 4 ChatGPT share URLs + user prompt `"analyse and give all the phases with detials"` + `ECHO — Complete Development Roadmap & Phase-by-Phase Architecture` (`Phase A–D`) | **Era 1** (Oldest — Post-A12) |
| **Block 3** | **pp. 67** *(mid)* **– 87** *(mid)* | `next prompt` (`A14: Pre-Implementation Architecture & Roadmap Reconciliation`) → `A14 Stage 1 Architecture Plan` → `Stage 1 Review` → `Stage 1 Architecture Review & Refinement` *(duplicated twice)* → `Stage 1 Refined Architecture & Staged Boundaries` → `Refined Stage 1 Approval Review` | **Era 2** (pp. 67–72) & **Era 3** (pp. 72–87) |
| **Block 4** | **pp. 87** *(mid)* **– 116** *(end)* | `Pasted markdown(4).md` (`B5.2 Architecture Audit Review` + `Authorize Stage B5.2A`) → `B5.2A Completion Report` → `B5.2A Completion Review` → `B5.2B Completion Report` → `B5.2B Completion Review` → `B5.3 Architecture Audit` prompt → `B5.3 Architecture Audit` report → `B5.3 Audit Review` + `B5.3A Implementation` prompt → `What happens after B5.3A` | **Era 6** (Newest — Post-A14 `PHASE-B` `B5.2–B5.3A`) |

#### True Chronological Sequence (Reordered Map)
1. **Era 1 — Post-A12 Master Roadmap Reconstruction (`pp. 21–67`)**
   - `1.1` User prompt with 4 ChatGPT share URLs (`p. 21`)
   - `1.2` ChatGPT Roadmap Reconstruction: `ECHO — Complete Development Roadmap & Phase-by-Phase Architecture` (`pp. 21–67`)
2. **Era 2 — Post-A13 / Pre-A14 Audit Prompt (`pp. 67–72`)**
   - `2.1` `next prompt`: `ECHO — A14: Pre-Implementation Architecture & Roadmap Reconciliation` (`pp. 67–72`)
3. **Era 3 — Milestone A14 Stage 1 Planning, Review, Refinement & Approval (`pp. 72–87`)**
   - `3.1` `ECHO — Milestone A14 Stage 1 Architecture Plan` (`Option A`) (`pp. 72–75`, truncated at §3.3)
   - `3.2` `ECHO A14 — Stage 1 Architecture Review` (`pp. 75–78`)
   - `3.3` `ECHO — A14 Stage 1 Architecture Review & Refinement` — Rich Text (`pp. 79–80`) & Raw Markdown Duplicate (`pp. 80–81`)
   - `3.4` `ECHO — A14 Stage 1 Refined Architecture & Staged Boundaries` (`pp. 81–86`, truncated at §3)
   - `3.5` `ECHO A14 — Refined Stage 1 Approval Review` (`pp. 86–87`)
4. **Era 4 — Milestone A14 Stages 2B–2D Implementation & Closure (`pp. 1–16`)**
   - `4.1` `ECHO — A14 Stage 2B Final Report` (`pp. 1–4`, truncated at §16)
   - `4.2` `ECHO — A14 Stage 2B review` (`pp. 4–5`)
   - `4.3` `ECHO — A14 Stage 2C Implementation Authorization` (`pp. 5–13`)
   - `4.4` `Pasted markdown(1).md` — `ECHO — A14 Stage 2D Final Review` (`pp. 13–16`)
5. **Era 5 — Post-A14 Fork 1: `PHASE-F` Review Prompt (`pp. 16–21`)**
   - `5.1` `give next one`: `ECHO — PHASE-F: AI Backend Foundation / Step 1 — Architecture Review, Repository Audit & Implementation Planning` (`pp. 16–21`)
6. **Era 6 — Post-A14 Fork 2: `PHASE-B` Expressive Animation States `B5.2–B5.3A` (`pp. 87–116`)**
   - `6.1` `Pasted markdown(4).md` — `ECHO — B5.2 Architecture Audit Review` & `Authorize Stage B5.2A` (`pp. 87–88`)
   - `6.2` `ECHO — Stage B5.2A Completion Report` (`pp. 88–91`)
   - `6.3` `ECHO — B5.2A Completion Review` (`p. 91`)
   - `6.4` `ECHO — Stage B5.2B Completion Report` (`pp. 91–95`)
   - `6.5` `ECHO — B5.2B Completion Review` & `ECHO — Stage B5.3 Architecture Audit` Prompt (`pp. 95–101`)
   - `6.6` `ECHO — Stage B5.3 Architecture Audit` Report (`pp. 101–105`, truncated at §7)
   - `6.7` `ECHO — B5.3 Architecture Audit Review`, `Antigravity implementation prompt — B5.3A`, & `What happens after B5.3A` (`pp. 105–116`)

### 5.2 Detailed Chronological Walkthrough (Eras 1–6: Every Document, Spec, Metric & Guardrail)

#### Era 1 — Post-A12 Master Roadmap Reconstruction (`pp. 21–67`)

##### `1.1` User Prompt & 4 ChatGPT Share Links (`p. 21`)
- **User Prompt:** `"analyse and give all the phases with detials"` following four ChatGPT share URLs:
  1. `https://chatgpt.com/share/6b06f5f7-6594-83ee-bd43-1c83f39bd444`
  2. `https://chatgpt.com/share/6b082d9e-52f8-83ee-b126-9a5e96392e49`
  3. `https://chatgpt.com/share/6b083058-132c-83ec-a577-44d19ac48ced`
  4. `https://chatgpt.com/share/6b06f597-ebd4-83e8-a3a1-310fc6c3d9a4`
- **Processing Metadata:** `"Worked for 2m 2s"`.

##### `1.2` `ECHO — Complete Development Roadmap & Phase-by-Phase Architecture` (`pp. 21–67`)
- **Type:** ChatGPT roadmap reconstruction.
- **Critical Caveat Explicitly Stated (`p. 21`):** ChatGPT failed to read the four shared links (`"I attempted to access the four shared conversations, but the shared-chat content isn't accessible to me through the available access route"`). It therefore reconstructed ECHO from in-thread context (`A2`, `A11`, `A12`), explicitly warning that Phases `B–D` are elaborations of headings rather than verified decisions from those links.
- **Reported Baseline Metrics (`pp. 22–31`):**
  - `A1` (macOS application bootstrap): `5/5` tests passed.
  - `A2` (Transparent desktop window foundation): `9/9` Swift Testing cases passed.
  - `A11` (Personality, emotional simulation and behavioral depth): Completed, integrated with `PresencePolicyResolver` and `EchoBehaviorController`. Guardrail: personality/emotion cannot override visibility, interaction, sleep, lock, context, or activity constraints.
  - `A12` (Persistent memory foundation): Completed (`67/67` tests passed, signed build, `ADR-020`, local SQLite, deterministic retrieval, no network dependency).
- **Reconstructed `Phase A–D` Hierarchy in This Document:**
  - **Phase A — Foundation (`A1–A12`, `pp. 22–31`):** Lists `A1–A12`, but shifts/compresses `A3–A10` (see §5.4 on Conflicts) and lacks `A13` and `A14`.
  - **Phase B — AI Brain (`B1–B5`, `pp. 31–57`):**
    - `B1 — AI Infrastructure & Brain Architecture` (`pp. 31–36`): AI orchestration, model abstraction (local + remote LLMs), request lifecycle/cancellation/timeouts/retries, modular context assembly, mock-model tests.
    - `B2 — Pretrained AI Model Integration` (`pp. 36–41`): Model provider adapter, multi-turn conversation engine, personality prompt integration (separate from system authority), streaming/latency, failure handling.
    - `B3 — Retrieval-Augmented Generation (RAG)` (`pp. 41–46`): Knowledge ingestion, document processing/versioning, configurable chunking, embeddings, hybrid semantic+keyword retrieval, attribution, evaluation.
    - `B4 — Learning Pipeline & Adaptive Knowledge` (`pp. 46–52`): Structured learning events (`Preference`, `Correction`, `Fact`, `Context`, etc.), candidate extraction, confidence/validation, learning policy (never bypasses presence policy/authority), auditability/reversibility.
    - `B5 — Fine-Tuning & Model Adaptation` (`pp. 52–57`): Training data pipeline, dataset quality scoring/dedup/privacy filtering, reproducible training/versioning/rollback, baseline vs. fine-tuned evaluation, research into LoRA/PEFT/continual learning.
  - **Phase C — Agent, Reasoning & Tool Execution (`C1–C5`, `pp. 57–67`):** *(Explicitly flagged as proposed numbering, `p. 57`)*
    - `C1 — Reasoning & decision architecture` (`pp. 57–60`): Structured task/goal/constraint interpretation, reasoning separate from execution.
    - `C2 — Planning & task decomposition` (`pp. 60–61`): Subtasks, DAG dependencies, plan validation/revision, persisted task state.
    - `C3 — Tool system & capability registry` (`pp. 61–63`): Schema-validated, permission-checked, risk-leveled tool interfaces (`Information`, `Files`, `System`, `Applications`, `Productivity`, `Development`, `Communication`, `Desktop`).
    - `C4 — Agent execution engine` (`pp. 64–66`): Step/time/resource limits, permission checks, user approval, interruption/cancellation.
    - `C5 — Feedback, reflection & self-evaluation` (`pp. 66–67`): Outcome evaluation and plan revision; explicitly does **not** modify model weights automatically.
  - **Phase D — Advanced Intelligence (`p. 22`):** Listed in master overview only; not elaborated in `pp. 22–67`.

#### Era 2 — Post-A13 / Pre-A14 Audit Prompt (`pp. 67–72`)

##### `2.1` `next prompt` → `ECHO — A14: Pre-Implementation Architecture & Roadmap Reconciliation` (`pp. 67–72`)
- **Type:** Read-only pre-implementation audit prompt issued after `A13 — Memory Candidate Intelligence` was completed.
- **Core Objective:** Inspect the entire codebase and docs (`A1–A13`, `A12/A13` memory layer, `ROADMAP.md`, `MILESTONES.md`, `CURRENT_PHASE.md`, `TASKS.md`, `CHANGELOG.md`, `TESTING.md`, `SESSION_LOG.md`, ADRs) to determine whether `A14` is formally defined and reconcile `Phase A–D` without inventing requirements.
- **Key Guardrails:**
  - Strictly read-only (`NO implementation`, `NO refactoring`, `NO UI additions`, `NO milestone skipping`, `NO invented roadmap requirements`).
  - Verify actual code/tests vs. docs rather than trusting documentation.
  - Classify every finding into: `VERIFIED`, `DOCUMENTED BUT NOT VERIFIED`, `UNVERIFIED`, `PROPOSED`, `DEFERRED`, or `BLOCKED`.
  - Clearly label any proposed breakdowns as `PROPOSALS`, not existing decisions.

#### Era 3 — Milestone A14 Stage 1 Planning, Review, Refinement & Approval (`pp. 72–87`)

##### `3.1` `ECHO — Milestone A14 Stage 1 Architecture Plan` (`Option A`, `pp. 72–75`)
- **Type:** Antigravity Stage 1 architecture plan (`Stage 1 — Architecture Planning ONLY`, zero files modified).
- **Title & Scope:** `Option A: Phase A Closure, Power Efficiency & Memory Operational Hardening`.
- **Prerequisite Baseline:** `A1–A13` (`75/75` tests across `14` suites; `0` compiler warnings).
- **Key Guardrails (`§1`):**
  - Preserve `A1–A13` contracts: `ApplicationMenuBuilder` keeps its 5-item app menu; `AppDelegate()` default launch stays visible, `.floating`, `.balanced`, resting, `activityMonitor.isMonitoring == true`.
  - Privacy & Offline boundaries: Zero network calls, zero TCC prompts (`AXUIElement` / Screen Recording / Input Monitoring), zero `CGEventTap`, zero automatic logging of user text.
  - Zero Idle Waste: Lazy SwiftUI windows/sheets; dynamic render pacing; coarse coalesced maintenance timer (`isolated deinit`).
  - Pure Domain Testability: Deterministic Swift Testing via injected `UserDefaults` suites, clocks, and protocols (no `XCUITest`).
- **Target Component Topology (`§2`):**
  - `EchoPresence`: `EchoSettings` & `SettingsStore` (in `EchoPresence/Settings/`), `DesktopWindowConfiguration` (`opacity` `[0.35, 1.0]`, `characterScale` `[0.65, 1.50]` scaling base `240` → `[156, 360]`), `DesktopWindowController`, `RenderingConfiguration`, `DesktopRenderer`, `RenderPacingPolicy`, `MemoryTypes` (Schema v3), `MemoryRepository`, `SQLiteMemoryStore` (`v2 -> v3`), `MemoryCoordinator`, `MemoryCandidateEngine`.
  - `EchoApp`: `AppDelegate`, `UI/StatusBarController.swift`, `UI/SettingsWindowController.swift`, `UI/SettingsView.swift`.
- **Subsystem Designs (`§3`):**
  - `§3.1` `EchoSettings` (`11` persisted properties, defaults matching `A1–A13`, `personalityPreset` persisted instead of transient `EmotionalState` since `emotionHalfLifeSeconds = 90.0s`, screen-safe `savedWindowOrigin` clamping via `ScreenGeometry`, `menuBarOnlyMode` syncing `NSApp.setActivationPolicy(.accessory vs .regular)`).
  - `§3.2` `StatusBarController` (injects `StatusItemProviding`, SF Symbol template icon with `"ECHO"` fallback, status header, show/hide, pause/resume, reposition, Personality & Window Level submenus, toggles, `"Settings & Memory… (N Pending)"`, Quit) & lazy 3-tab SwiftUI `SettingsView` (`Presence`, `Behavior`, `Memory`).
  - `§3.3` `RenderPacingPolicy` (`.paused`, `.lowPowerIdle` at `15 FPS`, `.responsive` at `60 FPS`, addressing current `5.6%–8.4%` idle CPU at fixed `60 FPS`).
- **Truncation:** Cut off mid-sentence on `p. 75` inside `§3.3` (`onSystemSleepSuspensionChanged i…`).

##### `3.2` `ECHO A14 — Stage 1 Architecture Review` (`pp. 75–78`)
- **Type:** ChatGPT review of Stage 1 Plan.
- **Verdict:** Conditionally approves architecture direction, **blocks Stage 2A** until 5 areas are refined:
  1. **Review queue overflow (`§2A`):** Rejects silent eviction of pending items in the 200-item cap; requires removing only old resolved/dismissed items and returning an explicit capacity rejection + diagnostics when full of `.pending`.
  2. **Review approval & provenance (`§2B`):** Clarify `.approveAsNew` (via authoritative APIs, no duplicates), `.supersedeMatched` (explicit user confirmation, atomic), `.explicitUser` protection, `.dismiss` (no memory mutation), and deleted/archived/changed matched target handling.
  3. **Settings & launch invariants (`§2C`):** Distinguish clean-launch defaults vs. persisted preferences, define visibility persistence, prevent off-screen coordinates, keep Settings accessible in menu bar-only mode.
  4. **Render pacing methodology (`§2D`):** 15 FPS idle / 60 FPS responsive (idle configurable `[5, 30]`); do **not** assume `< 2%` CPU without real sustained idle measurements.
  5. **Stage 2C scope control (`§2E`):** No UI feature expansion beyond approved Settings/Memory review; verify A12 import/export/clear APIs first.
- **Four Design Decisions Confirmed (`p. 78`):** `15 FPS` default idle; `menuBarOnlyMode = false` initially; `Schema v3` in existing SQLite DB; review interface inside Settings Memory tab (no unsolicited popup).

##### `3.3` `ECHO — A14 Stage 1 Architecture Review & Refinement` (`pp. 79–81`, Duplicated)
- **Type:** Prompt sent to Antigravity requiring 6 numbered refinements (`1. Memory Review Queue Capacity Safety`, `2. Memory Review Resolution Integrity`, `3. Settings & Launch Invariants`, `4. Render Pacing Verification`, `5. Stage 2C Scope Control`, `6. Stage 2A Implementation Boundary`).
- **Strict Stage 2A Boundary (`§6`):** Strictly limited to `EchoSettings`, `SettingsStore`, window appearance/scaling controls, safe origin restoration, `RenderPacingPolicy`, `RenderPacingConfiguration` changes, `DesktopRenderer` pacing integration, and Stage 2A tests. **Zero** `2B/2C/2D` or `A12/A13` memory changes.
- **Verbatim Duplicate:** Appears twice back-to-back: formatted rich text on `pp. 79–80` (with 2-sentence ChatGPT verdict trailer at `p. 80` middle) and raw markdown (`# ECHO — ...`) on `pp. 80–81`.

##### `3.4` `ECHO — A14 Stage 1 Refined Architecture & Staged Boundaries` (`pp. 81–86`)
- **Type:** Antigravity refined Stage 1 specification (zero files modified).
- **Specifications Incorporated:**
  - **Refinement #1 (`pp. 82–83`):** `maxPendingReviewItems = 200` (`[10, 2_000]`), `resolvedReviewRetentionAge = 7 * 86_400` (`[60s, 365d]`), sensitive/dryRun rejected first, in-place deduplication on `(proposedCategory, normalizedContent)`, resolved-only pruning, `.rejectedCapacityFull(limit:pendingCount:)`, `reviewQueueDiagnostics` + `MemoryReasonCode.reviewQueueCapacityFull`.
  - **Refinement #2 (`pp. 83–85`):** `performTransaction<T>(_ work: () throws -> T)` on `MemoryRepository` (`SQLiteMemoryStore` re-entrant `transactionDepth` with `BEGIN IMMEDIATE` / `SAVEPOINT`; `InMemoryMemoryStore` dictionary snapshots). Pre-flight staleness validation (`reviewItemNotFound`, `reviewItemAlreadyResolved`, `staleReviewTarget` if deleted/non-active/`updatedAt > createdAt`). Exact transactional semantics for `.approveAsNew`, `.supersedeMatched(explicitUserConfirmed:)` (throws `explicitConfirmationRequired` if false; atomic `.superseded` + `.supersedes` link), and `.dismiss`.
  - **Refinement #3 (`pp. 85–86`):** Clean-launch defaults (`EchoSettings.default`) match `A1–A13` verbatim; corrupt/missing `UserDefaults` falls back to `.default`; test isolation via `UserDefaults(suiteName:)`.
- **Truncation:** Cut off mid-word on `p. 86` inside `§3` (`Visibility Persistence: Only when the user explicitl…`).

##### `3.5` `ECHO A14 — Refined Stage 1 Approval Review` (`pp. 86–87`)
- **Type:** ChatGPT approval of Stage 1.
- **Verdict:** All 6 refinements approved. Stage 1 marked **Completed and reviewed**. Authorizes **Stage 2A only** next (`EchoPresence` + tests strict allowlist; must distinguish functional renderer pacing support in 2A from full application-level adaptive pacing in 2C/2D).
- **Approved Roadmap Sequence (`p. 87`):** `Stage 1` (Completed) → `Stage 2A` (Next, awaiting separate prompt) → `Stage 2B` → `Stage 2C` → `Stage 2D`.

#### Era 4 — Milestone A14 Stages 2B–2D Implementation & Closure (`pp. 1–16`)

*(Note: Stage 2A prompt/report/review are absent from the PDF; the PDF jumps into Stage 2B at Page 1.)*

##### `4.1` `ECHO — A14 Stage 2B Final Report: Memory Operational Hardening` (`pp. 1–4`)
- **Type:** Antigravity Stage 2B completion report (`STAGE 2B COMPLETE — VERIFIED`).
- **Scope & Files (`0` created, `9` modified inside `Memory/`, `Memory/Intelligence/`, and `Tests/EchoPresenceTests/`):**
  - `MemoryTypes.swift`, `MemoryRepository.swift`, `SQLiteMemoryStore.swift`, `MemoryLifecyclePolicy.swift`, `MemoryCoordinator.swift`, `MemoryIntelligenceTypes.swift`, `MemoryCandidateEngine.swift`, `EchoMemoryTests.swift`, `EchoMemoryCandidateEngineTests.swift`.
  - Confirmed `AppDelegate.swift`, `docs/`, and pre-existing uncommitted A13/2A files preserved untouched.
- **Key Technical Implementation:**
  - **Schema v3 (`MemoryConfiguration.currentSchemaVersion = 3`):** Added `memory_review_queue` table (`matched_record_id TEXT REFERENCES memories(id) ON DELETE SET NULL`, `idx_review_queue_resolution`, `idx_review_queue_pending_norm`, `PRAGMA user_version = 3`) with non-destructive `v0 -> v1 -> v2 -> v3`, `v1 -> v2 -> v3`, and `v2 -> v3` migrations.
  - **Atomic Transactions (`performTransaction`):** Re-entrant `inTransaction(db:)` in `SQLiteMemoryStore` (depth `0` = `BEGIN IMMEDIATE`, depth `> 0` = `SAVEPOINT echo_sp_<depth>`) and 3-dictionary snapshot rollback in `InMemoryMemoryStore`.
  - **Review Queue & Privacy:** `maxPendingReviewItems = 200` (`[10, 2_000]`), non-evicting `.pending`, resolved-only pruning past `resolvedReviewRetentionAge` (`7` days), privacy-gated hook in `MemoryCandidateEngine.processText(_:dryRun:enqueuePendingReview:)` after `guard eligibility.isEligible` so sensitive/temporary/uncertain `[redacted]` items never enter `memory_review_queue`.
- **Verification Metrics (`pp. 3–4`):**
  - `./scripts/verify.sh` build: `1.07s`.
  - **Tests:** **`86/86` tests across `15` suites passed in `0.688s`** (`0` failures, `0` skipped; updated v1 upgrade check to v3 + added 4 new tests).
  - **Bundle & Signing:** Bundle build `1.54s`; **`0` compiler warnings**; `codesign --verify --deep --strict dist/Echo.app` exited `0` (`CODESIGN_OK`).
- **Truncation:** Cut off at `p. 4` inside `§16 Stage 2C & Stage 2D Isolation Confirmation` (`AppDelegate.sw…`).

##### `4.2` `ECHO — A14 Stage 2B review` (`pp. 4–5`)
- **Type:** ChatGPT review.
- **Verdict:** Passes Stage 2B (`86/86`, `0` warnings, `CODESIGN_OK`, `2C–2D` untouched) and recommends proceeding to **Stage 2C — App Shell, Settings Integration & Memory Review UI**.

##### `4.3` `ECHO — A14 Stage 2C Implementation Authorization` (`pp. 5–13`)
- **Type:** Implementation prompt authorizing **Stage 2C only** (`Do not begin Stage 2D`).
- **Required Integrations (`§3A–§3H`):**
  - **AppDelegate & Settings Sync (`A–B`):** Apply persisted `EchoSettings` at launch while preserving clean-launch `A1–A13` defaults and `AppLifecycleTracker`; live sync across controllers.
  - **`StatusBarController` (`C`):** `NSStatusItem` via testable `StatusItemProviding`; visibility, Settings, pending review badge/navigation, Quit; accessible in `menuBarOnlyMode` (`.accessory`); **do not modify `ApplicationMenuBuilder` or its 5-item contract**.
  - **Lazy 3-Tab SwiftUI `SettingsWindowController` / `SettingsView` (`D`):** Created only on request; **exact 3-tab scope**:
    1. `Presence`: visibility, opacity, scale, window level, saved position, menu bar-only mode.
    2. `Behavior`: autonomous behavior, personality preset, adaptive idle rendering, activity monitoring, automatic memory processing.
    3. `Memory`: `MemoryStoreStatus` / persistence health, pending review queue (inspect, approve as new, supersede with explicit confirmation, dismiss), capacity/rejected diagnostics, maintenance status, A12 `exportMemories`, `importMemories`, `clearAllMemories`.
  - **Memory UI Safety (`E`), SQLite Degraded Mode (`F`), Lifecycle Maintenance (`G`, startup + 6-hour cadence, zero per-frame polling), A12 Export/Import/Clear (`H`).**
- **Strict Stage Boundaries (`§5`):** No Stage 2D CPU benchmarking, no CPU improvement claims, no B5 expressive animations, no LLM/Python sidecar, no vector DB/network, no schema changes, no full memory browser/search/chat UI.
- **Testing & Deliverables (`§6–§8`):** Hermetic `EchoAppTests` (isolated `UserDefaults` + mock `StatusItemProviding`), `./scripts/verify.sh`, distinguish automated vs. manual GUI checks, 21-item final report stopping before Stage 2D.

##### `4.4` `Pasted markdown(1).md` — `ECHO — A14 Stage 2D Final Review` (`pp. 13–16`)
- **Type:** ChatGPT closure review of Stage 2D (Stage 2C report/review and Stage 2D prompt/report are absent from the PDF).
- **Performance Benchmark Results (`pp. 13–14`):**
  - Two independent 120-second runs on debug-built signed `dist/Echo.app` (sustained CPU computed over `T+5s` to `T+120s`):
    - **Run 1:** Adaptive 15 FPS = `3.37%` vs. Fixed 60 FPS = `8.10%` (`58.4%` reduction)
    - **Run 2 (post-fix):** Adaptive 15 FPS = `4.11%` vs. Fixed 60 FPS = `7.89%` (`47.9%` reduction)
    - **Mean Sustained CPU:** **Adaptive 15 FPS `3.74%` vs. Fixed 60 FPS `8.00%`** (**`53.3%` observed reduction**).
  - **Documented Caveats (`p. 14`):** Only 2 primary runs (observed mean, not statistical guarantee); debug build (not release); WindowServer changes indicative only; stationary control variability; interactive GUI clicks not automated (accessibility blocked); no Instruments GPU/Energy/Leaks profiling.
- **Corrective Fixes Accepted (`pp. 14–15`):**
  1. Tap reaction pacing: fixed animation completion callback firing before state returned to idle (which had prevented demotion back to 15 FPS).
  2. Render demotion timer: replaced `Timer`-backed settling guard with cancellable `@MainActor Task`.
  3. Regression coverage: added debounced render pacing test covering hover, drag, tap, toggles, sleep, and termination.
- **Documentation & Verification (`pp. 15–16`):**
  - Updated all 8 docs (`ARCHITECTURAL_DECISIONS.md` with `ADR-022`, `MILESTONES.md`, `ROADMAP.md`, `CURRENT_PHASE.md`, `TASKS.md`, `TESTING.md`, `CHANGELOG.md`, `SESSION_LOG.md`).
  - **Final Verification:** **`90/90` tests passed across `16` suites** (`0` failures, `0` skipped, `0` compiler warnings, `CODESIGN_OK`, live launch & clean quit verified).
  - **Final Status:** **`A14 — CLOSED`** (Stages `1`, `2A`, `2B`, `2C`, `2D` all closed; scope isolation confirmed—zero B5, sidecar, LLM, embeddings, vector DB, RAG, or networking).

#### Era 5 — Post-A14 Fork 1: `PHASE-F` Prompt (`pp. 16–21`)

##### `5.1` `give next one` → `ECHO — PHASE-F: AI Backend Foundation / Step 1 — Architecture Review, Repository Audit & Implementation Planning` (`pp. 16–21`)
- **Type:** User prompt `"give next one"` + ChatGPT recommendation & read-only review prompt.
- **What Happened:** After `A14` closed, ChatGPT noted two competing signals from its context—the `B1–B5` AI Brain list (`p. 16`) vs. `PHASE-F — AI Backend Foundation` (`p. 16`)—and generated a 10-section, 17-deliverable **read-only architecture review prompt** for `PHASE-F`.
- **Constraints:** Zero code modifications, zero dependency/DB/network/model additions, preserve `A1–A14` memory governance and desktop responsiveness, defer any network capability for separate authorization.
- **Note:** No `PHASE-F` report appears in the PDF; actual subsequent execution in Block 4 (`pp. 87–116`) instead went to `PHASE-B` (`B5.1 → B5.2A → B5.2B → B5.3A`).

#### Era 6 — Post-A14 Fork 2: `PHASE-B` Expressive Animation States `B5.2–B5.3A` (`pp. 87–116`)

*(Note: `B5.1` completion and the `B5.2` audit report are referenced as already completed on `p. 87`, but are not present in the PDF.)*

##### `6.1` `Pasted markdown(4).md` — `ECHO — B5.2 Architecture Audit Review` & `Authorize Stage B5.2A` (`pp. 87–88`)
- **Type:** ChatGPT review of the `B5.2` Architecture Audit.
- **Key Assessments (`p. 87`):** Existing 6-channel arbitration sufficient; `suspendedPosture` required to preserve sitting; `greet` bounded/interruptible one-shot; `listen` leaves `.face` unclaimed for blinking; `think` claims `.head` and `.face`; pacing = `60 FPS` for transitions/`greet`, `15 FPS` for settled `listen`/`think`; talking isolated to `B5.2B`; preserves `B5.1` and `A5` `future.talk` contract.
- **Retained Rig Guardrails (`pp. 87–88`):** Arm rotation respects torso occlusion; `greet` respects head clearance; mouth scaling stays inside visor.
- **Authorization:** **Stage `B5.2A` only** (`greet`, `listen`, `think`, and posture suspension/restoration). Talking strictly deferred to `B5.2B`.

##### `6.2` `ECHO — Stage B5.2A Completion Report` (`pp. 88–91`)
- **Type:** Antigravity completion report (`Complete & Verified — Stage B5.2A ONLY`).
- **Implemented APIs & Rig Details (`pp. 88–90`):**
  - `.expressiveGreet` (`"expressive.greet"`): Claims all 6 channels `[.body, .head, .face, .arms, .legs, .shadow]` at `.responsive` (`50`), `isInterruptible: true`. Default duration `1.04s` (`[0.85, 1.35]`), right-arm raise `1.85 rad` + 2 waves strictly in `[+1.65, +2.10]` rad clear of head, `transitionGeneration`-guarded `onGreetCompleted?()`.
  - `.expressiveListen` (`"expressive.listen"`): Claims `[.body, .head, .arms, .legs, .shadow]` at `.responsive` (`50`), **leaving `.face` unclaimed** so blinking (`canBlinkInCurrentState`) coexists while cursor gaze (`.microBehaviour = 20`) is blocked on `.head`. `0.26s` entry transition + `2.4s` chest-core pulse (`0.78...0.98`).
  - `.expressiveThink` (`"expressive.think"`): Claims all 6 channels at `.responsive` (`50`), `isInterruptible: true`. `0.30s` entry, `bodyRoot.zRotation = -0.025 rad`, `headPivot.zRotation ≈ -0.10 rad`, outward right arm `+0.48 rad` (clear of torso `zPosition = 1.5 vs 3`), eyes shifted `(x: +2.2, y: +1.8)` inside `52x32` visor, `1.8s` chest-core pulse (`0.55...0.92`).
  - `suspendedPosture`: Saves `.sitting` across reactive transitions (`resolvedSuspendedPostureTarget()`); waking from `.sleeping` sets `suspendedPosture = .neutral` (sleep never restored); drag/walk/tap/pause/stop clear it; `cancelAnimation` + `finishGreet(immediate: true)` reset visuals cleanly.
  - Render pacing: Transitions + `.expressiveGreet` = `.responsive` (`60 FPS`); settled `.expressiveListen` / `.expressiveThink` = `.lowPowerIdle` (`15 FPS`).
  - Personality: Reuses `reactionIntensity` (`[0.70, 1.30]`) with zero edits to `PersonalityCoordinator` or `EchoBehaviorController`.
- **Modified Files (`7` files, `B5.2A` allowlist only, `p. 90`):** `AnimationTypes.swift`, `AnimationConfiguration.swift`, `CharacterAnimationActions.swift`, `CharacterAnimationCoordinator.swift`, `RenderPacingPolicy.swift`, `CharacterAnimationTests.swift` (`+4` tests incl. 120-step rapid stress), `DesktopRendererTests.swift` (`+1` test).
- **Verification Metrics (`pp. 90–91`):**
  - Focused suites: `23` tests in `2` suites (`0.084s`).
  - Full `./scripts/verify.sh`: **`100/100` tests across `16` suites passed in `1.741s`**, `0` warnings, `CODESIGN_OK`.
  - Visual inspection: Not visually inspected on live desktop GUI (deferred to `B5.4`).

##### `6.3` `ECHO — B5.2A Completion Review` (`p. 91`)
- **Type:** ChatGPT review (6 lines following a `…` divider).
- **Verdict:** Approves `B5.2A` and recommends proceeding to `B5.2B`.

##### `6.4` `ECHO — Stage B5.2B Completion Report` (`pp. 91–95`)
- **Type:** Antigravity completion report (`Complete & Verified — Stage B5.2B ONLY`). *(Note: `B5.2B` authorization prompt is not in the PDF.)*
- **Implemented Talking System (`pp. 91–94`):**
  - APIs on `CharacterAnimationCoordinator`: `startTalking(intensity: 0.5)`, `updateTalkingIntensity(_:)`, `stopTalking(immediate: false)`, `currentTalkIntensity`.
  - Clamping (`clampTalkIntensity`): `NaN`/`-.infinity`/negative → `0.0`, `+.infinity`/`> 1.0` → `1.0`.
  - Visual Envelope & Gestures: Mouth `yScale ∈ [1.0, 2.05]`, `xScale ∈ [0.90, 1.0]` inside `52x32` visor; `chestCore` alpha `∈ [0.78, 1.00]`; head nod `±0.055 rad`; outward-only arm gestures `±0.16 rad` across `TalkActivityBand` (`.silent`, `.calm < 0.45`, `.energetic >= 0.45`).
  - Coalescing & Throttling: Deadband `talkIntensityDeadband = 0.04` (`[0.005, 0.25]`), silence boundaries (`0.0` ↔ nonzero) bypass deadband/interval immediately, injected monotonic clock + O(1) `pendingTalkIntensity` slot throttled at `talkMinUpdateInterval = 0.055s` via generation-guarded `ActionKey.expressiveTalkCoalesce` (zero extra Timers/DispatchQueues). Short envelope tweens (`0.065s`) separated from persistent `.repeatForever` head/arm loops.
  - Sitting Compatibility (`isTalkingSeated`): Keeps `.postureSit` owning `[.body, .legs, .shadow]` (`sitBodyY = -19.0`, splayed legs `±0.42 rad`, `sitShadowXScale = 1.08`), transfers only `.arms` alongside `[.face, .head]` to `.expressiveTalk` (stopping `breathingCore` so talk owns `chestCore`), and restores seated rest seamlessly on `stopTalking`.
  - Arbitration & Pacing: `.expressiveTalk` claims `[.face, .head, .arms]` at `.responsive` (`50`), `isInterruptible: false` — preserves `A5` `future.talk` contract (blocks `.microBehaviour` & equal `.locomotionWalk`), preempted by `.high` (`80`) drag and explicit coordinator transitions. Stays `.responsive` (`60 FPS`) throughout talk.
- **Modified Files (`7` files, `B5.2B` allowlist only, `p. 94`):** Same `7` files as `B5.2A`.
- **Verification Metrics (`pp. 94–95`):**
  - Focused suites: `28` tests in `2` suites (`0.090s`).
  - Full `./scripts/verify.sh`: **`105/105` tests across `16` suites passed in `1.596s`**, `0` warnings, `CODESIGN_OK`. Stress test: `500` rapid intensity samples over `0.50s` simulated clock produced `> 0 && <= 12` visual updates, `<= 16` band switches, `0` orphaned actions.
  - Visual inspection: Programmatically verified (`0.0001` Float32 tolerance); live GUI inspection deferred to `B5.4`.

##### `6.5` `ECHO — B5.2B Completion Review` & `Stage B5.3 Architecture Audit` Prompt (`pp. 95–101`)
- **Review (`pp. 95–96`):** Verdict **`B5.2B: ACCEPTED — COMPLETE`**. Notes 3 checklist items for `B5.3`/`B5.4`: (1) don't bypass non-interruptible talk preemption via raw channels, (2) don't add competing posture restoration in behavior logic, (3) perform genuine desktop visual inspection in `B5.4`.
- **Audit Prompt (`pp. 96–101`):** `ECHO — Stage B5.3 Architecture Audit` (`Mode: READ-ONLY — NO IMPLEMENTATION`). Tasks Antigravity to inspect `EchoBehaviorController`, `PresencePolicyResolver`, `PersonalityCoordinator`, `CharacterAnimationCoordinator`, etc., and design behavior integration for `sit`, `sleep`, `greet`, `listen`, `think`, and `talk(intensity:)`, conflict analysis, staging, and 16-section report—strictly zero code/test/doc edits.

##### `6.6` `ECHO — Stage B5.3 Architecture Audit` Report (`pp. 101–105`)
- **Type:** Antigravity read-only audit report (`COMPLETE (READ-ONLY — ZERO FILES MODIFIED)`, baseline `105/105` tests across `16` suites, `0` warnings, `CODESIGN_OK`).
- **Inspected (`§1`, `16` files, `p. 102`):** Behavior, Policy, Personality, Animation, RenderPacing, `AppDelegate`, `EchoInteractionController`, `EchoBehaviorTests`.
- **Recommended Architecture (`§4–§6`, `pp. 103–105`):**
  - Preserve unidirectional boundary: `EchoBehaviorController → BehaviorEvent → AppDelegate → CharacterAnimationCoordinator` (+ `onGreetCompleted → behaviorController.handleGreetCompleted()`).
  - Track lightweight `activePostureIntent` / `activeExpressionIntent` in `EchoBehaviorController`; reuse single `decisionTimer` (no extra Timers/Queues).
  - Map triggers conservatively:
    - `sit`: autonomous resting choice when stationary & unblocked.
    - `sleep`: autonomous drowsy rest on coarse `.away` (distinct from OS `.sleeping`/`.locked`) or explicit API.
    - `greet`: workstation return (`.away`/`.locked`/`.sleeping` → `.active`) or explicit `requestGreeting()` with `180s–300s` `greetCooldown`, suppressed in `.communication`/`.fullscreen`/interaction/hidden.
    - `listen`: explicit policy-gated session API only (`beginListening()`, `endExpressiveSession()`), zero audio/mic, bounded timeout, `.face` unclaimed.
    - `think`: primary explicit session API + optional cautious `>= 45s` cooldown cue.
    - `talk`: explicit pass-through session API (`startTalking`/`updateTalkingIntensity`/`stopTalking`) relying on `B5.2B` coalescing.
  - Keep `.ambientCueTriggered` `.idle`-only inside `handleBehaviorEvent`; route new posture/expression events cleanly when `state != .stopped && state != .paused && isVisible`.
- **Truncation:** Cut off on `p. 105` inside `§7 Personality Integration` (`automatically modulating greet, listen, think, …`). Sections `8–16` of the audit report are missing from the PDF.

##### `6.7` `ECHO — B5.3 Architecture Audit Review`, `B5.3A Implementation Prompt`, & Roadmap Trailer (`pp. 105–116`)
- **Audit Review (`pp. 105–106`):** **`AUDIT ACCEPTED — B5.3A AUTHORIZED AS THE NEXT STAGE`**. Accepts two-stage split (`B5.3A` posture/greet vs. `B5.3B` listen/think/talk sessions) with **6 mandatory refinements**:
  1. Do not base autonomous sleep solely on `.away` without verifying policy semantics.
  2. Behavior intent is not animation ownership (no second restoration authority).
  3. Deduplicate greeting at behavior layer across clustered wake/visibility/activation events.
  4. Coordinator event routing must not weaken `A5`/`B5.2B` channel arbitration or force transitions.
  5. Zero `listen`/`think`/`talk` session APIs in `B5.3A` (`B5.3B` only).
  6. Zero preview UI (`B5.4` untouched).
- **Implementation Prompt (`pp. 106–116`):** `ECHO — Stage B5.3A Implementation` (`AUTHORIZE IMPLEMENT B5.3A ONLY`; `B5.3B — NOT AUTHORIZED`).
  - **Strict File Allowlist (`§14`, `p. 113`):** `BehaviorTypes.swift`, `EchoBehaviorController.swift`, `CharacterAnimationCoordinator.swift`, `AppDelegate.swift`, `EchoBehaviorTests.swift`, plus `EchoAppTests.swift` / `PersonalityBehaviorPolicy.swift` only if strictly required. Zero rig, action, UI, settings, or `docs/` edits.
  - **Required Verification (`§16`) & 22-Item Report (`§18`):** Focused + full `./scripts/verify.sh`, `codesign --verify --deep --strict dist/Echo.app`, stop before `B5.3B`.
- **Sequence After `B5.3A` (`p. 116`):** `B5.3A — Posture & Greeting` (`Authorized`) → `B5.3B — Listening, Thinking & Talking Sessions` (`Awaiting review`) → `B5.4 — Preview, Visual Inspection & Closure` (`Not started`).

### 5.3 Complete Inventory of Truncations, Verbatim Duplicates & Missing Documents

#### Truncations (`…`) Found in the PDF

| PDF Page | Document Affected | Where Cut Off | What Was Lost |
| :--- | :--- | :--- | :--- |
| **p. 4** | `ECHO — A14 Stage 2B Final Report` | `§16` (`Confirmed zero files modified in Sources/EchoApp/ (AppDelegate.sw…`) | End of `§16` isolation confirmation & closing line |
| **p. 75** | `ECHO — Milestone A14 Stage 1 Architecture Plan` | `§3.3` (`already wired via onSystemSleepSuspensionChanged i…`) | Rest of `§3.3` Render Pacing, `§3.4` Memory Health/Schema v3, `§4` Staging Plan (`2A–2D`), and testing/verification sections |
| **p. 86** | `ECHO — A14 Stage 1 Refined Architecture & Staged Boundaries` | `§3` (`Visibility Persistence: Only when the user explicitl…`) | Rest of `§3` (Settings/Launch Invariants), Refinement #4 (Render Pacing), Refinement #5 (Stage 2C Scope), and Refinement #6 (Stage 2A Boundary) |
| **p. 91** | `ECHO — Stage B5.2A Completion Report` → `Review` | After closing sentence (`…before starting Stage B5.2B (talk(intensity:)).` followed by `…`) | Chat/UI separator or omitted prompt/preamble between Report and Review |
| **p. 95** | `ECHO — Stage B5.2B Completion Report` → `Review` | After closing sentence (`…before starting Stage B5.3.` followed by `…`) | Chat/UI separator or omitted preamble between Report and Review |
| **p. 105** | `ECHO — Stage B5.3 Architecture Audit` (Report) | `§7` (`automatically modulating greet, listen, think,…`) | Rest of `§7` and all of `§8–§16` (Presence safety, Posture compatibility, File scope, Testing plan, Risks, Findings, Sequence, Read-only confirmation) |

*(Note: Ellipses on pp. 75–76 inside `Settings & Memory…`, `Export JSON…`, `Import JSON…`, `Clear All Memories…` are macOS menu-item labels, not truncations.)*

#### Verbatim Duplicate
- **`ECHO — A14 Stage 1 Architecture Review & Refinement` (`pp. 79–81`):** Appears **twice back-to-back** — first as rich-text rendered ChatGPT copy (`pp. 79–80`, ending with the 2-sentence `"My verdict:"` paragraph), immediately followed by the identical prompt in raw markdown (`# ECHO — A14 Stage 1 Architecture Review & Refinement`, `pp. 80–81`).

#### Missing Documents from the Chronological Chain
1. **Original 4 ChatGPT share conversations (`p. 21`):** Never resolved inside the PDF (resolved in §4 above).
2. **A14 Pre-Implementation Architecture & Roadmap Reconciliation Report** *(response to `pp. 67–72`)*.
3. **A14 Stage 2A** implementation prompt, completion report, and completion review.
4. **A14 Stage 2C** completion report and completion review.
5. **A14 Stage 2D** implementation prompt and completion report *(only the `Pasted markdown(1).md` review appears on `pp. 13–16`; `Pasted markdown(2)` and `(3)` are absent)*.
6. **`PHASE-F` Step 1 Architecture Review Report** *(response to `pp. 16–21`; never executed in this PDF)*.
7. **`B5.1`** prompt, completion report, and review.
8. **`B5.2`** Architecture Audit prompt and Antigravity Audit report *(only the `Pasted markdown(4).md` review appears on `pp. 87–88`)*.
9. **`B5.2B`** implementation authorization prompt *(report appears directly on `p. 91`)*.
10. **`B5.3A`** completion report and **`B5.3B`** implementation prompt *(PDF stops after the `B5.3A` prompt and `What happens after B5.3A` on `p. 116`)*.

### 5.4 Roadmap, Numbering & Direction Conflicts Inside the PDF & Mapping to `PHASE-A`–`PHASE-P`

1. **Three Conflicting Phase-Naming Schemes:**
   - **Repository Master Scheme (`docs/ROADMAP.md`):** Uses `PHASE-A` through `PHASE-P`, where **`PHASE-B`** = Character Visual System (including `B5.1–B5.4` Expressive Animation States) and **`PHASE-F`** = AI Backend Foundation.
   - **Post-A12 ChatGPT Reconstruction (`pp. 21–67`):** Because ChatGPT could not access the 4 shared URLs on `p. 21`, it synthesized a 4-phase scheme (`Phase A–D`) where **`Phase B`** = AI Brain (`B1` AI Infra, `B2` Pretrained Model, `B3` RAG, `B4` Learning Pipeline, **`B5` Fine-Tuning & Model Adaptation**), `Phase C` = Agent/Reasoning/Tools, and `Phase D` = Advanced Intelligence.
   - **Post-A14 Hybrid (`p. 16`):** Under `"give next one"`, ChatGPT pasted its `B1–B5` AI Brain list alongside `"PHASE-F — AI Backend Foundation"` from the repository roadmap, conflating the two incompatible schemes.

2. **Double Meaning of `B5`:**
   - On `pp. 52–57` (and `p. 16`), **`B5`** means **Fine-Tuning & Model Adaptation** (`Phase B` AI Brain).
   - On `pp. 87–116`, **`B5` (`B5.1–B5.4`)** means **Expressive Animation States** (`sit`, `sleep`, `greet`, `listen`, `think`, `talk`) under `PHASE-B`.

3. **Misnumbered `A3–A10` & Missing `A13–A14` in `pp. 23–29`:**
   - ChatGPT's unverified Post-A12 reconstruction compressed/shifted `Phase A` milestones (`A3` Character rendering, `A4` Animation, `A5` Movement, `A6` Cursor interaction, `A7` Environment awareness, `A8` Behavior controller, `A9` Presence policy, `A10` Context/activity awareness), omitting `A3` Rendering Surface as a separate milestone and omitting `A13` (Memory Candidate Intelligence) and `A14` (Phase A Closure, Settings, Hardening & Render Pacing) entirely.

4. **Post-A14 Direction Divergence (`pp. 16–21` vs. `pp. 87–116`):**
   - `pp. 16–21` directs the project immediately from `A14` closure into **`PHASE-F` — AI Backend Foundation**.
   - `pp. 87–116` instead resumes **`PHASE-B` (`B5.1 → B5.2A → B5.2B → B5.3A`)** to finish expressive animation states and behavior integration before moving to the AI backend (`PHASE-F`).

5. **Mapping PDF `Phase A–D` (`pp. 21–67`) onto Authoritative `PHASE-A`–`PHASE-P`:**
   - PDF `Phase A (A1–A12)` → **`PHASE-A (A1–A12)`** (extended in repo to `A13–A14`)
   - PDF `Phase B (B1–B5)` → compresses **`PHASE-F`** + **`PHASE-G`** + **`PHASE-H`** + **`PHASE-I`** + **`PHASE-J`** + **`PHASE-E` / `PHASE-O`**
   - PDF `Phase C (C1–C5)` → **`PHASE-N`** (Agent & Tool System)
   - PDF `Phase D` → **`PHASE-O`** (Advanced Learning) & **`PHASE-P`** (Integration & Optimization)

---

## 6. Next Steps Awaiting Approval (`Stage B5.4`, Git Checkpoints, `PHASE-F`)

> **Rule Enforcement (`.agents/rules/echo-workflow.md`):** Do **not** begin any step below without explicit user approval, and work one milestone/stage at a time with full completion reports and `./scripts/verify.sh` verification.

1. **Optional Git Hygiene (Recommended First):**
   - Commit clean checkpoints separating **`A13–A14` (`90/90`)** and **`B5.1–B5.3B` (`112/112`)** (plus `.agents/rules/echo-workflow.md` and `docs/HANDOFF_IDE_ANALYSIS_AND_B5_3B.md`) before further edits. (Remote `origin` push also requires GitHub credentials.)
2. **Stage `B5.4` (Formal Closure of `B5` / `PHASE-B`):**
   - Add expressive state preview triggers in tray/Settings UI so a human can visually trigger and inspect `sit`, `sleep`, `greet`, `listen`, `think`, and `talk(intensity:)` in live `dist/Echo.app`.
   - Perform live desktop visual inspection across light/dark wallpapers, Scales, and Spaces.
   - Synchronize `docs/` (`CURRENT_PHASE.md`, `ROADMAP.md`, `MILESTONES.md`, `SESSION_LOG.md`, `TASKS.md`, `TESTING.md`, `CHANGELOG.md`) to reflect `B5.1–B5.4` and `112+` tests, then run `./scripts/verify.sh` + `codesign --verify --deep --strict dist/Echo.app`.
3. **Next Major Phase — `PHASE-F` (`F1`–`F4`: AI Backend Foundation, Executes Before `PHASE-E`):**
   - After `B5.4` closes `PHASE-B` (and upon user approval), provision `uv` + Python 3.11+ `backend/` (`echo_core`), FastAPI/Uvicorn over `0600` UDS `echo.sock`, `--ppid` parent-watchdog, SQLite WAL bootstrap, and Swift `Sources/EchoBridge/` supervisor/client with degraded-mode fallback, updating `scripts/verify.sh` to run both `swift test` and `pytest`.
