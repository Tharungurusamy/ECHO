# ECHO — Changelog

All notable milestone-level accomplishments verified against acceptance criteria are recorded here.
*(Entries are added only after a milestone passes its testing and acceptance gates—never merely upon code generation.)*

---

## [Unreleased — Macro Phase 1 (`PHASE-A` & `PHASE-B`)]

### Milestone `B5` (`B5.1`–`B5.4`) — Expressive Character States, Behavior Integration & Preview Controls (2026-12-03)
- **`B5.1` (Sustained Postures & Cleanup Hardening):** Added `ActionKey.allKeys` full rig teardown, `.postureSit` (`-19.0`, `[.body, .legs, .arms, .shadow]`, leaving `.head`/`.face` free), `.postureSleep` (`.postureSustained = 25`, all 6 channels), `exitPostureToIdle`, and settled `15 FPS` pacing (`95/95` tests).
- **`B5.2A` (Reactive Vocabulary & Posture Restoration):** Added `.expressiveGreet` (`onGreetCompleted`), `.expressiveListen` (leaves `.face` unclaimed for blinking), `.expressiveThink` (visor-bounded eyes and outward arm clear of torso `zPosition`), and `suspendedPosture` restoration across transitions (`100/100` tests).
- **`B5.2B` (Parameterized Talking `talk(intensity:)`):** Added non-interruptible `.expressiveTalk` (`[.face, .head, .arms]` keeping `.body`/`.legs`/`.shadow` seated when sitting), `clampTalkIntensity` (`NaN`/bounds), `0.04` deadband + `0.055s` clock-throttled `O(1)` coalescing, persistent `TalkActivityBand` head/arm gesture loops, and 500-update stress verification (`105/105` tests).
- **`B5.3A` & `B5.3B` (Behavior & AppDelegate Integration):** Added `BehaviorPostureDirective`, `BehaviorGreetingReason`, `BehaviorExpressionSessionState`, conservative autonomous sit & `.away`-sleep scheduling, cooldown-deduplicated wake/visibility return greeting, policy-gated `beginListening`/`beginThinking`/`startTalking`/`updateTalkingIntensity`/`stopTalking`/`endExpressiveSession` with timeout ceilings and atomic `reconcileEventDispatch` rollback, and unidirectional `AppDelegate` routing without audio/LLM/network coupling (`112/112` tests).
- **`B5.4` (Preview Controls & Documentation Closure):** Added `AnimationPreviewPreset`, policy-gated `EchoBehaviorController.triggerAnimationPreview` (bypassing cooldown only for explicit preview), `StatusBarController` `"Preview Animation"` submenu, `SettingsView` `"Behavior"` tab preview grid + live `Talk Intensity` slider, live `dist/Echo.app` launch/quit verification (`PID 8775`, `CODESIGN_OK`), **`114/114` Swift Testing cases across `16` suites** (`0` compiler warnings), and `ADR-023` doc closure.

### Milestone `A14` — Phase A Closure, Adaptive Render Pacing & Memory Governance (2026-11-28)
- **Stage 2A (Settings & Window/Render Controls):** Added `EchoSettings` & `SettingsStore` under `Sources/EchoPresence/Settings/` preserving `A1`–`A13` launch defaults (`menuBarOnlyMode = false`), extended `DesktopWindowConfiguration`/`DesktopWindowController` with bounded opacity (`[0.35, 1.0]`), center-anchored scale (`[0.65, 1.50]`), and disconnect-safe `restoreWindowOrigin(_:)`, and introduced pure `RenderPacingPolicy` (`15 FPS` `.lowPowerIdle` / `60 FPS` `.responsive` / `.paused`) wired to `DesktopRenderer`.
- **Stage 2B (Memory Operational Hardening):** Upgraded `SQLiteMemoryStore` to Schema `v3` (`v2 -> v3` `memory_review_queue` with `ON DELETE SET NULL`), implemented re-entrant `performTransaction(_:)` (`BEGIN IMMEDIATE` + `SAVEPOINT`) and `InMemoryMemoryStore` snapshot rollback, added non-evicting capacity bounds (`rejectedCapacityFull`), 7-day resolved-only pruning, atomic `.approveAsNew`/confirmed-only `.supersedeMatched`/`.dismiss`, `MemoryStoreStatus`, and privacy-gated `MemoryCandidateEngine` enqueueing.
- **Stage 2C & Stage 2D (App Shell, Lazy UI, Fix & Benchmark Closure):** Integrated `SettingsStore`, `RenderPacingPolicy` (`0.35s` cancellable `@MainActor Task` settling guard), degraded SQLite fallback reporting, and 6-hour periodic maintenance into `AppDelegate`; added testable `StatusBarController` (`StatusItemProviding`) and lazy 3-tab SwiftUI `SettingsWindowController`/`SettingsView` (`Presence`, `Behavior`, `Memory`) reusing A12 export/import/clear APIs; fixed `CharacterAnimationCoordinator` tap-completion ordering so tap reactions demote cleanly back to idle FPS; verified `90/90` tests across 16 suites, zero warnings, signed `dist/Echo.app`, and `~53%` mean sustained idle CPU reduction (`8.00% -> 3.74%`) across repeated `120s` live runs (`ADR-022`).

