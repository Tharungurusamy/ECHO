# ECHO — Architectural Decision Records (ADRs)

This document captures the foundational architectural decisions made in Step 2, their rationale, tradeoffs, and explicit reversibility conditions.

---

## ADR-001: Dual-Runtime Architecture (Swift 6 Native Shell + Managed Python Sidecar)
- **Status:** Accepted (Sidecar introduced in Phase 3)
- **Context:** ECHO needs crisp, low-energy macOS desktop integration (transparent `NSPanel`, multi-display, TCC permissions, `AVAudioEngine`) alongside PyTorch model training/inference, local embeddings, and multi-provider LLM orchestration.
- **Decision:** Keep the macOS desktop presence and real-time `BehaviourEngine` in native Swift 6 (`Echo.app`). Isolate ML, LLM, Memory, RAG, Rapid Learning, and Agent execution inside a single managed Python 3.11+ sidecar (`echo_core`).
- **Rationale:** Avoids GIL/ABI instability of embedding CPython via `PythonKit`, keeps Phases 1–2 dependency-free (pure Swift), and lets `Echo.app` survive backend restarts gracefully.
- **Reversibility:** Trained PyTorch models can later be exported to CoreML inside Swift if zero-IPC scoring is desired; individual capabilities can move across the boundary via versioned DTOs.

## ADR-002: SwiftPM + `.app` Bundling Script + Swift Testing (No Xcode Dependency)
- **Status:** Accepted (Verified by Step 1 Environment Audit)
- **Context:** The host environment (`macOS 26.6`, Apple M5) has Apple Command Line Tools (`Swift 6.3.3`, `Testing.framework`, `codesign`) and no full Xcode installation (`xcodebuild` and `XCTest` are unavailable).
- **Decision:** Use Swift Package Manager (`Package.swift`) for building and `Testing.framework` (`import Testing`) for all Swift tests. Use a deterministic shell script (`scripts/bundle-app.sh`) to wrap the SwiftPM binary into `Echo.app` with `Info.plist` and ad-hoc `codesign`.
- **Rationale:** Unblocks immediate native development and ensures stable bundle identity for macOS TCC permissions (`Accessibility`, `ScreenCaptureKit`, `Microphone`) without requiring a 10+ GB Xcode installation.
- **Reversibility:** If notarized distribution or Xcode Instruments profiling is needed later, SwiftPM packages open directly or wrap cleanly in an Xcode project.

## ADR-003: Unix Domain Socket (HTTP/SSE + WebSocket) for Swift ↔ Python IPC
- **Status:** Accepted (For Phase 3+)
- **Context:** `Echo.app` and `echo_core` need low-latency RPC, streamed LLM tokens, and bidirectional async event pushes without exposing network ports.
- **Decision:** Run FastAPI/Uvicorn bound to a user-owned Unix Domain Socket (`~/Library/Application Support/ECHO/run/echo.sock`, permissions `0600`), using JSON POST endpoints, SSE for LLM streams, and one WebSocket (`/v1/events`) for server-initiated pushes.
- **Rationale:** Filesystem permissions provide OS-enforced local access control, avoids TCP port collisions, and retains standard HTTP/JSON debuggability (`curl --unix-socket`).
- **Reversibility:** Replacing JSON over UDS with MessagePack or gRPC later is isolated behind `EchoBridge` and `echo_core/server`.

## ADR-004: Authoritative Swift Behaviour Engine with Advisory-Only Neural Network
- **Status:** Accepted
- **Context:** ECHO needs a genuinely trained PyTorch neural network for behaviour scoring while guaranteeing unobtrusiveness and safety.
- **Decision:** `EchoBehaviour` (Swift) remains the sole decision authority using a 4-stage pipeline (Hard Rules → Feasibility Mask → Hybrid Utility + NN + Rapid Learning Delta → Hysteresis). The PyTorch MLP outputs advisory scores only.
- **Rationale:** Prevents sparse training data or out-of-distribution inputs from causing erratic cursor chasing, desktop obstruction, or blocked interactions, and ensures ECHO behaves coherently even when the Python backend is offline.

## ADR-005: Internal State Inside `EchoBehaviour`, Separate from `PersonalityEngine`
- **Status:** Accepted
- **Context:** ECHO models both stable personality traits (`curiosity`, `humor`, `patience`, etc.) and fast-changing simulated internal states (`energy`, `engagement`, `focus`, etc.).
- **Decision:** Place `InternalState` as a dedicated bounded sub-module inside `EchoBehaviour` (Swift), driven toward homeostatic baselines provided by `PersonalityEngine`.
- **Rationale:** `InternalState` updates continuously at desktop tick rates and directly enters behaviour math—keeping it in Swift avoids IPC chatter while separating transient state from stable personality configuration.

