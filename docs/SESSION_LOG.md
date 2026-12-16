# ECHO — Session Log

Concise chronological record of work performed, files changed, verification executed, issues found, and next steps.

---

## Session 1 — Step 1: Project Understanding & Environment Discovery
- **Date:** 2026-11-25
- **Work Performed:**
  - Inspected `/Users/tharun/projects/ai agent` (confirmed empty, no Git repo, space in directory path).
  - Audited host environment: macOS `26.6` (`25G72`), Apple M5 (`arm64`), 24 GiB RAM, Apple Command Line Tools `26.6`, Swift `6.3.3`, SwiftPM `6.3.3`, `MacOSX26.5.sdk`, `Testing.framework`, `/usr/bin/codesign`, `/usr/bin/sqlite3` (`3.51.0`), CLT Python `3.9.6`. Confirmed full Xcode (`xcodebuild`) and `XCTest` are absent.
  - Assessed technical feasibility across all 14 domains and drafted preliminary architecture and 8-phase sketch.
- **Files Changed:** None (read-only discovery step).
- **Tests:** Environment probe commands only; no source code or test targets created.
- **Issues / Constraints Identified:**
  1. No Xcode / `XCTest` → must build via SwiftPM + `.app` bundler script and test via `Testing.framework`.
  2. System CLT Python `3.9.6` is incompatible with modern ML/RAG stacks → isolate Python 3.11+ later in Phase 3+.
  3. Workspace directory name (`ai agent`) contains a space → scripts must consistently quote paths.
- **Next Steps:** Proceed to Step 2 complete architecture design.

---

## Session 2 — Step 2: Complete System Architecture & Technical Design
- **Date:** 2026-11-25
- **Work Performed:**
  - Finalized the Dual-Runtime Architecture (`Echo.app` in Swift 6/AppKit + `echo_core` Python 3.11+ sidecar over `0600` Unix Domain Socket).
  - Defined strict boundaries across all 18 components, 4-stage Behaviour Decision pipeline, PyTorch Tabular MLP design, 5-type Memory vs 14-stage Hybrid RAG separation, Rapid Learning reversible policy deltas, Personality vs Swift `InternalState`, Voice barge-in, tiered opt-in Perception, and risk-tiered Agent/Tool execution.
  - Documented 8 end-to-end data flows and 10 Architectural Decision Records (`ADR-001`–`ADR-010`).
- **Files Changed:** Created `docs/ARCHITECTURE.md`, `docs/SYSTEM_BOUNDARIES.md`, `docs/DATA_FLOW.md`, `docs/TECH_STACK.md`, `docs/PROJECT_STRUCTURE.md`, `docs/ARCHITECTURAL_DECISIONS.md`.
- **Tests:** Verified workspace directory listing (`ls -la`) confirming only `docs/` and the 6 markdown files exist.
- **Issues Identified:** None.
- **Next Steps:** Proceed to Step 3 detailed roadmap and milestone planning.

---

## Session 3 — Step 3: Detailed Development Roadmap & Milestone Planning
- **Date:** 2026-11-25
- **Work Performed:**
  - Transformed the finalized architecture into a 16-phase, 64-milestone incremental roadmap (`PHASE-A` through `PHASE-P`).
  - Refined execution dependencies so `PHASE-F` (AI Backend Foundation & `EchoBridge`) precedes `PHASE-E` (Custom Neural Behaviour Model) integration, and split `InternalState` seed (`PHASE-D`) from full homeostatic Personality integration (`PHASE-K`).
  - Created all 7 project tracking & governance documents under `docs/`.
- **Files Changed:** Created `docs/ROADMAP.md`, `docs/MILESTONES.md`, `docs/CURRENT_PHASE.md`, `docs/TASKS.md`, `docs/SESSION_LOG.md`, `docs/TESTING.md`, `docs/CHANGELOG.md`.
- **Tests:** Workspace inspection confirming zero application source code, packages, or models created.
- **Issues / Notes:** Highlighted `PHASE-F` before `PHASE-E` execution order in `ROADMAP.md` for architectural consistency with `ADR-001`/`ADR-003`.
- **Next Steps:** Await user approval to begin **Milestone `A1`** (`PHASE-A` — Desktop Foundation).

---

## Session 4 — Step 4: Phase 1 Desktop Foundation Detailed Technical Design
- **Date:** 2026-11-25
- **Work Performed:**
  - Reviewed all existing architecture and roadmap docs (`ARCHITECTURE.md`, `SYSTEM_BOUNDARIES.md`, `DATA_FLOW.md`, `TECH_STACK.md`, `PROJECT_STRUCTURE.md`, `ARCHITECTURAL_DECISIONS.md`, `ROADMAP.md`, `MILESTONES.md`, `CURRENT_PHASE.md`, `TASKS.md`, `TESTING.md`, `CHANGELOG.md`).
  - Reconciled Macro Phase 1 scope (`PHASE-A` + `PHASE-B` + `PHASE-C`) and verified Swift 6.3.3 `PackageDescription` platform version support (`.macOS(.v15)` available).
  - Designed Phase 1 in detail: modular Swift component boundaries (`EchoApp`, `EchoPresence`, `EchoPlatform`), `NSPanel` windowing & hit-testing, multi-display clamping, `CharacterRenderer` & layered rig strategy, composable `AnimationController`, spring-kinematic `MovementController`, bounded cursor interaction, `SettingsStore` + status menu, and Phase 1 testing/acceptance criteria.
- **Files Changed:** Updated `docs/ARCHITECTURE.md`, `docs/ARCHITECTURAL_DECISIONS.md`, `docs/ROADMAP.md`, `docs/MILESTONES.md`, `docs/CURRENT_PHASE.md`, `docs/TASKS.md`, `docs/TESTING.md`, `docs/SESSION_LOG.md`.
- **Tests:** Read-only check of SwiftPM `PackageDescription` `.swiftinterface` confirming `.v14`, `.v15`, `.v26` `MacOSVersion` symbols. Zero source code or assets created.
- **Issues / Notes:** Identified and documented Macro Phase 1 naming alignment (`ADR-011`) and added `C5` for Phase 1 integration & idle energy verification.
- **Next Steps:** Await user approval of the Phase 1 technical design and permission to execute Milestone `A1`.

---

## Session 5 — Milestone A1: Application Bootstrap Implementation
- **Date:** 2026-11-25
- **Work Performed:**
  - Initialized Git + `.gitignore`, `Package.swift` (Swift 6.0, `.macOS(.v15)`), `Resources/Info.plist.template`, `README.md`, and `scripts/{bundle-app.sh,run-dev.sh,verify.sh}`.
  - Implemented `EchoApp` (`main.swift`, `AppConfiguration.swift`, `AppLifecycle.swift`, `ApplicationMenuBuilder.swift`, `AppDelegate.swift`) with native AppKit entry, lifecycle state tracking, and `ECHO` application menu (`About ECHO`, `Hide ECHO`, `Hide Others`, `Show All`, `Quit ECHO`).
  - Implemented `Tests/EchoAppTests/EchoAppTests.swift` using `Testing.framework`.
- **Files Changed:** Created `.gitignore`, `Package.swift`, `README.md`, `Resources/Info.plist.template`, `scripts/*.sh`, `Sources/EchoApp/*.swift`, `Tests/EchoAppTests/EchoAppTests.swift`; updated `docs/{ROADMAP,MILESTONES,CURRENT_PHASE,TASKS,TESTING,SESSION_LOG,CHANGELOG}.md`.
- **Tests:** `./scripts/verify.sh` passed (`swift build`, `5/5` `EchoAppTests`, ad-hoc `codesign --verify --deep --strict dist/Echo.app`). Live GUI launch (`open -n -W`), `lsappinfo` inspection (`com.echo.desktop`, PID 2941, Foreground), and clean `osascript` quit verified.
- **Issues / Notes:** Discovered CLT SwiftPM `swift test` passes `-I` instead of `-F` for `Testing.framework` and omits `@rpath` for `lib_TestingInterop.dylib`; resolved cleanly in `scripts/verify.sh` using `$(xcode-select -p)/Library/Developer/{Frameworks,usr/lib}`. Deferred `EchoPresence`/`EchoPlatform` Package targets until `A3`/`A4` to avoid empty placeholders.
- **Next Steps:** Stop after `A1` and await user approval for Milestone `A2`.

---

## Session 6 — Milestone A2: Transparent Desktop Window Foundation
- **Date:** 2026-11-25
- **Work Performed:**
  - Verified A1 baseline health (`./scripts/verify.sh` passed 5/5 before edits).
  - Created `Sources/EchoPresence/` (`DesktopWindowConfiguration.swift`, `ScreenGeometry.swift`, `DesktopContentView.swift`, `DesktopPanel.swift`, `DesktopWindowController.swift`) and added `EchoPresence` + `EchoPresenceTests` to `Package.swift`.
  - Integrated `DesktopWindowController` into `AppDelegate` (`show()` on `didFinishLaunching`, `close()` on `willTerminate`).
  - Added `Tests/EchoPresenceTests/DesktopWindowTests.swift` and updated `Tests/EchoAppTests/EchoAppTests.swift`.
- **Files Changed:** `Package.swift`, `scripts/verify.sh` (banner text), `Sources/EchoApp/AppDelegate.swift`, `Sources/EchoPresence/*.swift`, `Tests/EchoPresenceTests/DesktopWindowTests.swift`, `Tests/EchoAppTests/EchoAppTests.swift`, `docs/{ROADMAP,MILESTONES,CURRENT_PHASE,TASKS,TESTING,SESSION_LOG,CHANGELOG}.md`.
- **Tests:** `./scripts/verify.sh` passed (`9/9` tests in 2 suites in 0.045s, signed `dist/Echo.app`). Live GUI launch (`open -g -n -W`) + `CGWindowListCopyWindowInfo` verified onscreen borderless window (`layer=3`, `onscreen=1`, `240x240` at `(1198,684)`, `name=<none>`) and clean `osascript` quit.
- **Issues / Notes:** Swift 6 strict concurrency rejected accessing non-Sendable `NSObjectProtocol` observer token from `nonisolated deinit`; resolved cleanly using Swift 6 `isolated deinit` in `DesktopWindowController`.
- **Next Steps:** Stop after `A2` and await user approval for Milestone `A3`.

---

## Session 7 — Milestone A3: Rendering Surface & Renderer Foundation
- **Date:** 2026-11-25
- **Work Performed:**
  - Verified A1/A2 baseline health (`./scripts/verify.sh` passed 9/9 before edits).
  - Selected SpriteKit (`ADR-008` finalized) and implemented `Sources/EchoPresence/Rendering/` (`RenderingConfiguration.swift`, `TemporaryTestObjectNode.swift`, `EchoRenderScene.swift`, `SpriteKitRenderView.swift`, `DesktopRenderer.swift`).
  - Integrated `DesktopRenderer` with `DesktopContentView.onBoundsSizeChanged`, `DesktopWindowController.onVisibilityChanged`, and `AppDelegate` startup/shutdown without coupling window controller to SpriteKit.
  - Added `Tests/EchoPresenceTests/DesktopRendererTests.swift` (including rendered pixel RGBA alpha check via `SKView.texture(from:)`) and updated `AppDelegate` integration test.
- **Files Changed:** Created `Sources/EchoPresence/Rendering/*.swift`, `Tests/EchoPresenceTests/DesktopRendererTests.swift`; modified `DesktopContentView.swift`, `DesktopWindowController.swift`, `AppDelegate.swift`, `EchoAppTests.swift`, `docs/{ARCHITECTURAL_DECISIONS,TECH_STACK,ROADMAP,MILESTONES,CURRENT_PHASE,TASKS,TESTING,SESSION_LOG,CHANGELOG}.md`.
- **Tests:** `./scripts/verify.sh` passed (`15/15` tests in 3 suites in 0.131s, signed `dist/Echo.app`). Live GUI launch verified PID 4028 (`2.4%` CPU at launch, `70352 KB` RSS, WindowServer `id=728`, `layer=3`, `onscreen=1`, `240x240`) and clean `osascript` quit.
- **Issues / Notes:** None; `SpriteKit` builds cleanly via SwiftPM on CLT-only macOS 26.6.
- **Next Steps:** Stop after `A3` and await user approval for Milestone `A4`.

---

## Session 8 — Milestone A4: Character Visual Foundation & Modular Character Rig
- **Date:** 2026-11-25
- **Work Performed:**
  - Verified A1–A3 baseline health (`./scripts/verify.sh` passed 15/15 before edits).
  - Designed and implemented ECHO's modular character rig under `Sources/EchoPresence/Character/`: `CharacterAppearanceConfiguration`, `CharacterHeadNode`, `CharacterFaceNode`, `CharacterTorsoNode`, `CharacterLimbNode`, `CharacterShadowNode`, and `EchoCharacterNode` (with neck, shoulder, hip, and body-root pivots).
  - Replaced `TemporaryTestObjectNode` in `EchoRenderScene` with `EchoCharacterNode` (`SceneScalableContent`), and removed `TemporaryTestObjectNode.swift`.
  - Added `Tests/EchoPresenceTests/EchoCharacterTests.swift` and updated `DesktopRendererTests.swift` + `EchoAppTests.swift`.
