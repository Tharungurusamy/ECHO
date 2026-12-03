# ECHO — Current Phase & Active Milestone

> **Updated:** Milestone `A13` Completed (2026-11-26)  
> **Rule:** Only one milestone is active at a time. Do not begin implementation until explicitly approved.

---

## Current Status Summary

| Field | Value |
| :--- | :--- |
| **Macro Phase** | **Phase 1** — Desktop Body & Visual Foundation |
| **Last Completed Milestone** | `A13` — Intelligent Memory Candidate Engine (`COMPLETED`) |
| **Next Milestone** | `A14` / Phase B — Awaiting User Specification & Approval (`READY`) |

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

---

## Blockers

- None technical. Waiting for **User Approval Gate** before starting next milestone.

---

## Next Step

Await user review of Milestone `A8` and approval/scope for the next stage.
