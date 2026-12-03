# ECHO — Current Phase & Active Milestone

> **Updated:** Milestone `B5` (`B5.1`–`B5.4`) Completed (2026-12-03)  
> **Rule:** Only one milestone is active at a time. Do not begin implementation until explicitly approved.

---

## Current Status Summary

| Field | Value |
| :--- | :--- |
| **Macro Phase** | **Phase 1** — Desktop Body, Product Controls, Memory Governance & Expressive Visuals |
| **Last Completed Milestone** | `B5` (`B5.1`–`B5.4`) — Expressive Character States, Behavior Integration & Preview Controls (`COMPLETED`) |
| **Next Milestone** | `PHASE-F` (`echo_core` AI Backend Foundation, executes before `PHASE-E`) / `PHASE-D` Target Separation — Awaiting User Approval (`READY`) |

---

## Completed Foundation (`A1`–`A13`)

- `A1`: Native macOS AppKit bootstrap, `Package.swift`, `bundle-app.sh`, `verify.sh`, Swift Testing baseline.
- `A2`: Borderless transparent `DesktopPanel` (`NSPanel`), `DesktopContentView`, `ScreenGeometry`, `DesktopWindowController`.
- `A3`: SpriteKit transparent rendering pipeline (`DesktopRenderer`, `SpriteKitRenderView`, `EchoRenderScene`).
- `A4`: Modular `EchoCharacterNode` rig (`head`, `face`, `torso`, `arms`, `legs`, `shadow`, articulated pivots).
- `A5`: `CharacterAnimationCoordinator`, channel/priority arbitration, breathing, natural blinking, head/body micro-movements, and visibility pause/resume.
- `A6`: `EchoMovementController`, `MovementKinematics`, `MovementRequest`, multi-monitor/negative-coord boundary clamping, `CADisplayLink` pacing, and decoupled locomotion/orientation hooks.
- `A7`: `EchoInteractionController`, silhouette `hitTest` + transparent corner pass-through, `NSTrackingArea` hover gaze, screen-clamped manual dragging, movement preemption, and picked-up/tap animations.
- `A8`: `EchoBehaviorController`, `WanderTargetPlanner`, `BehaviorTypes` (`.resting`, `.observing`, `.wandering`, `.settling`, `.paused`), single coalesced timer scheduling, interaction preemption + `postInteractionCooldown`, `.microBehaviour` ambient cues, and full `AppDelegate` lifecycle wiring.
- `A9`: `Sources/EchoPresence/Context/` (`ContextTypes`, `DesktopContextClassifier`, `EchoContextMonitor`) + `ContextBehaviorPolicy` — privacy-first passive foreground app & category observation via `NSWorkspace` notifications (no `AXUIElement`, URLs, window contents, or network calls), seamlessly adapting `EchoBehaviorController` resting/wandering constraints without overriding user interaction.
- `A10`: `Sources/EchoPresence/Activity/` (`ActivityTypes`, `ActivityClassifier`, `EchoActivityMonitor`), `ActivityBehaviorPolicy`, and `PresencePolicyResolver` — privacy-first coarse activity state (`.active`, `.idle`, `.away`, `.locked`, `.sleeping`, `.unknown`) via `CGEventSource` scalar inactivity + `NSWorkspace` sleep/wake/session notifications, unified conservative context+activity resolution, animation sleep suspension, and programmatic configuration controls without overriding user interactions or hidden-window state.
- `A11`: `Sources/EchoPresence/Personality/` (`PersonalityTypes`, `PersonalityCoordinator`, `EmotionalState/{EmotionalTypes,EmotionalStateEngine}`) + `PersonalityBehaviorPolicy` — normalized trait model, presets (`.balanced`, `.calm`, `.playful`, `.curious`), gradual homeostatic emotional simulation with half-life decay and spam damping, bounded variation (`settling`, `idle`, `reactionIntensity`, pre-wander observation), and full `PresencePolicyResolver` authority preservation.
- `A12`: `Sources/EchoPresence/Memory/` (`MemoryTypes`, `MemoryRepository`, `SQLiteMemoryStore`, `MemoryRetrievalService`, `MemoryLifecyclePolicy`, `MemoryCoordinator`) — local ACID SQLite (`3.51.0`) storage under Application Support (`0700`/`0600`), schema `v1 -> v2` migration & corruption recovery, controlled candidate provenance/dedup/conflict preservation, deterministic local retrieval, 1-hop validated relationships, bounded lifecycle pruning, validated JSON export/import, and future AI compatibility interfaces.
- `A13`: `Sources/EchoPresence/Memory/Intelligence/` (9 modular files) — deterministic candidate intelligence pipeline (`MemoryCandidateEngine`) with input/control-char validation, NFC/contraction normalization, quote/abbreviation-safe segmentation, rule-based signal extraction, conservative category classification, explainable bounded quality scoring, independent privacy/sensitivity eligibility rejection, lexical duplicate/contradiction/supersession analysis, non-mutating `dryRun`, `.derivedSummary` submission exclusively through A12 `MemoryCoordinator`, and `ADR-021`.
- `A14`: Option A closure (`ADR-022`, Stages 2A–2D): `Sources/EchoPresence/Settings/` (`EchoSettings`, `SettingsStore`), `DesktopWindowController` opacity/scale/disconnect-safe origin restoration, `RenderPacingPolicy` (`15 FPS` idle / `60 FPS` responsive with `0.35s` settling guard & tap-completion pacing fix), Schema `v3` `memory_review_queue` with re-entrant transactions & capacity-safe review resolution, `StatusBarController`, lazy 3-tab SwiftUI `SettingsView`, periodic 6h maintenance, degraded SQLite reporting, `90/90` passing tests, and `~53%` measured sustained idle CPU reduction (`8.00% -> 3.74%`).
- `B5` (`B5.1`–`B5.4`, `ADR-023`):
  - `B5.1`: Animation cleanup hardening (`ActionKey.allKeys`) + sustained `.postureSit` (`15 FPS` settled, `.head`/`.face` free) & `.postureSleep` (`.postureSustained = 25`, all 6 channels) (`95/95` tests).
  - `B5.2A`: Reactive `.expressiveGreet` (`onGreetCompleted`), `.expressiveListen` (`.face` free for natural blinking), `.expressiveThink`, and `suspendedPosture` restoration (`100/100` tests).
  - `B5.2B`: Parameterized non-interruptible `.expressiveTalk` (`startTalking`, `updateTalkingIntensity`, `stopTalking`), `NaN`/range clamping, `0.04` deadband + `0.055s` clock coalescing, and seated compatibility (`105/105` tests).
  - `B5.3A`–`B5.3B`: Unidirectional behavior posture/greet & policy-gated `listen`/`think`/`talk` sessions (`BehaviorTypes`, `EchoBehaviorController`, `AppDelegate`, `CharacterAnimationCoordinator`) with timeout bounds, cooldown deduplication, and atomic rollback (`112/112` tests).
  - `B5.4`: Tray `Preview Animation` submenu (`StatusBarController`), Settings `Behavior` tab preview controls & live `Talk Intensity` slider (`SettingsViewModel`/`SettingsView`), policy-gated `EchoBehaviorController.triggerAnimationPreview`, `114/114` passing tests across `16` suites, `CODESIGN_OK`, and `docs/` closure.

---

## Blockers

- None technical. Manual visual eyeball review of every expressive animation on live desktop wallpaper remains recommended whenever launching `dist/Echo.app` interactively (`StatusBarController -> Preview Animation` or `Settings -> Behavior`). Waiting for **User Approval Gate** before starting `PHASE-F` (`echo_core`).

---

## Next Step

Await user approval before starting **`PHASE-F` (`F1`–`F4`: AI Backend Foundation)** or separating `EchoBehaviour`/`EchoPlatform` SwiftPM targets.
