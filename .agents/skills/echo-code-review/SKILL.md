---
name: echo-code-review
description: "Workflow 4: Inspects changed ECHO Swift/Python files read-only for correctness, duplication, concurrency races, maintainability, and boundary regressions."
---

# Workflow: `echo-code-review`

## Preconditions
- Target diff (`git diff`) or explicit file list identified.
- Run under read-only reviewer discipline.

## Recommended Skills & Agents
- **Agent:** `echo_principal_engineer` operating sequentially in strict read-only review checklist mode (zero second agent).
- **Skills:** `echo-static-analysis`, `echo-architecture-audit`, plus relevant domain skill (`echo-swift-concurrency`, `echo-sidecar-engineer`, `echo-memory-integrity-audit`).

## Ordered Execution Steps
1. Run `git status -s` and `git diff --stat` to scope changed files cleanly.
2. Inspect each changed hunk for correctness bugs, `NaN`/bounds handling, duplicated helpers, deep nesting, lock/FD/timer leaks, and missing docstrings/comments on non-obvious logic.
3. Verify matching unit/regression test coverage exists for changed paths.
4. Run static checks (`swift build` warnings check, `backend/.venv/bin/ruff check backend`, boundary `grep`).
5. Compile prioritized findings without mutating files.

## Approval Gate
- **Hard Stop:** Do NOT apply fixes automatically during review unless the user explicitly asks to implement the fixes.

## Expected Output
- Structured **Code Review Report** with Severity (`Blocker`/`Major`/`Minor`/`Clean`), exact file:line citations, impacted tests, and concrete fix guidance.
