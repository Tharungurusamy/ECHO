---
name: echo-regression-verification
description: "Workflow 6: Executes ECHO ./scripts/verify.sh cleanly and compares current test counts, Ruff status, warnings, and codesign results against the recorded baseline."
---

# Workflow: `echo-regression-verification`

## Preconditions
- All pending edits completed; paths quoted cleanly for `ai agent`.

## Recommended Skills & Agents
- **Primary:** `echo-regression-guardian`, `echo-build-verification`, `echo-failure-analysis` (only if anything fails).

## Ordered Execution Steps
1. Read the latest verified baseline row in `docs/TESTING.md` (`Swift`, `pytest`, warnings, `CODESIGN_OK`).
2. Run `cd "/Users/tharun/projects/ai agent" && ./scripts/verify.sh`.
3. Extract exact Swift test count/suite count/duration, compiler warning count, Python `ruff check` result, `pytest` count/warnings, and `codesign --verify --deep --strict dist/Echo.app`.
4. Verify legacy JSON/schema invariants were not weakened or skipped.
5. If anything fails, invoke `echo-failure-analysis` before proposing edits.

## Approval Gate
- If regression fixes require modifying unapproved files outside active milestone scope, stop and ask approval before editing.

## Expected Output
- Exact **Verification & Regression Delta Table** (Observed vs `docs/TESTING.md` Baseline) with zero extrapolated numbers.
