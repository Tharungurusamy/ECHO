---
name: echo-power-efficiency
description: Protects battery life and idle energy draw across ECHO timers, polling cadences, lazy windows, adaptive 15 FPS rendering, and sleep suspension.
---

# ECHO Power Efficiency

## 1. Purpose
Keep ECHO an unobtrusive, battery-friendly macOS companion that minimizes wakeups and GPU/CPU work whenever the user is idle, hidden, locked, or asleep.

## 2. Scope of Responsibility
- Coalesced timer scheduling (`EchoBehaviorController`, `AppDelegate`), lazy SwiftUI window controllers (`SettingsWindowController`, `BehaviourInspectorWindowController`), `adaptiveIdleFPS`, sleep/lock suspension (`PresencePolicyResolver`), and `NSApp` `.accessory` mode behavior.

## 3. Activation Conditions
- Adding periodic background timers, polling intervals, refresh loops, or persistent UI surfaces.

## 4. Required Project Context
- `AppDelegate.swift`, `SettingsWindowController.swift`, `BehaviourInspectorWindowController.swift`, `EchoActivityMonitor.swift`, `RenderPacingPolicy.swift`.

## 5. Allowed Operations
- Audit wakeup frequency, gate UI refresh timers strictly to open windows (`window.isVisible`), enforce sleep/hide suspension, and run idle energy comparisons.

## 6. Prohibited Operations
- Never run continuous high-frequency polling (`<=1s`) when windows are closed or user is `.sleeping`/`.locked`.
- Never execute LLM or heavy PyTorch loops during idle desktop cycles.

## 7. Expected Inputs
- Proposed timer/loop design or battery/wakeup regression concern.

## 8. Expected Outputs
- Power-safe coalesced scheduling design + verified window-closed zero-overhead guarantee.

## 9. Relevant ECHO Architecture Constraints
- `BehaviourInspectorWindowController` ticks `0.5s` ONLY while open; `EchoSettings.adaptiveIdleFPS` defaults `true` (`15 FPS` idle); continuous `decisionCadenceHz` stays opt-in.

## 10. Quality and Verification Requirements
- Verify sleep/hidden suspension tests (`EchoActivityTests`, `EchoAppTests`) pass and idle `dist/Echo.app` settles near `~3–4%` CPU.

## 11. Token-Efficiency Instructions
- Inspect timer creation sites (`grep -rn "Timer\.|Task\.sleep|DispatchSource" Sources/`) cleanly before auditing callers.

## 12. Examples of Appropriate Usage
- *"Audit a proposed `G4` popover state listener to ensure zero wakeups happen while the popover is closed."*
