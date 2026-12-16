---
name: echo-project-handover
description: Generates concise, verified session handover summaries and executes start-of-session handover reconciliation against the actual repository state.
---

# ECHO Project Handover

## 1. Purpose
Guarantee zero loss of verified context across ECHO sessions under the Single-Agent Operating Policy by generating structured end-of-session handovers and reconciling them against live repository state before resuming work.

## 2. Scope of Responsibility
- Producing end-of-session handovers covering: verified project baseline, completed work, exact files changed, tests & verification results, outstanding issues, decisions awaiting approval, and exact next recommended task.
- Executing start-of-session reconciliation: reading latest handover -> checking `git status -s` -> checking `docs/CURRENT_PHASE.md` -> flagging any discrepancy before proposing or editing code.

## 3. Activation Conditions
- End of any significant ECHO session/milestone, or at the start of a new conversation/resumption before inspecting application code.

## 4. Required Project Context
- `docs/CURRENT_PHASE.md`, `docs/TASKS.md`, latest session/handover record, `git status -s`, and most recent verified test output.

## 5. Allowed Operations
- Reading latest handover/tracker files, verifying repo & test state, writing/presenting structured handover summaries (and saving to `HANDOVER/` once the user approves the dedicated Documentation layout).

## 6. Prohibited Operations
- Never copy unverified memory or stale test counts into a handover; always mark interrupted/unverified work explicitly and never auto-start the next milestone during handover generation.

## 7. Expected Inputs
- Verified repo state, test/build results, pending decisions/blockers, and next roadmap milestone.

## 8. Expected Outputs
- Structured 7-point **Handover Summary** (Baseline, Completed, Files Changed, Verification Results, Open Issues, Pending Approvals, Exact Next Task) or start-of-session **Reconciliation Check**.

## 9. Relevant ECHO Architecture Constraints
- Strictly obey Source of Truth priority when reconciling stale handovers against newer git commits or modified files.

## 10. Quality and Verification Requirements
- Verify every path, branch/status, test count, and approval gate mentioned in the handover directly from observed outputs.

## 11. Token-Efficiency Instructions
- Keep handovers dense, bulleted, and complete (~30–60 lines) so future sessions load full state in a single bounded read.

## 12. Examples of Appropriate Usage
- *"Generate a concise handover after closing `PHASE-G G4` and switching to the Single-Agent Operating Policy, pausing before `H1` and `/Documentation/` creation."*