### Milestone `A13` — Intelligent Memory Candidate Engine (2026-11-26)
- Implemented a modular, deterministic, privacy-first memory candidate intelligence pipeline under `Sources/EchoPresence/Memory/Intelligence/` (`MemoryIntelligenceTypes`, `MemoryTextNormalizer`, `MemoryStatementSegmenter`, `MemorySignalAnalyzer`, `MemoryCategoryClassifier`, `MemoryCandidateScorer`, `MemoryCandidateEligibilityPolicy`, `MemoryDuplicateAnalyzer`, `MemoryCandidateEngine`, `ADR-021`).
- Enforced strict explicit-text input boundaries (empty/whitespace/oversized/control-character rejection), NFC & contraction comparison normalization, quote/abbreviation/decimal-safe segmentation, explainable typed `MemoryReasonCode`s without raw text leakage, conservative sensitive/mixed content rejection & `[redacted]` scrubbing, lexical duplicate/near-duplicate/conflict/supersession analysis protecting `.explicitUser` records, non-mutating `dryRun`, and A12 `setAutomaticCandidateProcessingEnabled(_:)` governance submitting only `.derivedSummary` candidates via `MemoryCoordinator`.
- Exposed `candidateEngine` programmatically in `AppDelegate` with zero unsolicited startup processing and verified zero network APIs and zero direct SQLite imports inside `Intelligence/`.
- Verified `75/75` Swift Testing cases across 14 suites (`EchoMemoryCandidateEngineTests` + updated `EchoAppTests`), zero compiler warnings, signed `dist/Echo.app`, and live GUI telemetry (`PID 10931`, `5.6%` idle CPU, `69824 KB` RSS, WindowServer `id=1531`, clean quit).

### Milestone `A12` — Persistent Memory, Experience Storage & Memory Management Foundation (2026-11-26)
- Implemented ECHO's local persistent memory subsystem under `Sources/EchoPresence/Memory/` (`MemoryTypes`, `MemoryRepository`, `SQLiteMemoryStore`, `MemoryRetrievalService`, `MemoryLifecyclePolicy`, `MemoryCoordinator`, `ADR-020`) backed by system `SQLite3` (`3.51.0`) with zero external or network dependencies.
- Added ACID transactions, `v1 -> v2` schema migration, `.corrupt-*` quarantine recovery, `0700`/`0600` Application Support storage protection, controlled candidate ingestion with deduplication and `.contradicts` conflict preservation for explicit records, deterministic lexical+importance+recency retrieval, bounded 1-hop relationships, lifecycle archival/purge/capacity protection, validated JSON export/import, and future AI compatibility protocols (`MemoryContextProviding`, `MemoryCandidateSubmitting`).
- Integrated startup lifecycle maintenance and clean `shutdown()` into `AppDelegate` without altering `A8`–`A11` behavior loops.
- Verified `67/67` Swift Testing cases across 13 suites (`EchoMemoryTests` + updated `EchoAppTests`), zero compiler warnings, zero network APIs in `Sources/`, signed `dist/Echo.app`, and live GUI launch + Application Support SQLite creation (`PID 10193`, `6.8%` idle CPU, `71744 KB` RSS, WindowServer `id=1287`, clean quit).