## ADR-006: Separation of Typed Memory Engine and Hybrid RAG Engine over SQLite
- **Status:** Accepted
- **Context:** ECHO needs 5 distinct memory types (short-term, episodic, semantic, preference, procedural) plus retrieval over external documents/notes.
- **Decision:** Store Memory and RAG in separate schemas/modules backed by `SQLite 3.51` (`WAL` + `FTS5`) and an abstracted local `VectorIndex` (`sqlite-vec` or `LanceDB`, benchmarked in Phase 5).
- **Rationale:** Prevents unstructured documents from overriding structured user preferences or polluting episodic recall, while eliminating external database daemons.

## ADR-007: Rapid Learning via Reversible Rules & Policy Deltas (Not Online NN Weight Updates)
- **Status:** Accepted
- **Context:** Users expect ECHO to adapt immediately to corrections without destabilizing behaviour or forgetting prior knowledge.
- **Decision:** `RapidLearningEngine` updates `PreferenceMemory`, structured rules, and bounded `BehaviourPolicyDelta` modifiers (`[-0.5, +0.5]`) with a full `before/after` rollback log (`learning_events`), leaving PyTorch weight updates strictly offline and evaluated.
- **Rationale:** Guarantees immediate 1-turn adaptation, zero catastrophic forgetting, explainability, and one-click undo.

## ADR-008: SpriteKit Rendering Surface (`SKView` + `SKScene`) in `EchoPresence`
- **Status:** Accepted (Implemented in `A3`)
- **Context:** Rendering needs transparent desktop compositing, Retina scaling, hierarchical layered nodes, future sprite/shader/effect support, and built-in pause-when-hidden pacing on macOS.
- **Decision:** Use SpriteKit (`SpriteKitRenderView : SKView` with `allowsTransparency = true` and `EchoRenderScene : SKScene` with `.clear` background and centered `(0.5, 0.5)` anchor) encapsulated inside `DesktopRenderer`, decoupled from `DesktopWindowController`.
- **Rationale:** Included natively in `MacOSX26.5.sdk`, builds cleanly via SwiftPM without Xcode, provides scene-graph layering and `isPaused` lifecycle natively, and verified `cornerAlpha == 0` / `centerAlpha > 200` pixel transparency in `A3`.
- **Reversibility:** `DesktopRenderer` is isolated behind `DesktopContentView` and `AppDelegate`; future visual rigs swap via `EchoRenderScene.setContentNode(_:)`.

## ADR-009: Isolated Python 3.11+ Runtime for Phase 3+ (Never CLT Python 3.9.6)
- **Status:** Accepted
- **Context:** System `/usr/bin/python3` is `3.9.6` (EOL, incompatible with current PyTorch/Pydantic/embedding ecosystems).
- **Decision:** Defer Python setup until Phase 3, then provision an isolated Python 3.11–3.13 environment (`uv`) dedicated to `backend/`.
- **Rationale:** Keeps Phases 1–2 pure Swift and prevents polluting system Python.

## ADR-010: Risk-Tiered Agent Execution with Mandatory Confirmation Gates
- **Status:** Accepted
- **Context:** Desktop automation and filesystem tools carry real user data risk.
- **Decision:** Every tool in `ToolRegistry` declares a schema, allowlist scope, and risk tier (Tier 0 Read-Only through Tier 3 GUI Automation). Tiers 2–3 always require an explicit user confirmation token from native Swift UI before execution.
- **Rationale:** Ensures neither LLM planning errors nor prompt injections from perceived text/documents can execute destructive actions silently.

## ADR-011: Macro Phase 1 Scope Alignment & Component Decomposition
- **Status:** Accepted
- **Context:** Step 1/Step 4 refer to **Phase 1 (Desktop Foundation / Desktop Body & Visual Foundation)** as encompassing desktop windowing, rendering, initial animation, initial movement, cursor interaction, multi-display support, and settings; Step 3 decomposed these into three sequential phases (`PHASE-A`, `PHASE-B`, `PHASE-C`).
- **Decision:** Preserve `PHASE-A`, `PHASE-B`, and `PHASE-C` as the three execution sub-stages of **Macro Phase 1**, and decompose the Swift desktop codebase cleanly across `EchoApp` (`AppCoordinator`, `StatusBarController`, `SettingsWindowController`), `EchoPresence` (`DesktopWindowManager`, `DesktopPanel`, `DesktopHostView`, `MultiDisplayCoordinator`, `CharacterRenderer`, `AnimationController`, `MovementController`, `InteractionController`), and `EchoPlatform` (`SettingsStore`, `CursorMonitor`, `DisplayGeometry`).
- **Rationale:** Eliminates naming ambiguity between roadmap and phase design without rewriting Step 3's milestone IDs, and prevents a monolithic `AppDelegate` from absorbing windowing, rendering, kinematics, and input logic.

