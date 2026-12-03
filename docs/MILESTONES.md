# ECHO — Detailed Milestone Breakdown

Every milestone follows the mandatory 10-step workflow:
`1. Review Context → 2. Plan → 3. Implement → 4. Build → 5. Test → 6. Fix → 7. Regression → 8. Document → 9. Report → 10. Approval Gate`.

**Status System:** `PLANNED` | `READY` | `IN PROGRESS` | `BLOCKED` | `REVIEW` | `COMPLETED`

---

## PHASE-A — Desktop Foundation

### `A1` — Repository, SwiftPM Build, `.app` Bundling & Swift Testing Baseline
- **Status:** `COMPLETED` (2026-11-25)
- **Objective:** Establish a working Swift 6 SwiftPM package (`macOS(.v15)`+), deterministic `Echo.app` bundle/codesign pipeline, and `Testing.framework` harness on CLT-only macOS 26.6.
- **Why Needed:** CLT lacks `xcodebuild` and `XCTest`; without an `.app` bundler and `Swift Testing` baseline first, no subsequent milestone has a consistent bundle ID, codesign identity, or runnable test harness.
- **Detailed Tasks:**
  1. Initialized `.gitignore` and Git repository cleanly (preserving `docs/`).
  2. Created `Package.swift` (`swift-tools-version: 6.0`, `platforms: [.macOS(.v15)]`) defining `EchoApp` and `EchoAppTests` using `Testing.framework` (`EchoPresence` and `EchoPlatform` deferred until `A3`/`A4` to avoid empty placeholder targets).
  3. Created `Resources/Info.plist.template` (`com.echo.desktop`, `LSUIElement = false` for A1 foreground app menu, `NSHighResolutionCapable = true`) and `scripts/bundle-app.sh` (quoting `"$ROOT"` for the space in `ai agent`, copying binary + `Info.plist`, running `codesign --force --sign -`).
  4. Created `scripts/run-dev.sh`, `scripts/verify.sh` (passing `$(xcode-select -p)/Library/Developer/{Frameworks,usr/lib}` `-F`/`-rpath` flags for CLT `Testing.framework`), `README.md`, `EchoApp` (`main.swift`, `AppDelegate.swift`, `AppConfiguration.swift`, `AppLifecycle.swift`, `ApplicationMenuBuilder.swift`), and `Tests/EchoAppTests/EchoAppTests.swift`.
- **Files / Modules Affected:** `.gitignore`, `Package.swift`, `README.md`, `Resources/Info.plist.template`, `scripts/bundle-app.sh`, `scripts/run-dev.sh`, `scripts/verify.sh`, `Sources/EchoApp/`, `Tests/EchoAppTests/`.
- **Dependencies:** None.
- **Build & Testing Approach:** `./scripts/verify.sh` (`swift build`, `swift test`, `./scripts/bundle-app.sh`, `codesign --verify --deep --strict dist/Echo.app`) + live GUI launch/inspect/quit via `open -n -W`, `lsappinfo`, and `osascript` quit.
- **Acceptance Criteria:** Zero build warnings/errors; valid signed `Echo.app` produced; 5/5 `EchoAppTests` pass using `Testing.framework`; live GUI launch & clean quit verified.
- **Completion Report:** Verified 2026-11-25 (`5/5` tests in 0.022s, `codesign` valid, `lsappinfo` confirmed `com.echo.desktop` foreground launch & clean `osascript` quit).

### `A2` — Transparent Desktop Window Foundation
- **Status:** `COMPLETED` (2026-11-25)
- **Objective:** Implement a genuine, borderless, transparent, non-activating desktop window (`DesktopPanel`), transparent layer-backed content surface (`DesktopContentView`), screen-clamped positioning (`ScreenGeometry`), and dedicated `DesktopWindowController` integrated with `AppDelegate`.
- **Why Needed:** Establishes the unobtrusive desktop window infrastructure required before menu bar visibility controls (`A3`), hit-testing (`A3`), character rendering (`PHASE-B`), and movement (`PHASE-C`).
- **Detailed Tasks:**
  1. Added `EchoPresence` library target and `EchoPresenceTests` test target to `Package.swift`.
  2. Implemented `DesktopWindowConfiguration` (`DesktopWindowLevel`: `.floating`, `.normal`, `.desktop`; `DesktopWindowPlacement`; collection flags `.canJoinAllSpaces`, `.stationary`, `.ignoresCycle`).
  3. Implemented `ScreenGeometry` & `ScreenDescriptor` for Cocoa global coordinate clamping inside `NSScreen.visibleFrame` (handling Dock/Menu Bar, negative multi-display coordinates, and monitor disconnect fallback).
  4. Implemented `DesktopContentView` (layer-backed, transparent, non-opaque, Retina backing scale sync) and `DesktopPanel` (`NSPanel` with `.borderless`, `.nonactivatingPanel`, `isOpaque = false`, `backgroundColor = .clear`, `hasShadow = false`, `hidesOnDeactivate = false`, `canBecomeKey = false`).
  5. Implemented `DesktopWindowController` (single-window idempotency, `show`/`hide`/`toggleVisibility`, `setPosition`, `repositionToDefault`, dynamic `setIgnoresMouseEvents`/`setWindowLevel`, `NSApplication.didChangeScreenParametersNotification` observer with `isolated deinit`) and integrated into `AppDelegate`.
- **Files / Modules Affected:** `Package.swift`, `Sources/EchoPresence/`, `Sources/EchoApp/AppDelegate.swift`, `Tests/EchoPresenceTests/`, `Tests/EchoAppTests/`.
- **Dependencies:** `A1`.
- **Build & Testing Approach:** `./scripts/verify.sh` (`swift build`, `swift test`, `bundle-app.sh`, `codesign --verify --deep --strict`) + live GUI launch (`open -g -n -W`) with `CGWindowListCopyWindowInfo` inspection & `osascript` quit.
- **Acceptance Criteria:** Zero warnings; `9/9` tests across 2 suites pass; live `dist/Echo.app` creates a borderless onscreen layer-3 floating window (`240x240`, `name = <none>`) positioned in `visibleFrame` and quits cleanly.
- **Completion Report:** Verified 2026-11-25 (`9/9` tests in 0.045s; WindowServer confirmed `layer=3`, `onscreen=1`, `bounds={240x240 at 1198,684}`, clean `osascript` quit).

### `A3` — Rendering Surface & Renderer Foundation
- **Status:** `COMPLETED` (2026-11-25)
- **Objective:** Establish ECHO's transparent SpriteKit rendering pipeline (`DesktopRenderer`, `SpriteKitRenderView`, `EchoRenderScene`, `RenderingConfiguration`, `TemporaryTestObjectNode`) inside the existing A2 desktop window.
- **Why Needed:** Provides the decoupled scene-graph rendering foundation required before Menu Bar / Multi-Display / Settings (`A4`–`A5`), character asset rigging (`PHASE-B`), and animation (`PHASE-B`).
- **Detailed Tasks:**
  1. Evaluated SpriteKit vs CoreAnimation/AppKit/SwiftUI and selected **SpriteKit** (`ADR-008`).
  2. Implemented `RenderingConfiguration` (clamped FPS `[1, 120]`, `ignoresSiblingOrder`, `pausesWhenHidden`, `.resizeFill`).
  3. Implemented `SpriteKitRenderView : SKView` (`allowsTransparency = true`, `isOpaque = false`, clear layer, Retina `backingScaleFactor` sync) and `EchoRenderScene : SKScene` (`.clear` background, centered `(0.5, 0.5)` anchor, `setContentNode(_:)` replacement hook, uniform resize layout).
  4. Implemented minimal removable `TemporaryTestObjectNode` (geometric body/head/eyes/limb shapes) and `DesktopRenderer` (`attach`, `updateSize`, `setVisible`, `setPaused`, `setPreferredFramesPerSecond`, `shutdown`).
  5. Integrated into `DesktopContentView` (`onBoundsSizeChanged`), `DesktopWindowController` (`onVisibilityChanged`), and `AppDelegate` without coupling `DesktopWindowController` to SpriteKit.
- **Files / Modules Affected:** `Sources/EchoPresence/Rendering/`, `Sources/EchoPresence/DesktopContentView.swift`, `Sources/EchoPresence/DesktopWindowController.swift`, `Sources/EchoApp/AppDelegate.swift`, `Tests/EchoPresenceTests/DesktopRendererTests.swift`, `Tests/EchoAppTests/EchoAppTests.swift`.
- **Dependencies:** `A2`.
- **Build & Testing Approach:** `./scripts/verify.sh` (`15/15` tests across 3 suites including pixel RGBA alpha verification on `SKView.texture(from:)`), signed `dist/Echo.app`, and live GUI launch (`open -g -n -W`) + `ps`/`CGWindowListCopyWindowInfo`/`osascript` quit.
- **Acceptance Criteria:** Transparent SpriteKit surface mounted in existing window; `cornerAlpha == 0`, `centerAlpha > 200`; uniform resize; pauses when hidden; `15/15` tests pass; A1/A2 intact.
- **Completion Report:** Verified 2026-11-25 (`15/15` tests in 0.131s; live `Echo.app` PID 4028, `layer=3`, `onscreen=1`, `240x240`, `2.4%` CPU at launch, `70352 KB` RSS, clean quit).

### `A4` — Character Visual Foundation & Modular Character Rig
- **Status:** `COMPLETED` (2026-11-25)
- **Objective:** Replace `TemporaryTestObjectNode` with ECHO's initial minimalist desktop-companion character identity and articulated SpriteKit rig (`EchoCharacterNode`, `CharacterHeadNode`, `CharacterFaceNode`, `CharacterTorsoNode`, `CharacterLimbNode`, `CharacterShadowNode`, `CharacterAppearanceConfiguration`).
- **Why Needed:** Establishes the reusable, modular, pivot-articulated visual foundation that all future animations (`PHASE-B`), movement (`PHASE-C`), behaviour (`PHASE-D`), and interactions build upon.
- **Detailed Tasks:**
  1. Removed `TemporaryTestObjectNode.swift` and added `SceneScalableContent` protocol to `EchoRenderScene`.
  2. Implemented `CharacterAppearanceConfiguration` (proportions, palette, stroke widths, scale/shadow bounds).
  3. Implemented `CharacterHeadNode` & `CharacterFaceNode` (rounded-squircle shell, dark obsidian visor, luminous left/right eyes & mouth), `CharacterTorsoNode`, reusable pivot-anchored `CharacterLimbNode` (left/right arms at shoulders, left/right legs at hips), and independent `CharacterShadowNode`.
  4. Assembled `EchoCharacterNode` root rig with `headPivot` at neck, `bodyRoot`, and proportional `fitWithin(sceneSize:)`; mounted inside `EchoRenderScene`.
- **Files / Modules Affected:** `Sources/EchoPresence/Character/`, `Sources/EchoPresence/Rendering/EchoRenderScene.swift`, `Tests/EchoPresenceTests/EchoCharacterTests.swift`, `Tests/EchoPresenceTests/DesktopRendererTests.swift`, `Tests/EchoAppTests/EchoAppTests.swift`.
- **Dependencies:** `A3`.
- **Build & Testing Approach:** `./scripts/verify.sh` (`19/19` Swift Testing cases across 4 suites including rig hierarchy, pivot offsets, `240x240` containment, resize proportion preservation, and rendered RGBA transparency) + live GUI launch (`open -g -n -W`) + `ps`/`CGWindowListCopyWindowInfo`/`osascript` quit.
- **Acceptance Criteria:** Modular character rig renders transparently inside `240x240` desktop window without clipping or distortion; `TemporaryTestObjectNode` removed; `19/19` tests pass; A1–A3 intact.
- **Completion Report:** Verified 2026-11-25 (`19/19` tests in 0.080s; live `Echo.app` PID 4732, `0.4%` CPU, `70544 KB` RSS, WindowServer `id=754`, `layer=3`, `onscreen=1`, clean quit).

### `A5` — Character Animation Engine & Natural Idle Behaviour
- **Status:** `COMPLETED` (2026-11-25)
- **Objective:** Build ECHO's modular, channel-arbitrated, priority-aware SpriteKit animation system (`CharacterAnimationCoordinator`, `AnimationConfiguration`, `AnimationTypes`, `CharacterAnimationActions`) and implement natural breathing, blinking, head micro-movements, and body weight shifts synchronized with window visibility.
- **Why Needed:** Establishes the reusable animation conflict-resolution and lifecycle foundation that future movement, cursor awareness, voice, and behaviour milestones build upon without rewriting the character rig.
- **Detailed Tasks:**
  1. Implemented `AnimationConfiguration` (bounded breathing, blinking, head micro-tilt, body shift, and transition durations).
  2. Implemented `AnimationTypes` (`AnimationIdentifier`, `AnimationChannel`, `AnimationPriority`, `AnimationLifecycleState`, `AnimationRequest`, `ChannelOccupancy`, `AnimationRandomSource` for deterministic testing).
  3. Implemented `CharacterAnimationActions` (ease-in-out breathing across `bodyRoot.y`, `torso.shell`, `chestCore`, arms, and inverse `shadow`; single/double blink on `leftEye`/`rightEye`; randomized head micro-tilt/offset on `headPivot`; horizontal/sway weight shifts on `bodyRoot`; smooth neutral reset).
  4. Implemented `CharacterAnimationCoordinator` with per-channel priority preemption, single-shot non-overlapping scheduling, duplicate-schedule prevention, and visibility `pause()`/`resume()` cleanup.
  5. Integrated `animationCoordinator` into `EchoRenderScene` and `DesktopRenderer` visibility/shutdown lifecycle.