- **Files Changed:** Created `Sources/EchoPresence/Character/*.swift`, `Tests/EchoPresenceTests/EchoCharacterTests.swift`; removed `TemporaryTestObjectNode.swift`; modified `EchoRenderScene.swift`, `DesktopRendererTests.swift`, `EchoAppTests.swift`, `docs/{ROADMAP,MILESTONES,CURRENT_PHASE,TASKS,TESTING,SESSION_LOG,CHANGELOG}.md`.
- **Tests:** `./scripts/verify.sh` passed (`19/19` tests in 4 suites in 0.080s, signed `dist/Echo.app`). Live GUI launch verified PID 4732 (`0.4%` CPU, `70544 KB` RSS, WindowServer `id=754`, `layer=3`, `onscreen=1`, `240x240`) and clean `osascript` quit.
- **Issues / Notes:** None.
- **Next Steps:** Stop after `A4` and await user approval for Milestone `A5`.

---

## Session 9 — Milestone A5: Character Animation Engine & Natural Idle Behaviour
- **Date:** 2026-11-25
- **Work Performed:**
  - Verified A1–A4 baseline health (`./scripts/verify.sh` passed 19/19 before edits).
  - Implemented `Sources/EchoPresence/Animation/` (`AnimationConfiguration.swift`, `AnimationTypes.swift`, `CharacterAnimationActions.swift`, `CharacterAnimationCoordinator.swift`) with per-channel arbitration (`body`, `head`, `face`, `arms`, `legs`, `shadow`), priority preemption, smooth SpriteKit easing, coordinated breathing, randomized natural blinking (single + double), head micro-movements, body weight shifts, and visibility pause/resume.
  - Integrated `CharacterAnimationCoordinator` into `EchoRenderScene` and `DesktopRenderer` visibility/shutdown lifecycle.
  - Added deterministic `Tests/EchoPresenceTests/CharacterAnimationTests.swift` and updated `Tests/EchoAppTests/EchoAppTests.swift`.
- **Files Changed:** Created `Sources/EchoPresence/Animation/*.swift`, `Tests/EchoPresenceTests/CharacterAnimationTests.swift`; modified `EchoRenderScene.swift`, `DesktopRenderer.swift`, `EchoAppTests.swift`, `docs/{ARCHITECTURAL_DECISIONS,ROADMAP,MILESTONES,CURRENT_PHASE,TASKS,TESTING,SESSION_LOG,CHANGELOG}.md`.
- **Tests:** `./scripts/verify.sh` passed (`24/24` tests in 5 suites in 0.090s, signed `dist/Echo.app`). Live 6s GUI run verified PID 5335 (`6.8%` CPU at 60 FPS active idle, `70688 KB` RSS, WindowServer `id=798`, `layer=3`, `onscreen=1`, `240x240`) and clean `osascript` quit.
- **Issues / Notes:** Added `import CoreGraphics` in `AnimationConfiguration.swift` for `CGPoint` default value; observed 6.8% CPU during continuous 60 FPS `SKShapeNode` idle breathing (candidate for 24–30 FPS calm-idle tuning during `C5` optimization).
- **Next Steps:** Stop after `A5` and await user approval for Milestone `A6`.

---

## Session 10 — Milestone A6: Desktop Movement Engine & Navigation Foundation
- **Date:** 2026-11-25
- **Work Performed:**
  - Verified A1–A5 baseline health (`./scripts/verify.sh` passed 24/24 before edits).
  - Implemented `Sources/EchoPresence/Movement/` (`MovementConfiguration.swift`, `MovementTypes.swift`, `MovementKinematics.swift`, `EchoMovementController.swift`) with smooth acceleration/deceleration, request validation, `ScreenGeometry` clamping, negative-coordinate multi-monitor navigation, display-disconnect revalidation, `CADisplayLink` pacing, and interruption/cancellation.
  - Added decoupled `locomotionWalk` and `setFacingDirection` support in `CharacterAnimationCoordinator`/`CharacterAnimationActions` and wired movement lifecycle into `AppDelegate`.
  - Added `Tests/EchoPresenceTests/EchoMovementTests.swift` (including live `CADisplayLink` RunLoop arrival verification) and updated `Tests/EchoAppTests/EchoAppTests.swift`.
- **Files Changed:** Created `Sources/EchoPresence/Movement/*.swift`, `Tests/EchoPresenceTests/EchoMovementTests.swift`; modified `AnimationTypes.swift`, `CharacterAnimationActions.swift`, `CharacterAnimationCoordinator.swift`, `AppDelegate.swift`, `EchoAppTests.swift`, `docs/{ARCHITECTURAL_DECISIONS,ROADMAP,MILESTONES,CURRENT_PHASE,TASKS,TESTING,SESSION_LOG,CHANGELOG}.md`.
- **Tests:** `./scripts/verify.sh` passed (`31/31` tests in 6 suites in 0.530s, including live 0.470s `CADisplayLink` RunLoop arrival, signed `dist/Echo.app`). Live GUI launch verified PID 5938 (`7.4%` CPU, `70688 KB` RSS, WindowServer `id=844`, `layer=3`, `onscreen=1`, `240x240`) and clean `osascript` quit.
- **Issues / Notes:** Caught and fixed three issues during development: added `NSObject` inheritance for `@objc CADisplayLink` target, added braking-envelope minimum approach speed floor in `MovementKinematics` so deceleration never stalls short of `arrivalTolerance`, and fixed `RunLoop.main.run(mode: .default, ...)` in the live `CADisplayLink` test.
- **Next Steps:** Stop after `A6` and await user approval for Milestone `A7`.

---

## Session 11 — Milestone A7: Direct Pointer Interaction, Dragging & Cursor Awareness
- **Date:** 2026-11-25
- **Work Performed:**
  - Verified A1–A6 baseline health (`./scripts/verify.sh` passed 31/31 before edits).
  - Implemented `Sources/EchoPresence/Interaction/` (`InteractionTypes.swift`, `EchoInteractionController.swift`) handling hover gaze, tap-vs-drag threshold & cooldown, immediate `movementController.cancel()` on `mouseDown`, and screen-clamped global dragging.
  - Added `acceptsFirstMouse`, `NSTrackingArea`, `interactiveHitRect()`, and transparent-corner `hitTest(_:)` pass-through to `SpriteKitRenderView` & `DesktopContentView`, plus `onPointerEvent` forwarding in `DesktopRenderer`.
  - Added `interactionGaze`, `interactionPickedUp`, and `interactionTapReact` animations in `AnimationTypes`, `CharacterAnimationActions`, and `CharacterAnimationCoordinator`, wired in `AppDelegate`.
  - Added `Tests/EchoPresenceTests/EchoInteractionTests.swift` and updated `Tests/EchoAppTests/EchoAppTests.swift`.
- **Files Changed:** Created `Sources/EchoPresence/Interaction/*.swift`, `Tests/EchoPresenceTests/EchoInteractionTests.swift`; modified `SpriteKitRenderView.swift`, `DesktopContentView.swift`, `DesktopRenderer.swift`, `AnimationTypes.swift`, `CharacterAnimationActions.swift`, `CharacterAnimationCoordinator.swift`, `AppDelegate.swift`, `EchoAppTests.swift`, `docs/{ARCHITECTURAL_DECISIONS,ROADMAP,MILESTONES,CURRENT_PHASE,TASKS,TESTING,SESSION_LOG,CHANGELOG}.md`.
- **Tests:** `./scripts/verify.sh` passed (`36/36` tests in 7 suites in 0.552s, signed `dist/Echo.app`). Live GUI launch verified PID 6849 (`7.0%` CPU, `70880 KB` RSS, WindowServer `id=923`, `layer=3`, `onscreen=1`, `240x240`) and clean `osascript` quit.
- **Issues / Notes:** Caught and fixed a lifecycle bug in `CharacterAnimationCoordinator.pause()`: when hiding mid-transient animation (`.animating(.interactionTapReact)`), `wasIdleBeforePause` had evaluated to `false` and blocked `resume()` from restoring `.idle`; fixed `pause()` to clear transient actions cleanly and resume back into `.idle`.
- **Next Steps:** Stop after `A7` and await user approval for Milestone `A8`.

---

## Session 12 — Milestone A8: Autonomous Presence & Behavior State Machine
- **Date:** 2026-11-25
- **Work Performed:**
  - Implemented `Sources/EchoPresence/Behavior/` (`BehaviorTypes.swift`, `WanderTargetPlanner.swift`, `EchoBehaviorController.swift`, `ADR-016`) with discrete `.resting`, `.observing`, `.wandering`, `.settling`, and `.paused` states driven by a single coalesced `Timer` (zero idle polling loops).
  - Enforced `visibleFrame` + `edgePadding` bounds, `[minWanderDistance, maxWanderDistance]`, negative multi-monitor support, opt-in cross-display wandering, strict interaction preemption + `postInteractionCooldown`, and `setAutonomousEnabled(_:)`.
  - Added `.behaviorAmbientCue` (`AnimationTypes.swift`) and `.microBehaviour` priority handling in `CharacterAnimationCoordinator`, plus `AppDelegate` event fan-out (`MovementEvent`, `InteractionEvent`, `onTapReactionCompleted`), hide/show state sync, and clean `shutdown()`.
  - Added `Tests/EchoPresenceTests/EchoBehaviorTests.swift` (7 tests) and updated `Tests/EchoAppTests/EchoAppTests.swift`.
- **Files Changed:** Created `Sources/EchoPresence/Behavior/*.swift`, `Tests/EchoPresenceTests/EchoBehaviorTests.swift`; modified `AnimationTypes.swift`, `CharacterAnimationCoordinator.swift`, `AppDelegate.swift`, `EchoAppTests.swift`, `docs/{ARCHITECTURAL_DECISIONS,ROADMAP,MILESTONES,CURRENT_PHASE,TASKS,TESTING,SESSION_LOG,CHANGELOG}.md`.
- **Tests:** `./scripts/verify.sh` passed (`43/43` tests in 8 suites in 0.556s, zero warnings, signed `dist/Echo.app` verified via `codesign --verify --deep --strict`). Live GUI launch (`open -g -n`) verified PID 7484 (`7.2%` CPU, `68704 KB` RSS, WindowServer `id=969`, `layer=3`, `onscreen=1`, `240x240` at `(1198, 684)`) and clean `osascript` quit.
- **Issues / Notes:** Caught and fixed two state-machine edge cases during verification: separated `.settling -> .resting` from immediate next-tick wander execution so settling always pauses for an idle interval first, and cleared stale `isUserInteracting` / synced live `InteractionController` state across `handleVisibilityChanged(false/true)`.
- **Next Steps:** Stop after `A8` and await user review/approval for the next milestone (`A9` / Phase 2).

---

## Session 13 — Milestone A9: Passive Desktop Context Awareness
- **Date:** 2026-11-25
- **Work Performed:**
  - Audited repository layout, docs, and `A1`–`A8` source modules before coding.
  - Created `Sources/EchoPresence/Context/` (`ContextTypes.swift`, `DesktopContextClassifier.swift`, `EchoContextMonitor.swift`, `ADR-017`) using event-driven `NSWorkspace` notifications and strict metadata-only privacy boundaries (app name, bundle ID, coarse fullscreen bounds; zero `AXUIElement`, URLs, tabs, window content, clipboard, keyboard, or network access).
  - Created `Sources/EchoPresence/Behavior/ContextBehaviorPolicy.swift` and integrated `handleContextEvent(_:)` and context-scaled resting/wandering constraints into `EchoBehaviorController.swift` and `AppDelegate.swift`.
  - Added `Tests/EchoPresenceTests/EchoContextTests.swift` (5 tests) and updated `Tests/EchoAppTests/EchoAppTests.swift`.
- **Files Changed:** Created `Sources/EchoPresence/Context/*.swift`, `Sources/EchoPresence/Behavior/ContextBehaviorPolicy.swift`, `Tests/EchoPresenceTests/EchoContextTests.swift`; modified `EchoBehaviorController.swift`, `EchoContextMonitor.swift`, `AppDelegate.swift`, `EchoAppTests.swift`, `docs/{ARCHITECTURAL_DECISIONS,ROADMAP,MILESTONES,CURRENT_PHASE,TASKS,TESTING,SESSION_LOG,CHANGELOG}.md`.
- **Tests:** `./scripts/verify.sh` passed (`48/48` tests in 9 suites in 0.564s, zero warnings, signed `dist/Echo.app` verified via `codesign --verify --deep --strict`). Live GUI launch (`open -g -n`) verified PID 7929 (`7.1%` CPU, `68848 KB` RSS, WindowServer `id=1041`, `layer=3`, `onscreen=1`, `240x240` at `(1198, 684)`) and clean `osascript` quit.
- **Issues / Notes:** Caught and fixed hide/show context re-sync symmetry: cleared `currentContext = .unavailable` in `EchoContextMonitor.stop()` so restarting monitoring when showing the window always emits a fresh `.contextUpdated` event even if the frontmost app did not change while hidden.
- **Next Steps:** Stop after `A9` and await user review/approval for the next milestone.

---