## ADR-012: Layered Procedural/Vector-First Rigging Behind `CharacterRenderer`
- **Status:** Accepted (Implemented in `A4`)
- **Context:** ECHO must look polished and Retina-crisp at arbitrary scales (`0.5x–2.0x`) without large sprite-sheet memory bloat or premature final character art lock-in.
- **Decision:** Use a hierarchical, layered 2D `CharacterRig` (`root -> body -> head -> eyes/pupils/eyelids -> limbs/accents -> status_aura`) driven by normalized `AnimationPose` transforms and procedural/vector Retina drawing or swappable layered assets loaded via `CharacterAssetLoader`.
- **Rationale:** Enables smooth eye tracking, breathing, blinking, and state blending at low memory/CPU cost on M5, and allows full visual asset replacement later without rewriting `AnimationController`, `MovementController`, or `EchoBehaviour`.

## ADR-013: Per-Channel SpriteKit Animation Arbitration (`CharacterAnimationCoordinator`)
- **Status:** Accepted (Implemented in `A5`)
- **Context:** Concurrent idle motions (breathing, blinking, head micro-tilts, weight shifts) and future interactive states (`walk`, `talk`, `listen`) must coexist without overwriting each other or allowing low-priority idle loops to interrupt higher-priority interactions.
- **Decision:** Model animation arbitration per rig channel (`body`, `head`, `face`, `arms`, `legs`, `shadow`) using `AnimationRequest` + `AnimationPriority` inside `CharacterAnimationCoordinator`, backed by keyed `SKAction`s (`run(_:withKey:)`), separate axis ownership (`bodyRoot.y` for breathing vs `bodyRoot.x/zRotation` for micro-shifts), and immediate schedule cancellation on `pause()`.
- **Rationale:** Allows independent channels to animate concurrently while deterministically resolving channel conflicts, prevents missed-blink bursts upon window re-show, and leverages SpriteKit's native action easing and pause lifecycle.

## ADR-014: Time-Based Desktop Movement Engine (`EchoMovementController`) Decoupled from Animation
- **Status:** Accepted (Implemented in `A6`)
- **Context:** ECHO must traverse multi-display macOS coordinates smoothly without teleporting, duplicating `ScreenGeometry`, or coupling window movement directly to SpriteKit animation logic.
- **Decision:** Implement `EchoMovementController` in `EchoPresence/Movement/` using a time-based trapezoidal/braking-envelope solver (`MovementKinematics.step`) paced by `NSView.displayLink` (`CADisplayLink`, active only while moving), driving `DesktopWindowController.setPosition(_:clampToVisibleFrame:)` while emitting lightweight `MovementEvent`s (`started`, `updated`, `ended`) consumed by `CharacterAnimationCoordinator`.
- **Rationale:** Keeps character root centered inside the transparent scene while moving the window smoothly across global Cocoa coordinates (including negative secondary display coords), halts display-link overhead completely when stationary, and allows deterministic `step(dt:)` unit testing alongside live RunLoop verification.

## ADR-015: Direct Pointer Interaction (`EchoInteractionController`) & Bounds-Scoped Hit-Testing
- **Status:** Accepted (Implemented in `A7`)
- **Context:** ECHO must respond to hover gaze, taps/clicks, and manual dragging without using global `CGEventTap` hooks, fighting `EchoMovementController` during drags, or blocking desktop clicks on transparent window corners.
- **Decision:** Use window-scoped `NSTrackingArea` + `hitTest(_:)` silhouette-rect filtering on `SpriteKitRenderView`/`DesktopContentView` (with `acceptsFirstMouse = true`), routing normalized `PointerEvent`s into `EchoInteractionController` (global Cocoa coordinate delta dragging, `dragThreshold` tap-vs-drag classification, movement cancellation on `mouseDown`, cooldown-gated tap reactions) and emitting `InteractionEvent`s to `CharacterAnimationCoordinator`.
- **Rationale:** Preserves transparent corner click-through without TCC Accessibility/Input Monitoring permissions, eliminates window-drag coordinate oscillation via global screen coordinates, and keeps pointer state decoupled from SpriteKit animation actions.

