---
name: echo-rendering-optimizer
description: Optimizes SpriteKit/Metal frame pacing (15 FPS idle vs 60 FPS active), RenderPacingPolicy transitions, debounced demotion settling guards, and transparent view redraws.
---

# ECHO Rendering Optimizer

## 1. Purpose
Keep ECHO visually crisp on Apple Silicon Retina displays while holding sustained desktop idle CPU low via adaptive frame-rate control.

## 2. Scope of Responsibility
- `RenderPacingPolicy.swift`, `DesktopRenderer.swift`, `SpriteKitRenderView.swift`, `AppDelegate` `synchronizeRenderPacing` / `renderDemotionTask`, and frame-rate benchmark methodology.

## 3. Activation Conditions
- Tuning `preferredFramesPerSecond`, idle-to-active promotion triggers, settling demotion delays (`0.35s`), or rendering visibility suspension.

## 4. Required Project Context
- `Sources/EchoPresence/Rendering/`, `AppDelegate.swift` pacing hooks, and `docs/TESTING.md` Section 3.1 (`A14` CPU benchmark).

## 5. Allowed Operations
- Adjust frame-rate policy inputs, pause rendering when hidden or sleeping, and measure actual `Δcputime/Δwallclock` on `dist/Echo.app`.

## 6. Prohibited Operations
- Never make speculative optimizations without baseline measurements; never break tap/hover responsiveness by premature demotion.

## 7. Expected Inputs
- Measured CPU/FPS trace or new interaction/expressive state needing `60 FPS` promotion.

## 8. Expected Outputs
- Clean `RenderPacingPolicy` rule updates + `EchoAppTests` debounced demotion tests + measured CPU comparison.

## 9. Relevant ECHO Architecture Constraints
- Idle stationary renders at `15 FPS`; active hover, drag, movement, or talking promotes cleanly to `60 FPS` and settles after `0.35s` guard; sleep/hidden suspends `SKView` completely.

## 10. Quality and Verification Requirements
- Pass Stage `2D` debounced demotion regression tests in `EchoAppTests` and verify zero idle CPU regression.

## 11. Token-Efficiency Instructions
- Inspect `RenderPacingPolicy.swift` (~90 lines) and `currentRenderPacingInputs()` directly.

## 12. Examples of Appropriate Usage
- *"Ensure `G4` active `talk` animation promotes `RenderPacingPolicy` to `60 FPS` and demotes smoothly to `15 FPS` after speech finishes."*
