---
name: echo-change-tracker
description: Tracks exact ECHO file inventories, created/modified/removed files, public APIs introduced, and CHANGELOG entries matched verbatim to git diff and verification outputs.
---

# ECHO Change Tracker

## 1. Purpose
Maintain an exact, tamper-free record of files created, modified, and removed, public Swift/Python/UDS APIs introduced, and verified release changelog entries after each milestone or step.

## 2. Scope of Responsibility
- Auditing `git status -s` / `git diff --stat`, cataloging every changed file's purpose and public interfaces, updating changelog/living change records once verified, and updating bug/issue resolution logs.

## 3. Activation Conditions
- After `./scripts/verify.sh` passes on an authorized milestone/fix, or when auditing workspace drift between sessions.

## 4. Required Project Context
- `git status -s`, `git diff --stat` (or `diff --name-status`), top 40 lines of CHANGELOG / `docs/README.md` Section 3.

## 5. Allowed Operations
- Inspecting actual filesystem & git diffs, cross-checking every public class/struct/endpoint name against source files, and recording verified changelog entries when authorized.

## 6. Prohibited Operations
- Never guess or invent uninspected file paths or symbol names; never mark an unverified diff in the verified changelog; never alter ECHO application code from this skill.

## 7. Expected Inputs
- Verified git working tree / diff and confirmed test results (`./scripts/verify.sh`, `codesign`).

## 8. Expected Outputs
- Exact Created/Modified/Deleted file inventory with per-file purpose, API/interface delta, and verified Changelog block.

## 9. Relevant ECHO Architecture Constraints
- Verify `Sources/EchoBehaviour`, `Sources/EchoPresence`, `Sources/EchoPlatform`, `Sources/EchoBridge`, `Sources/EchoApp`, `backend/`, `Tests/`, and `.agents/` boundaries remain clearly segregated in every change list.

## 10. Quality and Verification Requirements
- Every listed path must exist cleanly on disk (`test -f`) or be explicitly marked deleted, matching `git status` / `git diff`.

## 11. Token-Efficiency Instructions
- Use `git status -s` + `git diff --name-only` + targeted grep rather than full patch dumps for unchanged files.

## 12. Examples of Appropriate Usage
- *"Verify the exact `G4` file and API inventory via `git status -s` and record the verified Changelog entry."*
