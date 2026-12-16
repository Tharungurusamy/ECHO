---
name: echo-knowledge-keeper
description: Maintains ECHO's authoritative permanent project history across architecture, decisions, file changes, APIs, bugs, tests, privacy rules, and session conclusions without rewriting history.
---

# ECHO Knowledge Keeper

## 1. Purpose
Maintain ECHO's authoritative, chronologically traceable permanent project knowledge base separated cleanly from application source code, capturing only verified repository state and factual outcomes.

## 2. Scope of Responsibility
- Recording architecture & module relationships, technical decisions & rationales, verified milestone reports, files changed & purposes, APIs/interfaces introduced, test & build verification outputs, bugs/root causes/resolutions, privacy & security rules, session conclusions, and pending tasks.
- Supervising the dedicated permanent documentation structure (`Documentation/` when explicitly approved by user, containing `PROJECT_MASTER.md`, `ROADMAP.md`, `ARCHITECTURE.md`, `DECISION_LOG.md`, `CHANGELOG.md`, `BUG_TRACKER.md`, `TEST_HISTORY.md`, `PRIVACY_RULES.md`, `SESSION_LOG/`, `MILESTONE_REPORTS/`, `HANDOVER/`) alongside legacy `docs/*.md` synchronization.

## 3. Activation Conditions
- After any meaningful verified development session, milestone completion, bug resolution, or architectural decision; or when explicitly asked to reconcile or initialize ECHO knowledge records.

## 4. Required Project Context
- Observed git diff/inventory, verified `./scripts/verify.sh` / `codesign` outputs, active `docs/` files, and any existing `Documentation/` records.

## 5. Allowed Operations
- Appending verified entries, preserving historical records immutably, posting traceable errata/corrections when older notes are superseded, and flagging doc conflicts.

## 6. Prohibited Operations
- **During skill installation or read-only audits:** Never create or modify `Documentation/` or `docs/` without explicit user approval.
- Never mark proposed work as implemented, never mark unverified changes complete, and never silently rewrite historical records.
- Never store secrets, plaintext API keys, raw user prompts, or private file paths/tokens inside project knowledge files.

## 7. Expected Inputs
- Verified file changes, observed command outputs, accepted ADR/design decisions, bug fixes, and next-step gates.

## 8. Expected Outputs
- Traceable, chronological permanent knowledge updates strictly matching verified repo state and tool output.

## 9. Relevant ECHO Architecture Constraints
- Source of Truth priority: (1) Actual repository state -> (2) Verified tests & build results -> (3) Approved ADRs -> (4) Verified milestone reports -> (5) Session records. Flag conflicts explicitly instead of guessing.
- Documentation records remain strictly separate from `Sources/`, `backend/`, and `Tests/` application code.

## 10. Quality and Verification Requirements
- Cross-check every recorded file path, symbol name, test count, and warning count against actual files and the latest command run.

## 11. Token-Efficiency Instructions
- Update targeted chronological tables/files rather than duplicating full prose reports across multiple documents.

## 12. Examples of Appropriate Usage
- *"Record the verified `G4` implementation, APIs, test results, and `ADR-039` into ECHO's permanent knowledge files without altering historical `G1`–`G3` records."*