### Milestone `A11` — Personality, Emotional Simulation & Behavioral Depth (2026-11-26)
- Implemented ECHO's modular personality subsystem under `Sources/EchoPresence/Personality/` (`PersonalityTypes`, `PersonalityCoordinator`, `ADR-019`) with validated normalized `0.0...1.0` traits and unified presets (`.balanced`, `.calm`, `.playful`, `.curious`).
- Implemented the non-sentient 4-dimension `EmotionalStateEngine` under `Sources/EchoPresence/Personality/EmotionalState/` (`EmotionalTypes`, `EmotionalStateEngine`) featuring homeostatic trait baselines, half-life exponential decay with zero timers/polling, and rapid-interaction spam damping without capturing raw mouse coordinates or histories.
- Implemented `PersonalityBehaviorPolicy` (`PersonalityBehaviorAdjustment`) and integrated personality/emotional modulation conservatively through `PresencePolicyResolver`, `EchoBehaviorController` (reproducible cue variation, pre-wander curious observation, bounded settling/idle modulation), `CharacterAnimationActions`/`CharacterAnimationCoordinator` (`reactionIntensity` `[0.70, 1.30]`), and `AppDelegate` programmatic preset/profile APIs.
- Verified `61/61` Swift Testing cases across 12 suites (`EchoPersonalityTests` + updated `EchoAppTests`), signed `dist/Echo.app`, and live GUI launch with 8s idle telemetry (`PID 9403`, `8.4%` idle CPU, `69072 KB` RSS, WindowServer `id=1226`, clean quit).

### Milestone `A10` — Activity, Attention & Idle Awareness (2026-11-26)
- Implemented a privacy-first coarse desktop activity subsystem under `Sources/EchoPresence/Activity/` (`ActivityTypes`, `ActivityClassifier`, `EchoActivityMonitor`, `ADR-018`) reading scalar inactivity via `CGEventSource.secondsSinceLastEventType` (zero keylogging, global event taps, mouse coordinates, or Accessibility permissions) alongside documented `NSWorkspace` sleep/wake/screen/session lifecycle notifications.
- Implemented `ActivityBehaviorPolicy` and `PresencePolicyResolver` under `Sources/EchoPresence/Behavior/` to conservatively combine `DesktopContext` (A9) and `ActivityState` (A10), strictly prioritizing user interaction, hidden-window pause, lock, and sleep (including SpriteKit renderer loop suspension on sleep).
- Integrated `handleActivityEvent(_:)`, `updatePresencePolicy(_:)`, and programmatic configuration/policy toggles (`setActivityMonitoringEnabled(_:)`, `updateActivityConfiguration(_:)`, `updateActivityPolicy(_:)`, `resetActivityPolicy()`) into `EchoBehaviorController` and `AppDelegate`.
- Verified `55/55` Swift Testing cases across 11 suites (`EchoActivityTests`, `PresencePolicyResolverTests`, updated `EchoAppTests`), signed `dist/Echo.app`, and live GUI launch with 8s idle telemetry (`PID 8805`, `6.1%` idle CPU, `71568 KB` RSS, WindowServer `id=1148`, clean quit).

### Milestone `A9` — Passive Desktop Context Awareness (2026-11-25)
- Implemented a privacy-first passive desktop context subsystem under `Sources/EchoPresence/Context/` (`ContextTypes`, `DesktopContextClassifier`, `EchoContextMonitor`, `ADR-017`) using event-driven `NSWorkspace` notifications (`didActivateApplicationNotification`, hide/unhide), observing only app name, bundle identifier, and coarse display-bounds fullscreen geometry (zero Accessibility/`AXUIElement`, URL/tab, title, clipboard, keyboard, or network access).
- Implemented `ContextBehaviorPolicy` (`ContextBehaviorRule`) in `Sources/EchoPresence/Behavior/ContextBehaviorPolicy.swift` and integrated `handleContextEvent(_:)` into `EchoBehaviorController` and `AppDelegate`, scaling resting intervals and restraining autonomous wandering/ambient cues across categories without overriding user interactions.
- Verified `48/48` Swift Testing cases across 9 suites (`EchoContextTests` + updated `EchoAppTests`), signed `dist/Echo.app`, and live GUI launch (`PID 7929`, `7.1%` CPU, `68848 KB` RSS, WindowServer `id=1041`, clean quit).

### Milestone `A8` — Autonomous Presence & Behavior State Machine (2026-11-25)
- Implemented autonomous desktop behavior under `Sources/EchoPresence/Behavior/` (`BehaviorTypes`, `WanderTargetPlanner`, `EchoBehaviorController`, `ADR-016`) with discrete `.resting`, `.observing`, `.wandering`, `.settling`, and `.paused` states driven by a single coalesced `Timer` (no resting polling loops).
- Built pure screen-aware `WanderTargetPlanner` respecting `visibleFrame`, `edgePadding`, `minWanderDistance`..`maxWanderDistance`, negative multi-monitor coordinates, and opt-in cross-display hops.
- Wired `behaviorAmbientCue` at `.microBehaviour` priority in `CharacterAnimationCoordinator` (yielding to gaze, walk, drag, and tap), strict interaction preemption + `postInteractionCooldown`, hide/show interaction-state reset, `setAutonomousEnabled(_:)`, and `AppDelegate` lifecycle/event fan-out.
- Verified `43/43` Swift Testing cases across 8 suites (`EchoBehaviorTests` + updated `EchoAppTests`), signed `dist/Echo.app`, and live GUI launch (`PID 7484`, `7.2%` CPU, `68704 KB` RSS, WindowServer `id=969`, clean quit).

