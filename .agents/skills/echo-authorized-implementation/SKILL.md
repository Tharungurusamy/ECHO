---
name: echo-authorized-implementation
description: "Workflow 3: Executes ONLY an explicitly approved ECHO milestone sequentially inside architectural boundaries, verifies with ./scripts/verify.sh, updates docs/README.md+, and reports."
---

# Workflow: `echo-authorized-implementation`

## Preconditions
- Explicit user approval exists for **this single milestone/stage only**.
- Baseline state and affected files reviewed (`docs/CURRENT_PHASE.md`, `git status -s`).

## Recommended Skills & Agents
- **Primary:** 2–4 domain skills from [skill-activation-guide.md](file:///Users/tharun/projects/ai%20agent/.agents/plugins/echo-engineering/references/skill-activation-guide.md) + `echo-technical-documentation`.
- **Self-Review (Sequential Step 10):** Same single agent (`echo_principal_engineer`) executing read-only checklist skills (`echo-architecture-audit`, `echo-privacy-guardian`, `echo-code-review`, `echo-knowledge-keeper`).

## Ordered Execution Steps (10-Step Governance Gate)
1. Confirm exact approved scope; reject unrequested neighbor milestones or speculative refactors.
2. Read only exact target files/line ranges needed via `grep` + bounded `read_file`.
3. Implement clean, non-duplicated code strictly respecting module, concurrency, memory, and privacy invariants.
4. Add or update deterministic `Swift Testing` and/or `pytest` coverage for all new behaviors and edge cases.
5. Run `./scripts/verify.sh`, `codesign --verify --deep --strict dist/Echo.app`, module boundary `grep` checks, and live `dist/Echo.app` verification when UI/sidecar changed.
6. Perform sequential self-review using read-only audit checklists (`echo-architecture-audit`, `echo-privacy-guardian`, `echo-code-review`) after tests pass — zero second agent.
7. Update `docs/README.md` + synchronized `docs/*.md` suite (`ADR-NNN` if architectural) with exact observed results.
8. Stop immediately after the milestone finishes — never auto-start the next milestone.

## Approval Gate
- Pre-execution approval required before editing files; post-report approval required before starting the next milestone.

## Expected Output
- Mandatory 5-Part Completion Report (Summary, Exact Files Created/Modified, Architecture/Boundary Compliance, Tests & Exact Verification Results, Remaining Limitations & Next Approval Step).