---

## ADR-016: Autonomous Presence State Machine (`EchoBehaviorController`) & Coalesced Scheduling
- **Status:** Accepted (Implemented in `A8`)
- **Context:** ECHO needs lifelike autonomous desktop behavior (resting, subtle ambient cues, occasional nearby desktop strolls, and post-interaction settling) that never polls at high frequency when resting, never fights manual pointer dragging or active hover, and yields animations cleanly to locomotion and interaction.
- **Decision:** Introduce `EchoBehaviorController` (`@MainActor`) paired with a pure `WanderTargetPlanner` under `Sources/EchoPresence/Behavior/`. Use a single coalesced `Timer` scheduled only for the next discrete decision timestamp (`.resting` / `.settling`), fan out `MovementEvent` and `InteractionEvent` in `AppDelegate` alongside tap completion (`handleTapReactionCompleted()`), enforce `postInteractionCooldown` plus interaction preemption (entering `.observing` and cancelling only autonomous wandering), and run ambient `BehaviorAmbientCue`s at `.microBehaviour` priority in `CharacterAnimationCoordinator`.
- **Rationale:** Avoids wasted CPU/battery from idle polling loops, guarantees pure unit-testable boundary planning within padded `visibleFrame` (including negative multi-monitor coordinates and opt-in cross-display wandering), and keeps user agency dominant across pause/resume, hide/show, and `setAutonomousEnabled(_:)` toggles.

---

## ADR-017: Privacy-First Passive Desktop Context Awareness (`EchoContextMonitor` & `ContextBehaviorPolicy`)
- **Status:** Accepted (Implemented in `A9`)
- **Context:** ECHO should adapt its autonomous desktop presence subtly to the active desktop workflow (development, communication, browser, creative, productivity, media, fullscreen) without becoming intrusive, requiring macOS Accessibility (`AXUIElement`) or Screen Recording permissions, polling continuously, or inspecting private user content.
- **Decision:** Introduce `Sources/EchoPresence/Context/` (`ContextTypes`, `DesktopContextClassifier`, `EchoContextMonitor`) and `Sources/EchoPresence/Behavior/ContextBehaviorPolicy.swift`. `EchoContextMonitor` subscribes exclusively to `NSWorkspace.shared.notificationCenter` activation/hide/unhide notifications (zero polling loop by default), extracts only `localizedName`, `bundleIdentifier`, and optional layer-0 display-bounds fullscreen geometry (`ownerPID == frontmostPID` without `kCGWindowName`), deduplicates context events, classifies primarily by bundle identifier (`DesktopContextClassifier`), and feeds a configurable `ContextBehaviorPolicy` inside `EchoBehaviorController`. Context never overrides `.observing`, active pointer dragging/hover/taps, or `postInteractionCooldown`.
- **Privacy Boundaries (Explicit):** Never reads browser URLs/tabs, window titles/contents, documents, clipboard, keyboard input, credentials, screenshots, `AXUIElement` hierarchies, or external network endpoints; requires no TCC Accessibility permission.

---

## ADR-018: Coarse System Activity Awareness & Unified Policy Resolution (`EchoActivityMonitor` & `PresencePolicyResolver`)
- **Status:** Accepted (Implemented in `A10`)
- **Context:** After A9's foreground-app context, ECHO needs coarse awareness of user attention and workstation lifecycle (`.active`, `.idle`, `.away`, `.locked`, `.sleeping`, `.unknown`) to restrain autonomous movement during active work, resume gentle presence while idle, and suspend completely when locked or sleeping — without keylogging, global input monitors, cursor tracking, or undocumented macOS APIs.
- **Decision:** Introduce `Sources/EchoPresence/Activity/` (`ActivityTypes`, `ActivityClassifier`, `EchoActivityMonitor`) paired with `Sources/EchoPresence/Behavior/ActivityBehaviorPolicy.swift` and `PresencePolicyResolver.swift`.
  - **Inactivity Source:** `EchoActivityMonitor` samples `CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0) ?? .null)` on a bounded configurable `Timer` (default `5s`), reading only elapsed scalar seconds without installing `NSEvent`/`CGEventTap` monitors, recording coordinates, or keeping input histories.
  - **System Session Lifecycle:** Observes documented public `NSWorkspace` notifications (`willSleepNotification`, `didWakeNotification`, `screensDidSleepNotification`, `screensDidWakeNotification`, `sessionDidResignActiveNotification`, `sessionDidBecomeActiveNotification`) plus clean `isolated deinit` / `stop()` cleanup.
  - **Precedence & Policy Combination:** `ActivityClassifier` enforces `.sleeping > .locked > .away > .idle > .active > .unknown`. `PresencePolicyResolver` combines `DesktopContext` + `ActivityState` + `ContextBehaviorPolicy` + `ActivityBehaviorPolicy` with visibility (`isWindowVisible`) and user interaction (`isUserInteracting`), guaranteeing hidden windows, active user interactions, lock, and sleep always take precedence and conservative constraints (`min` wander multiplier, `max` idle multiplier, `&&` capability gates) win when policies disagree. Sleeping also suspends renderer/animation loops via `onSystemSleepSuspensionChanged` and restores only on confirmed wake when visible.
