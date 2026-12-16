---
name: echo-architecture-audit
description: Audits ECHO Swift and Python codebases read-only for module leaks, broken invariants, silent fallbacks, and ADR drift.
---

# ECHO Architecture Audit

## 1. Purpose
Provide objective, read-only verification that proposed or existing code complies with ECHO's module boundaries, `A1`–`A14` invariants, and accepted ADRs.

## 2. Scope of Responsibility
- Auditing imports, ownership separation, state authority (`PresencePolicyResolver`, `HardSafetyGate`), dual-runtime IPC symmetry, and ADR conformance.

## 3. Activation Conditions
- Pre-implementation design review, post-milestone sequential self-review, or after refactoring shared interfaces.

## 4. Required Project Context
- [core-invariants.md](file:///Users/tharun/projects/ai%20agent/.agents/plugins/echo-engineering/references/core-invariants.md), `Package.swift`, `git diff`, and `docs/ARCHITECTURAL_DECISIONS.md` index.

## 5. Allowed Operations
- Read source files, run `git diff` and static `grep` checks, compare DTOs/schemas across Swift and Python, and author audit reports.

## 6. Prohibited Operations
- Strictly read-only on codebase files; never modify `Sources/`, `Tests/`, `backend/`, or `Package.swift`.
- Never treat an audit report as authorization to implement fixes.

## 7. Expected Inputs
- Target diff, milestone scope, or subsystem paths to audit.

## 8. Expected Outputs
- Pass/Fail architecture findings grouped by severity (`Critical`, `Warning`, `Advisory`) with exact file/line citations.

## 9. Relevant ECHO Architecture Constraints
- `EchoBehaviour` (`Foundation` + `CoreGraphics` only), `EchoPresence` (zero `EchoBridge`/`EchoPlatform`), `EchoPlatform` (no UI/network loops), `echo_core` (`0600` UDS only).

## 10. Quality and Verification Requirements
- Verify every claimed finding by viewing the exact lines or running `grep` directly.

## 11. Token-Efficiency Instructions
- Target `grep` before reading files; inspect changed hunks and interface boundaries rather than whole files.

## 12. Examples of Appropriate Usage
- *"Audit `Sources/EchoApp` and `Sources/EchoPresence` to verify `G4` popover hooks did not violate separation."*