## Session 14 — Milestone A10: Activity, Attention & Idle Awareness
- **Date:** 2026-11-26
- **Work Performed:**
  - Completed Phase 0 audit and verified `CGEventSource.secondsSinceLastEventType` (`1.598s`) vs `IOHIDIdleTime` (`1.738s`) on macOS `26.6` / Swift `6.3.3`.
  - Created `Sources/EchoPresence/Activity/` (`ActivityTypes.swift`, `ActivityClassifier.swift`, `EchoActivityMonitor.swift`) with bounded thresholds, strict `.sleeping > .locked > .away > .idle > .active > .unknown` classification, `CGEventSource` scalar inactivity sampling, documented `NSWorkspace` sleep/wake/screen/session notifications, deduplicated events, and clean timer/observer teardown.
  - Created `Sources/EchoPresence/Behavior/ActivityBehaviorPolicy.swift` and `PresencePolicyResolver.swift` combining context + activity conservatively while keeping direct user interaction, hidden-window state, lock, and sleep strictly dominant.
  - Integrated `handleActivityEvent(_:)`, sleep animation suspension (`onSystemSleepSuspensionChanged`), and programmatic configuration/policy methods across `EchoBehaviorController.swift` and `AppDelegate.swift`.
  - Added `Tests/EchoPresenceTests/EchoActivityTests.swift`, `Tests/EchoPresenceTests/PresencePolicyResolverTests.swift`, and updated `Tests/EchoAppTests/EchoAppTests.swift`; recorded `ADR-018`.
- **Files Changed:** Created `Sources/EchoPresence/Activity/*.swift`, `Sources/EchoPresence/Behavior/{ActivityBehaviorPolicy,PresencePolicyResolver}.swift`, `Tests/EchoPresenceTests/{EchoActivityTests,PresencePolicyResolverTests}.swift`; modified `EchoBehaviorController.swift`, `AppDelegate.swift`, `EchoAppTests.swift`, `docs/{ARCHITECTURAL_DECISIONS,ROADMAP,MILESTONES,CURRENT_PHASE,TASKS,TESTING,SESSION_LOG,CHANGELOG}.md`.
- **Tests & Live Verification:** `./scripts/verify.sh` passed (`55/55` tests in `11` suites in `0.639s`, zero warnings, `codesign --verify --deep --strict dist/Echo.app` succeeded). Live GUI launch (`open -g -n dist/Echo.app`) verified `PID 8805` (`7.5%` launch CPU / `69104 KB` RSS; `6.1%` settled idle CPU / `71568 KB` RSS at `t+8s`, WindowServer `id=1148`, `layer=3`, `onscreen=1`, `240x240` at `(1198, 684)`) and clean `osascript` quit.
- **Limitations Documented:** Multi-minute real-time idle/away waits, hardware sleep/wake, and standalone macOS Screen Lock (`Cmd+Ctrl+Q`, which lacks a documented public `NSWorkspace` notification distinct from Fast User Switching `sessionDidResignActiveNotification`) were verified via deterministic injected providers/notifications in Swift Testing rather than physically sleeping or locking the workstation.
- **Next Steps:** Stop after `A10` and await user approval for `A11` / next phase.

---

## Session 15 — Milestone A11: Personality, Emotional Simulation & Behavioral Depth
- **Date:** 2026-11-26
- **Work Performed:**
  - Conducted architectural investigation across `A1`–`A10` (`EchoBehaviorController`, `PresencePolicyResolver`, `EchoContextMonitor`, `EchoActivityMonitor`, `CharacterAnimationCoordinator`, `CharacterAnimationActions`, `AppDelegate`).
  - Created `Sources/EchoPresence/Personality/` (`PersonalityTypes.swift`, `PersonalityCoordinator.swift`) and `Sources/EchoPresence/Personality/EmotionalState/` (`EmotionalTypes.swift`, `EmotionalStateEngine.swift`).
  - Created `Sources/EchoPresence/Behavior/PersonalityBehaviorPolicy.swift` and updated `PresencePolicyResolver.swift`, `EchoBehaviorController.swift`, `CharacterAnimationActions.swift`, `CharacterAnimationCoordinator.swift`, and `AppDelegate.swift` (`ADR-019`).
  - Added `Tests/EchoPresenceTests/EchoPersonalityTests.swift` and updated `Tests/EchoAppTests/EchoAppTests.swift` (plus isolated pure A9/A10 unit multiplier tests via `PersonalityConfiguration(isEnabled: false)` so A9/A10 invariants and A11 default emotional modulation are both verified cleanly).
- **Files Changed:** Created `Sources/EchoPresence/Personality/*.swift`, `Sources/EchoPresence/Personality/EmotionalState/*.swift`, `Sources/EchoPresence/Behavior/PersonalityBehaviorPolicy.swift`, `Tests/EchoPresenceTests/EchoPersonalityTests.swift`; modified `PresencePolicyResolver.swift`, `EchoBehaviorController.swift`, `CharacterAnimationActions.swift`, `CharacterAnimationCoordinator.swift`, `AppDelegate.swift`, `EchoContextTests.swift`, `EchoActivityTests.swift`, `EchoAppTests.swift`, `docs/{ARCHITECTURAL_DECISIONS,ROADMAP,MILESTONES,CURRENT_PHASE,TASKS,TESTING,SESSION_LOG,CHANGELOG}.md`.
- **Tests & Live Verification:** `./scripts/verify.sh` passed (`61/61` tests in `12` suites in `0.619s`, zero compiler warnings, `codesign --verify --deep --strict dist/Echo.app` succeeded). Live GUI launch (`open -g -n dist/Echo.app`) verified `PID 9403` (`11.2%` launch CPU / `71408 KB` RSS; `8.4%` settled idle CPU / `69072 KB` RSS at `t+8s`, WindowServer `id=1226`, `layer=3`, `onscreen=1`, `240x240` at `(1198, 684)`) and clean `osascript` quit.
- **Next Steps:** Stop after `A11` and await user review/approval for `A12` / next phase.

---

## Session 16 — Milestone A12: Persistent Memory, Experience Storage & Memory Management Foundation
- **Date:** 2026-11-26
- **Work Performed:**
  - Inspected `Package.swift`, `scripts/bundle-app.sh`, and confirmed native system `SQLite3` (`3.51.0`) availability without external dependencies.
  - Created `Sources/EchoPresence/Memory/` (`MemoryTypes.swift`, `MemoryRepository.swift` + `InMemoryMemoryStore` fallback, `SQLiteMemoryStore.swift`, `MemoryRetrievalService.swift`, `MemoryLifecyclePolicy.swift`, `MemoryCoordinator.swift`, `ADR-020`).
  - Integrated `memoryCoordinator` startup maintenance (`applyLifecycleMaintenance()`) and clean `shutdown()` in `AppDelegate.swift` while keeping `A8`–`A11` behavior untouched and ensuring tests isolate DBs under temporary directories.
  - Added `Tests/EchoPresenceTests/EchoMemoryTests.swift` and updated `Tests/EchoAppTests/EchoAppTests.swift`; caught and fixed a capacity-reservation off-by-one between `MemoryCoordinator.ensureCapacityBeforeInsert` and `MemoryLifecyclePolicy.runMaintenance(on:at:reserveSlots:)`.
- **Files Changed:** Created `Sources/EchoPresence/Memory/*.swift`, `Tests/EchoPresenceTests/EchoMemoryTests.swift`; modified `AppDelegate.swift`, `EchoAppTests.swift`, `docs/{ARCHITECTURAL_DECISIONS,ROADMAP,MILESTONES,CURRENT_PHASE,TASKS,TESTING,SESSION_LOG,CHANGELOG}.md`.
- **Tests & Live Verification:** `./scripts/verify.sh` passed (`67/67` tests in `13` suites in `0.705s`, zero compiler warnings, `codesign --verify --deep --strict dist/Echo.app` succeeded). Verified zero network references in `Sources/`. Live GUI launch (`open -g -n dist/Echo.app`) verified `PID 10193` (`8.0%` launch CPU / `71712 KB` RSS; `6.8%` idle CPU / `71744 KB` RSS at `t+9s`, WindowServer `id=1287`, `layer=3`, `onscreen=1`, `240x240` at `(1198, 684)`), `0700`/`0600` POSIX Application Support SQLite file creation, and clean `osascript` quit.
- **Limitations Documented:** SQLite security relies on macOS user POSIX permissions (`0700`/`0600`) and FileVault rather than application-level database encryption; semantic vector search, embeddings, and LLM-driven consolidation remain deferred to Phase B.
- **Next Steps:** Stop after `A12` and await user review/approval before starting Phase B / next milestone.

---

## Session 17 — Milestone A13: Intelligent Memory Candidate Engine
- **Date:** 2026-11-26
- **Work Performed:**
  - Inspected A12 `MemoryCoordinator`, `MemoryTypes`, `MemoryRepository`, `AppDelegate`, and `./scripts/verify.sh` prior to implementation.
  - Created 9 modular pipeline components under `Sources/EchoPresence/Memory/Intelligence/`: `MemoryIntelligenceTypes.swift`, `MemoryTextNormalizer.swift`, `MemoryStatementSegmenter.swift`, `MemorySignalAnalyzer.swift`, `MemoryCategoryClassifier.swift`, `MemoryCandidateScorer.swift`, `MemoryCandidateEligibilityPolicy.swift`, `MemoryDuplicateAnalyzer.swift`, and `MemoryCandidateEngine.swift`.
  - Wired `candidateEngine` programmatically in `AppDelegate.swift` with zero startup processing or UI changes; updated `EchoAppTests.swift` and added `Tests/EchoPresenceTests/EchoMemoryCandidateEngineTests.swift`; recorded `ADR-021`.
- **Files Changed:** Created `Sources/EchoPresence/Memory/Intelligence/*.swift` (9 files), `Tests/EchoPresenceTests/EchoMemoryCandidateEngineTests.swift`; modified `AppDelegate.swift`, `EchoAppTests.swift`, `docs/{ARCHITECTURAL_DECISIONS,ROADMAP,MILESTONES,CURRENT_PHASE,TASKS,TESTING,SESSION_LOG,CHANGELOG}.md`.
- **Tests & Live Verification:** `./scripts/verify.sh` passed (`75/75` tests across `14` suites in `0.673s`, zero compiler warnings, `codesign --verify --deep --strict dist/Echo.app` succeeded). Audited `ZERO_NETWORK_REFERENCES` across `Sources/` and `ZERO_DIRECT_SQLITE_IN_INTELLIGENCE`. Live GUI launch (`open -g -n dist/Echo.app`) verified `PID 10931` (`6.7%` launch CPU / `71984 KB` RSS; `5.6%` idle CPU / `69824 KB` RSS at `t+9s`, WindowServer `id=1531`, `layer=3`, `onscreen=1`, `240x240` at `(1198, 684)`) and clean `osascript` quit.
- **Next Steps:** Stop after `A13` and await user review before starting `A14` or Phase B.

---

## Session 18 — Milestone A14 (Stages 1, 2A–2D): Phase A Closure, Adaptive Pacing & Memory Governance
- **Date:** 2026-11-28
- **Work Performed:**
  - **Stage 1 & Stage 2A:** Completed architecture audit & Option A plan; implemented `EchoSettings`, `SettingsStore`, `DesktopWindowController` (`setOpacity`, `setCharacterScale`, `restoreWindowOrigin`), `RenderingConfiguration` idle bounds, and `RenderPacingPolicy` (`82/82` tests).
  - **Stage 2B:** Upgraded `SQLiteMemoryStore` to Schema `v3` (`memory_review_queue` with `ON DELETE SET NULL`), added re-entrant `performTransaction(_:)` + `InMemoryMemoryStore` snapshot rollback, capacity-safe pending review bounds, atomic `.approveAsNew`/confirmed-only `.supersedeMatched`/`.dismiss`, and `MemoryCandidateEngine` enqueue hook (`86/86` tests).
  - **Stage 2C:** Integrated `SettingsStore`, `RenderPacingPolicy`, `MemoryStoreStatus`, and 6-hour maintenance scheduling into `AppDelegate`; created `StatusBarController`, lazy 3-tab `SettingsViewModel`/`SettingsView`/`SettingsWindowController`; added hermetic `EchoAppTests` (`89/89` tests).
  - **Stage 2D:** Added debounced settling-guard & responsive pacing regression test; discovered and fixed `CharacterAnimationCoordinator` tap-completion ordering (`startIdle()` before `onTapReactionCompleted?()` so live tap reactions demote cleanly from `60 FPS` to `15 FPS`) and upgraded `AppDelegate` demotion guard from `Timer` to cancellable `@MainActor Task`; ran repeated `120s` + `30s` live `dist/Echo.app` benchmarks (`8.00% -> 3.74%` mean sustained CPU), privacy `grep` audit, live launch/quit check, and updated `docs/` (`ADR-022`).
- **Verification & Benchmark Results:**
  - `./scripts/verify.sh` passed (`90/90` tests across `16` suites, zero compiler warnings, `codesign --verify --deep --strict dist/Echo.app` valid).
  - Live `120s` `dist/Echo.app` runs (Mac17,3 Apple M5, macOS `26.6`, Retina `2560x1664`, battery): Adaptive `15 FPS` sustained `[T+5s..T+120s]` CPU = `3.37%` (Run 1, `4.35s` CPU-s) and `4.11%` (Run 2, `4.93s` CPU-s) vs Fixed `60 FPS` baseline `8.10%` (`9.84s`) and `7.89%` (`9.55s`); RSS `~74–78 MB`.
  - Live GUI launch (`PID 14658`, `Foreground`) and clean `osascript` quit verified; interactive WindowServer UI clicks blocked by headless Accessibility (`-1719`) and absent `XCUITest` (covered at AppKit/Swift Testing layer).