- **Privacy & Permission Boundaries:** Zero Accessibility (`AXUIElement`), Input Monitoring, Screen Recording, clipboard, keyboard/mouse event capture, or network requests.
- **Known Limitations & Future Possibilities:** Public AppKit `NSWorkspace.sessionDidResignActiveNotification` reliably signals console/Fast-User-Switching session resignation, whereas standalone macOS Screen Lock (`Cmd+Ctrl+Q`) does not expose a documented public AppKit `NSWorkspace` notification separate from Fast User Switching; without undocumented distributed notification strings, screen-lock falls through safely to inactivity thresholds or `.unknown` unless a confirmed lock signal arrives. Future settings UI (Phase 2+) can bind directly to `setActivityMonitoringEnabled(_:)`, `updateActivityConfiguration(_:)`, `updateActivityPolicy(_:)`, and `resetActivityPolicy()`.

---

## ADR-019: Personality System, Gradual Emotional Simulation & Policy-Driven Variation (`A11`)
- **Status:** Accepted (Implemented in `A11`)
- **Context:** ECHO needs consistent behavioral identity (`.balanced`, `.calm`, `.playful`, `.curious` presets and customizable traits) and a subtle, non-repetitive internal computational emotional simulation without per-frame polling, SpriteKit coupling, raw input surveillance, or bypassing context/activity/interaction/visibility authorities.
- **Decision:** Introduce `Sources/EchoPresence/Personality/` (`PersonalityTypes`, `PersonalityCoordinator`, and `EmotionalState/{EmotionalTypes,EmotionalStateEngine}`) plus `Sources/EchoPresence/Behavior/PersonalityBehaviorPolicy.swift`:
  - **Unified Trait & Preset Model:** `PersonalityTraits` (7 normalized `0.0...1.0` traits), `PersonalityProfile`, `PersonalityPreset` (`.balanced`, `.calm`, `.playful`, `.curious`), and bounded `PersonalityConfiguration`.
  - **Computational Emotional Simulation:** Minimal 4-dimension `EmotionalState` (`valence` `[-1, 1]`, `energy`, `calmness`, `engagement` `[0, 1]`) anchored to trait homeostatic baselines with exponential half-life decay on discrete evaluations (zero timers/polling) and rate-limited spam damping on coarse stimuli (`EmotionalStimulus`).
  - **Policy-Layer Composition:** `PersonalityBehaviorPolicy` computes bounded multipliers centered cleanly at `1.0` for `.balanced` baseline (`wanderProbabilityMultiplier`, `idleDurationMultiplier`, `settlingDurationMultiplier`, `ambientCueFrequencyMultiplier`, `reactionIntensity`, and `observesBeforeWanderProbability`). `PresencePolicyResolver` applies personality modulation only when permitted by visibility, active interaction, sleep, lock, context, and activity constraints, while `CharacterAnimationCoordinator.updateReactionIntensity(_:)` scales tap reaction amplitude within `[0.70, 1.30]`.
- **Rationale:** Ensures ECHO develops subtle, reproducible, non-intrusive variation that later Phase B AI systems can steer through `PersonalityCoordinator` and `PersonalityProfile`, while guaranteeing user interactions and `PresencePolicyResolver` safety rules always dominate.

---