### Milestone `A7` — Direct Pointer Interaction, Dragging & Cursor Awareness (2026-11-25)
- Implemented pointer interaction under `Sources/EchoPresence/Interaction/` (`InteractionTypes`, `EchoInteractionController`, `ADR-015`) with `dragThreshold` tap-vs-drag classification, `tapReactionCooldown`, immediate `movementController.cancel()` on `mouseDown`, global screen-clamped dragging across multi-monitor coordinates, and normalized hover cursor gaze.
- Added `acceptsFirstMouse`, `NSTrackingArea`, `interactiveHitRect()`, and transparent-corner `hitTest(_:)` pass-through on `SpriteKitRenderView` & `DesktopContentView`.
- Added `interactionGaze`, `interactionPickedUp`, and `interactionTapReact` animations in `CharacterAnimationCoordinator`/`CharacterAnimationActions` (plus `pause()`/`resume()` transient-animation recovery fix) and wired `interactionController` in `AppDelegate`.
- Verified `36/36` Swift Testing cases across 7 suites, signed `dist/Echo.app`, and live GUI launch (`PID 6849`, `7.0%` CPU, `70880 KB` RSS, WindowServer `id=923`, clean quit).

### Milestone `A6` — Desktop Movement Engine & Navigation Foundation (2026-11-25)
- Implemented ECHO's desktop movement engine under `Sources/EchoPresence/Movement/` (`MovementConfiguration`, `MovementTypes`, `MovementKinematics`, `EchoMovementController`, `ADR-014`) with time-based acceleration/deceleration, `CADisplayLink` pacing, request validation, `ScreenGeometry` clamping, negative-coordinate multi-display navigation, and screen-disconnect recovery.
- Integrated decoupled `MovementEvent` signals into `CharacterAnimationCoordinator` (`locomotionWalk` + `setFacingDirection`) and lifecycle hooks into `AppDelegate`.
- Verified `31/31` Swift Testing cases across 6 suites (including live `CADisplayLink` RunLoop arrival), signed `dist/Echo.app`, and live GUI launch (`PID 5938`, `7.4%` CPU, `70688 KB` RSS, WindowServer `id=844`, clean quit).

### Milestone `A5` — Character Animation Engine & Natural Idle Behaviour (2026-11-25)
- Implemented ECHO's modular SpriteKit animation system under `Sources/EchoPresence/Animation/` (`AnimationConfiguration`, `AnimationTypes`, `CharacterAnimationActions`, `CharacterAnimationCoordinator`) with per-channel priority arbitration (`ADR-013`), natural breathing, randomized single/double blinking, head micro-movements, body weight shifts, and visibility pause/resume cleanup.
- Integrated `CharacterAnimationCoordinator` into `EchoRenderScene` and `DesktopRenderer` without modifying `AppDelegate` or `DesktopWindowController`.
- Verified `24/24` Swift Testing cases across 5 suites, signed `dist/Echo.app`, and live 6s GUI animated run (`PID 5335`, `6.8%` CPU at 60 FPS active idle, `70688 KB` RSS, WindowServer `id=798`, clean quit).

### Milestone `A4` — Character Visual Foundation & Modular Character Rig (2026-11-25)
- Designed and implemented ECHO's initial visual identity and modular SpriteKit rig under `Sources/EchoPresence/Character/` (`CharacterAppearanceConfiguration`, `CharacterHeadNode`, `CharacterFaceNode`, `CharacterTorsoNode`, `CharacterLimbNode`, `CharacterShadowNode`, `EchoCharacterNode`) with articulated neck, shoulder, hip, and body-root pivots.
- Replaced `TemporaryTestObjectNode` with `EchoCharacterNode` inside `EchoRenderScene` and removed `TemporaryTestObjectNode.swift`.
- Verified `19/19` Swift Testing cases across 4 suites (`EchoAppTests`, `DesktopWindowTests`, `DesktopRendererTests`, `EchoCharacterTests`), signed `dist/Echo.app`, and live GUI WindowServer rendering (`PID 4732`, `0.4%` CPU, `70544 KB` RSS, `id=754`, `layer=3`, `onscreen=1`, clean quit).