- **Next Steps:** Stop after `A14` Stage 2D and await user review before `B5` or `PHASE-F`.

---

## Session 19 — Milestone `B5` (`B5.1`–`B5.4`): Expressive Character States, Behavior Integration & Preview Closure
- **Date:** 2026-11-30 to 2026-12-03
- **Work Performed:**
  - **`B5.1`:** Added `ActionKey.allKeys` teardown, `.postureSit` (`-19.0`), `.postureSleep` (`.postureSustained = 25`), `exitPostureToIdle`, and `15 FPS` settled render pacing (`95/95` tests).
  - **`B5.2A`:** Added `.expressiveGreet` (`onGreetCompleted`), `.expressiveListen` (`.face` free for natural blinking), `.expressiveThink` (visor/occlusion safe), and `suspendedPosture` restoration (`100/100` tests).
  - **`B5.2B`:** Added non-interruptible `.expressiveTalk` (`startTalking`, `updateTalkingIntensity`, `stopTalking`), `clampTalkIntensity` (`NaN`/bounds), `0.04` deadband + `0.055s` clock coalescing, seated talking compatibility, and 500-update stress testing (`105/105` tests).
  - **`B5.3A` & `B5.3B`:** Conducted read-only `B5.3` audit; wired unidirectional `BehaviorEvent` posture/greeting (`sitProbability = 0.30`, `postureDwellDuration = 18.0s`, `.away` sleep delay `30.0s`, `greetCooldown = 240.0s`) and policy-gated expressive sessions (`beginListening`, `beginThinking`, `startTalking`, `updateTalkingIntensity`, `stopTalking`, `endExpressiveSession`) with timeout ceilings, atomic `reconcileEventDispatch` rollback, and `AppDelegate` integration (`112/112` tests). Installed `.agents/rules/echo-workflow.md` and `docs/HANDOFF_IDE_ANALYSIS_AND_B5_3B.md`.
  - **`B5.4`:** Added `AnimationPreviewPreset`, `EchoBehaviorController.triggerAnimationPreview`, `StatusBarController` `"Preview Animation"` submenu, and `SettingsView` `"Behavior"` tab preview grid + live `Talk Intensity` slider; ran live launch/quit (`PID 8775`, `0.0%` CPU at `t+3s`, `74432 KB` RSS, `CLEAN_QUIT_OK`), privacy/network audit, and synchronized all `docs/` (`ADR-023`).
- **Tests & Verification:** `./scripts/verify.sh` passed **`114/114` tests across `16` suites**, `0` compiler warnings, `codesign --verify --deep --strict dist/Echo.app` returned **`CODESIGN_OK`**.
- **Next Steps:** Stop after `B5.4` closure and await user approval before starting **`PHASE-F` (`echo_core`)** / `PHASE-D` target separation (or git commit checkpoints).

## Session 20 — `PHASE-D` Stage `D1`: `EchoBehaviour` Module, Stage 1 Hard Safety Gates & Living `docs/README.md` (2026-12-03)
- **Status:** Completed & Verified.
- **What Changed:** Created pure-Swift `EchoBehaviour` library target (`Sources/EchoBehaviour/BehaviourModel.swift`, `Sources/EchoBehaviour/HardSafetyGate.swift`) and `Tests/EchoBehaviourTests/EchoBehaviourModuleTests.swift` in `Package.swift`; wired `typingInactivityDuration` + `onSnapshotUpdated` into `ActivityTypes.swift`, `EchoActivityMonitor.swift`, and `AppDelegate.swift`; integrated `HardSafetyGate`, Quiet Mode, typing recency suppression, and `lastDirective` emission in `EchoBehaviorController.swift`; delegated `clampTalkIntensity` in `CharacterAnimationActions.swift` to `BehaviourValueNormalizer`; added `docs/README.md` living change record and synchronized docs + `ADR-024`.
- **Tests & Verification:** `./scripts/verify.sh` passed **`117/117` tests across `17` suites**, `0` compiler warnings, `codesign --verify --deep --strict dist/Echo.app` returned **`CODESIGN_OK`**, and `Sources/EchoBehaviour/` passed pure-Swift isolation check (`ECHO_BEHAVIOUR_PURE_SWIFT_CLEAN`).
- **Next Steps:** Stop after Stage `D1` completion report and await user approval before starting **`PHASE-D` Stage `D2` (`FeasibilityMask`, hysteresis & interruption/resume stack)**.

## Session 21 — `PHASE-D` Stage `D2`: `FeasibilityMask`, Hysteresis, Interruption/Resume Stack & `BehaviourArbitrator` (2026-12-03)
- **Status:** Completed & Verified.
- **What Changed:** Created pure-Swift `FeasibilityMask.swift`, `HysteresisAndInterruption.swift`, and `BehaviourArbitrator.swift` (`decisionCadenceHz` clamped `1.0...10.0 Hz`, default `2.5 Hz`) in `Sources/EchoBehaviour/`; added optional `decisionCadenceHz` to `BehaviorConfiguration`; integrated Stage 2 dwell/cooldown masking, Stage 4 hysteresis, and interruption push/pop/expiry into `EchoBehaviorController.swift` (with full rollback snapshot restoration in `reconcileEventDispatch`); added `EchoBehaviourD2Tests.swift` (3 tests) + integration coverage in `EchoBehaviorTests.swift` and updated `docs/` + `ADR-025`.
- **Tests & Verification:** `./scripts/verify.sh` passed **`121/121` tests across `18` suites** (`1.711s`), `0` compiler warnings, `codesign --verify --deep --strict dist/Echo.app` returned **`CODESIGN_OK`**, and `Sources/EchoBehaviour/` passed pure-Swift isolation check (`ECHO_BEHAVIOUR_PURE_SWIFT_CLEAN`).
- **Next Steps:** Stop after Stage `D2` completion report and await user approval before starting **`PHASE-D` Stage `D3` (Deterministic `UtilityScorer`, `InternalState` Seed & Local Telemetry Logger)**.

## Session 22 — `PHASE-D` Stage `D3`: `InternalState` Seed, Deterministic `UtilityScorer` & Opt-In JSONL Telemetry (2026-12-03)
- **Status:** Completed & Verified.
- **What Changed:** Created pure-Swift `InternalState.swift`, `UtilityScorer.swift`, and `DecisionTelemetry.swift` in `Sources/EchoBehaviour/`; wired `InternalStateEngine`, `UtilityScorer`, `BehaviourScoreProvider` (`NullBehaviourScoreProvider` until `PHASE-E`), and opt-in JSONL telemetry (`0700`/`0600` rotated) into `BehaviourArbitrator` and `EchoBehaviorController` (including shutdown flush + interaction/movement/context/voice stimuli); added `EchoBehaviourD3Tests.swift` (`3` tests) + `EchoBehaviorTests` (`+1` test), verified live `dist/Echo.app` launch/quit (`PID 12132`, `0.0%` CPU, `CLEAN_QUIT_OK`), and synchronized `docs/` + `ADR-026`.
- **Tests & Verification:** `./scripts/verify.sh` passed **`125/125` tests across `19` suites** (`1.579s`), `0` compiler warnings, `codesign --verify --deep --strict dist/Echo.app` returned **`CODESIGN_OK`**, and `Sources/EchoBehaviour/` passed pure-Swift isolation check (`ECHO_BEHAVIOUR_PURE_SWIFT_CLEAN`).
- **Next Steps:** Stop after Stage `D3` completion report and await user approval before starting **`PHASE-D` Stage `D4` (`default_behaviour.json` Configurability, Live `BehaviourInspectorView` & Invariant Stress Suite)**.

## Session 23 — `PHASE-D` Stage `D4` & Phase Closure: External JSON Config, Live Full-Data `BehaviourInspectorView` & Stress Suite (2026-12-03)
- **Status:** Completed & Verified (`PHASE-D` Closed).
- **What Changed:** Created `Resources/Config/default_behaviour.json` and pure-Swift `BehaviourConfigLoader.swift`, updated `scripts/bundle-app.sh` to package `Config/` inside `dist/Echo.app/Contents/Resources/`, added lazy full-data SwiftUI `BehaviourInspectorViewModel` / `BehaviourInspectorView` / `BehaviourInspectorWindowController` (`0.5s` timer active only while open) wired to `"Behaviour Inspector…"` in `StatusBarController` and `AppDelegate`, added `reloadBehaviourConfiguration` to `EchoBehaviorController`, added `EchoBehaviourD4Tests.swift` (`2,000`-tick stress + config tests) + `EchoAppTests` inspector/config integration coverage, verified live `dist/Echo.app` launch/quit (`PID 13364`, `0.0%` CPU, `CLEAN_QUIT_OK`), and synchronized `docs/` + `ADR-027`.
- **Tests & Verification:** `./scripts/verify.sh` passed **`128/128` tests across `20` suites** (`1.673s`), `0` compiler warnings, `codesign --verify --deep --strict dist/Echo.app` returned **`CODESIGN_OK`**, `dist/Echo.app/Contents/Resources/Config/default_behaviour.json` verified present, and `Sources/EchoBehaviour/` passed pure-Swift isolation check (`ECHO_BEHAVIOUR_PURE_SWIFT_CLEAN`).
- **Next Steps:** Stop after `PHASE-D` Stage `D4` closure report and await user approval before starting **`PHASE-F` Milestone `F1` (Isolated Python 3.12 `uv` Project `echo_core`, Config, Logging & SQLite WAL Bootstrap)**.

## Session 24 — `PHASE-F` Milestone `F1`: Isolated Python `3.12` (`uv`) `backend/`, Contained Config, Redacting Logging & SQLite WAL Bootstrap (2026-12-03)
- **Status:** Completed & Verified.
- **What Changed:** Created `backend/pyproject.toml`, `backend/uv.lock`, and isolated `backend/.venv` (`uv 0.13.12`, `CPython 3.12.16`, `SQLite 3.54.1`); implemented `backend/echo_core/__init__.py`, `backend/echo_core/config.py`, `backend/echo_core/logging_utils.py`, and `backend/echo_core/storage/{__init__.py,sqlite.py}`; added `backend/tests/{test_config_and_logging.py,test_sqlite_bootstrap.py}`; updated `.gitignore` and stabilized `EchoAppTests.externalBehaviourConfigAndLazyInspectorLifecycle` (`lowPowerIdle` pre-step assertion); synchronized `docs/` + `ADR-028`.
- **Tests & Verification:** `backend/.venv/bin/ruff check` passed (`All checks passed!`), `backend/.venv/bin/pytest` passed **`8/8` tests in `0.04s`**, and `./scripts/verify.sh` passed **`128/128` Swift tests across `20` suites in `1.898s`** (`0` compiler warnings, `CODESIGN_OK`).
- **Next Steps:** Stop after `F1` completion report and await user approval before starting **`PHASE-F` Milestone `F2` (FastAPI/Uvicorn over `0600` Unix Domain Socket `echo.sock`, `/v1/health`, `/v1/system/shutdown`, `WS /v1/events` & `--ppid` Watchdog)**.

## Session 25 — `PHASE-F` Milestone `F2`: FastAPI/Uvicorn `0600` UDS Server (`echo.sock`), Health, Shutdown, `WS /v1/events` & `--ppid` Watchdog (2026-12-03)
- **Status:** Completed & Verified.
- **What Changed:** Created `backend/echo_core/server/{__init__.py,schemas.py,events.py,watchdog.py,app.py,runtime.py,__main__.py}` implementing canonical `ErrorEnvelope` handlers, `GET /v1/health`, `POST /v1/system/shutdown` (`<1s` graceful exit), `WS /v1/events` heartbeat/pong hub, pre-`listen()` `0o600` UDS binding (`prepare_uds_socket` validating macOS `103`-byte `sun_path`), and async `--ppid` watchdog (`watch_parent_process`); added `backend/tests/test_server_uds.py` (`3` tests) and synchronized `docs/` + `ADR-029`.
- **Tests & Verification:** `backend/.venv/bin/ruff check` passed (`All checks passed!`), `backend/.venv/bin/pytest` passed **`11/11` tests in `2.99s`**, and `./scripts/verify.sh` passed **`128/128` Swift tests across `20` suites in `1.761s`** (`0` compiler warnings, `CODESIGN_OK`).
- **Next Steps:** Stop after `F2` completion report and await user approval before starting **`PHASE-F` Milestone `F3` (Swift `EchoBridge` UDS Client, Sidecar Process Supervisor & `EchoApp` Lifecycle Integration)**.