## ADR-020: Local Persistent Memory Architecture (`SQLiteMemoryStore` & `MemoryCoordinator`)
- **Status:** Accepted (Implemented in `A12`)
- **Context:** ECHO needs persistent, privacy-first local storage for structured memories (preferences, facts, routines, coarse experiences, personality records) across restarts, with schema migrations, bounded capacity, lightweight relationships, deterministic local retrieval, and clean AI/RAG interfaces—without adding external database dependencies, embeddings, automatic surveillance logging, or touching existing `A8`–`A11` behavior loops.
- **Decision:** Implement `Sources/EchoPresence/Memory/` using Apple's system `SQLite3` (`3.51.0` via `import SQLite3`, zero external dependencies) behind the `@MainActor` `MemoryRepository` protocol:
  - **Storage, Schema & Migration:** `SQLiteMemoryStore` writes to `~/Library/Application Support/ECHO/memory/echo_memory.sqlite3` (`0700` dir, `0600` file, WAL mode, `PRAGMA foreign_keys = ON`, explicit `BEGIN IMMEDIATE ... COMMIT` transactions), versioned via `PRAGMA user_version = 2` (with tested non-destructive `v1 -> v2` migration and `.corrupt-<timestamp>` quarantine recovery on `quick_check` failures). Never stores DB files inside `Echo.app` or logs raw memory content.
  - **Controlled Creation, Deduplication & Conflict Preservation:** `MemoryCoordinator` distinguishes authoritative `.explicitUser` records from `.coarseExperience`, `.derivedSummary`, and `.imported` provenance, blocks automatic candidates when `allowsAutomaticCandidateProcessing == false`, deduplicates normalized category content without downgrading explicit provenance, and preserves conflicting `summaryKey` entries side-by-side linked via `.contradicts` relationships.
  - **Deterministic Retrieval, Relationships & Lifecycle:** `MemoryRetrievalService` scores active non-expired records deterministically by lexical overlap, importance, confidence, recency, and provenance rank, strictly excluding `.deleted` records and supporting 1-hop bounded relationships (`relatedTo`, `supports`, `supersedes`, `contradicts`, `derivedFrom`) without self-references or unbounded traversal. `MemoryLifecyclePolicy` archives expired/stale coarse records, purges old deletion tombstones, and protects active explicit memories during bounded capacity pruning.
  - **Privacy, Portability & Future AI Compatibility:** Zero network access, zero automatic interaction/context/emotion logging. Exposes full CRUD, `clearAllMemories()`, `exportMemories()`, and strictly validated `importMemories(from:mergePolicy:)` plus `MemoryContextProviding` / `MemoryCandidateSubmitting` protocols for future Phase B RAG, embeddings, and LLM integration.
- **Security Assumptions & Limitations:** Local storage relies on macOS per-user POSIX filesystem protections (`0700`/`0600`) and FileVault disk encryption rather than custom SQLCipher key derivation; JSON exports are unencrypted portable user files governed by `maxExportBytes`. No semantic vector embeddings or LLM summarization run in `A12`.

---

## ADR-021: Deterministic Intelligent Memory Candidate Pipeline (`Sources/EchoPresence/Memory/Intelligence/`, `A13`)
- **Status:** Accepted (Implemented in `A13`)
- **Context:** A12 established local SQLite persistence and explicit candidate submission, leaving ECHO needing a deterministic, privacy-preserving intelligence layer to turn explicitly supplied multi-statement user text into validated, non-duplicate, explained memory candidates without introducing LLMs, embeddings, network dependencies, background surveillance, or bypassing A12 provenance safeguards.
- **Decision:** Implement a 9-file modular pipeline under `Sources/EchoPresence/Memory/Intelligence/` (`MemoryIntelligenceTypes`, `MemoryTextNormalizer`, `MemoryStatementSegmenter`, `MemorySignalAnalyzer`, `MemoryCategoryClassifier`, `MemoryCandidateScorer`, `MemoryCandidateEligibilityPolicy`, `MemoryDuplicateAnalyzer`, `MemoryCandidateEngine`) coordinated exclusively through A12's `MemoryCoordinator` / `MemoryRepository`:
  - **Strict Input & Privacy Boundaries:** Accepts only explicitly supplied text (`processText(_:dryRun:)`), enforces `maxInputLength` / `maxStatementsPerInput` / `minStatementLength` bounds, rejects control characters, never reads files/clipboard/microphone/screen/apps/activity/telemetry, never emits raw user text in `redactedSummary` or telemetry, and rejects & redacts sensitive statements (health diagnoses/conditions, politics, religion, ethnicity, sexual orientation, credentials) — including mixed statements.
  - **Separated Pipeline Stages:** Normalization (`NFC`, whitespace, smart quotes, contraction comparison form) → Sentence/line segmentation (preserving quotes, decimals, common abbreviations) → Declarative signal extraction → Conservative category classification (`MemoryCategory`, unresolved when below confidence or conflicted) → Explainable bounded quality scoring (`0.0...1.0`) → Independent hard eligibility gating → Deterministic lexical duplicate/conflict/near-duplicate analysis → Typed `CandidateDecision` (`.accepted`, `.rejected`, `.duplicate`, `.conflictReview`, `.deferred`, `.disabled`).
  - **Single Control Authority & Dry-Run:** Honors `memoryCoordinator.setAutomaticCandidateProcessingEnabled(_:)` directly, supports non-mutating `dryRun` mode, and submits accepted candidates strictly as `.derivedSummary` (`allowsOverwritingExplicit = false`), zero SQLite access inside `Intelligence/`.
