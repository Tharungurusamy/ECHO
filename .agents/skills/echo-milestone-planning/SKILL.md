---
name: echo-milestone-planning
description: "Workflow 2: Reads ECHO roadmap, current phase, dependencies, and git status to propose an ordered milestone stage plan and waits for explicit user approval."
---

# Workflow: `echo-milestone-planning`

## Preconditions
- Completed prior milestone recorded cleanly in `docs/CURRENT_PHASE.md`.
- No code implementation has started.

## Recommended Skills & Agents
- **Primary:** `echo-phase-planner`, `echo-chief-architect`, plus 1–2 domain skills matching the next milestone.
- **Agent Mode:** Strictly single agent (`echo_principal_engineer`); perform self-review risk checks sequentially.

## Ordered Execution Steps
1. Inspect `docs/CURRENT_PHASE.md`, `docs/ROADMAP.md` tracker row, `docs/MILESTONES.md` section for the next milestone only, `docs/README.md` Section 4, and `git status -s`.
2. Verify all upstream dependencies and existing test baseline (`docs/TESTING.md`).
3. Identify affected modules, shared contracts, privacy/security constraints, and potential technical risks.
4. Design an ordered, minimal-touch stage breakdown specifying exact files, tests, and verification checks (`./scripts/verify.sh`, `codesign`, live `dist/Echo.app`).
5. Present the plan and STOP.

## Approval Gate
- **Mandatory Gate:** Do NOT create, edit, or run code changes until the user explicitly approves the milestone plan.

## Expected Output
- Structured **Milestone Proposal** covering: Scope & Dependencies, Stage-by-Stage Plan, Affected Modules/Files, Risk & Privacy Assessment, Verification Plan, and Explicit Approval Request.