## Session 26 — `PHASE-F` Milestone `F3`: Swift `EchoBridge` UDS Client, `SidecarSupervisor`, `EchoApp` Lifecycle & Unified `verify.sh` (2026-12-03)
- **Status:** Completed & Verified.
- **What Changed:** Created `Sources/EchoBridge/{BridgeDTOs.swift,UDSClient.swift,SidecarSupervisor.swift}` and `Tests/EchoBridgeTests/EchoBridgeTests.swift` (`4` tests); added `EchoBridge`/`EchoBridgeTests` to `Package.swift`; wired `sidecarSupervisor` (`startInBackground()` on `applicationDidFinishLaunching`, `stopBlocking()` on `applicationWillTerminate`, `startsSidecarOnLaunch` default `true`) in `Sources/EchoApp/AppDelegate.swift`; extended `./scripts/verify.sh` to run Python `ruff check` and `pytest` before bundling; added `appDelegateLaunchesAndStopsSidecarCleanly` in `Tests/EchoAppTests/EchoAppTests.swift`; synchronized `docs/` + `ADR-030`.
- **Tests & Verification:** `./scripts/verify.sh` passed **`133/133` Swift tests across `21` suites in `1.968s`** (`0` compiler warnings), `backend/.venv/bin/ruff check` passed (`All checks passed!`), `backend/.venv/bin/pytest` passed **`11/11` tests in `1.46s`**, and `codesign --verify --deep --strict dist/Echo.app` returned **`CODESIGN_OK`**; live `dist/Echo.app` launch/SIGTERM check verified `GET /v1/health == 200 ok` on `~/Library/Application Support/ECHO/run/echo.sock` and zero leftover `echo_core.server` processes or stale socket files after exit.
- **Next Steps:** Stop after `F3` completion report and await user approval before starting **`PHASE-F` Milestone `F4` (Degraded Mode Fallback, Backoff Restart & Integration Tests)**.

## Session 27 — `PHASE-F` Milestone `F4` & Phase Closure: Degraded Mode Fallback, Exponential Backoff, Circuit Breaker & `BackendConnectionState` UI (2026-12-03)
- **Status:** Completed & Verified (`PHASE-F` Closed).
- **What Changed:** Added `BackendConnectionState` (`offline`, `starting`, `healthy`, `degraded`), capped exponential backoff (`autoRestartEnabled`, `maxRestartAttempts`, `initialRestartDelay`, `backoffMultiplier`, `maxRestartDelay`), circuit breaker (`isCircuitBreakerOpen`), `circuitBreakerResetWindow` failure reset, atomic single-source exit deduplication between `terminationHandler` and `start()`, and `resetCircuitBreakerAndRestart()` to `Sources/EchoBridge/SidecarSupervisor.swift`; surfaced backend status & reconnect controls across `StatusBarController.swift`, `BehaviourInspectorViewModel.swift`, `BehaviourInspectorView.swift`, and `AppDelegate.swift`; added crash-recovery & circuit-breaker coverage to `EchoBridgeTests.swift` (`+2`) and `EchoAppTests.swift` (`+1`); synchronized `docs/` + `ADR-031`.
- **Tests & Verification:** `./scripts/verify.sh` passed **`136/136` Swift tests across `21` suites in `2.242s`** (`0` compiler warnings), `backend/.venv/bin/ruff check` passed (`All checks passed!`), `backend/.venv/bin/pytest` passed **`11/11` tests in `1.43s`**, and `codesign --verify --deep --strict dist/Echo.app` returned **`CODESIGN_OK`**; live `dist/Echo.app` (`PID 21641`) `kill -9` on `echo_core.server` (`PID 21649`) kept `EchoApp` responsive (`75552 KB` RSS) and auto-recovered `PID 21661` (`200 ok` on `echo.sock`), followed by clean `SIGTERM` shutdown (`ZERO_ECHO_CORE_SERVER`, `AFTER_QUIT_SOCK=CLEAN`).
- **Next Steps:** Stop after `PHASE-F` closure report and await user approval before starting **`PHASE-E` Milestone `E1` (Versioned Feature Schema, Behaviour Labels & Bootstrap Dataset Generator)**.

## Session 28 — `PHASE-E` Milestone `E1`: Frozen `v1` Feature Schema (`32` Features / `10` Classes), Bootstrap Dataset Generator & Validator (2026-12-03)
- **Status:** Completed & Verified.
- **What Changed:** Created `Resources/Config/feature_schema.json` (bundled into `dist/Echo.app`), pure-Swift `Sources/EchoBehaviour/FeatureSchema.swift` (with pure `Foundation`-only FIPS 180-4 `PureSHA256`), and Python `backend/echo_core/behaviour_nn/{__init__.py,schema.py,dataset.py}` freezing `10` `BehaviourID` classes and `32` bounded `[0, 1]` features under canonical SHA-256 `a5e7f0fee17fa787e9e158d08cafe7fd153a39ccc09ae02caa263c1a0ddfeebf`, generating `816` leak-free bootstrap/golden samples (`640` train / `160` val / `16` golden) with `validate_dataset(...)` (`NaN`, bounds, one-hot sums, class balance, and ID/signature leakage checks); added `Tests/EchoBehaviourTests/EchoBehaviourE1Tests.swift` (`2` tests) and `backend/tests/test_behaviour_schema_and_dataset.py` (`3` tests); synchronized `docs/` + `ADR-032`.
- **Tests & Verification:** `./scripts/verify.sh` passed **`138/138` Swift tests across `22` suites in `2.327s`** (`0` compiler warnings), `backend/.venv/bin/ruff check` passed (`All checks passed!`), `backend/.venv/bin/pytest` passed **`14/14` tests in `1.59s`**, `dist/Echo.app/Contents/Resources/Config/feature_schema.json` verified bundled, and `codesign --verify --deep --strict dist/Echo.app` returned **`CODESIGN_OK`**.
- **Next Steps:** Stop after `E1` completion report and await user approval before starting **`PHASE-E` Milestone `E2` (PyTorch Tabular MLP, Training Pipeline, Validation & Calibration Evaluation)**.

## Session 29 — `PHASE-E` Milestone `E2`: PyTorch `BehaviourMLP`, Trainer, Temperature Calibration & Evaluator (2026-12-03)
- **Status:** Completed & Verified.
- **What Changed:** Added `torch>=2.5.0` (`torch==2.15.0`) into `backend/.venv` via `uv add`; created `backend/echo_core/behaviour_nn/{model.py,train.py,eval.py}` (`FeatureStandardScaler`, `BehaviourMLP` `10,346` params, deterministic `AdamW` + early stopping + LBFGS temperature scaling + checkpoint I/O, and `EvaluationMetrics` / `GoldenEvaluationReport`); refined `dataset.py` synthetic Quiet Mode & voice bands; added `backend/tests/test_behaviour_mlp_train_eval.py` (`3` tests); synchronized `docs/` + `ADR-033`.
- **Tests & Verification:** `./scripts/verify.sh` passed (`138/138` Swift tests across `22` suites, `0` warnings, `ruff check` `All checks passed!`, `17/17` `pytest`, `CODESIGN_OK`); `val`: `100.0%` top-1 / `100.0%` top-3 / `ECE=0.001577` vs `10.0%` baseline; `golden`: `93.75%` top-1 / `100.0%` top-3 / `1/7` raw pre-mask safety violation.
- **Next Steps:** Stop after `E2` completion report and await user approval before starting **`PHASE-E` Milestone `E3` (Model Serialization, Versioning & UDS `/v1/behaviour/score` Endpoint)**.

## Session 30 — `PHASE-E` Milestone `E3`: Immutable Bundle (`v0.1.0`), `BehaviourNNService` & UDS `/v1/behaviour/score` (2026-12-03)
- **Status:** Completed & Verified.
- **What Changed:** Created `backend/echo_core/behaviour_nn/bundle.py` (`BehaviourModelManifest`, immutable `export_model_bundle` enforcing `0o700`/`0o600` & SHA-256 verification), `backend/echo_core/behaviour_nn/service.py` (`BehaviourNNService` CPU warmup + `torch.inference_mode()`), and shipped baseline bundle `backend/models/behaviour/v0.1.0/{model.pt,scaler.json,feature_schema.json,metrics.json,manifest.json}`; exposed `POST /v1/behaviour/score` & `/v1/health` `behaviour_nn` subsystem status in `backend/echo_core/server/{schemas.py,app.py}`; added `backend/tests/test_behaviour_service_and_endpoint.py` (`3` tests); synchronized `docs/` + `ADR-034`.
- **Tests & Verification:** `./scripts/verify.sh` passed (`138/138` Swift tests across `22` suites, `0` Swift warnings, `ruff check` `All checks passed!`, `20/20` `pytest`, `CODESIGN_OK`); live `50`-call UDS `echo.sock` batch=1 benchmark measured **`0.449 ms` mean / `0.569 ms` p95 / `0.639 ms` max** round-trip and `0.0334 ms` model inference (`<< 5.0 ms`), with `422` `schema_hash_mismatch` / `NaN` / dimension checks verified.
- **Next Steps:** Stop after `E3` completion report and await user approval before starting **`PHASE-E` Milestone `E4` (Swift `BehaviourEngine` Advisory Integration & Guardrail Verification)**.

## Session 31 — `PHASE-E` Milestone `E4` & Phase Closure: Swift `FeatureEncoder`, `RemoteNNScoreProvider`, Live `UtilityScorer` & Guardrails (2026-12-03)
- **Status:** Completed & Verified (`PHASE-E` Closed).
- **What Changed:** Created pure-Swift `Sources/EchoBehaviour/FeatureEncoder.swift`, `Sources/EchoBridge/RemoteNNScoreProvider.swift` (`25 ms` timeout, SHA-256 handshake verification, offline/mismatch `nil` fallback), and `Tests/EchoBehaviourTests/EchoBehaviourE4Tests.swift` (`2` adversarial/encoding tests); linked `EchoBehaviour` into `EchoBridge` (`Package.swift`); extended `BridgeDTOs.swift`, `UDSClient.swift`, and `SidecarSupervisor.swift` with blocking `/v1/behaviour/score` & thread-safe supervisor snapshots; wired `RemoteNNScoreProvider` into `AppDelegate.swift` -> `EchoBehaviorController` and surfaced NN advisory metrics in `BehaviourInspectorViewModel.swift` / `BehaviourInspectorView.swift`; added `EchoBridgeTests` (`+2`) & `EchoAppTests` (`+1`); synchronized `docs/` + `ADR-035`.
- **Tests & Verification:** `./scripts/verify.sh` passed (**`143/143` Swift tests across `23` suites in `2.917s`**, `0` Swift warnings, `ruff check` `All checks passed!`, **`20/20` `pytest` in `4.40s`**, `CODESIGN_OK`); live `dist/Echo.app` (`PID 3406`, `echo_core.server` `PID 3415`) verified `behaviour_nn` `ready` (`version=v0.1.0,schema=a5e7f0fee17f`) and clean `SIGTERM` exit (`ZERO_ECHO_CORE_SERVER`, `AFTER_QUIT_SOCK=CLEAN`).
- **Next Steps:** Stop after `PHASE-E` closure report and await user approval before starting **`PHASE-G` Milestone `G1` (Provider-Agnostic `LLMProvider` Interface, Keychain Secrets & Model Routing)**.

## Session 32 — `PHASE-G` Milestone `G1`: Provider-Agnostic `LLMProvider` Interface, Keychain Secrets & Model Routing (2026-12-03)
- **Status:** Completed & Verified.
- **What Changed:** Added `EchoPlatform` + `EchoPlatformTests` targets in `Package.swift` with `Sources/EchoPlatform/Security/KeychainStore.swift` (`LLMProviderKind`, `LLMModelTier`, `SecurityKeychainStore` via legacy `kSecClassGenericPassword`, `InMemoryKeychainStore`, `SecretMasker`); added non-secret cognitive routing fields (`llmProviderId`, `llmDefaultTier`, `llmFastModel`, `llmReasoningModel`) to `Sources/EchoPresence/Settings/EchoSettings.swift` (`decodeIfPresent`-safe); promoted `httpx>=0.28.0` to runtime dependency in `backend/pyproject.toml` (`uv.lock`); created `backend/echo_core/cognitive/` (`LLMProvider` protocol, `OpenAICompatibleProvider` SSE + structured JSON adapter with `redact_secrets`, `ModelTierRouter`); exposed `POST /v1/cognitive/config`, `GET /v1/cognitive/health`, and `cognitive` `/v1/health` subsystem across `echo_core/server/` and `EchoBridge/{BridgeDTOs.swift,UDSClient.swift}`; wired `keychainStore` UDS sync and `Cognitive LLM & Keychain` UI in `AppDelegate.swift`, `SettingsViewModel.swift`, and `SettingsView.swift`; added `EchoPlatformTests` (`3`), `EchoBridgeTests` (`+1`), `EchoAppTests` (`+1`), and `test_cognitive_provider_and_routing.py` (`4`); synchronized `docs/` + `ADR-036`.
- **Tests & Verification:** `./scripts/verify.sh` passed (**`148/148` Swift tests across `24` suites in `6.285s`**, `0` Swift compiler warnings, `ruff check` `All checks passed!`, **`24/24` `pytest` in `4.38s`**, `CODESIGN_OK`); live `dist/Echo.app` (`PID 5590`, `echo_core.server` `PID 5592`) verified `/v1/health` (`cognitive` `unconfigured`), `/v1/cognitive/health`, `ZERO_PLAINTEXT_SECRETS_IN_LOGS`, and zero-orphan quit.
- **Next Steps:** Stop after `G1` completion report and await user approval before starting **`PHASE-G` Milestone `G2` (Conversation Context, Prompt Assembly & SSE Token Streaming)**.