- **Known Limitations & Deferred Capabilities:** Rule-based segmentation does not parse rare uncatalogued domain abbreviations; lexical duplicate/contradiction checks (`Jaccard` + curated antonym pairs + negation polarity) cannot capture deep semantic paraphrase; semantic embeddings, vector RAG, LLM consolidation, and memory UI remain deferred to Phase B.

---

## ADR-022: Phase A Product Closure, Adaptive Render Pacing (`15 FPS` Idle / `60 FPS` Active) & Transactional Memory Review (`A14`)
- **Status:** Accepted & Verified (`A14` Stages 2A–2D, 2026-11-28)
- **Context:** After completing `A1`–`A13`, ECHO possessed core desktop embodiment, passive context/activity/personality policies, SQLite persistence, and candidate intelligence, but lacked `PHASE-A` user-facing tray/settings controls, persistent settings, adaptive SpriteKit idle power management (`5.6%–8.4%` idle CPU at constant `60 FPS`), SQLite degraded-mode reporting, and a persisted human-review lifecycle for `A13` `.conflictReview`/`.deferred` candidates.
- **Decision:** Implement `A14` (Option A) across four modular boundaries:
  1. **Bounded Persistent Settings (`EchoSettings`, `SettingsStore`):** Store bounded preferences (`isDesktopPresenceVisible`, `windowOpacity` `[0.35, 1.0]`, `characterScale` `[0.65, 1.50]`, `windowLevel`, `savedWindowOrigin`, `menuBarOnlyMode`, `isAutonomousBehaviorEnabled`, `personalityPreset`, `adaptiveIdleFPS`, `isActivityMonitoringEnabled`, `allowsAutomaticMemoryProcessing`) in `UserDefaults` with clean `A1`–`A13` launch defaults (`menuBarOnlyMode = false`) and corrupt-JSON recovery. Persist `PersonalityPreset` (not transient decaying `EmotionalState`), and restore `savedWindowOrigin` safely via `ScreenGeometry` across disconnected displays.
  2. **Adaptive Render Pacing (`RenderPacingPolicy`, `RenderingConfiguration`, `DesktopRenderer`, `AppDelegate`):** Resolve `.paused` (hidden/sleeping) > disabled adaptive (`60 FPS`) > synchronous `0ms` `.responsive` (`60 FPS`) on hover, pointer interaction, movement, wandering, or active animations > `.lowPowerIdle` (`15 FPS` default, `[5, 30]`) when visible and stationary. Demotion (`60 -> 15 FPS`) is guarded by a cancellable `0.35s` `@MainActor Task` settling guard (`renderDemotionTask`) to prevent thrashing; `CharacterAnimationCoordinator` resets state to `.idle` before emitting `onTapReactionCompleted` so tap reactions demote cleanly.
  3. **Memory Operational Hardening (Schema `v3`):** Upgrade `SQLiteMemoryStore` non-destructively (`v2 -> v3`) with `memory_review_queue` (`ON DELETE SET NULL`), re-entrant `BEGIN IMMEDIATE` / `SAVEPOINT` transactions (`performTransaction`), non-evicting `.pending` capacity bounds (`maxPendingReviewItems = 200`, `rejectedCapacityFull` overflow + diagnostics), `7`-day retention pruning of resolved entries only, atomic `.approveAsNew` / confirmed-only `.supersedeMatched` / `.dismiss` resolution with stale/modified/deleted target rejection, `MemoryStoreStatus` (`.persistentSQLite` vs `.ephemeralFallback`), and a 6-hour periodic maintenance timer.
  4. **Tray & Lazy Settings UI (`EchoApp/UI/`):** Expose controls through `StatusBarController` (`StatusItemProviding`) without altering `ApplicationMenuBuilder`'s 5-item menu, and host a lazy 3-tab SwiftUI `SettingsView` (`Presence`, `Behavior`, `Memory`) released on close (`NSWindowDelegate`) that reuses A12 `exportMemories`/`importMemories`/`clearAllMemories` APIs exclusively via `MemoryCoordinator`.
