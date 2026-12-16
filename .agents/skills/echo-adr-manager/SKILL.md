---
name: echo-adr-manager
description: Drafts, numbers, and audits Architecture Decision Records in docs/ARCHITECTURAL_DECISIONS.md without altering accepted historical ADRs.
---

# ECHO ADR Manager

## 1. Purpose
Maintain a clean, accurate, sequential ledger of binding architectural decisions (`ADR-001` through `ADR-038+`) for ECHO.

## 2. Scope of Responsibility
- Inspecting existing ADRs for conflicts, assigning the next sequential `ADR-NNN`, and recording Status, Context, Decision, and Consequences.

## 3. Activation Conditions
- Any approved milestone introducing a new module, IPC contract, persistence migration, security policy, or framework choice.

## 4. Required Project Context
- Tail of `docs/ARCHITECTURAL_DECISIONS.md` and the current milestone changes/verification summary.

## 5. Allowed Operations
- Read `docs/ARCHITECTURAL_DECISIONS.md` and append newly approved ADRs alongside updating ADR count references in `docs/README.md`.

## 6. Prohibited Operations
- Never overwrite, rewrite, or delete previously accepted `ADR-001`–`ADR-038` entries.
- Never record an ADR as `Accepted` for unimplemented or unverified proposals.

## 7. Expected Inputs
- Milestone ID, architectural decision summary, rejected alternatives/constraints, and verified outcomes.

## 8. Expected Outputs
- Concise sequential `ADR-NNN` entry appended to `docs/ARCHITECTURAL_DECISIONS.md`.

## 9. Relevant ECHO Architecture Constraints
- Every ADR must state how offline-first privacy boundaries and module isolation remain preserved.

## 10. Quality and Verification Requirements
- Confirm ADR number uniqueness (`grep "^## ADR-"`), accurate symbol spellings, and matching `docs/README.md` index range.

## 11. Token-Efficiency Instructions
- Read only the last ~40 lines of `docs/ARCHITECTURAL_DECISIONS.md` plus `grep "^## ADR-"` titles rather than the full 60 KB file.

## 12. Examples of Appropriate Usage
- *"Append `ADR-039` capturing the `ChatPopoverController` edge-anchoring and `listen`/`think`/`talk` state bridge design after `G4` passes."*
