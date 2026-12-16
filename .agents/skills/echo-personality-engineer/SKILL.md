---
name: echo-personality-engineer
description: Maintains ECHO normalized personality traits, EmotionalStateEngine homeostatic decay, ambient cue modulation, and future Phase K cognitive style alignment within PresencePolicyResolver bounds.
---

# ECHO Personality Engineer

## 1. Purpose
Shape subtle, homeostatic, coherent personality and emotional modulation without letting mood swings override safety gates, context constraints, or user interactions.

## 2. Scope of Responsibility
- `Sources/EchoPresence/Personality/` (`PersonalityTypes`, `PersonalityCoordinator`, `EmotionalState/{EmotionalTypes,EmotionalStateEngine}`) and `PersonalityBehaviorPolicy.swift`.

## 3. Activation Conditions
- Adjusting presets (`.balanced`, `.calm`, `.playful`, `.curious`), emotional half-life decay, tap-spam damping, or future `PHASE-K` cognitive style prompts.

## 4. Required Project Context
- `Sources/EchoPresence/Personality/` and `Tests/EchoPresenceTests/EchoPersonalityTests.swift`.

## 5. Allowed Operations
- Modify trait/emotion bounds, homeostatic decay, and bounded modulation rules on approved milestones.

## 6. Prohibited Operations
- Never let personality traits override `PresencePolicyResolver` sleep/lock/context/interaction authority or make autonomous cursor-chasing loops.

## 7. Expected Inputs
- Trait/emotion tuning requirement or cognitive style bridge spec (`PHASE-K`).

## 8. Expected Outputs
- Bounded `[0.0, 1.0]` normalized state logic + deterministic `EchoPersonalityTests`.

## 9. Relevant ECHO Architecture Constraints
- Preserve cursor-coordinate privacy (never record raw screen cursor positions inside emotional state) and half-life decay stability.

## 10. Quality and Verification Requirements
- Verify monotonic decay, spam damping, preset bounds, and authority preservation via `./scripts/verify.sh`.

## 11. Token-Efficiency Instructions
- Inspect only `EmotionalStateEngine.swift` and `PersonalityBehaviorPolicy.swift` unless modifying presets.

## 12. Examples of Appropriate Usage
- *"Translate active `PersonalityProfile` into bounded system prompt style hints for `PromptAssembler` without overriding explicit user preferences."*