- **Files / Modules Affected:** `Sources/EchoPresence/Animation/`, `Sources/EchoPresence/Rendering/EchoRenderScene.swift`, `Sources/EchoPresence/Rendering/DesktopRenderer.swift`, `Tests/EchoPresenceTests/CharacterAnimationTests.swift`, `Tests/EchoAppTests/EchoAppTests.swift`.
- **Dependencies:** `A4`.
- **Build & Testing Approach:** `./scripts/verify.sh` (`24/24` Swift Testing cases across 5 suites including deterministic `FixedSequenceRandomSource` tests, channel priority preemption, pause/resume without stacking, and zero orphaned actions) + live 6s GUI run (`open -g -n -W`) + `ps`/`CGWindowListCopyWindowInfo`/`osascript` quit.
- **Acceptance Criteria:** Reusable channel/priority animation system runs natural idle, breathing, blinking, and head/body micro-movements; pauses cleanly when hidden; `24/24` tests pass; A1–A4 intact.
- **Completion Report:** Verified 2026-11-25 (`24/24` tests in 0.090s; live `Echo.app` PID 5335, `6.8%` CPU at 60 FPS active idle, `70688 KB` RSS, WindowServer `id=798`, `layer=3`, `onscreen=1`, clean quit).

### `A6` — Desktop Movement Engine & Navigation Foundation
- **Status:** `COMPLETED` (2026-11-25)
- **Objective:** Build ECHO's dedicated, screen-aware, time-based desktop movement engine (`EchoMovementController`, `MovementConfiguration`, `MovementTypes`, `MovementKinematics`) moving `DesktopPanel` smoothly across Cocoa global coordinates while signaling `CharacterAnimationCoordinator` for locomotion and orientation.
- **Why Needed:** Establishes the physical movement infrastructure that future cursor interaction, autonomous behaviour, and navigation milestones build upon without coupling window movement to AI or animation internals.
- **Detailed Tasks:**
  1. Implemented `MovementConfiguration` (bounded speeds, acceleration, deceleration, tolerances, facing threshold) and `MovementTypes` (`MovementState`, `MovementFailureReason`, `MovementDirection`, `MovementOutcome`, `MovementRequest`, `MovementEvent`).
  2. Implemented `MovementKinematics` (pure time-based acceleration/cruise/braking-envelope solver + horizontal facing hysteresis).
  3. Implemented `EchoMovementController` (`CADisplayLink` active only during motion, request validation/clamping, multi-monitor & negative coordinate support, screen-change/disconnect revalidation, interruption/cancellation, visibility lifecycle).
  4. Added decoupled locomotion & `bodyRoot.xScale` facing handlers in `CharacterAnimationCoordinator` + `CharacterAnimationActions` and wired events/lifecycle cleanly in `AppDelegate`.
- **Files / Modules Affected:** `Sources/EchoPresence/Movement/`, `Sources/EchoPresence/Animation/`, `Sources/EchoApp/AppDelegate.swift`, `Tests/EchoPresenceTests/EchoMovementTests.swift`, `Tests/EchoAppTests/EchoAppTests.swift`.
- **Dependencies:** `A5`.
- **Build & Testing Approach:** `./scripts/verify.sh` (`31/31` Swift Testing cases across 6 suites including kinematics acceleration/deceleration, invalid destination/hidden-window validation, negative multi-monitor + disconnect recovery, interruption/cancel, animation integration, and live `CADisplayLink` RunLoop arrival) + live GUI launch (`open -g -n -W`) + `ps`/`CGWindowListCopyWindowInfo`/`osascript` quit.
- **Acceptance Criteria:** Smooth time-based movement without teleporting; boundaries & negative multi-monitor coords respected; clean interruption/cancel/hide; locomotion/orientation integrated without coupling; `31/31` tests pass; A1–A5 intact.
- **Completion Report:** Verified 2026-11-25 (`31/31` tests in 0.530s including 0.470s live `CADisplayLink` RunLoop arrival; live `Echo.app` PID 5938, `7.4%` CPU, `70688 KB` RSS, WindowServer `id=844`, `layer=3`, `onscreen=1`, clean quit).

### `A7` — Direct Pointer Interaction, Dragging & Cursor Awareness
- **Status:** `COMPLETED` (2026-11-25)
- **Objective:** Implement direct pointer interaction (`EchoInteractionController`, `InteractionTypes`), window-scoped `NSTrackingArea` + bounds-filtered hit-testing on `SpriteKitRenderView`/`DesktopContentView`, manual screen-clamped dragging, tap-vs-drag distinction, movement preemption, hover cursor gaze, and interaction animations (`interactionGaze`, `interactionPickedUp`, `interactionTapReact`).
- **Why Needed:** Enables natural physical interaction (hover, tap, drag) with ECHO while keeping transparent window corners click-through and preventing movement loops from fighting user drags.
- **Detailed Tasks:**
  1. Implemented `InteractionTypes` (`InteractionConfiguration`, `InteractionState`, `PointerEvent`, `InteractionEvent`) and `EchoInteractionController` (`dragThreshold`, `tapReactionCooldown`, global screen coordinate dragging clamped via `ScreenGeometry`, immediate `movementController.cancel()` on `mouseDown`, normalized hover gaze).
  2. Added `acceptsFirstMouse`, `NSTrackingArea`, silhouette `interactiveHitRect()`, and transparent-corner `hitTest(_:)` pass-through on `SpriteKitRenderView` & `DesktopContentView`, plus `onPointerEvent` forwarding in `DesktopRenderer`.
  3. Added `interactionGaze` (`.microBehaviour`), `interactionPickedUp` (`.high`), and `interactionTapReact` (`.responsive`) to `CharacterAnimationActions` & `CharacterAnimationCoordinator`, and fixed `pause()`/`resume()` to recover cleanly even if hidden mid-animation.
  4. Wired `interactionController` lifecycle in `AppDelegate` (`ignoresMouseEvents = false`, event callbacks, clean `shutdown()`).
- **Files / Modules Affected:** `Sources/EchoPresence/Interaction/`, `Sources/EchoPresence/Rendering/{SpriteKitRenderView,DesktopRenderer}.swift`, `Sources/EchoPresence/DesktopContentView.swift`, `Sources/EchoPresence/Animation/`, `Sources/EchoApp/AppDelegate.swift`, `Tests/EchoPresenceTests/EchoInteractionTests.swift`, `Tests/EchoAppTests/EchoAppTests.swift`.
- **Dependencies:** `A6`.
- **Build & Testing Approach:** `./scripts/verify.sh` (`36/36` Swift Testing cases across 7 suites including tap-vs-drag & cooldown, `mouseDown` movement cancellation, multi-monitor negative-coord drag clamping, hover gaze/exit reset, transparent-corner `hitTest == nil`, and pickedUp/tap animation priorities) + live GUI launch (`open -g -n -W`) + `ps`/`CGWindowListCopyWindowInfo`/`osascript` quit.
- **Acceptance Criteria:** Pointer interactions, dragging, hover gaze, and transparent corner click-through work reliably; `36/36` tests pass; A1–A6 intact.
- **Completion Report:** Verified 2026-11-25 (`36/36` tests in 0.552s; live `Echo.app` PID 6849, `7.0%` CPU, `70880 KB` RSS, WindowServer `id=923`, `layer=3`, `onscreen=1`, clean quit).

### `A8` — Autonomous Presence & Behavior State Machine
- **Status:** `COMPLETED` (2026-11-25)
- **Objective:** Give ECHO lifelike, low-CPU autonomous desktop behavior (resting, subtle ambient cues, occasional nearby strolls, post-interaction settling) that strictly yields to user interaction and screen boundaries.
- **Dependencies:** `A7`.
- **Deliverables:** `Sources/EchoPresence/Behavior/{BehaviorTypes,WanderTargetPlanner,EchoBehaviorController}.swift`, `AnimationTypes.swift` & `CharacterAnimationCoordinator.swift` ambient cue support, `AppDelegate.swift` event fan-out & lifecycle wiring, `Tests/EchoPresenceTests/EchoBehaviorTests.swift`, updated `Tests/EchoAppTests/EchoAppTests.swift`, `ADR-016`.
- **Verification Gate:** `43/43` Swift Testing cases (`8` suites) passing, signed `dist/Echo.app` verified, live GUI WindowServer launch & clean quit verified.

### `A9` — Passive Desktop Context Awareness
- **Status:** `COMPLETED` (2026-11-25)
- **Objective:** Implement a privacy-first, event-driven passive desktop context subsystem (`ContextTypes`, `DesktopContextClassifier`, `EchoContextMonitor`) and `ContextBehaviorPolicy` so ECHO adapts autonomous presence to foreground application categories without Accessibility (`AXUIElement`), content reading, or overriding user interaction.
- **Dependencies:** `A8`.
- **Deliverables:** `Sources/EchoPresence/Context/{ContextTypes,DesktopContextClassifier,EchoContextMonitor}.swift`, `Sources/EchoPresence/Behavior/ContextBehaviorPolicy.swift`, `EchoBehaviorController.swift` integration, `AppDelegate.swift` wiring, `Tests/EchoPresenceTests/EchoContextTests.swift`, updated `Tests/EchoAppTests/EchoAppTests.swift`, `ADR-017`.
- **Verification Gate:** `48/48` Swift Testing cases (`9` suites) passing, signed `dist/Echo.app` verified, live GUI WindowServer launch & clean quit verified.

### `A10` — Activity, Attention & Idle Awareness
- **Status:** `COMPLETED` (2026-11-26)
- **Objective:** Implement a privacy-first coarse desktop activity subsystem (`ActivityTypes`, `ActivityClassifier`, `EchoActivityMonitor`, `ActivityBehaviorPolicy`, `PresencePolicyResolver`) observing `CGEventSource` inactivity and public `NSWorkspace` sleep/wake/session notifications, combined conservatively with A9 context policies without overriding user interaction or visibility rules.
- **Dependencies:** `A9`.
- **Deliverables:** `Sources/EchoPresence/Activity/{ActivityTypes,ActivityClassifier,EchoActivityMonitor}.swift`, `Sources/EchoPresence/Behavior/{ActivityBehaviorPolicy,PresencePolicyResolver}.swift`, `EchoBehaviorController.swift` & `AppDelegate.swift` integration + programmatic configuration APIs, `Tests/EchoPresenceTests/{EchoActivityTests,PresencePolicyResolverTests}.swift`, updated `Tests/EchoAppTests/EchoAppTests.swift`, `ADR-018`.
- **Verification Gate:** `55/55` Swift Testing cases (`11` suites) passing, signed `dist/Echo.app` verified, live GUI WindowServer launch + 8s idle telemetry (`6.1%` CPU, `71568 KB` RSS) & clean quit verified.

### `A11` — Personality, Emotional Simulation & Behavioral Depth
- **Status:** `COMPLETED` (2026-11-26)
- **Objective:** Give ECHO a consistent, configurable behavioral identity (`PersonalityTraits`, `PersonalityProfile`, presets `.balanced`/`.calm`/`.playful`/`.curious`), a gradual non-sentient 4-dimension `EmotionalStateEngine` with exponential half-life decay and spam damping, and `PersonalityBehaviorPolicy` modulated conservatively through `PresencePolicyResolver` without overriding safety/interaction constraints.
- **Dependencies:** `A10`.
- **Deliverables:** `Sources/EchoPresence/Personality/{PersonalityTypes,PersonalityCoordinator}.swift`, `Sources/EchoPresence/Personality/EmotionalState/{EmotionalTypes,EmotionalStateEngine}.swift`, `Sources/EchoPresence/Behavior/PersonalityBehaviorPolicy.swift`, updated `PresencePolicyResolver.swift`, `EchoBehaviorController.swift`, `CharacterAnimationActions.swift`, `CharacterAnimationCoordinator.swift`, `AppDelegate.swift`, `Tests/EchoPresenceTests/EchoPersonalityTests.swift`, updated `EchoAppTests.swift`, `ADR-019`.
- **Verification Gate:** `61/61` Swift Testing cases (`12` suites) passing, signed `dist/Echo.app` verified, live GUI WindowServer launch + 8s idle telemetry (`8.4%` CPU, `69072 KB` RSS) & clean quit verified.