### Milestone `A3` — Rendering Surface & Renderer Foundation (2026-11-25)
- Selected **SpriteKit** (`ADR-008` Accepted) and implemented `Sources/EchoPresence/Rendering/` (`RenderingConfiguration`, `SpriteKitRenderView`, `EchoRenderScene`, `TemporaryTestObjectNode`, `DesktopRenderer`) with `allowsTransparency = true`, `.clear` scene background, centered `(0.5, 0.5)` anchor, aspect-preserving resize, and pause-when-hidden lifecycle.
- Integrated `DesktopRenderer` into `DesktopContentView` and `AppDelegate` cleanly without coupling `DesktopWindowController` to SpriteKit.
- Verified `15/15` Swift Testing cases (including pixel alpha transparency `cornerAlpha == 0` / `centerAlpha > 200`), signed `dist/Echo.app`, and live GUI WindowServer rendering (`id=728`, `layer=3`, `onscreen=1`, `240x240`, `2.4%` launch CPU, `70352 KB` RSS, clean quit).

### Milestone `A2` — Transparent Desktop Window Foundation (2026-11-25)
- Added `EchoPresence` SwiftPM module (`DesktopWindowConfiguration`, `ScreenGeometry`, `DesktopContentView`, `DesktopPanel`, `DesktopWindowController`) implementing a borderless, transparent, non-activating desktop `NSPanel` (`ignoresMouseEvents = true`, `hasShadow = false`, `.canJoinAllSpaces`, `.stationary`, `.ignoresCycle`, `visibleFrame` clamping, screen-change observer).
- Integrated `DesktopWindowController` lifecycle cleanly into `AppDelegate` without coupling window logic to application bootstrap.
- Verified `9/9` Swift Testing cases (`EchoAppTests` + `EchoPresenceTests`), signed `dist/Echo.app`, and live WindowServer window properties (`layer=3`, `onscreen=1`, `240x240`, clean quit).

### Milestone `A1` — Application Bootstrap (2026-11-25)
- Initialized Git repository, Swift 6 `Package.swift` (`.macOS(.v15)`), `Resources/Info.plist.template`, `README.md`, and `scripts/{bundle-app.sh,run-dev.sh,verify.sh}` supporting paths with spaces and CLT-only `Testing.framework` execution.
- Implemented native AppKit bootstrap in `Sources/EchoApp/` (`main.swift`, `AppConfiguration`, `AppLifecycleTracker`, `ApplicationMenuBuilder`, `AppDelegate`) with `About ECHO`, `Hide ECHO`, `Hide Others`, `Show All`, and `Quit ECHO`.
- Verified `./scripts/verify.sh` (`5/5` Swift Testing cases passed, signed `dist/Echo.app` verified) and live macOS GUI launch/quit (`com.echo.desktop`).

## [Unreleased — Pre-Implementation]

### Step 3 — Detailed Development Roadmap & Milestone Planning (2026-11-25)
- Established the 16-phase, 64-milestone master roadmap (`PHASE-A` through `PHASE-P`) aligned with the Step 2 architecture.
- Resolved phase execution order (`PHASE-F` AI Backend Foundation precedes `PHASE-E` Custom Neural Behaviour Model integration; `PHASE-D` seeds `InternalState` before `PHASE-K` full Personality/homeostatic integration).
- Added milestone workflow, status system, testing strategy, and tracking documents:
  - `docs/ROADMAP.md`
  - `docs/MILESTONES.md`
  - `docs/CURRENT_PHASE.md`
  - `docs/TASKS.md`
  - `docs/SESSION_LOG.md`
  - `docs/TESTING.md`
  - `docs/CHANGELOG.md`

### Step 2 — Complete System Architecture & Technical Design (2026-11-25)
- Defined the Dual-Runtime Architecture (`Echo.app` in Swift 6/AppKit + `echo_core` Python sidecar over UDS) and all 18 system boundaries.
- Documented 8 end-to-end data flows, technology matrix, project layout, and 10 Architectural Decision Records (`ADR-001`–`ADR-010`) in:
  - `docs/ARCHITECTURE.md`
  - `docs/SYSTEM_BOUNDARIES.md`
  - `docs/DATA_FLOW.md`
  - `docs/TECH_STACK.md`
  - `docs/PROJECT_STRUCTURE.md`
  - `docs/ARCHITECTURAL_DECISIONS.md`

### Step 1 — Project Understanding, Technical Discovery & Environment Audit (2026-11-25)
- Inspected empty workspace `/Users/tharun/projects/ai agent` and audited host environment (`macOS 26.6`, Apple M5, 24 GiB RAM, Swift `6.3.3`, CLT-only without Xcode/`XCTest`, Python `3.9.6`, `sqlite3 3.51.0`).
