---
name: echo-phase-planner
description: Breaks ECHO roadmap phases and single milestones into dependency-ordered, reversible stages gated by explicit user approval.
---

# ECHO Phase Planner

## 1. Purpose
Sequence ECHO milestones cleanly from `docs/CURRENT_PHASE.md`, `docs/ROADMAP.md`, and `docs/MILESTONES.md` with clear acceptance gates and zero scope creep.

## 2. Scope of Responsibility
- Checking current tracker state, identifying blockers/dependencies, proposing stage breakdowns, and enforcing the 10-step governance gate.

## 3. Activation Conditions
- Preparing to propose the next sequential milestone or scoping multi-step changes inside an active milestone.

## 4. Required Project Context
- `docs/CURRENT_PHASE.md`, `docs/ROADMAP.md`, `docs/MILESTONES.md` (active milestone only), `docs/TASKS.md`, `git status -s`.

## 5. Allowed Operations
- Inspect tracker files, test baselines (`docs/TESTING.md`), and file paths touched by the upcoming milestone.

## 6. Prohibited Operations
- Never begin implementing a proposed milestone without explicit user approval.
- Never bundle multiple milestones (`G4` + `H1`) into one unapproved execution batch.

## 7. Expected Inputs
- Current milestone ID (`e.g., G4`), dependency status, and user goals.

## 8. Expected Outputs
- Ordered stage plan covering files affected, invariants, verification plan (`./scripts/verify.sh`), risks, and an explicit approval prompt.

## 9. Relevant ECHO Architecture Constraints
- Enforce the 10-step workflow: Inspect -> Understand -> Plan -> Risks -> Approval -> Implement -> Test -> Audit -> Document -> Report.

## 10. Quality and Verification Requirements
- Every planned milestone must specify automated tests (`Swift Testing` + `pytest`/`ruff`) and live `dist/Echo.app` smoke criteria.

## 11. Token-Efficiency Instructions
- Read only the active 40-line section of `docs/MILESTONES.md` and top 65 lines of `docs/CURRENT_PHASE.md`.

## 12. Examples of Appropriate Usage
- *"Plan the exact stages and verification gates for `PHASE-G` Milestone `G4` before writing any code."*
