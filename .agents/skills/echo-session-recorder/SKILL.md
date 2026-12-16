---
name: echo-session-recorder
description: Records chronological ECHO engineering session summaries including verified changes, failed attempts, lessons learned, bugs encountered, and verified conclusions.
---

# ECHO Session Recorder

## 1. Purpose
Maintain accurate, append-only chronological session logs capturing both successful outcomes and failed attempts/lessons learned after every meaningful development session.

## 2. Scope of Responsibility
- Logging session date/scope, concrete actions taken, failed attempts/root causes (e.g., strict concurrency/lifecycle pitfalls encountered and how they were solved), exact verification outcomes, and next pending approvals.

## 3. Activation Conditions
- End of any meaningful coding, debugging, audit, or configuration session after verification completes.

## 4. Required Project Context
- Session tool outputs (`./scripts/verify.sh`, `codesign`, smoke checks), `git status -s`, exact files touched, and `docs/SESSION_LOG.md` (or `Documentation/SESSION_LOG/` when approved).

## 5. Allowed Operations
- Appending new chronological session entries preserving all prior session entries intact.

## 6. Prohibited Operations
- Never rewrite or delete prior session entries, never omit failed attempts/reverts that informed the final solution, and never log unverified test results or secrets.

## 7. Expected Inputs
- Session work summary, encountered errors/regressions & fixes, verified command metrics, and pending decision gates.

## 8. Expected Outputs
- Concise, factual append-only session entry recording status, what changed, failed-attempt lessons, exact test/build results, and next steps.

## 9. Relevant ECHO Architecture Constraints
- Follow Recording Rules 1–10 (`echo-knowledge-keeper`): trace failures objectively, prioritize verified repo/test truth, and keep logs strictly free of secrets/keys/raw prompts.

## 10. Quality and Verification Requirements
- Verify every file path, test count (`Swift` + `pytest`), warning count, and exit code cited in the session entry directly matches tool output.

## 11. Token-Efficiency Instructions
- Read only the latest session entry (`tail -n 25`) before appending the next numbered session.

## 12. Examples of Appropriate Usage
- *"Append Session 35 summarizing `G4` implementation, the Stage 2D tap-demotion regression lesson, and final `160/160` Swift + `33/33` `pytest` verification."*
