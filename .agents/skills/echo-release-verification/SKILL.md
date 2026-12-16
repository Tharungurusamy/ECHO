---
name: echo-release-verification
description: "Workflow 8: Runs full ECHO release-readiness verification across build, tests, zero warnings, Ruff, bundle contents, strict codesign, and clean live app launch/quit."
---

# Workflow: `echo-release-verification`

## Preconditions
- Candidate milestone/release state is finalized in the workspace with zero pending unverified edits.

## Recommended Skills & Agents
- **Agent:** `echo_principal_engineer` (single-agent sequential self-review verification mode; zero second agent or Swarm).
- **Skills:** `echo-build-verification`, `echo-static-analysis`, `echo-privacy-guardian`, `echo-regression-guardian`.

## Ordered Execution Steps
1. Confirm `git status -s` shows no unintended temp artifacts or untracked build junk.
2. Run `cd "/Users/tharun/projects/ai agent" && ./scripts/verify.sh` and capture exact Swift/Python counts, duration, and warning count (`0` required).
3. Verify bundle contents inside `dist/Echo.app/Contents/` (`Info.plist`, `Resources/Config/{default_behaviour,feature_schema}.json`) and run `codesign --verify --deep --strict dist/Echo.app`.
4. Verify module/privacy boundaries (`EchoBehaviour` pure Swift, `EchoPresence` zero `EchoBridge`/`EchoPlatform`/prohibited TCC, zero `/v1/cognitive` in desktop idle loops).
5. Run non-interactive live launch smoke check (`open -g -n "dist/Echo.app"`, query `echo.sock` `/v1/health`, scan `~/Library/Application Support/ECHO/logs/` for secrets, quit via `osascript`, and verify `0` lingering `echo_core.server` processes).

## Approval Gate
- Read-only release gate; report blockers clearly without modifying files if any check fails.

## Expected Output
- Go/No-Go **Release Readiness Report** documenting every observed check result verbatim (`PASS`/`FAIL`), bundle integrity, and open limitations.