## Session 33 — `PHASE-G` Milestone `G2`: Conversation Context, Prompt Assembly & SSE Token Streaming (2026-12-04)
- **Status:** Completed & Verified.
- **What Changed:** Created `backend/echo_core/cognitive/prompt.py` (`DEFAULT_ECHO_SYSTEM_PROMPT`, `PromptContextBlock`, `PromptBudget`, `AssembledPrompt`, `estimate_message_tokens` / `estimate_tokens`, `PromptAssembler` preserving system prompt + latest user turn while FIFO-trimming older turns and dropping lowest-priority context blocks) and re-exported symbols in `backend/echo_core/cognitive/__init__.py`; added `PromptContextBlockInput` + `CognitiveChatRequest` (`backend/echo_core/server/schemas.py`) and `POST /v1/cognitive/chat` (`backend/echo_core/server/app.py` returning `StreamingResponse(..., media_type="text/event-stream")` streaming `metadata`, incremental `token`, `done` with `finish_reason`/`usage`, and `redact_secrets`-scrubbed `error` without logging prompts or secrets); added Swift SSE DTOs (`BridgeCognitiveChatRole`, `BridgeCognitiveChatMessage`, `BridgePromptContextBlock`, `BridgeCognitiveChatRequest`, `BridgeCognitiveMetadataEvent`, `BridgeCognitiveTokenEvent`, `BridgeCognitiveDoneEvent`, `BridgeCognitiveErrorEvent`, `BridgeCognitiveSSEEvent`) and `UDSClient.streamCognitiveChat(_:timeout:)` (`ChunkedStreamDecoder`, `SSEEventParser`, `SSEStreamState` socket close on `onTermination`) in `Sources/EchoBridge/{BridgeDTOs.swift,UDSClient.swift}`; added `6` Python tests (`backend/tests/test_cognitive_prompt_and_chat_sse.py`) and `5` Swift `EchoBridgeTests` (`Tests/EchoBridgeTests/EchoBridgeTests.swift`, `14/14` total, including live `SidecarSupervisor` E2E trimmed SSE streaming + `/v1/cognitive` non-invocation check across `EchoBehaviour` and `EchoPresence`); synchronized `docs/` + `ADR-037`.
- **Tests & Verification:** `./scripts/verify.sh` passed (**`153/153` Swift tests across `24` suites in `8.958s`**, `0` Swift compiler warnings, `ruff check` `All checks passed!`, **`30/30` `pytest` in `4.42s`**, `CODESIGN_OK`), boundary checks clean, and live `dist/Echo.app` verified `/v1/health`, `/v1/cognitive/health`, incremental unbuffered `POST /v1/cognitive/chat` SSE (`metadata` + `missing_api_key` `error`), `LOG_CLEAN_NO_SECRETS_OR_PROMPTS`, and clean `osascript` quit (`ZERO_ORPHANS`).
- **Next Steps:** Stop after `G2` completion report and await user approval before starting **`PHASE-G` Milestone `G3` (Error Handling, Timeouts, Rate Limits & Cancellation)**.

## Session 34 — `PHASE-G` Milestone `G3`: Error Handling, Timeouts, Rate Limits & Cancellation (2026-12-06)
- **Status:** Completed & Verified.
- **What Changed:** Created `backend/echo_core/cognitive/resilience.py` (`ActiveCognitiveRequestRegistry`, `ResilientStreamMetrics`, `compute_backoff_delay`, `run_resilient_chat_stream` enforcing pre-first-token `429`/`5xx`/`provider_timeout` retries and `<200 ms` cooperative cancellation + upstream generator `aclose()`); added `RetryPolicy`, `CognitiveTurnTelemetry`, `friendly_error_message`, and status classification to `backend/echo_core/cognitive/{types.py,providers/openai_compatible.py,router.py,__init__.py}`; wired `POST /v1/cognitive/chat/{request_id}/cancel`, request timeout/retry controls, SSE `done`/`error` telemetry fields, and prompt-free SQLite `cognitive_turn` persistence into `backend/echo_core/server/{schemas.py,app.py}`; added `BridgeCognitiveCancelResponse`, `cancelCognitiveChat(requestId:timeout:)`, and task-cancellation `/cancel` propagation to `Sources/EchoBridge/{BridgeDTOs.swift,UDSClient.swift}`; added `3` Python tests (`backend/tests/test_cognitive_resilience_and_cancel.py`) and `2` live `SidecarSupervisor` Swift tests (`Tests/EchoBridgeTests/EchoBridgeTests.swift`); synchronized `docs/` + `ADR-038`.
- **Tests & Verification:** `./scripts/verify.sh` passed (**`155/155` Swift tests across `24` suites in `9.404s`**, `0` Swift compiler warnings, `ruff check` `All checks passed!`, **`33/33` `pytest` in `5.33s`**, `CODESIGN_OK`), module boundary checks clean (`BEHAVIOUR_PLATFORM_CLEAN`, `PRESENCE_BEHAVIOUR_NO_COGNITIVE_CLEAN`), and live `dist/Echo.app` verified `/v1/health`, `/cancel`, `ZERO_PLAINTEXT_SECRETS`, and zero-orphan quit.
- **Next Steps:** Stop after `G3` completion report and await user approval before starting **`PHASE-G` Milestone `G4` (Native Chat/Command Popover UI & `listen`/`think`/`talk` Behaviour Hooks)**.

## Session 35 — `PHASE-G` Milestone `G4` & Phase Closure + Single-Agent Management Skills (`2026-12-06`)
- **Status:** `G4` Completed & Verified (`PHASE-G` Closed); Single-Agent Operating Policy (`53` skills) Active.
- **What Changed:** Implemented `ScreenGeometry.anchoredPopoverOrigin`, `EchoBehaviorController` `allowDuringHover` + `isPointerDragging`, `BridgeCognitiveCancelResponse.init`, `ChatPopoverViewModel` / `ChatPopoverView` / lazy `ChatPopoverController`, tray `"Ask ECHO…"` (`⌘K`) in `StatusBarController.swift`, and `AppDelegate` `listen -> think -> talk -> idle` sync (`+5` Swift tests, `ADR-039`); installed `8` management & knowledge skills (`echo-project-manager`, `echo-knowledge-keeper`, `echo-session-recorder`, `echo-roadmap-guardian`, `echo-change-tracker`, `echo-decision-logger`, `echo-project-handover`, `echo-knowledge-auditor`) and removed second agent `echo_independent_auditor.md`.
- **Tests & Verification:** `./scripts/verify.sh` passed (**`160/160` Swift tests across `24` suites in `9.826s`**, `0` Swift warnings, Ruff clean, **`33/33` `pytest` (`5.13s`)**, `CODESIGN_STRICT_OK`), live `dist/Echo.app` launch/quit verified.

## Session 36 — `PHASE-H` Milestone `H1` & Dedicated `Documentation/` Knowledge System (`2026-12-06`)
- **Status:** Completed & Verified (`H1`).
- **What Changed:** Added `MigrationSpec(version=2, name="memory_engine_v1_schemas")` (`_V2_MEMORY_DDL_STATEMENTS` via atomic per-statement `conn.execute()` inside `BEGIN IMMEDIATE` in `backend/echo_core/storage/sqlite.py`), created `backend/echo_core/memory/{__init__.py,types.py,repository.py}`, added `test_memory_schema_and_repository.py` (`+3` tests) and updated `test_sqlite_bootstrap.py` (`[1]` -> `[1, 2]`), initialized dedicated `Documentation/` knowledge system (`Documentation/PROJECT_MASTER.md` etc.), and recorded `ADR-040`.
- **Tests & Verification:** `./scripts/verify.sh && codesign --verify --deep --strict "dist/Echo.app"` passed (**`160/160` Swift tests across `24` suites in `9.752s`**, `0` Swift warnings, Ruff `All checks passed!`, **`36/36` `pytest` in `5.33s`**, `CODESIGN_STRICT_OK`); live `echo_core.server` confirmed `migrations=[1, 2]` and all 5 memory tables + FTS5 tables created cleanly.
- **Next Steps:** Await user approval before starting **`PHASE-H` Milestone `H2` (Short-Term & Preference Memory + Explicit CRUD APIs)**.

## Session 37 — `PHASE-H` Milestone `H2`: Short-Term & Preference Memory + Explicit `/v1/memory/*` CRUD APIs (2026-12-06)
- **Status:** Completed & Verified.
- **What Changed:** Created `backend/echo_core/memory/{short_term.py,preferences.py}` (`ShortTermMemory`, `PreferenceMemory`); added `update_record` & `UNSET` sentinel in `repository.py`; added Pydantic schemas + `GET/POST/PATCH/DELETE /v1/memory*` + `POST /v1/memory/short-term/clear` + `/v1/health` `memory` subsystem + `/v1/cognitive/chat` preference & session-turn persistence across `backend/echo_core/server/{schemas.py,app.py}`; added `backend/tests/test_memory_short_term_and_preferences.py` (`+3`); synchronized `Documentation/` + `docs/` + `ADR-041`.
- **Tests & Verification:** `./scripts/verify.sh && codesign --verify --deep --strict "dist/Echo.app"` passed (**`160/160` Swift tests across `24` suites in `9.921s`**, `0` Swift warnings, Ruff `All checks passed!`, **`39/39` `pytest` in `5.29s`**, `CODESIGN_STRICT_OK`); live UDS `echo.sock` `/v1/memory` CRUD check passed (`LIVE_UDS_MEMORY_CRUD_OK: 1`).
- **Next Steps:** Await user approval before starting **`PHASE-H` Milestone `H3` (Episodic & Semantic Extraction, Deduplication & Conflict Resolution)**.

## Session 38 — `PHASE-H` Milestone `H3`: Episodic & Semantic Extraction, Deduplication & Conflict Resolution (2026-12-06)
- **Status:** Completed & Verified.
- **What Changed:** Created `backend/echo_core/memory/extractor.py` (`is_trivially_non_salient`, `ExtractionConfig`, `MemoryExtractionBatch`, `MemoryExtractionReport`, `MemoryExtractor` forcing `ModelTier.FAST` with pre-LLM trivial-chatter skip, secret/salience filtering, clone-free similarity dedup, and `superseded_by` contradiction resolution sparing `user_pinned` & complementary facts); exported symbols in `backend/echo_core/memory/__init__.py`; added `POST /v1/memory/extract` in `backend/echo_core/server/{schemas.py,app.py}`; added `backend/tests/test_memory_extraction_and_conflicts.py` (`+4`); synchronized `Documentation/` + `docs/` + `ADR-042`.
- **Tests & Verification:** `./scripts/verify.sh && codesign --verify --deep --strict "dist/Echo.app"` passed (**`160/160` Swift tests across `24` suites in `9.192s`**, `0` Swift warnings, Ruff `All checks passed!`, **`43/43` `pytest` in `5.46s`**, `CODESIGN_STRICT_OK`); live UDS `echo.sock` `/v1/memory/extract` verified (`LIVE_UDS_EXTRACT_OK: True ['cognitive_unconfigured']`).
- **Next Steps:** Await user approval before starting **`PHASE-H` Milestone `H4` (Procedural Memory, Memory Inspector UI & Cognitive Recall Integration)**.

## Session 39 — Hotfix `BUG-007` & `PHASE-H` Milestone `H4` (Closes `PHASE-H`, 2026-12-07)
- **Status:** Completed & Verified (`PHASE-H` Closed).
- **What Changed:** Resolved `BUG-007` (`EchoInteractionController.swift` `.hoverExited` / `resetInteractionState()` ordering); created `backend/echo_core/memory/{procedural.py,recall.py}` (`ProceduralMemory`, `MemoryRecallEngine`) and `backend/tests/test_procedural_and_cognitive_recall.py` (`+4`); wired `/v1/memory/{search,recall,procedural/*/outcome}` and chat recall grounding into `backend/echo_core/server/{schemas.py,app.py}`; extended `Sources/EchoBridge/{BridgeDTOs.swift,UDSClient.swift}` and `ChatPopoverViewModel.swift`; built lazy SwiftUI `Sources/EchoApp/UI/MemoryInspector{ViewModel,View,WindowController}.swift` under `"Memory Inspector…"` (`StatusBarController`, `AppDelegate`); added `+1` `EchoBridgeTests` & `+2` `EchoAppTests`; synchronized `Documentation/` + `docs/` + `ADR-043`.
- **Tests & Verification:** `./scripts/verify.sh && codesign --verify --deep --strict "dist/Echo.app"` passed (**`164/164` Swift tests across `24` suites in `12.491s`**, `0` Swift warnings, Ruff `All checks passed!`, **`47/47` `pytest` in `6.05s`**, `CODESIGN_STRICT_OK`), module boundary check **`BOUNDARY_CLEAN`**.
- **Next Steps:** Await user approval before starting **`PHASE-I` Milestone `I1` (Source Ingestion, Parsing, Normalization & Structure-Aware Chunking)**.

## Session 40 — `PHASE-I` Milestone `I1`: Source Ingestion, Parsing, Normalization & Chunker (2026-12-08)
- **Status:** Completed & Verified (`I1`).
- **What Changed:** Added idempotent SQLite migration `v3` (`rag_sources`, `rag_chunks`) in `backend/echo_core/storage/sqlite.py`; created `backend/echo_core/rag/{__init__.py,types.py,normalizer.py,parsers.py,chunker.py,registry.py}` with `.md`/`.markdown`, `.txt`, and `.pdf` parsing (pure-Python stream/`FlateDecode`/`ObjStm` parser + optional `pypdf`), Unicode NFC cleanup, structure/page-bounded chunking with overlap, root containment, and zero-parse unchanged skip; added `backend/tests/test_rag_ingestion_and_chunking.py` (`+4`) and updated `test_sqlite_bootstrap.py` & `test_memory_schema_and_repository.py`; synchronized `Documentation/` + `docs/` + `ADR-044`.
- **Tests & Verification:** `./scripts/verify.sh && codesign --verify --deep --strict "dist/Echo.app"` passed (**`164/164` Swift tests across `24` suites in `11.416s`**, `0` Swift warnings, Ruff `All checks passed!`, **`51/51` `pytest` in `5.68s`**, `CODESIGN_STRICT_OK`), module boundary check **`BOUNDARY_CLEAN`**.
- **Next Steps:** Await user approval before starting **`PHASE-I` Milestone `I2` (Local Apple Silicon Embeddings & Dual Indexing Benchmark)**.

