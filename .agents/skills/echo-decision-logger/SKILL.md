---
name: echo-decision-logger
description: Captures architectural, security, UX, and trade-off decisions cleanly with context, options considered, rationale, consequences, and traceability across ECHO decision logs.
---

# ECHO Decision Logger

## 1. Purpose
Ensure every significant ECHO technical, architectural, schema, privacy, or trade-off decision is logged with full context, alternatives considered, rationale, and downstream impact while preserving all prior accepted decisions immutably.

## 2. Scope of Responsibility
- Recording traceable engineering decisions cleanly (aligning with `ADR-NNN` in `docs/ARCHITECTURAL_DECISIONS.md` and `DECISION_LOG.md` when initialized), linking each decision to verified milestones and superseding prior decisions via explicit forward references rather than silent rewrites.

## 3. Activation Conditions
- When a milestone introduces a new subsystem, contract, privacy policy choice, schema migration, UI/AppKit architecture decision, or explicit trade-off (including operating policy changes).

## 4. Required Project Context
- Latest decision headers (`grep -n "^## " docs/ARCHITECTURAL_DECISIONS.md | tail -n 10`), active milestone code diff, and architectural constraints.

## 5. Allowed Operations
- Appending sequentially numbered decision records, cross-linking superseded decisions, and auditing decision-to-implementation consistency.

## 6. Prohibited Operations
- Never silently edit, delete, or renumber accepted historical ADRs/decisions.
- Never log hypothetical/rejected proposals as accepted decisions.

## 7. Expected Inputs
- Technical problem/context, chosen architectural design, rejected alternatives/trade-offs, verified milestone reference, and observed consequences.

## 8. Expected Outputs
- Sequentially numbered, self-contained decision entry ready for `docs/ARCHITECTURAL_DECISIONS.md` (and `DECISION_LOG.md` when approved).

## 9. Relevant ECHO Architecture Constraints
- Respect existing `ADR-001`–`ADR-039` invariants and note explicitly if a future milestone seeks authorization to adjust a boundary (e.g., future `PHASE-L`/`M` TCC gates).

## 10. Quality and Verification Requirements
- Confirm sequential numbering without gaps or duplicates and verify cited files/symbols actually exist in the repository.

## 11. Token-Efficiency Instructions
- Read only the latest 25–40 lines of the decision log and headers list before appending.

## 12. Examples of Appropriate Usage
- *"Log the design trade-offs for `ChatFloatingPanel` key-window focus vs `NSPopover` and hover-permitting chat sessions into `ADR-039`."*