- **Benchmark Methodology & Results (macOS 26.6, Apple M5 `arm64`, Debug Signed `dist/Echo.app`):**
  - Compared identical clean default settings (`isAutonomousBehaviorEnabled = true`, differing only in `adaptiveIdleFPS`) across two repeated `120s` runs (`ps` instantaneous `%cpu`, cumulative `cputime` interval averages `[T+5s..T+120s]`, `RSS`, `WindowServer`), plus two `30s` stationary controls (`autonomous = false`).
  - `120s` Normal Presence sustained CPU (`[T+5s..T+120s]`): **Adaptive `15 FPS` averaged `3.37%` (Run 1) / `4.11%` (Run 2) (`3.74%` mean, `4.35s`/`4.93s` CPU-s)** vs **Fixed `60 FPS` baseline `8.10%` (Run 1) / `7.89%` (Run 2) (`8.00%` mean, `9.84s`/`9.55s` CPU-s)** — a **`~53%` sustained CPU reduction** (`-4.26` percentage points), with steady-state idle intervals settling at `2.6%–3.1%`.
- **Known Limitations:** `15 FPS` debug-build SpriteKit compositing and 5s activity polling yield `~2.6%–3.7%` sustained idle CPU rather than `<1–2%` static draw; macOS Accessibility permission `-1719` and absent `XCUITest` blocked live GUI click-scripting, leaving mouse-click UI validation to `AppDelegate`/`SettingsViewModel`/`StatusBarController` integration tests plus manual user inspection.

---

## ADR-023: Expressive Animation Vocabulary, Suspended Posture Restoration, Clamped Speech & Policy-Gated Preview Controls (`B5.1`–`B5.4`)
- **Status:** Accepted & Verified (`B5.1`–`B5.4`, 2026-12-03)
- **Context:** After `A14` closed `PHASE-A`, ECHO's idle/walk/tap rig lacked `PHASE-B` (`B5`) expressive postures (`sit`, `sleep`) and reactive states (`greet`, `listen`, `think`, `talk(intensity:)`) plus safe behavior integration and human preview triggers ahead of `PHASE-F` (`echo_core`).
- **Decision:** Implement `B5` incrementally inside the existing `CharacterAnimationCoordinator`, `EchoBehaviorController`, `AppDelegate`, and `EchoApp/UI` boundaries:
  1. **Six-Channel & Posture Coexistence (`B5.1`–`B5.2A`):** Reuse the 6 channels with `.postureSustained` (`25`) for sleep and `.responsive` (`50`) for reactive expressions; keep `.face` unclaimed in `.postureSit` and `.expressiveListen` so natural blinking persists; maintain `suspendedPosture` inside `CharacterAnimationCoordinator` as the single restoration authority.
  2. **Parameterized Non-Interruptible Speech (`B5.2B`):** Implement `.expressiveTalk` (`[.face, .head, .arms]`, `isInterruptible: false` preserving the A5 `future.talk` contract) compatible with `.postureSit`, using `clampTalkIntensity` (`NaN`/bounds safe), `0.04` deadband + `0.055s` clock coalescing, and `0.065s` envelope tweens decoupled from persistent gesture loops.
  3. **Unidirectional Behavior & Session Integration (`B5.3A`–`B5.3B`):** Keep SpriteKit outside `EchoBehaviorController`; emit additive `BehaviorEvent` cases (`postureRequested`, `greetingRequested`, `listeningStarted`, `thinkingStarted`, `talkingStarted`, `talkingIntensityUpdated`, `expressiveSessionEnded`), reconcile coordinator rejections atomically via `reconcileEventDispatch(_:accepted:)`, enforce bounded timeouts using the single `decisionTimer`, and skip FPS recalculation on `.talkingIntensityUpdated`.
  4. **Policy-Gated Preview Controls (`B5.4`):** Expose `AnimationPreviewPreset` through `StatusBarController`'s `"Preview Animation"` submenu and `SettingsView`'s `"Behavior"` tab (with live `Talk Intensity` slider) via `EchoBehaviorController.triggerAnimationPreview(_:talkIntensity:)`, honoring visibility, drag, lock, and pause gates while leaving cooldown intact for `requestGreeting`.
- **Consequences:** All `B5` (`PHASE-B`) visual capabilities are implemented, ad-hoc signed, and regression-tested (`114/114` tests, `0` warnings) with zero audio, LLM, or network dependencies; `EchoBehaviorController`'s direct call to static `CharacterAnimationActions.clampTalkIntensity` inside `EchoPresence` can move to a pure shared value helper when separating `EchoBehaviour` in `PHASE-D`/`PHASE-F`.
