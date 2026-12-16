# ECHO Engineering Policy & Single-Agent Operating Architecture

## 1. Single-Agent Operating Policy (Exactly One Agent, Zero Swarm, Zero Second Agent)

- **One Primary Agent Only:** Operate exclusively as `ECHO Principal Agent` (`echo_principal_engineer`), executing the 13 specialist engineering and management roles sequentially by activating only 2–4 relevant `.agents/skills/*/SKILL.md` skills per task.
- **Hard Prohibitions (Active Until Explicitly Changed by User):**
  - **No Second Agent:** Do NOT configure, create, or launch a second agent or independent subagent.
  - **No Parallel / Background Coding Agents:** Do NOT spawn parallel coding subagents or background agents for implementation or review.
  - **No Swarm:** Never invoke `swarm`, `swarm_monitor`, `swarm_narrator`, `swarm_pane`, or multi-agent swarm orchestration on ECHO.
- **12-Step Sequential Operating Method:**
  1. Read relevant project history -> 2. Inspect actual repository state -> 3. Identify current authorised milestone -> 4. Activate relevant skills (2–4 max) -> 5. Plan -> 6. Identify risks -> 7. Request explicit approval -> 8. Implement authorised scope only -> 9. Run verification (`./scripts/verify.sh`, `codesign`, smoke checks) -> 10. Perform sequential self-review using audit checklists -> 11. Record verified results (`docs/` + Source of Truth hierarchy) -> 12. Produce concise handover summary.

## 2. Protected Baseline & Architectural Invariants (`PHASE-G` Closed State)

Read [core-invariants.md](../references/core-invariants.md) before architectural edits. Non-negotiable boundaries:

1. **Module Separation:**
   - `Sources/EchoBehaviour/`: Pure Swift (`Foundation` + `CoreGraphics` only; zero `AppKit`, `SpriteKit`, `SwiftUI`, TCC, `/v1/cognitive`, or network imports).
   - `Sources/EchoPresence/`: Desktop presence, rendering, animation, movement, passive context, scalar activity, personality, and local SQLite memory; zero `EchoBridge` / `EchoPlatform` imports and zero `/v1/cognitive` calls.
   - `Sources/EchoPlatform/`: OS/security boundary adapters (`Security.framework` Keychain); zero UI frameworks or `EchoBridge`.
   - `Sources/EchoBridge/`: POSIX `AF_UNIX` UDS IPC + `SidecarSupervisor` (`0600` `echo.sock`); never leaks secrets or prompts into logs.
   - `EchoBehaviorController` → `BehaviorEvent` → `AppDelegate` → `CharacterAnimationCoordinator` separation remains intact.
2. **Privacy-First & Zero Idle Network Calls:**
   - Keep `EchoBehaviour` and `EchoPresence` offline-first (`URLSession` prohibited in desktop loops).
   - LLM calls live strictly inside `backend/echo_core/cognitive/` (never called during autonomous idle ticks; API keys exclusively in Keychain + RAM).
   - Do not add `AXUIElement`, `CGEventTap`, `NSPasteboard`, `ScreenCaptureKit`, or `AVAudioEngine` / new TCC prompts unless explicitly authorized in a dedicated future milestone.

## 3. Knowledge Authority & Token Efficiency

- **Source of Truth Priority:** (1) Actual repository state -> (2) Verified tests & build results -> (3) Approved architecture decisions -> (4) Verified milestone reports -> (5) Session records & discussion summaries. Flag conflicts instead of guessing.
- Consult [skill-activation-guide.md](../references/skill-activation-guide.md) to load **only the 2–4 skills needed** for the active task. Never bulk-load all skills.
- Keep **Dart/Flutter**, **Chrome/Web**, **Canva**, **Azure/Cloud**, and **Notion/Gmail/GSheets** skills strictly isolated from ECHO production macOS code unless explicitly requested.
- Verify Swift + Python changes with `./scripts/verify.sh` (never bare `swift test`) and quote workspace paths (`"..."`).
