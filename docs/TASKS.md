# ECHO — Active Tasks

> **Active Macro Phase:** **Phase 1** — Desktop Body, Product Controls, Memory Governance & Expressive Visuals  
> **Last Completed Milestone:** `B5` (`B5.1`–`B5.4`, `COMPLETED` — 2026-12-03)  
> **Next Milestone:** `PHASE-F` (`echo_core`) / `PHASE-D` Target Separation (`READY` — Awaiting User Approval)  
> **Status Legend:** `[ ]` Pending | `[/]` In Progress | `[x]` Verified Complete | `[!]` Blocked

---

## Milestone `B5` (`B5.1`–`B5.4`) Task Checklist (`COMPLETED`)

- [x] **`B5.1` — Sustained Postures & Cleanup Hardening:** Added `ActionKey.allKeys` full rig teardown, `.postureSit` (`-19.0`, `15 FPS` settled), `.postureSleep` (`.postureSustained = 25`), `exitPostureToIdle`, and preemption/stress tests (`95/95` tests).
- [x] **`B5.2A` — Reactive Vocabulary & Posture Restoration:** Added `.expressiveGreet` (`onGreetCompleted`), `.expressiveListen` (face free for natural blinking), `.expressiveThink`, and `suspendedPosture` restoration (`100/100` tests).
- [x] **`B5.2B` — Parameterized Talking (`talk(intensity:)`):** Added `.expressiveTalk` (non-interruptible `[.face, .head, .arms]`), `clampTalkIntensity` (`NaN`/bounds), `0.04` deadband + `0.055s` clock coalescing, persistent gesture bands, seated compatibility, and 500-update stress coverage (`105/105` tests).
- [x] **`B5.3A` — Behavior Posture Lifecycle & Greeting Integration:** Integrated conservative sit / `.away`-sleep scheduling, cooldown-gated wake/visibility return greet, `reconcileEventDispatch`, and `AppDelegate` routing (`109/109` tests).
- [x] **`B5.3B` — Policy-Gated Expressive Sessions:** Added `beginListening`, `beginThinking`, `startTalking`, `updateTalkingIntensity`, `stopTalking`, `endExpressiveSession`, timeout bounds, and atomic rollback (`112/112` tests).
- [x] **`B5.4` — Preview Controls, Live Inspection & Doc Closure:** Added `AnimationPreviewPreset`, `EchoBehaviorController.triggerAnimationPreview`, tray `Preview Animation` submenu (`StatusBarController`), Settings `Behavior` tab preview buttons + live `Talk Intensity` slider (`SettingsViewModel`/`SettingsView`), live launch/quit check, `114/114` passing tests across `16` suites, `CODESIGN_OK`, and synced `docs/` (`ADR-023`).

---

## Milestone `A14` Task Checklist (`COMPLETED`)

- [x] **A14 Stage 1 — Pre-Implementation Audit & Refined Design:** Audited `A1`–`A13` vs roadmap, locked Option A design, non-evicting review capacity, transactional resolution integrity, and launch/UI invariants.
- [x] **A14 Stage 2A — Core Settings, Window Scaling/Opacity & Render Pacing:** Implemented `EchoSettings`, `SettingsStore`, `DesktopWindowController` (`setOpacity`, `setCharacterScale`, `restoreWindowOrigin`), `RenderingConfiguration` idle bounds, and `RenderPacingPolicy` (`82/82` tests).
- [x] **A14 Stage 2B — Memory Operational Hardening:** Implemented `performTransaction`, Schema `v2 -> v3` `memory_review_queue` (`ON DELETE SET NULL`), non-evicting capacity bounds, atomic `.approveAsNew`/`.supersedeMatched`/`.dismiss`, and `MemoryCandidateEngine` enqueue hook (`86/86` tests).
- [x] **A14 Stage 2C — Application Shell, Tray & Lazy Settings UI:** Wired `AppDelegate` settings/origin/pacing sync, `StatusBarController` (`StatusItemProviding`), lazy 3-tab `SettingsWindowController` + `SettingsView`, degraded SQLite surfacing, periodic 6h maintenance, and A12 export/import/clear reuse (`89/89` tests).
- [x] **A14 Stage 2D — Benchmarking, Live Checks & Closure:** Fixed `CharacterAnimationCoordinator` tap-completion order before `onTapReactionCompleted` and upgraded `AppDelegate` settling guard to cancellable `@MainActor Task`; verified `90/90` tests across `16` suites, zero warnings, valid `codesign`, live `120s` + `30s` adaptive (`15 FPS`) vs fixed (`60 FPS`) benchmarks (`8.00% -> 3.74%` mean sustained CPU), and updated `docs/`.

---

## Completed Milestones in Macro Phase 1

- [x] **`A1`** — Application Bootstrap (`5/5` tests)
- [x] **`A2`** — Transparent Desktop Window Foundation (`9/9` tests)
- [x] **`A3`** — Rendering Surface & Renderer Foundation (`15/15` tests)
- [x] **`A4`** — Character Visual Foundation & Modular Character Rig (`19/19` tests)
- [x] **`A5`** — Character Animation Engine & Natural Idle Behaviour (`24/24` tests)
- [x] **`A6`** — Desktop Movement Engine & Navigation Foundation (`31/31` tests)
- [x] **`A7`** — Direct Pointer Interaction, Dragging & Cursor Awareness (`36/36` tests)
- [x] **`A8`** — Autonomous Presence & Behavior State Machine (`43/43` tests)
- [x] **`A9`** — Passive Desktop Context Awareness (`48/48` tests)
- [x] **`A10`** — Activity, Attention & Idle Awareness (`55/55` tests)
- [x] **`A11`** — Personality, Emotional Simulation & Behavioral Depth (`61/61` tests)
- [x] **`A12`** — Persistent Memory & Experience System (`67/67` tests)
- [x] **`A13`** — Intelligent Memory Candidate Engine (`75/75` tests)
- [x] **`A14`** — Phase A Closure, Adaptive Pacing & Memory Governance (`90/90` tests)
- [x] **`B5` (`B5.1`–`B5.4`)** — Expressive Character States, Behavior Integration & Preview Controls (`114/114` tests)

---

## Upcoming Milestones (Not Yet Active)

- **`PHASE-F` (`echo_core` AI Backend Foundation) / `PHASE-D` (`EchoBehaviour` separation):** Awaiting user specification/approval.