## Session 41 — `PHASE-I` Milestone `I2`: Local Apple Silicon Embeddings & Dual Indexing (`2026-12-08`)
- **Status:** Completed & Verified (`I2`).
- **What Changed:** Benchmarked M5 `1,200 x 384` vector indexing (`CPU = 32.4 ms` embed & `0.017 ms` cosine top-5 vs `MPS = 185.9 ms` embed & `0.671 ms` top-5, `5.5 ms` SQLite WAL BLOB insert, `3.6 ms` cold load); added idempotent SQLite migration `v4` (`rag_chunks_fts` with `VALUES ('rebuild')` + `rag_chunk_vectors` `ON DELETE CASCADE`) in `backend/echo_core/storage/sqlite.py`; implemented `backend/echo_core/rag/{embedder.py,dual_index.py}` and wired atomic `dual_index` indexing into `SourceRegistry`/`RagIngestionPipeline` (`registry.py`, `__init__.py`); added `backend/tests/test_rag_embeddings_and_dual_index.py` (`+7`) and updated `test_sqlite_bootstrap.py` (`[1, 2, 3, 4]`); synchronized `Documentation/` + `docs/` (`TECH_STACK.md`, `ADR-045`).
- **Tests & Verification:** `./scripts/verify.sh && codesign --verify --deep --strict "dist/Echo.app"` passed (**`164/164` Swift tests across `24` suites in `11.122s`**, `0` Swift warnings, Ruff `All checks passed!`, **`58/58` `pytest` in `6.29s`**, `CODESIGN_STRICT_OK`), module boundary check **`BOUNDARY_CLEAN`**.
- **Next Steps:** Await user approval before starting **`PHASE-I` Milestone `I3` (Hybrid Search BM25 + Vector RRF, Filtering, Context Assembly & Citations)**.

## Session 42 — `PHASE-I` Milestone `I3`: Hybrid Search (BM25 + Vector RRF), Filtering & Grounded Citations (`2026-12-09`)
- **Status:** Completed & Verified (`I3`).
- **What Changed:** Implemented `backend/echo_core/rag/retriever.py` (`HybridRetriever` running concurrent BM25 + dense vector searches fused via `rrf_k = 60`, noise gating, and scaled MMR diversity) and `backend/echo_core/rag/citations.py` (`RAGContextPacker` packing within token budget + clickable `file://` `RagCitation` metadata); fixed small-corpus SQLite `FTS5` `bm25() == 0` underflow with a term-coverage floor in `DualIndexStore.search_lexical`; wired `POST /v1/rag/search`, `/v1/health` `"rag"`, and grounded `/v1/cognitive/chat` prompt injection + SSE `citations` in `backend/echo_core/server/{schemas.py,app.py}`; added `BridgeRagCitation` in `Sources/EchoBridge/BridgeDTOs.swift` and DTO coverage in `EchoBridgeTests.swift`; added `backend/tests/test_rag_hybrid_and_citations.py` (`+5`); synchronized `Documentation/` + `docs/` + `ADR-046`.
- **Tests & Verification:** `./scripts/verify.sh && codesign --verify --deep --strict "dist/Echo.app"` passed (**`164/164` Swift tests across `24` suites in `12.518s`**, `0` Swift warnings, Ruff `All checks passed!`, **`63/63` `pytest` in `7.85s`**, `CODESIGN_STRICT_OK`), module boundary check **`BOUNDARY_CLEAN`**.
- **Next Steps:** Await user approval before starting **`PHASE-I` Milestone `I4` (RAG Collection UI, Cognitive Grounding & Retrieval Evaluation Suite)**.

## Session 43 — `PHASE-I` Milestone `I4` & Phase Closure: Collection UI, Query Routing & Offline Eval (`2026-12-09`)
- **Status:** Completed & Verified (`PHASE-I` Closed).
- **What Changed:** Created `backend/echo_core/rag/{router.py,evaluation.py}` (`RagQueryRouter`, `RagEvaluator`), added `SourceRegistry.remove_source_by_id` (`registry.py`) and `/v1/rag/{collections,ingest,sources/{id},reindex}` routes + `rag_routing_mode="auto"` on `/v1/cognitive/chat` (`schemas.py`, `app.py`); extended `Sources/EchoBridge/{BridgeDTOs.swift,UDSClient.swift}` with `BridgeRag*` DTOs and async UDS methods; built lazy `KnowledgeCollections{ViewModel,View,WindowController}.swift` (`"Knowledge Collections…"` in `StatusBarController.swift` & `AppDelegate.swift`) and clickable citation pills in `ChatPopover{ViewModel,View}.swift`; added `backend/tests/test_rag_routing_collections_and_eval.py` (`+3`), `EchoBridgeTests` (`+1`), and `EchoAppTests` (`+2`); synchronized `Documentation/` + `docs/` + `ADR-047`.
- **Tests & Verification:** `./scripts/verify.sh && codesign --verify --deep --strict "dist/Echo.app"` passed (**`167/167` Swift tests across `24` suites in `14.513s`**, `0` Swift warnings, Ruff `All checks passed!`, **`66/66` `pytest` in `8.24s`**, `CODESIGN_STRICT_OK`), module boundary check **`BOUNDARY_CLEAN`**, offline eval measured **`Recall@5 = 1.0`, `MRR = 1.0`, `citation_accuracy = 1.0`, `noise_refusal_rate = 1.0`**.
- **Next Steps:** Await user approval before starting **`PHASE-J` Milestone `J1` (Feedback Model, Classifier & `learning_events` Audit Store)**.

## Session 44 — `PHASE-J` Milestone `J1`: Feedback Model, Classifier & `learning_events` Audit Store (`2026-12-09`)
- **Status:** Completed & Verified (`J1`).
- **What Changed:** Added SQLite migration `v5` (`learning_events`) in `backend/echo_core/storage/sqlite.py`; implemented `backend/echo_core/learning/{__init__.py,types.py,store.py,interpreter.py}` (`FeedbackEvent`, `LearningAuditStore`, `FeedbackInterpreter` deterministic rules + optional `ModelTier.FAST` classification + `_contains_secret` guard) and exposed `/v1/learning/{interpret,events}` in `backend/echo_core/server/{schemas.py,app.py}`; added pure-Swift `ImplicitFeedbackDetector` (`Sources/EchoBehaviour/FeedbackSignals.swift`) wired into `EchoBehaviorController` (`Sources/EchoPresence/Behavior/EchoBehaviorController.swift`); added `backend/tests/test_learning_feedback_and_audit.py` (`+4`), `EchoBehaviourE4Tests` (`+1`), and `EchoBehaviorTests` (`+1`); synchronized `Documentation/` + `docs/` + `ADR-048`.
- **Tests & Verification:** `./scripts/verify.sh && codesign --verify --deep --strict "dist/Echo.app"` passed (**`169/169` Swift tests across `24` suites in `13.205s`**, `0` Swift warnings, Ruff `All checks passed!`, **`70/70` `pytest` in `7.20s`**, `CODESIGN_STRICT_OK`), **`BOUNDARY_CLEAN`**, `1.0` curated phrase precision, and `BehaviourMLP` bundle SHA-256 unchanged.
- **Next Steps:** Await user approval before starting **`PHASE-J` Milestone `J2` (Preference Updates, Bounded `BehaviourPolicyDelta` & Live `WS` Push)**.

## Session 45 — `PHASE-J` Milestone `J2`: Preference Updates, Bounded `BehaviourPolicyDelta` & Live `WS` Push (`2026-12-09`)
- **Status:** Completed & Verified (`J2`).
- **What Changed:** Added SQLite migration `v6` (`behaviour_policy_deltas`) in `backend/echo_core/storage/sqlite.py`; implemented `PolicyDeltaEngine` (`backend/echo_core/learning/policy.py`) + transactional `LearningAuditStore` delta persistence (`store.py`, `types.py`) enforcing `[-0.5, +0.5]` clamping, context scoping, `SemanticMemory` `superseded_by` resolution sparing `user_pinned` rows, and immediate `PreferenceMemory` prompt injection; exposed `POST /v1/learning/apply`, `GET /v1/learning/deltas`, and `WS /v1/events` `learning.policy_delta_updated` broadcast (`schemas.py`, `app.py`); implemented pure-Swift `BehaviourPolicyDelta` & `BehaviourPolicyDeltaStore` (`Sources/EchoBehaviour/PolicyDeltas.swift`) wired into `EchoBehaviorController` (`Sources/EchoPresence/Behavior/EchoBehaviorController.swift`), `EchoBridge` DTOs/`UDSClient` (`BridgeDTOs.swift`, `UDSClient.swift`), and `AppDelegate` live WS / startup sync + gaze suppression (`Sources/EchoApp/AppDelegate.swift`); added `EchoBehaviourJ2Tests.swift`, `EchoBehaviorJ2Tests.swift`, `EchoBridgeJ2Tests.swift`, `EchoAppJ2Tests.swift`, and `backend/tests/test_learning_policy_deltas_and_ws.py`.
- **Tests & Verification:** `./scripts/verify.sh && codesign --verify --deep --strict "dist/Echo.app"` passed (**`176/176` Swift tests across `28` suites in `13.611s`**, `0` Swift warnings, Ruff `All checks passed!`, **`74/74` `pytest` in `7.11s`**, `CODESIGN_STRICT_OK`), **`BOUNDARY_CLEAN`**, and `BehaviourMLP` bundle SHA-256 unchanged.
- **Next Steps:** Await user approval before starting **`PHASE-J` Milestone `J3` (Confidence Gating, Rollback UI & Non-Destabilization Tests)**.

## Session 46 — `PHASE-J` Milestone `J3` & Phase Closure: Confidence Gating, Rollback UI & NN Immutability (`2026-12-10`)
- **Status:** Completed & Verified (`PHASE-J` Closed).
- **What Changed:** Added `ConfidenceGateConfig` + `rollback_learning_event` (`backend/echo_core/learning/{policy.py,__init__.py}`), atomic `rollback_policy_delta_state` (`store.py`), and `MemoryRepository.clear_superseded` (`repository.py`); exposed `POST /v1/learning/events/{id}/rollback` + unconditional `WS` reversion push (`schemas.py`, `app.py`); added `BridgeLearningEventsListResponse`, `BridgeLearningRollbackResponse`, `fetchLearningEvents`, and `rollbackLearningEvent` in `Sources/EchoBridge/{BridgeDTOs.swift,UDSClient.swift}`; built lazy SwiftUI `LearningHistoryView` / `LearningHistoryViewModel` / `LearningHistoryWindowController` wired to `"What ECHO Learned…"` (`StatusBarController.swift`, `AppDelegate.swift`); added `backend/tests/test_learning_gating_and_rollback.py` (`+3`), `EchoBridgeJ3Tests.swift` (`+1`), and `EchoAppJ3Tests.swift` (`+2`); synchronized `Documentation/` + `docs/` + `ADR-050`.
- **Tests & Verification:** `./scripts/verify.sh && codesign --verify --deep --strict "dist/Echo.app"` passed (**`179/179` Swift tests across `30` suites in `12.954s`**, `0` Swift warnings, Ruff `All checks passed!`, **`77/77` `pytest` in `7.36s`**, `CODESIGN_STRICT_OK`), **`BOUNDARY_CLEAN`**, `BehaviourMLP` SHA-256 unchanged.
- **Next Steps:** Await user approval before starting **`PHASE-K` Milestone `K1` (`PersonalityEngine` Trait Model & Cognitive Style Integration)**.

## Session 47 — `PHASE-K` Milestone `K1`: 8D `PersonalityEngine`, Cognitive Style Precedence & Live Priors Sync (`2026-12-10`)
- **Status:** Completed & Verified (`K1`).
- **What Changed:** Added SQLite migration `v7` (`personality_state`) in `backend/echo_core/storage/sqlite.py`; implemented `backend/echo_core/personality/{__init__.py,types.py,presets.py,translator.py,engine.py}` (`PersonalityTraits`, `STARTER_PRESETS`, `compute_behaviour_priors`, `PersonalityPromptTranslator` yielding to `PreferenceMemory`, `PersonalityEngine`); wired `GET /v1/personality`, `PUT /v1/personality`, `WS personality.updated` push, and `[Personality Style]` (`priority=400`) injection into `/v1/cognitive/chat` (`schemas.py`, `app.py`); created pure-Swift `PersonalityBehaviourPriors` (`Sources/EchoBehaviour/PersonalityPriors.swift`), wired `UtilityScorer` & `EchoBehaviorController` priors, `EchoBridge` DTOs/`UDSClient`, and `AppDelegate` startup/live-WS sync; added `backend/tests/test_personality_engine_and_style.py` (`+3`), `EchoBehaviourK1Tests.swift` (`+2`), `EchoBridgeTests` (`+1` live `K1`, consolidating `J2`/`J3`/`K1` sequentially), and `EchoAppK1Tests.swift` (`+1`); synchronized `Documentation/` + `docs/` + `ADR-051`.
- **Tests & Verification:** `./scripts/verify.sh && codesign --verify --deep --strict "dist/Echo.app"` passed (**`183/183` Swift tests across `30` suites in `15.711s`**, `0` Swift warnings, Ruff `All checks passed!`, **`80/80` `pytest` in `7.24s`**, `CODESIGN_STRICT_OK`), **`BOUNDARY_CLEAN`**.
- **Next Steps:** Await user approval before starting **`PHASE-K` Milestone `K2` (Full Homeostatic `InternalState` — 6 Variables, Drift & Checkpoint Persistence)**.

