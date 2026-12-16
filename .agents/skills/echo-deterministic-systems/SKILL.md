---
name: echo-deterministic-systems
description: Enforces reproducibility, explicit clocks/RNG injection, NaN/infinity/bounds clamping, and invariant-preserving tests across EchoBehaviour, Memory, PromptAssembler, and kinematics.
---

# ECHO Deterministic Systems

## 1. Purpose
Guarantee that ECHO's behaviour arbitration, token estimation, kinematics, quality scoring, and datasets remain reproducible, bounded, and testable under injected clocks and seeds.

## 2. Scope of Responsibility
- Time/RNG injection (`FixedSequenceRandomSource`, monotonic deltas), `BehaviourValueNormalizer`, clamping helpers, canonical SHA-256 schema digests (`PureSHA256`), and multi-thousand-tick stress tests.

## 3. Activation Conditions
- Writing or reviewing stateful tick loops, scoring math, dataset builders, prompt token estimators, or time-dependent hysteresis/decay logic.

## 4. Required Project Context
- Affected numerical/stateful module + stress/invariant tests (`EchoBehaviourD4Tests.swift`, `test_behaviour_schema_and_dataset.py`).

## 5. Allowed Operations
- Introduce clock/RNG dependency injection, `isFinite` / `[0, 1]` guards, canonical ordering, and deterministic regression tests.

## 6. Prohibited Operations
- Never depend on non-deterministic system `Date()` or unordered `Dictionary`/`Set` iteration inside hash calculations, schema encoders, or unit tests.

## 7. Expected Inputs
- Algorithm or state update rule needing reproducible testability and `NaN`/overflow defense.

## 8. Expected Outputs
- Explicit-clock/seed functions, total bounds sanitization, and deterministic property/stress tests.

## 9. Relevant ECHO Architecture Constraints
- Swift `PureSHA256` in `FeatureSchema.swift` MUST match Python `schema.py` SHA-256 byte-for-byte; invalid `NaN`/`Inf` scores must fail closed cleanly.

## 10. Quality and Verification Requirements
- Verify identical outputs across repeated runs with fixed seeds and validate `NaN`/`Inf`/negative edge inputs explicitly.

## 11. Token-Efficiency Instructions
- Focus strictly on math helpers, RNG/clock parameters, and sorting keys rather than UI callers.

## 12. Examples of Appropriate Usage
- *"Verify `PromptAssembler` token budgeting drops identically priced items deterministically without relying on hash randomization."*
