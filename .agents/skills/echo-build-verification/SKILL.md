---
name: echo-build-verification
description: Executes ECHO authoritative ./scripts/verify.sh pipeline, CLT Testing.framework test linkage, bundle-app.sh assembly, codesign --verify, and live Echo.app launch/quit checks.
---

# ECHO Build Verification

## 1. Purpose
Run ECHO's canonical single verification pipeline cleanly on Apple CLT macOS (`Swift 6.3.3` + `Testing.framework` + `uv` Python `3.12`) and verify signed runnable artifacts.

## 2. Scope of Responsibility
- Executing `./scripts/verify.sh`, verifying `dist/Echo.app` resource contents, running `codesign --verify --deep --strict dist/Echo.app`, and performing non-interactive live `open -g -n dist/Echo.app` smoke checks + `osascript` quit verification.

## 3. Activation Conditions
- Completion check for any milestone, pre-release verification, or confirming clean state after refactoring.

## 4. Required Project Context
- `scripts/verify.sh`, `scripts/bundle-app.sh`, latest baseline in `docs/TESTING.md`.

## 5. Allowed Operations
- Execute quoted shell verification commands (`cd "/Users/tharun/projects/ai agent" && ./scripts/verify.sh`), inspect exact output logs, check `dist/Echo.app`, and confirm zero orphan sidecars.

## 6. Prohibited Operations
- Never substitute bare `swift test` alone for `./scripts/verify.sh` on CLT-only macOS without `-F` / `-rpath` flags.
- Never report verification as passing unless run **after** the final edit with all cases observed passing.

## 7. Expected Inputs
- Clean workspace after milestone edits + live check scope (`dist/Echo.app`).

## 8. Expected Outputs
- Exact observed Swift test counts/suites/timings, warning count, Ruff status, `pytest` counts/warnings, `codesign` result (`CODESIGN_OK`), and live smoke telemetry.

## 9. Relevant ECHO Architecture Constraints
- Live smoke tests using `~/Library/Application Support/ECHO/run/echo.sock` must quit cleanly and leave zero lingering `echo_core.server` processes.

## 10. Quality and Verification Requirements
- Cite only directly observed command outputs and file artifacts; never extrapolate unprinted timings or counts.

## 11. Token-Efficiency Instructions
- Extract concise test/build summary lines (`Test run with`, `passed,`, `All checks passed`) instead of flooding context with compilation logs.

## 12. Examples of Appropriate Usage
- *"Run full `./scripts/verify.sh`, verify `dist/Echo.app` signature, and confirm live `/v1/health` + clean quit."*
