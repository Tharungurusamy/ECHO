---
name: echo-spritekit-specialist
description: Maintains ECHO's transparent SpriteKit rendering pipeline (SKView, SKScene, EchoCharacterNode rig, pivots, RGBA transparency) with adaptive 15 FPS / 60 FPS pacing.
---

# ECHO SpriteKit Specialist

## 1. Purpose
Preserve crystal-clear, low-CPU transparent 2D character rendering in SpriteKit across Retina macOS displays without halo artifacts or runaway frame rates.

## 2. Scope of Responsibility
- `Sources/EchoPresence/Rendering/{DesktopRenderer,EchoRenderScene,SpriteKitRenderView,RenderingConfiguration,RenderPacingPolicy}.swift` and `Sources/EchoPresence/Character/*Node.swift`.

## 3. Activation Conditions
- Editing `SKScene` / `SKView` transparency setup, procedural character rig hierarchy, pivot points, pixel containment, or adaptive FPS switches.

## 4. Required Project Context
- `Sources/EchoPresence/Rendering/` and `Character/` files + `DesktopRendererTests.swift` / `EchoCharacterTests.swift`.

## 5. Allowed Operations
- Modify rig nodes, articulated pivots, scene rendering configuration, or FPS pacing policies cleanly on approved milestones.

## 6. Prohibited Operations
- Never break `allowsTransparency = true` / `backgroundColor = .clear` (`cornerAlpha == 0`, `centerAlpha > 200` pixel invariant in `DesktopRendererTests`).
- Never lock the renderer permanently at `60 FPS` during stationary idle (preserve `15 FPS` adaptive power savings).

## 7. Expected Inputs
- Visual asset/rig change, shader/badge addition (e.g. future indicator), or frame-rate pacing requirement.

## 8. Expected Outputs
- Verified transparent `SKScene`/node updates with passing `SKView.texture(from:)` RGBA & containment tests.

## 9. Relevant ECHO Architecture Constraints
- Preserve articulated neck/shoulder/hip pivots, `characterScale` bounds, visibility suspension, and debounced `0.35s` settling demotion guard (`A14`).

## 10. Quality and Verification Requirements
- Pass `DesktopRendererTests` (`cornerAlpha == 0`, `centerAlpha > 200`) and `EchoCharacterTests` via `./scripts/verify.sh`.

## 11. Token-Efficiency Instructions
- Inspect only the target `*Node.swift` or `RenderPacingPolicy.swift` slice and corresponding test file.

## 12. Examples of Appropriate Usage
- *"Verify character rig containment within the `240x240` logical bounds after adding an expression overlay."*
