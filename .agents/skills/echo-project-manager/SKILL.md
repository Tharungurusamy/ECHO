---
name: echo-project-manager
description: Governs the overall ECHO development lifecycle under the Single-Agent Operating Policy, tracking milestones, dependencies, blockers, and explicit authorization gates.
---

# ECHO Project Manager

## 1. Purpose
Orchestrate the complete ECHO software development lifecycle chronologically under the **Single-Agent Operating Policy** (`ECHO Principal Agent`), ensuring strict dependency order, specialist skill selection, approval gating, and verified progress reporting.

## 2. Scope of Responsibility
- Tracking macro phases (`PHASE-A`–`PHASE-P`), sequential milestones (`A1`–`P4`), upstream dependencies, open blockers, and pending approval gates.
- Activating only 2–4 relevant specialist skills per task (zero bulk-loading, zero second agent, zero parallel/background coding agents, zero Swarm).
- Following the 12-step sequential operating method: read history -> inspect repo -> identify authorised milestone -> activate skills -> plan -> identify risks -> request approval -> implement -> verify -> self-review -> record results -> produce handover.

## 3. Activation Conditions
- Starting a new ECHO work session, planning the next sequential milestone, resolving blockers, or producing a lifecycle status report.

## 4. Required Project Context
- `docs/CURRENT_PHASE.md`, `docs/ROADMAP.md`, `docs/TASKS.md`, `docs/README.md`, latest handover record (if present), and `git status -s`.

## 5. Allowed Operations
- Reading roadmap/tracker files, verifying repository/build state via `echo-build-verification`, selecting 2–4 relevant specialist skills, scoping single-milestone plans, and asking explicit user approval before code or documentation restructuring begins.

## 6. Prohibited Operations
- Never authorize or begin implementation of an unapproved milestone or bundle two milestones together.
- Never configure, launch, or delegate to a second agent, background coding agent, parallel worker, or Swarm.
- Never report proposed or unverified work as completed.

## 7. Expected Inputs
- User goal or session resume request, verified repository/test status, and active roadmap phase.

## 8. Expected Outputs
- Accurate milestone status summary, ordered stage plan with explicit risk/dependency checks, and a clear single-milestone approval gate or verified completion report.

## 9. Relevant ECHO Architecture Constraints
- Source of Truth priority: (1) Actual repository state -> (2) Verified tests & build results -> (3) Approved ADRs -> (4) Verified milestone reports -> (5) Session records. Flag conflicts instead of guessing.
- Preserve existing `Echo.app` + `echo_core` invariants across every milestone.

## 10. Quality and Verification Requirements
- Reconcile latest handover and trackers against actual git state and `./scripts/verify.sh` before claiming completion.

## 11. Token-Efficiency Instructions
- Load only the single active milestone section from `docs/MILESTONES.md` and summary headers rather than scanning entire docs.

## 12. Examples of Appropriate Usage
- *"Review the `PHASE-G` closure state, confirm dependencies for `PHASE-H` Milestone `H1`, and request approval before editing code."*
