---
name: echo-architecture-review
description: "Workflow 1: Performs a strictly read-only ECHO architecture inspection across module boundaries, dependencies, and ADR conformance and outputs a structured review report."
---

# Workflow: `echo-architecture-review`

## Preconditions
- Target scope identified (specific module, pending diff, or upcoming milestone).
- Read-only inspection only; user has NOT authorized source modifications under this workflow.

## Recommended Skills & Agents
- **Primary:** `echo-architecture-audit`, `echo-chief-architect`
- **Agent Mode:** Strictly single-agent sequential (`echo_principal_engineer` operating in read-only audit checklist mode); never Swarm or second agent.

## Ordered Execution Steps
1. Read [core-invariants.md](file:///Users/tharun/projects/ai%20agent/.agents/plugins/echo-engineering/references/core-invariants.md) and `Package.swift`.
2. Inspect target modules/diffs via targeted `grep` and bounded line reads (`<150` lines per read).
3. Verify dependency direction (`EchoBehaviour` pure Swift; `EchoPresence` zero `EchoBridge`/`EchoPlatform`; `EchoPlatform` zero UI; `echo_core` sidecar `0600` UDS containment).
4. Verify ADR alignment (`docs/ARCHITECTURAL_DECISIONS.md`) and `EchoBehaviorController` -> `BehaviorEvent` -> `AppDelegate` -> `CharacterAnimationCoordinator` separation.
5. Check whether any silent fallbacks, duplicate abstractions, or boundary leaks exist.

## Approval Gate
- **Hard Stop:** Zero files may be edited during or immediately after this workflow. Fixing any finding requires explicit user authorization (`echo-authorized-implementation`).

## Expected Output
- Concise Markdown **Architecture Review Report** summarizing: Scope Inspected, Boundary Compliance (`PASS`/`FAIL`), Severity-Ranked Findings (`Critical`/`Warning`/`Advisory` with exact file:line links), and Recommended Next Action.
