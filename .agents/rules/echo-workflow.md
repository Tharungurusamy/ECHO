---
trigger: always_on
description: ECHO project stage-gate workflow, reporting rules, and build/test verification requirements.
---

# ECHO Project Workflow Rules

1. **One Milestone / Stage at a Time:**
   - Never start the next milestone or stage without explicit user approval.
   - Check `docs/CURRENT_PHASE.md`, `docs/ROADMAP.md`, `docs/README.md` (Section 4 Master Phase Tracker covering all 16 phases `PHASE-A`–`PHASE-P` / `A1`–`P4`), and `git status` before proposing or implementing changes.

2. **Mandatory Completion Report After Finishing Every Step or Stage:**
   - Always deliver a complete, structured report after finishing any step or stage, covering:
     1. Implementation summary & status
     2. Exact files created and modified
     3. Architecture / boundary compliance (preserve `EchoBehaviorController` → `BehaviorEvent` → `AppDelegate` → `CharacterAnimationCoordinator` separation, privacy/offline boundaries, and A1–A14 invariants)
     4. Tests added and exact verification results (`./scripts/verify.sh`, test counts, compiler warnings, and `codesign --verify --deep --strict dist/Echo.app`)
     5. Remaining limitations / out-of-scope confirmation and exact next step awaiting approval
   - Record every implemented milestone, file change, toolchain update, and verification result in `docs/README.md`.

3. **Build & Test Verification:**
   - Run `./scripts/verify.sh` (not just `swift test`, because CLT-only macOS requires `-F` and `-rpath` flags for `Testing.framework`) after edits and report only directly observed results.
   - Quote paths in shell commands because the workspace directory (`ai agent`) contains a space.
