---
name: echo-technical-documentation
description: Synchronizes ECHO's 9 living docs/*.md files accurately after verified milestones without inflating files or recording unverified claims.
---

# ECHO Technical Documentation

## 1. Purpose
Keep ECHO's documentation suite (`docs/README.md`, `CURRENT_PHASE.md`, `ROADMAP.md`, `MILESTONES.md`, `TASKS.md`, `TESTING.md`, `CHANGELOG.md`, `SESSION_LOG.md`, `ARCHITECTURAL_DECISIONS.md`) strictly synchronized with verified repository facts.

## 2. Scope of Responsibility
- Updating trackers, changelogs, verification tables, session logs, and baseline headers after passing milestone checks.

## 3. Activation Conditions
- Immediately after `./scripts/verify.sh` and live smoke checks succeed for an approved milestone or step.

## 4. Required Project Context
- Exact output from `./scripts/verify.sh`, `codesign`, boundary checks, `git status -s`, and top/tail slices of the 9 `docs/*.md` files.

## 5. Allowed Operations
- Edit `docs/*.md` records with exact observed file paths, symbol names, test counts, timings, compiler warnings, and next-step gates.

## 6. Prohibited Operations
- Never document unverified, extrapolated, or memory-recalled test counts or behaviors.
- Never alter historical entries or remove existing ADRs.

## 7. Expected Inputs
- Verified milestone summary, exact files changed, command results, and ADR number (if applicable).

## 8. Expected Outputs
- Consistent updates across all 9 active `docs/*.md` files verified via `grep -cE` for the milestone ID and ADR.

## 9. Relevant ECHO Architecture Constraints
- Fulfill `.agents/rules/echo-workflow.md` rule 2: always record every implemented milestone in `docs/README.md` and present the 5-part report.

## 10. Quality and Verification Requirements
- Verify every cited file path and symbol exists on disk and confirm all 9 docs reflect the same completed milestone and next awaiting-approval milestone.

## 11. Token-Efficiency Instructions
- Read only the latest 30–50 lines or tracker rows of each `docs/*.md` file (e.g., never read all 100 KB of `docs/MILESTONES.md`).

## 12. Examples of Appropriate Usage
- *"Record verified `G4` counts, files, and `ADR-039` across all 9 `docs/*.md` files after `./scripts/verify.sh` passes."*