## Session 48 — `PHASE-K` Milestone `K2`: Full 6-Variable Homeostatic `InternalState`, Personality Baselines & `0600` Checkpoint Catch-Up (`2026-12-10`)
- **Status:** Completed & Verified (`K2`).
- **What Changed:** Expanded pure-Swift `InternalState` & `InternalStateConfiguration` (`Sources/EchoBehaviour/InternalState.swift`) with `focus`, `playfulness`, and `calmness`, safe legacy 3-field JSON `Codable` decoding, `updatingBaselines(from:)`, `updateConfiguration`, `restore`, `applyOfflineCatchUpDecay`, and bounded activity/rest/wander/workFocus/idle/expressive drift; created atomic `0700`/`0600` `InternalStateCheckpointStore` (`Sources/EchoBehaviour/InternalStateCheckpoint.swift`); updated `BehaviourConfigLoader.InternalStateSection`, `BehaviourArbitrator`, `EchoBehaviorController` (startup restore, throttled save, pre-`reset` shutdown save, `applyPersonalityPriors` baseline sync), `AppDelegate` (`internalStateCheckpointURL` + close `learningHistoryWindowController`), and `BehaviourInspectorView` (all 6 variables under non-sentience framing); added `EchoBehaviourK2Tests.swift` (`+3`) & `EchoBehaviorK2Tests.swift` (`+1`), stabilized `F4` `EchoAppTests.swift` fixture with `typingAgeProvider: { 10.0 }`, and synchronized `Documentation/` + `docs/` + `ADR-052`.
- **Tests & Verification:** `./scripts/verify.sh && codesign --verify --deep --strict "dist/Echo.app"` passed (**`187/187` Swift tests across `32` suites in `15.412s`**, `0` Swift warnings, Ruff `All checks passed!`, **`80/80` `pytest` in `7.45s`**, `CODESIGN_STRICT_OK`), **`BOUNDARY_CLEAN`**, `FeatureEncoder` `v1` SHA-256 unchanged.
- **Next Steps:** Await user approval before starting **`PHASE-K` Milestone `K3` (Personality & State User Controls & Cross-System Evaluation)**.

## Session 49 — `PHASE-K` Milestone `K3` & Phase Closure: `PersonalitySettingsView`, Bidirectional Sync & Cross-System Evaluation (`2026-12-10`)
- **Status:** Completed & Verified (`PHASE-K` Closed).
- **What Changed:** Built lazy SwiftUI `PersonalitySettingsViewModel`, `PersonalitySettingsView`, and `PersonalitySettingsWindowController` (`Sources/EchoApp/UI/PersonalitySettings*.swift`) featuring 5 starter presets, `PersonalityTraitDimension` 8-slider tuning, explicit `nonSentienceNotice`, derived `stylePreview` & priors summary, and live 6-var `InternalState` sampling; wired `"Personality & Style…"` in `StatusBarController.swift` (`MenuTag.openPersonalitySettings`), `"Tune 8D Personality & Style…"` button in `SettingsViewModel.swift`/`SettingsView.swift` (keeping `SettingsTab.allCases == [.presence, .behavior, .memory]`), explicit initializers on `BridgePersonalityBehaviourPriors`/`BridgePersonalityStateResponse` (`Sources/EchoBridge/BridgeDTOs.swift`), and bidirectional `AppDelegate` sync (`applyPersonalityUpdateFromSidecar` / `pushPresetToSidecarIfHealthy` guarded by `isSyncingPersonalityFromSidecar`); stabilized `EchoAppTests` `"Stage 2D regression"` render-pacing waits (`startsSidecarOnLaunch: false`, `typingAgeProvider: { 5.0 }`); added `EchoAppK3Tests.swift` (`+3`), `EchoBridgeTests.k3LiveCrossSystemCoherenceEvaluation` (`+1`), and `backend/tests/test_personality_cross_system_eval.py` (`+1`); synchronized `Documentation/` + `docs/` + `ADR-053`.
- **Tests & Verification:** `./scripts/verify.sh && codesign --verify --deep --strict "dist/Echo.app"` passed (**`191/191` Swift tests across `33` suites in `16.552s`**, `0` Swift warnings, Ruff `All checks passed!`, **`81/81` `pytest` in `7.50s`**, `CODESIGN_STRICT_OK`), **`BOUNDARY_CLEAN`**, `BehaviourMLP` `v0.1.0` SHA-256 unchanged.
- **Next Steps:** Await explicit user approval before starting **`PHASE-L` Milestone `L1` (`AVAudioEngine` Architecture, Mic Permissions, VAD & Activation)**.

## Session 50 — `PHASE-L` Milestone `L1`: `AVAudioEngine`, Mic TCC Permissions, RAM-Only VAD & `⌥Space` Activation (`2026-12-10`)
- **Status:** Completed & Verified (`L1`).
- **What Changed:** Added `NSMicrophoneUsageDescription` (`Resources/Info.plist.template`) and linked `AVFoundation` + `Carbon` exclusively to `EchoPlatform` (`Package.swift`); implemented `Sources/EchoPlatform/Voice/{AudioPermissionManager.swift,AudioSessionEngine.swift,PushToTalkHotkey.swift}` (TCC grant/deny/restricted + System Settings `Privacy_Microphone` recovery URL, `AVAudioEngineInputCapture`, RAM-only circular `AudioRingBuffer`, RMS/VAD onset, silence timeout, cancel buffer wipe, and `RegisterEventHotKey` `⌥Space` push-to-talk without `CGEventTap`); wired mic button & `"Open Settings"` recovery link into `Sources/EchoApp/UI/{ChatPopoverViewModel.swift,ChatPopoverView.swift}`, plus `AppDelegate` `.listen` (`voiceOrChat`) orchestration and quit/dismiss cleanup; stabilized `G4` cancel token wait in `Tests/EchoAppTests/EchoAppTests.swift`; added `AudioVoiceL1Tests.swift` (`+4`) & `EchoAppL1Tests.swift` (`+2`); synchronized `Documentation/` + `docs/` + `ADR-054`.
- **Tests & Verification:** `./scripts/verify.sh && codesign --verify --deep --strict "dist/Echo.app"` passed (**`197/197` Swift tests across `35` suites in `17.209s`**, `0` Swift warnings, Ruff `All checks passed!`, **`81/81` `pytest` in `7.38s`**, `CODESIGN_STRICT_OK`), `NSMicrophoneUsageDescription` verified inside `dist/Echo.app/Contents/Info.plist`, **`BOUNDARY_CLEAN`**.
- **Next Steps:** Await explicit user approval before starting **`PHASE-L` Milestone `L2` (`STTProvider` Abstraction, Streaming Transcription & Cognitive Wiring)**.

## Session 51 — `PHASE-L` Milestone `L2`: `STTProvider`, Streaming Partial Transcripts & Zero-LLM Noise Gate (`2026-12-10`)
- **Status:** Completed & Verified (`L2`).
- **What Changed:** Added `NSSpeechRecognitionUsageDescription` (`Resources/Info.plist.template`) and linked `Speech.framework` strictly to `EchoPlatform` (`Package.swift`); implemented `Sources/EchoPlatform/Voice/STTProvider.swift` (`STTProvider`, `TranscriptSegment`, `STTProviderError`, `SpeechRecognitionPermissionProviding`, `TranscriptNoiseGuard`, `AppleSpeechSTTProvider`, `MockSTTProvider`), `backend/echo_core/voice/{__init__.py,stt.py}` (`VoiceService`, RAM `encode_mono_wav`, `normalize_and_filter_transcript`, `HTTPWhisperSTTProvider`), `POST /v1/voice/transcribe` (`backend/echo_core/server/{schemas.py,app.py}`), `EchoBridge` DTOs/`UDSClient.transcribeVoice`, and `BackendUDSSTTProvider` (`Sources/EchoApp/Voice/BackendUDSSTTProvider.swift`); wired live `partialTranscript` display, noise-gated `submitVoiceTranscript`, and `AppDelegate.transcribeAndSubmitCapturedAudio`; added `test_voice_stt.py` (`+2`), `AudioVoiceL2Tests.swift` (`+3`), and `EchoAppL2Tests.swift` (`+2`); synchronized `Documentation/` + `docs/` + `ADR-055`.
- **Tests & Verification:** `./scripts/verify.sh && codesign --verify --deep --strict "dist/Echo.app"` passed (**`202/202` Swift tests across `37` suites in `18.007s`**, `0` Swift warnings, Ruff `All checks passed!`, **`83/83` `pytest` in `7.51s`**, `CODESIGN_STRICT_OK`), `NSSpeechRecognitionUsageDescription` verified in `dist/Echo.app/Contents/Info.plist`, **`BOUNDARY_CLEAN`**.
- **Next Steps:** Await explicit user approval before starting **`PHASE-L` Milestone `L3` (`TTSProvider` Abstraction, Audio Playback & Barge-In Interruption)**.

## Session 52 — `PHASE-L` Milestone `L3`: `TTSProvider`, Sentence-Chunked Playback & `<150 ms` Barge-In (`2026-12-10`)
- **Status:** Completed & Verified (`L3`).
- **What Changed:** Implemented `Sources/EchoPlatform/Voice/TTSProvider.swift` (`TTSProvider`, `TTSConfiguration` with `bargeInRmsFloor`, `SentenceChunkBuffer`, `AppleSpeechTTSProvider`, `SpeechPlaybackCoordinator`, `MockTTSProvider`), `backend/echo_core/voice/tts.py` (`TTSService`, `HTTPNeuralTTSProvider`, `inspect_wav_sample_rate`), `POST /v1/voice/synthesize` (`schemas.py`, `app.py`), `BridgeVoiceSynthesizeRequest`/`Response` + `UDSClient.synthesizeVoice` (`EchoBridge`), and `BackendUDSTTSProvider` (`Sources/EchoApp/Voice/BackendUDSTTSProvider.swift`, RAM WAV `AVAudioEngine` + `AVAudioPlayerNode`); wired sentence-chunked SSE emission into `ChatPopoverViewModel` and `triggerBargeIn()` + speaker-echo VAD floor into `AppDelegate`; added `test_voice_tts.py` (`+1`), `AudioVoiceL3Tests.swift` (`+2`), and `EchoAppL3Tests.swift` (`+2`); synchronized `Documentation/` + `docs/` + `ADR-056`.
- **Tests & Verification:** `./scripts/verify.sh && codesign --verify --deep --strict "dist/Echo.app"` passed (**`206/206` Swift tests across `39` suites in `18.387s`**, `0` Swift warnings, Ruff `All checks passed!`, **`84/84` `pytest` in `7.48s`**, `CODESIGN_STRICT_OK`), **`BOUNDARY_CLEAN`**.
- **Next Steps:** Await explicit user approval before starting **`PHASE-L` Milestone `L4` (Audio-Driven `listen`/`talk` Animations & Voice Error Recovery)**.

## Session 53 — `PHASE-L` `L4` through `PHASE-P` `P4` & ECHO v1.0 Sign-Off (`2026-12-10`–`2026-12-16`)
- **Status:** Completed & Verified (`73/73` = **`100.0%`**; `PHASE-A`–`PHASE-P` Closed).
- **Summary:** Completed `PHASE-L` (`L4`, `ADR-057`), `PHASE-M` (`M1`–`M4`, `ADR-058`–`ADR-061`), `PHASE-N` (`N1`–`N4`, `ADR-062`–`ADR-065`), `PHASE-O` (`O1`–`O3`, `ADR-066`–`ADR-068`), and `PHASE-P` (`P1`–`P4`, `ADR-069`–`ADR-072`), recorded chronologically in [`docs/CHANGELOG.md`](CHANGELOG.md), [`docs/ARCHITECTURAL_DECISIONS.md`](ARCHITECTURAL_DECISIONS.md), and [`Documentation/TEST_HISTORY.md`](../Documentation/TEST_HISTORY.md).
- **Final Release Verification (`P4`, `2026-12-16`):** Clean `./scripts/verify.sh` passed (`BOUNDARY_CLEAN`, **`240/240` Swift tests across `58` suites in `27.098s`**, `0` Swift warnings, Ruff `All checks passed!`, **`112/112` `pytest` in `13.04s`**, `Build of product 'EchoApp' complete! (4.66s)`, **`CODESIGN_STRICT_OK`**); live `dist/Echo.app` smoke check verified `0600` `echo.sock`, HTTP `200` `/v1/health`, clean `osascript` quit (`ZERO_ORPHANS`), and `LOGS_SECRET_FREE`.