### `A12` — Persistent Memory, Experience Storage & Memory Management Foundation
- **Status:** `COMPLETED` (2026-11-26)
- **Objective:** Establish a persistent, privacy-first, local SQLite memory subsystem (`MemoryTypes`, `MemoryRepository`, `SQLiteMemoryStore`, `MemoryRetrievalService`, `MemoryLifecyclePolicy`, `MemoryCoordinator`) with schema versioning/migration (`v1 -> v2`), corruption quarantine recovery, provenance-aware deduplication/conflict preservation, 1-hop relationships, bounded retention, portable JSON export/import validation, and clean Phase B RAG/AI readiness protocols.
- **Dependencies:** `A11`.
- **Deliverables:** `Sources/EchoPresence/Memory/{MemoryTypes,MemoryRepository,SQLiteMemoryStore,MemoryRetrievalService,MemoryLifecyclePolicy,MemoryCoordinator}.swift`, `AppDelegate.swift` lifecycle wiring, `Tests/EchoPresenceTests/EchoMemoryTests.swift`, updated `Tests/EchoAppTests/EchoAppTests.swift`, `ADR-020`.
- **Verification Gate:** `67/67` Swift Testing cases (`13` suites) passing, signed `dist/Echo.app` verified, live GUI WindowServer + `0700`/`0600` Application Support SQLite init + 8s idle telemetry (`6.8%` CPU, `71744 KB` RSS) & clean quit verified.

### `A13` — Intelligent Memory Candidate Engine
- **Status:** `COMPLETED` (2026-11-26)
- **Objective:** Build the deterministic, privacy-first candidate intelligence pipeline (`MemoryTextNormalizer`, `MemoryStatementSegmenter`, `MemorySignalAnalyzer`, `MemoryCategoryClassifier`, `MemoryCandidateScorer`, `MemoryCandidateEligibilityPolicy`, `MemoryDuplicateAnalyzer`, `MemoryCandidateEngine`) over A12's `MemoryCoordinator`, identifying durable memory candidates from explicitly supplied text with explainable reason codes, sensitive-content rejection, duplicate/conflict review detection, dry-run support, and single-flag A12 enable/disable control.
- **Dependencies:** `A12`.
- **Deliverables:** `Sources/EchoPresence/Memory/Intelligence/*.swift` (9 files), `AppDelegate.swift` programmatic `candidateEngine` wiring, `Tests/EchoPresenceTests/EchoMemoryCandidateEngineTests.swift`, updated `Tests/EchoAppTests/EchoAppTests.swift`, `ADR-021`.
- **Verification Gate:** `75/75` Swift Testing cases (`14` suites) passing, zero warnings, zero network references, zero direct SQLite in `Intelligence/`, signed `dist/Echo.app` verified, live GUI WindowServer launch + idle telemetry (`5.6%` CPU, `69824 KB` RSS) & clean quit verified.

### `A14` / `PHASE-B` — Next Approved Stage
- **Status:** `READY`
- **Objective:** Awaiting user specification/approval for next milestone.
- **Dependencies:** `A13`.

---

## PHASE-B — Character Visual System

### `B1` — `CharacterRenderer` Protocol & Rendering Backend Benchmark Spike
- **Status:** `PLANNED`
- **Objective:** Define the renderer abstraction (`CharacterRenderer`, `AnimationPose`) and benchmark `CALayer`/MetalKit vs transparent `SpriteKit` (`SKView`) on macOS 26.6 (`ADR-008`).
- **Detailed Tasks:**
  1. Define `CharacterRenderer` protocol and `AnimationPose` struct independent of any graphics framework.
  2. Build a minimal internal benchmark comparing `CALayer` (CoreAnimation) vs transparent `SKView` for Retina alpha compositing, idle CPU/GPU power, and resize/scale crispness.
  3. Record empirical decision in `ARCHITECTURAL_DECISIONS.md` (`ADR-008` status → Accepted).
- **Files / Modules Affected:** `Sources/EchoPresence/Rendering/`, `docs/ARCHITECTURAL_DECISIONS.md`.
- **Dependencies:** `A5`.
- **Expected Result:** Clear, measured selection of the 2D rendering backend behind `CharacterRenderer`.
- **Testing Approach:** Measure idle CPU%/energy impact via `powermetrics`/Activity Monitor over 60s for both candidates + visual alpha halo inspection on light/dark backgrounds.
- **Acceptance Criteria:** Decision backed by recorded numbers; zero alpha fringing; clean protocol boundary.
- **Completion Report:** Benchmark table + `ADR-008` update.

### `B2` — Layered 2D Character Rig & Asset Pipeline
- **Status:** `PLANNED`
- **Objective:** Implement ECHO's polished, Retina-crisp layered 2D character rig and asset loading pipeline.
- **Detailed Tasks:**
  1. Design/author clean layered 2D vector/Retina assets (`body`, `head`, `eyes/pupils`, `eyelids`, `limbs/accent`, `status_aura`) in `Resources/Assets/` with anchor/pivot metadata.
  2. Implement `CharacterAssetLoader` supporting bundle resource lookup (`Bundle.module` / `.app` `Contents/Resources/`), Retina scaling, and graceful missing-asset error reporting.
  3. Wire the rig into the chosen `CharacterRenderer` inside `DesktopHostView`, removing the `A3` debug rectangle.
- **Files / Modules Affected:** `Resources/Assets/`, `Sources/EchoPresence/Rendering/`, `Tests/EchoPresenceTests/`.
- **Dependencies:** `B1`.
- **Expected Result:** ECHO appears as an intentional, crisp, non-generic desktop entity at `1x`/`2x` scales.
- **Testing Approach:** Swift Testing for asset manifest parsing, pivot validation, and dynamic hit-mask sizing + visual check across scales (`0.75x`, `1.0x`, `1.5x`).
- **Acceptance Criteria:** No blurry raster upscaling; hit-mask matches rendered silhouette; bundle loads assets both under `swift run` and bundled `Echo.app`.
- **Completion Report:** Asset manifest schema, hit-mask accuracy check, visual inspection summary.

### `B3` — `AnimationController` State Machine, Blending & Interruption Semantics
- **Status:** `PLANNED`
- **Objective:** Build the framework-agnostic `AnimationController` driving smooth pose interpolation, idle throttling, and clean interruptions.
- **Detailed Tasks:**
  1. Define `AnimationStateID` (`idle`, `look`, `walk`, `run`, `sit`, `sleep`, `greet`, `listen`, `think`, `talk`, `react`) and `AnimationIntent`.
  2. Implement time-stepped blending between outgoing and incoming `AnimationPose`s using easing curves.
  3. Implement adaptive frame-rate pacing (60 Hz during active transitions/motion, low-power throttle during deep static rest).
- **Files / Modules Affected:** `Sources/EchoPresence/Animation/`, `Tests/EchoPresenceTests/`.
- **Dependencies:** `B2`.
- **Expected Result:** Transitions between any two states blend smoothly without snapping/popping even mid-animation.
- **Testing Approach:** Deterministic unit tests stepping `AnimationController.update(dt:)` and asserting pose continuity, interruption blending, and completion callbacks.
- **Acceptance Criteria:** Zero NaN/out-of-bounds transforms on rapid state flips; interruption mid-transition interpolates from current live pose.
- **Completion Report:** State transition matrix tested + timing/throttle metrics.

### `B4` — Core Autonomous Animations (`idle`, `breathing`, `blink`, `look_around`)
- **Status:** `PLANNED`
- **Objective:** Implement lifelike baseline autonomous animations so ECHO feels subtly alive without being distracting.
- **Detailed Tasks:**
  1. Implement layered `idle` + subtle sinusoidal `breathing` cycle.
  2. Implement randomized natural `blink` generator (single/occasional double blink with realistic intervals).
  3. Implement bounded `look_around` head/eye saccades with smooth gaze return.
- **Files / Modules Affected:** `Sources/EchoPresence/Animation/`, `Tests/EchoPresenceTests/`.
- **Dependencies:** `B3`.
- **Expected Result:** ECHO breathes, blinks naturally, and glances smoothly while stationary.
- **Testing Approach:** Unit tests verifying blink cadence bounds, eye-offset clamping, and CPU usage during 5-minute idle observation.
- **Acceptance Criteria:** Natural non-robotic cadence; eyes never clip outside head bounds; low idle CPU overhead.
- **Completion Report:** Cadence stats + idle energy measurement.

### `B5` — Expressive & Posture Animations (`sit`, `sleep`, `greet`, `listen`, `think`, `talk`)
- **Status:** `PLANNED`
- **Objective:** Implement the full Phase B expressive vocabulary required by future Behaviour, Cognitive, Voice, and Agent phases.
- **Detailed Tasks:**
  1. Implement `sit` and `sleep` (closed eyes, slowed breathing, dimmed/calm posture).
  2. Implement `greet` / `react` one-shot expressions returning cleanly to base posture.
  3. Implement `listen`, `think`, and parameterized `talk(intensity: Float)` (ready for future audio/stream envelopes) plus a menu-bar/debug animation preview trigger for testing.
- **Files / Modules Affected:** `Sources/EchoPresence/Animation/`, `Sources/EchoApp/`, `Tests/EchoPresenceTests/`.
- **Dependencies:** `B4`.
- **Expected Result:** Every core animation intent renders cleanly and transitions smoothly into and out of `idle`.
- **Testing Approach:** Swift Testing across all `AnimationStateID` pairs + visual review of every state in `Echo.app`.
- **Acceptance Criteria:** All states reachable, visually distinct, interruptible, and documented.
- **Completion Report:** Complete `PHASE-B` visual & energy sign-off.

---

## PHASE-C — Movement System

### `C1` — `MovementController`, Display-Link Pacing & Spring Kinematics
- **Status:** `PLANNED`
- **Objective:** Implement smooth, critically damped / eased desktop traversal driving `NSPanel` origin synced to display refresh.
- **Detailed Tasks:**
  1. Implement `MovementState` (position, velocity, acceleration, target) and critically damped spring / trapezoid velocity profile with configurable max speed.
  2. Bind updates to `NSView.displayLink` (pausing display link automatically when stationary to save energy).
  3. Enforce `DisplayGeometry` clamping so targets and paths never exit `NSScreen.visibleFrame`.
- **Files / Modules Affected:** `Sources/EchoPresence/Movement/`, `Tests/EchoPresenceTests/`.
- **Dependencies:** `B5`.
- **Expected Result:** ECHO glides/moves smoothly from point A to B without overshoot jitter or wasted CPU when stationary.
- **Testing Approach:** Deterministic kinematics unit tests (convergence within tolerance, zero overshoot, boundary clamp, display-link auto-sleep).
- **Acceptance Criteria:** Frame-rate-independent motion (`dt`-normalized); display link stops within <0.2s of arrival.
- **Completion Report:** Kinematics test results + stationary CPU check.

### `C2` — Locomotion Modes (`walk`, `run`), Turning & Velocity–Animation Sync
- **Status:** `PLANNED`
- **Objective:** Synchronize physical screen displacement with `walk`/`run` animations and smooth left/right facing transitions.
- **Detailed Tasks:**
  1. Couple instantaneous velocity magnitude to `walk` vs `run` animation speed/stride rate.
  2. Implement smooth facing/turning hysteresis (deadzone on tiny X jitter so ECHO doesn't flip rapidly left/right).
  3. Ensure stopping triggers decelerating settle into `idle`/`sit`.
- **Files / Modules Affected:** `Sources/EchoPresence/Movement/`, `Sources/EchoPresence/Animation/`, `Tests/EchoPresenceTests/`.
- **Dependencies:** `C1`.
- **Expected Result:** Movement across the screen matches stride animation without foot-sliding or rapid facing flicker.
- **Testing Approach:** Unit tests for speed→gait thresholds and turn-hysteresis deadzone + visual motion check.
- **Acceptance Criteria:** Zero rapid left/right flip on vertical or near-zero horizontal motion; clean start/stop transitions.
- **Completion Report:** Gait/turn threshold validation.

### `C3` — Cursor Interaction (Hover Gaze, Drag-and-Drop Relocation & Safe Cursor Awareness)
- **Status:** `PLANNED`
- **Objective:** Add natural pointer interactions: click reaction, smooth drag relocation with settle physics, and subtle bounded cursor awareness.
- **Detailed Tasks:**
  1. Implement `CursorMonitor` in `EchoPlatform` (polling/event-driven mouse location relative to ECHO's panel without requiring global keylogging).
  2. Wire hover/proximity gaze (`lookTarget` clamped to max neck/eye angle + attention timeout so ECHO loses interest instead of staring forever).
  3. Implement mouse-down drag relocation of `DesktopPanel` with gentle release settle velocity, plus click/double-click callbacks.
- **Files / Modules Affected:** `Sources/EchoPlatform/Input/`, `Sources/EchoPresence/Movement/`, `Tests/EchoPresenceTests/`.
- **Dependencies:** `C2`.
- **Expected Result:** User can grab and move ECHO anywhere on any display, and ECHO glances naturally toward nearby cursor activity without chasing the mouse.
- **Testing Approach:** Unit tests for gaze angle clamping, attention decay, and drag clamping + manual drag across monitors.
- **Acceptance Criteria:** Dragging overrides any active movement immediately; cursor awareness respects `Settings.cursorAwarenessEnabled` and never chases cursor relentlessly.
- **Completion Report:** Cursor interaction verification notes.

### `C4` — Movement Interruption & Multi-Display Boundary Transitions
- **Status:** `PLANNED`
- **Objective:** Support clean mid-path movement interruption, resume/cancel semantics, and intentional transitions across connected monitors.
- **Why Needed:** Ensures mid-walk user interactions or monitor disconnects never leave ECHO stranded off-screen or snapping abruptly.
- **Detailed Tasks:**
  1. Implement `cancelMovement()` / `redirectMovement(to:)` with smooth deceleration rather than instant velocity zeroing.
  2. Support multi-display path routing across adjacent `NSScreen.visibleFrame` rects (handling screen gaps/offsets cleanly).
  3. Handle monitor disconnect mid-walk by smoothly clamping/relocating onto primary screen.
- **Files / Modules Affected:** `Sources/EchoPresence/Movement/`, `Sources/EchoPresence/Display/`, `Tests/EchoPresenceTests/`.
- **Dependencies:** `C3`, `A4`.
- **Build & Testing Approach:** Multi-screen topology traversal tests + mid-flight interruption & monitor-removal unit tests (`swift test`).
- **Acceptance Criteria:** All multi-display and interruption tests pass; zero stranded window states.
- **Completion Report:** Interruption & multi-display transition test results.

### `C5` — Macro Phase 1 Integration, Idle Energy Optimization & Acceptance Verification
- **Status:** `PLANNED`
- **Objective:** Validate all `PHASE-A`, `PHASE-B`, and `PHASE-C` subsystems working cohesively as a polished, low-energy desktop entity.
- **Why Needed:** Prevents hidden integration regressions, memory leaks, or unnecessary idle battery drain before moving to `PHASE-D` (`EchoBehaviour`).
- **Detailed Tasks:**
  1. Verify end-to-end integration of `DesktopWindowManager`, `CharacterRenderer`, `AnimationController`, `MovementController`, `InteractionController`, `MultiDisplayCoordinator`, and `SettingsStore`.
  2. Profile idle vs active CPU%, GPU, Memory, and Energy Impact on Apple M5; verify display-link auto-sleep and frame-rate throttling when stationary.
  3. Update `TESTING.md` and `CHANGELOG.md` with full Macro Phase 1 sign-off metrics.
- **Files / Modules Affected:** Targeted optimizations in `Sources/EchoPresence/`, `Sources/EchoApp/`, `docs/TESTING.md`, `docs/CHANGELOG.md`.
- **Dependencies:** `C4`.
- **Build & Testing Approach:** Full `./scripts/verify.sh` + clean `Echo.app` bundle run + 30-minute desktop soak & Activity Monitor energy verification.
- **Acceptance Criteria:** All Phase 1 acceptance criteria in `TESTING.md` pass; idle CPU minimal; zero memory growth or stuck window states.
- **Completion Report:** Macro Phase 1 completion & performance sign-off.

---

## PHASE-D — Behaviour Engine

### `D1` — Behaviour State Model, Priority Hierarchy & Hard Safety Gates
- **Status:** `PLANNED`
- **Objective:** Establish the `EchoBehaviour` module, behaviour taxonomy, priority tiers, and hard unobtrusiveness gates.
- **Detailed Tasks:**
  1. Create `Sources/EchoBehaviour/` module in `Package.swift` (pure Swift, zero AppKit rendering imports).
  2. Define `BehaviourID` (`idle`, `look_around`, `wander`, `sit`, `sleep`, `greet`, `listen`, `think`, `talk`, `work_focus`), `BehaviourDirective`, and `PriorityTier`.
  3. Implement Stage 1 Hard Safety Gates (`CGEventSource` user typing/activity recency suppression, Quiet Mode, dragging/voice override).
- **Files / Modules Affected:** `Package.swift`, `Sources/EchoBehaviour/`, `Sources/EchoPlatform/Activity/`, `Tests/EchoBehaviourTests/`.
- **Dependencies:** `C4`.
- **Expected Result:** Pure Swift behaviour model and hard safety rules verified independently of UI.
- **Testing Approach:** Swift Testing asserting typing/quiet/drag overrides block autonomous wandering and cursor reactions.
- **Acceptance Criteria:** `EchoBehaviour` compiles with zero `AppKit` rendering dependencies; all safety gate tests pass.
- **Completion Report:** Module boundary check + safety gate test results.

### `D2` — `BehaviourController`, Cooldowns, Minimum Dwell, Hysteresis & Interruption Stack
- **Status:** `PLANNED`
- **Objective:** Implement the deterministic arbitration loop preventing jitter, spam, and broken interruptions.
- **Detailed Tasks:**
  1. Implement `BehaviourController` running at configurable decision cadence (e.g., 2–5 Hz + immediate event triggers).
  2. Implement Stage 2 Feasibility Mask (min-dwell timer, per-behaviour cooldowns, movement-enabled settings flag).
  3. Implement Stage 4 Hysteresis threshold and interruption/resume stack (`greet`/`listen` interrupts `wander`/`sleep` and cleanly resumes or re-evaluates afterward).
- **Files / Modules Affected:** `Sources/EchoBehaviour/`, `Tests/EchoBehaviourTests/`.
- **Dependencies:** `D1`.
- **Expected Result:** Stable, non-flickering behaviour timelines with deterministic interruption/resume.
- **Testing Approach:** Simulated multi-minute clock tests verifying min-dwell, cooldown enforcement, hysteresis stability, and interruption stack push/pop.
- **Acceptance Criteria:** Zero rapid state ping-pong under noisy simulated inputs; interrupted states resume/decay cleanly.
- **Completion Report:** Simulated timeline trace + test pass summary.

### `D3` — Deterministic Utility Scorer, Minimal `InternalState` Seed & Telemetry Logger
- **Status:** `PLANNED`
- **Objective:** Wire rule-based utility scoring, bounded `InternalState` seed (`energy`, `engagement`, `curiosity`), and local decision telemetry logging.
- **Detailed Tasks:**
  1. Implement `InternalState` (`[0.0, 1.0]` clamped floats with simple rest/activity deltas) inside `EchoBehaviour`.
  2. Implement Stage 3 `UtilityScorer` combining context + `InternalState` + optional `BehaviourScoreProvider` protocol (returning `nil` until `PHASE-E`).
  3. Implement buffered JSONL/SQLite-ready decision telemetry writer (`context_snapshot -> scores -> chosen_behaviour -> outcome`) in Application Support (opt-in/local only).
- **Files / Modules Affected:** `Sources/EchoBehaviour/`, `Sources/EchoApp/` (wiring `EchoBehaviour` → `EchoPresence`), `Tests/EchoBehaviourTests/`.
- **Dependencies:** `D2`.
- **Expected Result:** ECHO autonomously transitions between idle, looking, wandering, sitting, and resting on the desktop driven by `EchoBehaviour`.
- **Testing Approach:** Utility math bounds tests + telemetry serialization tests + 30-minute live desktop soak observation.
- **Acceptance Criteria:** `EchoBehaviour` drives `EchoPresence` cleanly; zero LLM/Python needed; telemetry records valid context snapshots.
- **Completion Report:** Utility curves, telemetry sample, soak test notes.

### `D4` — Behaviour Configurability, Live Debug Inspector & Invariant Suite
- **Status:** `PLANNED`
- **Objective:** Expose behaviour tuning config (`Resources/Config/default_behaviour.json`) and a live SwiftUI Debug Inspector window for observability.
- **Detailed Tasks:**
  1. Add JSON config loader for cooldowns, dwell times, hysteresis, and utility weights.
  2. Build a toggleable SwiftUI `BehaviourInspectorView` displaying current behaviour, candidate scores, masked reasons, `InternalState` bars, and active overrides.
  3. Add stress/invariant tests across edge-case desktop states.
- **Files / Modules Affected:** `Resources/Config/default_behaviour.json`, `Sources/EchoBehaviour/`, `Sources/EchoApp/UI/`, `Tests/EchoBehaviourTests/`.
- **Dependencies:** `D3`.
- **Expected Result:** Full visibility into *why* ECHO chose every action, with zero black-box guessing.
- **Testing Approach:** Config validation tests (malformed JSON fallback) + UI inspector live update verification.
- **Acceptance Criteria:** Inspector updates live without affecting desktop performance; all `PHASE-D` tests pass.
- **Completion Report:** `PHASE-D` sign-off and readiness for backend integration.

---

## PHASE-F — AI Backend Foundation *(Executes Before `PHASE-E`)*

### `F1` — Isolated Python 3.11+ (`uv`) Project, Config, Logging & SQLite Bootstrap
- **Status:** `PLANNED`
- **Objective:** Establish the isolated Python 3.11+ `backend/` project (`echo_core`), avoiding CLT Python `3.9.6`, with typed config, rotating logs, and SQLite WAL migrations.
- **Detailed Tasks:**
  1. Provision Python 3.11+ environment via `uv` (`backend/pyproject.toml` with FastAPI, Uvicorn, Pydantic v2, pytest, Ruff).
  2. Implement `echo_core/config.py` (data dir, socket path, log level) and rotating secret-redacting logger.
  3. Implement `echo_core/storage/sqlite.py` (`WAL` mode, foreign keys on, schema migration table, `telemetry` base table).
- **Files / Modules Affected:** `backend/pyproject.toml`, `backend/echo_core/__init__.py`, `backend/echo_core/config.py`, `backend/echo_core/storage/`, `backend/tests/`.
- **Dependencies:** `PHASE-D` (and user approval to install `uv`/Python 3.11+ runtime).
- **Expected Result:** Isolated `backend/.venv` passes `pytest` and initializes `echo.db` in `WAL` mode cleanly.
- **Testing Approach:** `pytest` for config loading, log redaction, and SQLite schema migration idempotency.
- **Acceptance Criteria:** Uses Python 3.11+ (verified via `sys.version`), zero writes outside configured data dir, `pytest` green.
- **Completion Report:** Python version, dependency lock summary, SQLite migration test output.

### `F2` — FastAPI/Uvicorn over Unix Domain Socket (`echo.sock`), Health & Parent Watchdog
- **Status:** `PLANNED`
- **Objective:** Build the `echo_core` ASGI server bound to a `0600` Unix Domain Socket with `/v1/health`, `/v1/system/shutdown`, `WS /v1/events`, and `--ppid` watchdog.
- **Detailed Tasks:**
  1. Implement FastAPI app factory, typed Pydantic v2 error envelope, and Uvicorn `--uds` entrypoint enforcing `0700` dir / `0600` socket permissions.
  2. Implement `GET /v1/health` (version, uptime, loaded subsystems), `POST /v1/system/shutdown`, and `WS /v1/events` heartbeat hub.
  3. Implement async `--ppid` watchdog so `echo_core` exits cleanly if the parent `Echo.app` process disappears.
- **Files / Modules Affected:** `backend/echo_core/server/`, `backend/tests/`.
- **Dependencies:** `F1`.
- **Expected Result:** `echo_core` serves HTTP + WebSocket over `echo.sock` and self-terminates when parent PID exits.
- **Testing Approach:** `pytest` via `httpx` ASGI/UDS client + subprocess `--ppid` orphan-prevention test + socket permission assertion (`0600`).
- **Acceptance Criteria:** Socket permissions strictly `0600`; graceful shutdown <1s; watchdog exits within 2s of mock parent termination.
- **Completion Report:** UDS test results + socket permission check.

### `F3` — Swift `EchoBridge` Client & Sidecar Process Supervisor
- **Status:** `PLANNED`
- **Objective:** Implement `Sources/EchoBridge/` to spawn, supervise, health-check, and communicate with `echo_core` over UDS.
- **Detailed Tasks:**
  1. Add `EchoBridge` target to `Package.swift` with `SidecarSupervisor` (`Foundation.Process` launching `backend/.venv/bin/python -m echo_core.server` with quoted paths).
  2. Implement `UDSClient` (`Network.framework` / UDS HTTP+SSE+WS adapter) with typed `Codable` DTOs and timeouts.
  3. Hook startup/shutdown lifecycle into `EchoApp` (`verify.sh` updated to run both `swift test` and `pytest`).
- **Files / Modules Affected:** `Package.swift`, `Sources/EchoBridge/`, `Sources/EchoApp/`, `scripts/verify.sh`, `Tests/EchoBridgeTests/`.
- **Dependencies:** `F2`.
- **Expected Result:** Launching `Echo.app` starts `echo_core`, establishes `/v1/health` + `WS /v1/events`, and terminates `echo_core` cleanly on Quit.
- **Testing Approach:** `EchoBridgeTests` (DTO round-trip, timeout handling, mock UDS socket) + live `Echo.app` launch/quit check verifying zero orphan Python processes (`ps`).
- **Acceptance Criteria:** Round-trip UDS health ping <5 ms; zero orphan `echo_core` processes after quit or `kill -9` of `Echo.app`.
- **Completion Report:** IPC latency benchmark + process-cleanup verification.

### `F4` — Degraded Mode Fallback, Backoff Restart & Integration Tests
- **Status:** `PLANNED`
- **Objective:** Ensure `Echo.app` stays smooth and responsive if `echo_core` crashes, restarts, or is disabled by user preference.
- **Detailed Tasks:**
  1. Implement exponential backoff restart (capped retries) + circuit breaker in `SidecarSupervisor`.
  2. Expose `BackendConnectionState` (`offline`, `starting`, `healthy`, `degraded`) in menu bar / inspector.
  3. Verify `EchoBehaviour` continues local autonomous operation smoothly during simulated sidecar kills.
- **Files / Modules Affected:** `Sources/EchoBridge/`, `Sources/EchoBehaviour/`, `Sources/EchoApp/`, `Tests/EchoBridgeTests/`.
- **Dependencies:** `F3`.
- **Expected Result:** Killing `echo_core` mid-run never freezes `EchoPresence` and recovers automatically.
- **Testing Approach:** Automated crash-recovery integration test + manual `kill -9` of `echo_core` while `Echo.app` is active.
- **Acceptance Criteria:** Zero UI frame drops during backend failure; automatic recovery within backoff window.
- **Completion Report:** `PHASE-F` sign-off.

---

## PHASE-E — Custom Neural Behaviour Model *(Executes After `PHASE-F`)*

### `E1` — Versioned Feature Schema, Behaviour Labels & Bootstrap Dataset Generator
- **Status:** `PLANNED`
- **Objective:** Define the canonical Swift↔Python feature contract (`feature_schema.json` + SHA-256 hash) and create a validated bootstrap + golden-scenario dataset.
- **Detailed Tasks:**
  1. Freeze `v1` behaviour classes and ~28–36 continuous/categorical features in `feature_schema.json` with deterministic SHA-256 schema hash.
  2. Build synthetic scenario generator + curated golden edge-case suite (e.g., active typing, late-night idle, sudden click, low energy) in `backend/echo_core/behaviour_nn/dataset.py`.
  3. Build dataset validator checking class balance, missing/NaN values, feature ranges, and split integrity (no leakage of golden cases into train).
- **Files / Modules Affected:** `backend/echo_core/behaviour_nn/`, `Resources/Config/feature_schema.json`, `backend/tests/`.
- **Dependencies:** `PHASE-D`, `PHASE-F`.
- **Expected Result:** Reproducible, validated train/val/golden datasets with identical feature encoding specs in Swift and Python.
- **Testing Approach:** `pytest` validating schema bounds, deterministic seed generation, and zero train/eval leakage.
- **Acceptance Criteria:** Validator passes 100% on generated splits; schema hash matches between `EchoBehaviour` and `echo_core`.
- **Completion Report:** Feature list, class distribution, dataset stats.

### `E2` — PyTorch Tabular MLP, Training Pipeline, Validation & Calibration Evaluation
- **Status:** `PLANNED`
- **Objective:** Implement and train ECHO's custom PyTorch neural behaviour model and verify its accuracy, calibration, and safety profile.
- **Detailed Tasks:**
  1. Implement `BehaviourMLP` in PyTorch (`Linear -> LayerNorm -> SiLU -> Dropout -> ... -> logits`) + input standardization scaler.
  2. Implement reproducible offline trainer (`train.py`) with early stopping, temperature calibration, and seed determinism.
  3. Implement evaluator (`eval.py`) computing top-1/top-3 accuracy, confusion matrix, ECE calibration, and raw pre-mask safety violation rate on golden edge cases.
- **Files / Modules Affected:** `backend/echo_core/behaviour_nn/`, `backend/tests/`.
- **Dependencies:** `E1`.
- **Expected Result:** Trained baseline PyTorch checkpoint with documented quantitative evaluation metrics.
- **Testing Approach:** `pytest` for forward-pass shapes, overfitting sanity check on micro-batch, deterministic checkpoint reload, and eval threshold assertions.
- **Acceptance Criteria:** Beats uniform/random & naive constant baselines cleanly; golden edge-case accuracy and safety metrics meet target thresholds recorded in `TESTING.md`.
- **Completion Report:** Training curve summary, confusion matrix, golden test results.

### `E3` — Model Serialization, Versioning & UDS `/v1/behaviour/score` Endpoint
- **Status:** `PLANNED`
- **Objective:** Package versioned model artifacts (`model.pt`, `scaler.json`, `feature_schema.json`, `metrics.json`, `manifest.json`) and expose low-latency UDS inference.
- **Detailed Tasks:**
  1. Create model bundle exporter writing immutable `models/behaviour/v0.1.0/` artifacts with schema hash.
  2. Implement `BehaviourNNService` validating schema hash on startup and running `torch.inference_mode()` CPU inference.
  3. Expose `POST /v1/behaviour/score` returning ranked probabilities, confidence, and `model_version`.
- **Files / Modules Affected:** `backend/echo_core/behaviour_nn/`, `backend/echo_core/server/`, `backend/tests/`.
- **Dependencies:** `E2`.
- **Expected Result:** `POST /v1/behaviour/score` responds in <5 ms over UDS and rejects schema-mismatched payloads cleanly.
- **Testing Approach:** `pytest` endpoint tests (valid payload, NaN rejection, schema-hash mismatch 422, latency benchmark).
- **Acceptance Criteria:** Batch=1 inference + UDS round-trip <5 ms; mismatching schema fails loudly with clear error.
- **Completion Report:** Inference latency stats & manifest schema.

### `E4` — Swift `BehaviourEngine` Advisory Integration & Guardrail Verification
- **Status:** `PLANNED`
- **Objective:** Connect `EchoBehaviour` to `POST /v1/behaviour/score` as an advisory signal validated by Stage 1–4 guardrails.
- **Detailed Tasks:**
  1. Implement Swift `FeatureEncoder` matching `feature_schema.json` and asserting schema hash against `echo_core` handshake.
  2. Implement `RemoteNNScoreProvider` in `EchoBridge` with tight timeout (e.g., 25 ms) so slow inference never stalls ticks.
  3. Wire scores into `UtilityScorer`, surface NN recommendations + final chosen decision in `BehaviourInspectorView`, and verify Stage 1–2 masks block unsafe NN suggestions.
- **Files / Modules Affected:** `Sources/EchoBehaviour/`, `Sources/EchoBridge/`, `Sources/EchoApp/UI/`, `Tests/EchoBehaviourTests/`.
- **Dependencies:** `E3`.
- **Expected Result:** Trained PyTorch model actively informs ECHO's desktop behaviour while Swift guardrails enforce every boundary.
- **Testing Approach:** Adversarial Swift tests injecting `1.0` NN score for forbidden behaviours (e.g., `wander` while typing) and confirming Stage 1/2 blocks it + offline sidecar fallback check.
- **Acceptance Criteria:** Adversarial override tests pass 100%; inspector shows live NN vs final rule-blended scores; fallback works seamlessly.
- **Completion Report:** `PHASE-E` sign-off.

---

## PHASE-G — Cognitive Engine & LLM

### `G1` — Provider-Agnostic `LLMProvider` Interface, Keychain Secrets & Model Routing
- **Status:** `PLANNED`
- **Objective:** Build the swappable LLM abstraction, secure macOS Keychain API-key handling, and fast/reasoning model tier configuration.
- **Detailed Tasks:**
  1. Implement `KeychainStore` in `EchoPlatform/Security` (save/read/delete LLM API keys securely without touching disk/logs).
  2. Define `LLMProvider` protocol in `echo_core/cognitive/` (`stream_chat`, `generate_structured`, `health`) and implement the first cloud adapter.
  3. Add model tier config (`fast` vs `reasoning`) and explicit provider settings in Settings UI.
- **Files / Modules Affected:** `Sources/EchoPlatform/Security/`, `Sources/EchoApp/UI/`, `backend/echo_core/cognitive/`, `backend/tests/`.
- **Dependencies:** `PHASE-F`.
- **Expected Result:** Provider-independent LLM layer configured via Keychain with zero plaintext secrets on disk.
- **Testing Approach:** Mock HTTP provider tests + Keychain read/write/delete Swift tests + log-redaction assertions.
- **Acceptance Criteria:** Switching configured model/provider requires zero caller changes; grep over logs/Application Support finds zero API keys.
- **Completion Report:** Provider interface & Keychain verification.

### `G2` — Conversation Context, Prompt Assembly & SSE Token Streaming
- **Status:** `PLANNED`
- **Objective:** Implement structured conversation context assembly and real-time SSE streaming over UDS.
- **Detailed Tasks:**
  1. Build `PromptAssembler` combining system directives, bounded turn history, and token-budget trimming.
  2. Expose `POST /v1/cognitive/chat` returning Server-Sent Events (`token`, `metadata`, `done`, `error`).
  3. Ensure autonomous desktop behaviours never invoke `/v1/cognitive/*`.
- **Files / Modules Affected:** `backend/echo_core/cognitive/`, `backend/echo_core/server/`, `backend/tests/`.
- **Dependencies:** `G1`.
- **Expected Result:** Multi-turn conversation streams tokens cleanly across UDS.
- **Testing Approach:** `pytest` with mock streaming provider verifying chunk order, token-budget trimming, and SSE framing.
- **Acceptance Criteria:** Streamed chunks arrive incrementally without buffering entire replies; context stays within configured token cap.
- **Completion Report:** Streaming & budget test results.

### `G3` — Error Handling, Timeouts, Rate Limits & Cancellation
- **Status:** `PLANNED`
- **Objective:** Harden Cognitive calls against network drops, rate limits (`429`), malformed responses, and mid-stream user cancellation.
- **Detailed Tasks:**
  1. Implement bounded exponential backoff for transient `429`/`5xx` before first token, plus clean user-facing error states.
  2. Implement cooperative cancellation (`AbortController` / request ID cancel endpoint) when user closes chat or triggers barge-in.
  3. Add request timeout guards and structured telemetry (latency, tokens, error codes—no sensitive prompt dumps in standard logs).
- **Files / Modules Affected:** `backend/echo_core/cognitive/`, `Sources/EchoBridge/`, `backend/tests/`, `Tests/EchoBridgeTests/`.
- **Dependencies:** `G2`.
- **Expected Result:** Failed or cancelled LLM turns fail gracefully without hanging UI or leaking tasks.
- **Testing Approach:** Simulated `429`, `504`, dropped socket, and mid-stream cancel tests.
- **Acceptance Criteria:** Cancelled streams stop upstream consumption within <200 ms; UI recovers cleanly on all error paths.
- **Completion Report:** Fault-injection test results.

### `G4` — Native Chat/Command Popover UI & `listen`/`think`/`talk` Behaviour Hooks
- **Status:** `PLANNED`
- **Objective:** Connect a lightweight, non-intrusive SwiftUI conversation popover anchored near ECHO with live behaviour/animation transitions.
- **Detailed Tasks:**
  1. Build `ChatPopoverController` (click ECHO / global shortcut opens compact anchored popover that repositions cleanly near screen edges).
  2. Wire `EchoBehaviour` states: open/focus → `listen`; awaiting first token → `think`; streaming tokens → `talk`/attentive; close → smooth return to `idle`.
  3. Verify `Echo.app` feels like an entity you talk to—not a permanent docked chat window.
- **Files / Modules Affected:** `Sources/EchoApp/UI/`, `Sources/EchoBehaviour/`, `Sources/EchoPresence/`, `Tests/EchoBehaviourTests/`.
- **Dependencies:** `G3`, `PHASE-D`.
- **Expected Result:** End-to-end text conversation with ECHO anchored physically to the desktop character.
- **Testing Approach:** State synchronization tests + manual multi-display popover edge-anchoring & live conversation test.
- **Acceptance Criteria:** Popover never clips off-screen; `listen -> think -> talk -> idle` transitions match conversation lifecycle; idle cycles still make zero LLM calls.
- **Completion Report:** `PHASE-G` sign-off.

---

## PHASE-H — Memory Engine

### `H1` — SQLite Memory Schema (5 Types) & Lifecycle Repository
- **Status:** `PLANNED`
- **Objective:** Establish normalized SQLite schemas and repository primitives for Short-Term, Episodic, Semantic, Preference, and Procedural memory.
- **Detailed Tasks:**
  1. Design & migrate tables (`session_turns`, `episodic_memories`, `semantic_memories`, `preference_memories`, `procedural_memories`) with `source`, `confidence`, `importance`, `created_at`, `last_accessed_at`, `expires_at`, `superseded_by`, `user_pinned`.
  2. Add FTS5 virtual tables for lexical recall across episodic/semantic entries.
  3. Implement expiration sweep and repository CRUD unit tests.
- **Files / Modules Affected:** `backend/echo_core/storage/`, `backend/echo_core/memory/`, `backend/tests/`.
- **Dependencies:** `PHASE-F`.
- **Expected Result:** Versioned SQLite memory schema with ACID CRUD and lifecycle fields.
- **Testing Approach:** `pytest` testing migrations, constraints, expiration queries, and cascade/delete semantics.
- **Acceptance Criteria:** All 5 schemas migrated cleanly; expired records excluded from active retrieval.
- **Completion Report:** Schema summary & migration tests.

### `H2` — Short-Term & Preference Memory + Explicit CRUD APIs
- **Status:** `PLANNED`
- **Objective:** Implement Short-Term working memory, Preference memory, and UDS CRUD endpoints for explicit remember/forget control.
- **Detailed Tasks:**
  1. Implement `ShortTermMemory` (in-RAM sliding window + `session_turns` persistence + session-close compaction hook).
  2. Implement `PreferenceMemory` (scoped key-value rules with priority & user-pinned flags).
  3. Expose `/v1/memory/*` endpoints (`list`, `create`, `update`, `delete`, `clear_short_term`).
- **Files / Modules Affected:** `backend/echo_core/memory/`, `backend/echo_core/server/`, `backend/tests/`.
- **Dependencies:** `H1`, `PHASE-G`.
- **Expected Result:** Conversations persist across restarts and user preferences deterministically inject into `PromptAssembler`.
- **Testing Approach:** Restart persistence test, preference override test, explicit deletion verification.
- **Acceptance Criteria:** Deleted preferences immediately vanish from prompt assembly; session history survives restart.
- **Completion Report:** CRUD & prompt injection verification.

### `H3` — Episodic & Semantic Extraction, Deduplication & Conflict Resolution
- **Status:** `PLANNED`
- **Objective:** Extract meaningful episodic summaries and semantic facts selectively, deduplicating repeats and superseding contradicted facts.
- **Detailed Tasks:**
  1. Implement selective `MemoryExtractor` (using fast LLM tier + salience threshold so trivial greetings are **not** stored).
  2. Implement deduplication (lexical + similarity check updating `last_accessed_at`/`confidence` instead of inserting clones).
  3. Implement conflict resolution marking older contradicted facts `superseded_by = new_id` while preserving auditability.
- **Files / Modules Affected:** `backend/echo_core/memory/`, `backend/echo_core/cognitive/`, `backend/tests/`.
- **Dependencies:** `H2`.
- **Expected Result:** ECHO remembers meaningful facts/events across days without accumulating duplicate clutter or stale contradictions.
- **Testing Approach:** Curated multi-turn dialogue tests (duplicate fact, contradicted fact, trivial chatter ignored).
- **Acceptance Criteria:** Trivial chatter creates 0 semantic records; contradictions supersede old rows cleanly.
- **Completion Report:** Extraction & dedup/supersede test metrics.

### `H4` — Procedural Memory, Memory Inspector UI & Cognitive Recall Integration
- **Status:** `PLANNED`
- **Objective:** Complete the Memory Engine with Procedural schemas, cognitive recall ranking, and a user-facing Memory Inspector UI.
- **Detailed Tasks:**
  1. Implement `ProceduralMemory` CRUD (`trigger_pattern`, `steps_json`, `success_count`, `failure_count`, `last_verified_at`).
  2. Integrate unified memory retrieval (recency + importance + relevance) into `PromptAssembler`.
  3. Build SwiftUI `MemoryInspectorView` in `EchoApp` allowing the user to search, inspect provenance/confidence, edit, pin, or delete any memory.
- **Files / Modules Affected:** `backend/echo_core/memory/`, `backend/echo_core/cognitive/`, `Sources/EchoApp/UI/`, `Sources/EchoBridge/`.
- **Dependencies:** `H3`.
- **Expected Result:** Transparent, user-governed memory system visible and editable inside `Echo.app`.
- **Testing Approach:** Recall ranking unit tests + manual end-to-end *"remember X → restart → recall X → delete X in Inspector → verify forgotten"* test.
- **Acceptance Criteria:** User has full inspect/edit/delete control; recalled memories visibly ground replies.
- **Completion Report:** `PHASE-H` sign-off.

---

## PHASE-I — RAG Engine

### `I1` — Source Ingestion, Parsing, Normalization & Structure-Aware Chunking
- **Status:** `PLANNED`
- **Objective:** Build deterministic ingestion for user-selected notes/files/folders (Markdown, plain text, PDF) with change detection and metadata.
- **Detailed Tasks:**
  1. Implement `SourceRegistry` tracking path, `sha256`, `mtime`, and collection tags (incremental skip when unchanged).
  2. Implement parsers (UTF-8 Markdown/text, PDF text extraction) + text normalizer.
  3. Implement structure-aware chunker preserving headings/sections/page numbers and token bounds with overlap.
- **Files / Modules Affected:** `backend/echo_core/rag/`, `backend/tests/`.
- **Dependencies:** `PHASE-H` (SQLite patterns).
- **Expected Result:** Files parse cleanly into attributed chunks with stable IDs and zero duplicate re-ingestion on unchanged files.
- **Testing Approach:** `pytest` across `.md`, `.txt`, `.pdf` fixtures, unchanged-file skip, and modified-file re-chunk assertions.
- **Acceptance Criteria:** Section/page metadata preserved on every chunk; unchanged files take 0 parsing work on re-scan.
- **Completion Report:** Parser & chunker test results.

### `I2` — Local Apple Silicon Embeddings & Dual Indexing (`FTS5` + `VectorIndex` Benchmark)
- **Status:** `PLANNED`
- **Objective:** Benchmark `sqlite-vec` vs `LanceDB` + local M5 embedding model and implement dual keyword/vector indexing.
- **Detailed Tasks:**
  1. Benchmark `sqlite-vec` vs `LanceDB` and select compact local embedding model (recording decision in `TECH_STACK.md` / ADR).
  2. Implement `LocalEmbedder` (batched local Apple Silicon inference with model caching).
  3. Index chunks into both SQLite `FTS5` and `VectorIndex` with atomic deletion when source files are removed.
- **Files / Modules Affected:** `backend/echo_core/rag/`, `docs/ARCHITECTURAL_DECISIONS.md`, `backend/tests/`.
- **Dependencies:** `I1`.
- **Expected Result:** Fast local indexing and synchronized lexical + vector stores.
- **Testing Approach:** Indexing throughput benchmark on 1,000+ chunks + stale-chunk deletion integrity tests.
- **Acceptance Criteria:** Index/delete consistency 100%; embedding runs offline with zero external API calls.
- **Completion Report:** Vector index benchmark & throughput numbers.

### `I3` — Hybrid Search (BM25 + Vector RRF), Filtering, Context Assembly & Citations
- **Status:** `PLANNED`
- **Objective:** Implement hybrid retrieval, relevance gating, and grounded source-attributed prompt assembly.
- **Detailed Tasks:**
  1. Implement parallel FTS5 BM25 + Vector Cosine search merged via Reciprocal Rank Fusion (RRF).
  2. Add relevance threshold filtering, optional lightweight reranker/MMR deduplication, and token-budgeted `RAGContextPacker`.
  3. Attach explicit clickable source citations (`path`, `section`, `page`, `snippet`) to `CognitiveEngine` responses.
- **Files / Modules Affected:** `backend/echo_core/rag/`, `backend/echo_core/cognitive/`, `backend/tests/`.
- **Dependencies:** `I2`.
- **Expected Result:** Queries combine exact keyword hits and semantic matches while refusing irrelevant noise.
- **Testing Approach:** `pytest` verifying RRF fusion beats single-mode retrieval on mixed exact-identifier + conceptual queries, plus low-relevance rejection.
- **Acceptance Criteria:** Relevant chunks returned with accurate citations; unrelated queries return empty RAG context rather than polluting prompts.
- **Completion Report:** Hybrid vs single-mode comparison metrics.

### `I4` — RAG Collection UI, Cognitive Grounding & Retrieval Evaluation Suite
- **Status:** `PLANNED`
- **Objective:** Expose user-facing document collection management in `Echo.app` and verify retrieval quality via an offline evaluation suite.
- **Detailed Tasks:**
  1. Build SwiftUI `KnowledgeCollectionsView` (add/remove folders/files, view index status, trigger re-index) + clickable citation rendering in `ChatPopover`.
  2. Wire Cognitive query routing (decide when RAG is warranted vs conversational chat).
  3. Build offline RAG eval suite measuring `Recall@K`, `MRR`, and citation accuracy on curated test docs.
- **Files / Modules Affected:** `Sources/EchoApp/UI/`, `Sources/EchoBridge/`, `backend/echo_core/rag/`, `backend/tests/`.
- **Dependencies:** `I3`.
- **Expected Result:** Full local RAG workflow from adding a folder to receiving grounded, cited answers.
- **Testing Approach:** Offline `Recall@5` / `MRR` suite + live UI folder indexing & citation click-through check.
- **Acceptance Criteria:** `Recall@5` and `MRR` meet baseline targets in `TESTING.md`; Memory and RAG remain cleanly separated.
- **Completion Report:** `PHASE-I` sign-off & eval metrics.

---

## PHASE-J — Rapid Learning

### `J1` — Feedback Model, Classifier & `learning_events` Audit Store
- **Status:** `PLANNED`
- **Objective:** Capture and classify user feedback (explicit corrections, preference statements, implicit dismissals/interruptions) into an auditable store.
- **Detailed Tasks:**
  1. Define `FeedbackEvent` (`explicit_correction`, `explicit_preference`, `implicit_dismissal`, `task_outcome`) and SQLite `learning_events` table (`before_state`, `after_state`, `confidence`, `reverted_at`).
  2. Implement `FeedbackInterpreter` in `echo_core/learning/` (deterministic rules + fast LLM classification for nuanced natural-language corrections).
  3. Capture implicit desktop signals (e.g., user cancels proactive prompt or drags ECHO away immediately after an action) in `EchoBehaviour`.
- **Files / Modules Affected:** `backend/echo_core/learning/`, `backend/echo_core/storage/`, `Sources/EchoBehaviour/`, `backend/tests/`.
- **Dependencies:** `PHASE-D`, `PHASE-H`.
- **Expected Result:** Structured, confidence-scored feedback events logged cleanly without mutating NN weights.
- **Testing Approach:** `pytest` across curated correction phrasing + implicit interruption signal tests.
- **Acceptance Criteria:** Distinguishes factual corrections, style preferences, and behavioural feedback accurately.
- **Completion Report:** Classifier precision on test phrases.

### `J2` — Preference Updates, Bounded `BehaviourPolicyDelta` & Live `WS` Push
- **Status:** `PLANNED`
- **Objective:** Apply validated rapid-learning updates to `PreferenceMemory` and Swift `EchoBehaviour` policy deltas in real time.
- **Detailed Tasks:**
  1. Implement `PolicyDeltaEngine` translating behavioural feedback into bounded modifiers (`[-0.5, +0.5]`) scoped by context (e.g., `app_category` or global).
  2. Route factual corrections to `SemanticMemory` (`superseded_by`) and communication feedback to `PreferenceMemory`.
  3. Push active policy deltas immediately over `WS /v1/events` to `EchoBehaviour` Stage 3 scorer (and sync on startup).
- **Files / Modules Affected:** `backend/echo_core/learning/`, `Sources/EchoBehaviour/`, `Sources/EchoBridge/`, `backend/tests/`, `Tests/EchoBehaviourTests/`.
- **Dependencies:** `J1`.
- **Expected Result:** Saying *"Stop following my cursor while I code"* or *"Be more concise"* changes behaviour/replies immediately on the next tick/turn.
- **Testing Approach:** End-to-end integration tests verifying live `WS` delta delivery, clamp enforcement (`[-0.5, +0.5]`), and immediate utility shift.
- **Acceptance Criteria:** Deltas never bypass Stage 1 safety gates or exceed clamp bounds; effect is observable within 1 turn/tick.
- **Completion Report:** Live adaptation trace & clamp tests.

### `J3` — Confidence Gating, Rollback UI & Non-Destabilization Tests
- **Status:** `PLANNED`
- **Objective:** Make every rapid-learning adaptation inspectable, confidence-gated, and 100% reversible by the user.
- **Detailed Tasks:**
  1. Implement confidence/repetition gate (single ambiguous implicit signal decays rather than hard-locking a rule).
  2. Implement `rollback_learning_event(event_id)` restoring exact `before_state` in SQLite and pushing reversion over `WS`.
  3. Add SwiftUI `LearningHistoryView` with one-click **Undo**, plus regression tests confirming NN weights remain untouched.
- **Files / Modules Affected:** `backend/echo_core/learning/`, `Sources/EchoApp/UI/`, `backend/tests/`.
- **Dependencies:** `J2`.
- **Expected Result:** Users can inspect *what ECHO learned, why,* and revert any adaptation cleanly.
- **Testing Approach:** Rollback round-trip state equality tests + repeated-noise resilience tests.
- **Acceptance Criteria:** Rollback restores identical prior `PreferenceMemory` and `BehaviourPolicyDelta` state; NN artifact checksums unchanged.
- **Completion Report:** `PHASE-J` sign-off.

---

## PHASE-K — Personality & Internal State

### `K1` — `PersonalityEngine` Trait Model & Cognitive Style Integration
- **Status:** `PLANNED`
- **Objective:** Implement ECHO's 8-dimension personality profile and wire it into `CognitiveEngine` without overriding user preferences.
- **Detailed Tasks:**
  1. Implement `PersonalityProfile` (`curiosity`, `humor`, `playfulness`, `sociability`, `confidence`, `patience`, `calmness`, `initiative` in `[0,1]`) + curated starter presets.
  2. Implement `PersonalityPromptTranslator` injecting clear style guidance into `PromptAssembler` with lower precedence than explicit `PreferenceMemory` corrections.
  3. Sync `PersonalityBehaviourPriors` to Swift `EchoBehaviour` on startup/update.
- **Files / Modules Affected:** `backend/echo_core/personality/`, `backend/echo_core/cognitive/`, `Sources/EchoBehaviour/`, `backend/tests/`.
- **Dependencies:** `PHASE-G`, `PHASE-J`.
- **Expected Result:** ECHO maintains a consistent, configurable voice that yields gracefully to explicit user preferences.
- **Testing Approach:** Prompt precedence tests (explicit concise preference overrides playful verbosity) + trait bounds validation.
- **Acceptance Criteria:** Trait profiles validate cleanly; explicit preferences always take precedence over personality defaults.
- **Completion Report:** Precedence & prompt consistency report.

### `K2` — Full Homeostatic `InternalState` (6 Variables, Drift & Checkpoint Persistence)
- **Status:** `PLANNED`
- **Objective:** Expand `EchoBehaviour`'s minimal `InternalState` seed into the full 6-variable homeostatic system (`energy`, `engagement`, `curiosity`, `focus`, `playfulness`, `calmness`).
- **Detailed Tasks:**
  1. Implement homeostatic drift curves pulling each `[0.0, 1.0]` variable smoothly toward `PersonalityBehaviourPriors` baselines.
  2. Wire activity/rest dynamics (`sleep` restores `energy`; continuous interaction consumes `energy` and raises `engagement`; long idle raises `curiosity` up to cap).
  3. Persist state checkpoints across app restarts with elapsed-time catch-up decay on relaunch.
- **Files / Modules Affected:** `Sources/EchoBehaviour/InternalState/`, `Tests/EchoBehaviourTests/`.
- **Dependencies:** `K1`, `PHASE-D`.
- **Expected Result:** ECHO's simulated state evolves organically over the day and persists coherently across restarts.
- **Testing Approach:** Time-step simulation tests verifying `[0,1]` invariants, asymptotic drift, rest recovery, and checkpoint restore after simulated 8-hour gap.
- **Acceptance Criteria:** No variable ever leaves `[0.0, 1.0]`; zero non-sentience violations in any UI copy.
- **Completion Report:** Drift simulation plots/logs + checkpoint tests.

### `K3` — Personality & State User Controls & Cross-System Evaluation
- **Status:** `PLANNED`
- **Objective:** Provide intuitive user controls for personality traits and validate end-to-end behavioural/conversational coherence.
- **Detailed Tasks:**
  1. Build SwiftUI `PersonalitySettingsView` (trait sliders, presets, non-sentience info note, live `InternalState` monitor in debug inspector).
  2. Verify changing personality traits updates both `EchoBehaviour` tendencies and `CognitiveEngine` tone coherently.
- **Files / Modules Affected:** `Sources/EchoApp/UI/`, `Sources/EchoBridge/`, `Tests/EchoBehaviourTests/`.
- **Dependencies:** `K2`.
- **Expected Result:** User can tune ECHO's personality safely and observe coherent changes across motion and conversation.
- **Testing Approach:** End-to-end preset-switch verification across `EchoBehaviour` + `CognitiveEngine`.
- **Acceptance Criteria:** All `PHASE-K` tests pass; zero regressions in Rapid Learning overrides.
- **Completion Report:** `PHASE-K` sign-off.

---

## PHASE-L — Voice

### `L1` — `AVAudioEngine` Architecture, Mic Permissions, VAD & Activation
- **Status:** `PLANNED`
- **Objective:** Build the low-latency macOS audio pipeline (`AVAudioEngine`), Microphone TCC permission flow, VAD, and push-to-talk/hotkey activation.
- **Detailed Tasks:**
  1. Add `NSMicrophoneUsageDescription` to `Info.plist.template` and `AudioPermissionManager` in `EchoPlatform`.
  2. Implement `AudioSessionEngine` (`AVAudioEngine` input tap, RMS/VAD energy detector, silence timeout, ephemeral ring buffer).
  3. Add global push-to-talk hotkey & UI mic button triggering `EchoBehaviour` `listen` priority state.
- **Files / Modules Affected:** `Resources/Info.plist.template`, `Sources/EchoPlatform/Voice/`, `Sources/EchoBehaviour/`, `Tests/EchoPlatformTests/`.
- **Dependencies:** `PHASE-B`, `PHASE-D`.
- **Expected Result:** Reliable mic capture with permission handling, VAD end-of-speech detection, and zero audio saved to disk.
- **Testing Approach:** Audio state-machine unit tests (permission denied, silence timeout, cancel) + live macOS mic input test.
- **Acceptance Criteria:** Denied mic permission surfaces clear recovery link to System Settings without crashing; audio buffers stay in RAM only.
- **Completion Report:** Mic latency & permission test results.

### `L2` — `STTProvider` Abstraction, Streaming Transcription & Cognitive Wiring
- **Status:** `PLANNED`
- **Objective:** Transcribe captured speech via a swappable `STTProvider` (starting with Apple on-device `Speech` or local Whisper) and feed `CognitiveEngine`.
- **Detailed Tasks:**
  1. Define `STTProvider` protocol and implement primary adapter (e.g., Apple `SFSpeechRecognizer` on-device or local Whisper).
  2. Stream partial/final transcript to `ChatPopover` and submit final utterance to `CognitiveEngine` (`think` state).
  3. Handle empty/noise-only transcripts gracefully (return to `idle` without spurious LLM calls).
- **Files / Modules Affected:** `Sources/EchoPlatform/Voice/`, `backend/echo_core/voice/`, `Sources/EchoApp/`, `Tests/EchoPlatformTests/`.
- **Dependencies:** `L1`, `PHASE-G`.
- **Expected Result:** Spoken phrases transcribe accurately and initiate a grounded cognitive response.
- **Testing Approach:** Pre-recorded WAV fixture tests through `STTProvider` + empty-transcript guard tests.
- **Acceptance Criteria:** Partial transcripts appear live; empty/noise audio triggers 0 LLM calls.
- **Completion Report:** Transcription accuracy & latency notes.

### `L3` — `TTSProvider` Abstraction, Audio Playback & Barge-In Interruption
- **Status:** `PLANNED`
- **Objective:** Synthesize ECHO's spoken replies via `TTSProvider` with sentence-level streaming and instant barge-in interruption.
- **Detailed Tasks:**
  1. Define `TTSProvider` protocol and implement initial adapter (`AVSpeechSynthesizer` / local neural TTS or cloud TTS).
  2. Sentence-chunk streamed LLM tokens into queued audio playback.
  3. Implement barge-in: user speech VAD or hotkey during playback immediately halts `AVAudioEngine` output, cancels active SSE stream, and switches to `listen`.
- **Files / Modules Affected:** `Sources/EchoPlatform/Voice/`, `backend/echo_core/voice/`, `Sources/EchoBridge/`.
- **Dependencies:** `L2`.
- **Expected Result:** Natural spoken dialogue with snappy interruption when the user speaks over ECHO.
- **Testing Approach:** Barge-in state-machine tests + speaker/mic echo-threshold test on MacBook Air hardware.
- **Acceptance Criteria:** Barge-in stops audio and cancels LLM stream cleanly within ~150 ms; zero lingering audio buffers.
- **Completion Report:** Barge-in latency & echo-handling notes.

### `L4` — Audio-Driven `listen`/`talk` Animations & Voice Error Recovery
- **Status:** `PLANNED`
- **Objective:** Synchronize real-time mic/playback amplitude envelopes with `AnimationController` and harden voice recovery paths.
- **Detailed Tasks:**
  1. Compute smoothed audio RMS envelopes on the audio thread and dispatch lock-free updates to `AnimationController` (`listen` pulse, `talk` articulation).
  2. Add voice settings (enable/disable, voice selection, push-to-talk shortcut, mute toggle in menu bar).
  3. Test audio device hot-swap (AirPods connect/disconnect mid-session).
- **Files / Modules Affected:** `Sources/EchoPlatform/Voice/`, `Sources/EchoPresence/Animation/`, `Sources/EchoApp/UI/`.
- **Dependencies:** `L3`.
- **Expected Result:** ECHO visibly listens and speaks in sync with real audio while surviving audio route changes.
- **Testing Approach:** Envelope smoothing tests + live AirPods/built-in mic switch test.
- **Acceptance Criteria:** Smooth animation modulation without main-thread audio stalls; route changes recover cleanly.
- **Completion Report:** `PHASE-L` sign-off.

---

## PHASE-M — Perception

### `M1` — Perception Security Gate, TCC Onboarding & Sensitive-App Denylist
- **Status:** `PLANNED`
- **Objective:** Build the privacy-first permission gate, TCC status inspector, and sensitive-application denylist *before* reading any desktop content.
- **Detailed Tasks:**
  1. Add `NSScreenCaptureUsageDescription` / Accessibility guidance to `Info.plist.template` and build `PerceptionGate` in `EchoPlatform/Security`.
  2. Implement per-tier opt-in toggles (all **off** by default) and bundle-ID denylist (Keychain Access, password managers, banking/private browsing).
  3. Build clear TCC onboarding UI explaining exactly what each tier can and cannot access.
- **Files / Modules Affected:** `Resources/Info.plist.template`, `Sources/EchoPlatform/Security/`, `Sources/EchoApp/UI/`, `Tests/EchoPlatformTests/`.
- **Dependencies:** `PHASE-A`, `PHASE-D`.
- **Expected Result:** Perception is impossible to invoke when disabled, unauthorized, or over a denylisted app.
- **Testing Approach:** Unit tests verifying default-off state, denylist matching, and denied-TCC fallback.
- **Acceptance Criteria:** 0% leakage for denylisted bundle IDs; no silent TCC prompt loops.
- **Completion Report:** Denylist & TCC gate test summary.

### `M2` — Tier 0/1 Context (`NSWorkspace` + `AXUIElement` + Secret Redaction)
- **Status:** `PLANNED`
- **Objective:** Implement safe active-app classification (Tier 0) and on-trigger Accessibility window/selection reading (Tier 1) with secret redaction.
- **Detailed Tasks:**
  1. Implement `AppContextProvider` (`NSWorkspace.frontmostApplication` mapped to coarse categories for `EchoBehaviour` / `NN`).
  2. Implement `AXContextReader` (`AXUIElement` reading window title & selected text only on explicit user/agent request, with strict character caps).
  3. Implement `SecretRedactor` stripping API keys, bearer tokens, and password-like patterns before crossing `EchoBridge`.
- **Files / Modules Affected:** `Sources/EchoPlatform/Perception/`, `Sources/EchoPlatform/Security/`, `Tests/EchoPlatformTests/`.
- **Dependencies:** `M1`.
- **Expected Result:** ECHO understands active app category and selected text safely when invited.
- **Testing Approach:** `SecretRedactor` regex/entropy tests + `AXUIElement` permission-denied & timeout tests.
- **Acceptance Criteria:** Secret tokens redacted before leaving `EchoPlatform`; AX hangs guarded by timeout.
- **Completion Report:** Redaction test corpus results.

### `M3` — Tier 2 On-Demand `ScreenCaptureKit` Capture & Local `Vision` OCR
- **Status:** `PLANNED`
- **Objective:** Implement single-shot on-demand screen capture via `ScreenCaptureKit` processed locally with Apple `Vision` OCR first.
- **Detailed Tasks:**
  1. Implement `SingleShotCapturer` using `SCShareableContent` / `SCScreenshotManager` (explicitly single-frame, zero continuous stream).
  2. Run `VNRecognizeTextRequest` (`Vision`) locally in Swift on the in-memory `CGImage`, passing sanitized text over `EchoBridge`.
  3. Enforce immediate RAM buffer release (`nil`/scope exit) with zero unrequested disk writes.
- **Files / Modules Affected:** `Sources/EchoPlatform/Perception/`, `Tests/EchoPlatformTests/`.
- **Dependencies:** `M2`.
- **Expected Result:** Visual text understanding works locally on M5 without streaming screenshots to external servers.
- **Testing Approach:** OCR accuracy check on fixture UI images + file-system check verifying zero temp screenshots left on disk.
- **Acceptance Criteria:** Local OCR completes swiftly on M5; zero continuous capture loops; zero temp image files written.
- **Completion Report:** OCR latency & ephemeral-buffer verification.

### `M4` — Visual "Perceiving" Indicator, Multimodal Opt-In & Privacy Audit
- **Status:** `PLANNED`
- **Objective:** Ensure complete user transparency whenever Perception is active and wire explicit multimodal visual queries into `CognitiveEngine`.
- **Detailed Tasks:**
  1. Add an unmistakable visual indicator on ECHO (e.g., perception lens/glow badge + menu bar state) active during any Tier 1/2 read.
  2. Gate multimodal image sending behind explicit per-request/toggle consent (downscaled/cropped + denylist re-checked).
  3. Log perception access events (timestamp, tier, app name—never raw text/pixels) to local privacy audit log.
- **Files / Modules Affected:** `Sources/EchoPresence/`, `Sources/EchoPlatform/Perception/`, `backend/echo_core/perception/`, `backend/echo_core/cognitive/`.
- **Dependencies:** `M3`, `PHASE-G`.
- **Expected Result:** User always knows when ECHO looked at context and controls whether images ever leave local OCR.
- **Testing Approach:** End-to-end Scenario H verification + privacy audit log inspection.
- **Acceptance Criteria:** Visual indicator reliably lights up on every Tier 1/2 read; audit log contains zero raw screen contents.
- **Completion Report:** `PHASE-M` sign-off.

---

## PHASE-N — Agent & Tool System

### `N1` — Task Data Model, `TaskStateMachine` & Risk-Tiered `ToolRegistry`
- **Status:** `PLANNED`
- **Objective:** Establish persistent task tracking and a typed, risk-tiered tool registry before exposing any runnable tools.
- **Detailed Tasks:**
  1. Define `Task`, `TaskStep`, and `TaskStateMachine` (`planning`, `awaiting_approval`, `running`, `verifying`, `completed`, `failed`, `cancelled`) persisted in SQLite.
  2. Implement `ToolRegistry` with Pydantic input/output schemas and mandatory `RiskTier` (`0: ReadOnly`, `1: ReversibleLocal`, `2: Destructive/External`, `3: GUIAutomation`).
  3. Implement `tool_audit_log` SQLite table.
- **Files / Modules Affected:** `backend/echo_core/agents/`, `backend/echo_core/tools/`, `backend/echo_core/storage/`, `backend/tests/`.
- **Dependencies:** `PHASE-G`, `PHASE-H`.
- **Expected Result:** Typed task & tool backbone with strict schema validation and state invariants.
- **Testing Approach:** `pytest` for invalid state transitions, malformed tool args rejection, and schema validation.
- **Acceptance Criteria:** Unregistered or malformed tool calls fail validation before reaching execution.
- **Completion Report:** State machine & registry test summary.

### `N2` — Security Policy Gate, Allowlists & Native Swift Approval Sheet
- **Status:** `PLANNED`
- **Objective:** Enforce path/domain allowlists and require cryptographic/session-scoped `ApprovalToken`s from native Swift UI for Tier 2/3 actions.
- **Detailed Tasks:**
  1. Implement `SecurityGate` in `echo_core/security/` validating workspace/folder allowlists, path traversal protection (`realpath` containment), and risk-tier rules.
  2. Implement `WS /v1/events` approval request → native Swift `ApprovalSheetView` showing exact action parameters, target paths, and risk level → `POST /v1/agent/approve`.
  3. Enforce `ApprovalToken` verification inside `ExecutionEngine` so no bypass is possible.
- **Files / Modules Affected:** `backend/echo_core/security/`, `Sources/EchoApp/UI/`, `Sources/EchoBridge/`, `backend/tests/`.
- **Dependencies:** `N1`.
- **Expected Result:** Path traversal and unapproved side-effecting tool calls are strictly blocked.
- **Testing Approach:** Security unit tests (`../` traversal, unapproved Tier 2 execution, expired/reused approval token rejection).
- **Acceptance Criteria:** 100% rejection of unapproved Tier 2/3 calls and out-of-scope paths.
- **Completion Report:** Security gate adversarial test report.

### `N3` — `Planner`, `ToolSelector`, `ExecutionEngine`, `Verifier` & `Reporter`
- **Status:** `PLANNED`
- **Objective:** Implement the full multi-step task execution loop with post-condition verification, error recovery, and live character status updates.
- **Detailed Tasks:**
  1. Implement `Planner` (using `CognitiveEngine` structured output) and `TaskManager` orchestrating step execution.
  2. Implement `ExecutionEngine` + `Verifier` checking post-conditions after each tool call + `Reporter` summarizing outcomes.
  3. Stream task state (`running` → `work_focus` animation; `awaiting_approval` → attentive prompt; `completed`/`failed` → reaction) to `EchoBehaviour`.
- **Files / Modules Affected:** `backend/echo_core/agents/`, `Sources/EchoBehaviour/`, `Sources/EchoApp/UI/`, `backend/tests/`.
- **Dependencies:** `N2`, `PHASE-I`, `PHASE-M`.
- **Expected Result:** Cohesive plan → approve → execute → verify → report pipeline reflected physically by ECHO.
- **Testing Approach:** Mock-tool multi-step tests (success, step-2 failure recovery, user denial at approval gate, mid-task cancel).
- **Acceptance Criteria:** Failed steps abort/report cleanly without silent partial corruption; user cancellation stops remaining steps immediately.
- **Completion Report:** Lifecycle & failure-recovery test results.

### `N4` — Initial Safe Tools & End-to-End Task Execution
- **Status:** `PLANNED`
- **Objective:** Deliver a practical initial toolset (file search, file read, approved file organization, controlled app/browser actions) verified end-to-end.
- **Detailed Tasks:**
  1. Implement Tier 0 tools: `fs.search`, `fs.read_excerpt`, `rag.query` (reusing `PHASE-I`).
  2. Implement Tier 1/2 tools: `fs.move_to_folder` / `fs.organize` (staging + approval preview), `app.open` (allowlisted apps), `browser.open_url` (scheme-validated `https://` only).
  3. Record successful multi-step workflows into `ProceduralMemory` (with user confirmation).
- **Files / Modules Affected:** `backend/echo_core/tools/`, `Sources/EchoPlatform/`, `backend/tests/`.
- **Dependencies:** `N3`.
- **Expected Result:** ECHO safely assists with real desktop file/app tasks under explicit user supervision.
- **Testing Approach:** Sandboxed temp-directory tool tests + live Scenario F E2E walkthrough.
- **Acceptance Criteria:** Every initial tool respects allowlists, passes `Verifier`, and writes complete `tool_audit_log` records.
- **Completion Report:** `PHASE-N` sign-off.

---

## PHASE-O — Advanced Learning *(Post-Core Enhancement)*

### `O1` — Desktop-Behaviour Simulator, Reward Spec & Replay Dataset Builder
- **Status:** `PLANNED`
- **Objective:** Build an offline simulation & replay benchmark from accumulated telemetry (`PHASE-D`/`E`/`J`) before testing adaptive RL/bandit policies.
- **Detailed Tasks:**
  1. Define explicit multi-objective reward specification (penalizing user dismissals/interruptions during focus; rewarding timely non-intrusive engagement).
  2. Build replay dataset builder from local anonymized telemetry logs + simulator scenarios.
- **Files / Modules Affected:** `backend/echo_core/behaviour_nn/sim/`, `backend/tests/`.
- **Dependencies:** `PHASE-E`, `PHASE-J`.
- **Expected Result:** Safe offline sandbox for testing behaviour policies without annoying the user.
- **Testing Approach:** Simulator determinism & reward-sanity unit tests.
- **Acceptance Criteria:** Simulator reproduces baseline policy metrics cleanly.
- **Completion Report:** Reward spec & simulator validation.

### `O2` — Contextual Bandit / Offline RL Experiments & Safety Evaluation
- **Status:** `PLANNED`
- **Objective:** Train and evaluate candidate contextual bandit / offline RL policies against the supervised MLP baseline.
- **Detailed Tasks:**
  1. Implement contextual bandit (e.g., LinUCB / neural contextual bandit) or conservative offline RL experiment pipeline.
  2. Evaluate counterfactual reward, entropy (preventing collapse to one action), and pre-mask safety violation rate.
- **Files / Modules Affected:** `backend/echo_core/behaviour_nn/bandits/`, `backend/tests/`.
- **Dependencies:** `O1`.
- **Expected Result:** Quantified comparison showing whether bandit/RL improves over supervised MLP without destabilization.
- **Testing Approach:** Offline policy evaluation & reward-hacking stress tests.
- **Acceptance Criteria:** Candidate beats baseline on replay metrics with zero safety regressions.
- **Completion Report:** Comparative eval report.

### `O3` — Controlled Shadow-Mode & Opt-In Policy Integration
- **Status:** `PLANNED`
- **Objective:** Run the evaluated policy in shadow-mode logging first, then offer opt-in activation behind `EchoBehaviour` Stage 1–4 guardrails.
- **Detailed Tasks:**
  1. Add shadow-mode scoring hook comparing live MLP vs bandit suggestions in logs without altering user-visible behaviour.
  2. Add opt-in setting to enable bandit scoring behind identical Swift guardrails and instant revert to supervised MLP.
- **Files / Modules Affected:** `backend/echo_core/behaviour_nn/`, `Sources/EchoBehaviour/`, `Sources/EchoApp/UI/`.
- **Dependencies:** `O2`.
- **Expected Result:** Zero-risk promotion path for advanced learning models.
- **Testing Approach:** Shadow-mode parity & toggle-rollback tests.
- **Acceptance Criteria:** Instant toggle revert verified; `EchoBehaviour` invariants intact.
- **Completion Report:** `PHASE-O` sign-off.

---

## PHASE-P — Integration & Optimization

### `P1` — End-to-End Scenario Integration Suite (Scenarios A–H) & Regression
- **Status:** `PLANNED`
- **Objective:** Verify all 8 scenarios from [DATA_FLOW.md](DATA_FLOW.md) work cohesively across `Echo.app` and `echo_core`.
- **Detailed Tasks:**
  1. Build automated E2E integration tests covering Scenarios A–H (using deterministic mock LLM/audio fixtures where cloud/hardware would flake).
  2. Execute full regression across `Swift Testing` and `pytest`.
- **Files / Modules Affected:** `Tests/`, `backend/tests/`, `scripts/verify.sh`.
- **Dependencies:** `PHASE-K`–`PHASE-O`.
- **Expected Result:** Single verification command exercises every subsystem boundary cleanly.
- **Testing Approach:** Automated E2E + manual desktop walkthrough of Scenarios A–H.
- **Acceptance Criteria:** 100% pass across automated and manual scenario checks.
- **Completion Report:** E2E matrix results.

### `P2` — Apple Silicon M5 Profiling (CPU, Energy, RAM, GPU, Sidecar Latency)
- **Status:** `PLANNED`
- **Objective:** Profile and optimize ECHO for unobtrusive all-day operation on the M5 MacBook Air (24 GiB RAM).
- **Detailed Tasks:**
  1. Measure idle/active CPU%, Energy Impact, RAM footprint (`Echo.app` + `echo_core`), and UDS/NN latency over a 4-hour soak test.
  2. Eliminate unnecessary allocations, idle timers, or redundant embeddings/queries discovered during profiling.
- **Files / Modules Affected:** Targeted hotspots in `Sources/` and `backend/echo_core/`.
- **Dependencies:** `P1`.
- **Expected Result:** Verified low idle power draw and responsive interaction latency.
- **Testing Approach:** Before/after profiling metrics recorded in `TESTING.md`.
- **Acceptance Criteria:** Idle CPU minimal, zero unbounded memory growth over 4-hour soak test.
- **Completion Report:** Profiling report.

### `P3` — Privacy, Security & TCC Boundary Audit
- **Status:** `PLANNED`
- **Objective:** Audit every privacy and security guarantee across storage, IPC, perception, Keychain, and agent tools.
- **Detailed Tasks:**
  1. Verify Keychain-only secret storage, UDS `0600` socket permissions, Perception denylist & zero-disk-buffer behavior, and Tier 2/3 tool approval enforcement.
  2. Test adversarial prompt-injection cases via RAG docs and perceived window text attempting to invoke tools.
- **Files / Modules Affected:** Security tests in `Tests/` and `backend/tests/`.
- **Dependencies:** `P1`.
- **Expected Result:** Verified defense-in-depth across all trust boundaries.
- **Testing Approach:** Automated security regression suite + manual filesystem/log/socket audit.
- **Acceptance Criteria:** Zero unapproved tool calls, zero leaked secrets, zero denylist bypasses.
- **Completion Report:** Security & privacy audit checklist.

### `P4` — UI/Behaviour Polish, Documentation Sync & Final System Review
- **Status:** `PLANNED`
- **Objective:** Finalize visual/interaction polish, ensure all `docs/` match the actual implementation, and run final release-readiness verification.
- **Detailed Tasks:**
  1. Polish popover transitions, menu bar clarity, settings ergonomics, and animation edge cases.
  2. Reconcile `ARCHITECTURE.md`, `SYSTEM_BOUNDARIES.md`, `DATA_FLOW.md`, `TECH_STACK.md`, `PROJECT_STRUCTURE.md`, `ARCHITECTURAL_DECISIONS.md`, `README.md`, and `CHANGELOG.md` against the actual codebase.
  3. Run final `./scripts/verify.sh` and record final `TESTING.md` sign-off.
- **Files / Modules Affected:** `docs/`, `README.md`, minor UI/behaviour polish.
- **Dependencies:** `P2`, `P3`.
- **Expected Result:** Cohesive, thoroughly documented, verified ECHO v1.0 baseline.
- **Testing Approach:** Full clean build + full test suite from scratch.
- **Acceptance Criteria:** Clean build, 100% green tests, zero doc/code drift.
- **Completion Report:** Final project review & release summary.
