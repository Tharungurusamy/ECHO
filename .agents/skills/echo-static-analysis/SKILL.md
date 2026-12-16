---
name: echo-static-analysis
description: Runs and interprets Ruff linting, Swift 6 strict-concurrency compiler warnings, unused-result checks, import-boundary greps, and dead-code/duplication scans.
---

# ECHO Static Analysis

## 1. Purpose
Maintain zero-warning Swift 6 compilation and zero-issue Ruff hygiene across all ECHO targets before tests even run.

## 2. Scope of Responsibility
- Python `backend/.venv/bin/ruff check backend` (`E`, `F`, `I`, `W`, line-length `100`), Swift 6 build diagnostics (`swift build`), module import boundary `grep`s, and code duplication/nesting audits.

## 3. Activation Conditions
- After editing Swift or Python source files, before code reviews, or when diagnosing lint/concurrency compiler warnings.

## 4. Required Project Context
- `backend/pyproject.toml` (`[tool.ruff]`), `Package.swift`, changed files in `Sources/`, `Tests/`, `backend/`.

## 5. Allowed Operations
- Run `swift build`, `backend/.venv/bin/ruff check backend`, and static `grep` boundary scripts; report exact diagnostics cleanly.

## 6. Prohibited Operations
- Never ignore or suppress compiler/linter warnings globally (`# noqa` without justification) to pass CI.

## 7. Expected Inputs
- Changed file paths or full repo static verification request.

## 8. Expected Outputs
- Exact warning/lint output (`0` Swift warnings, `Ruff All checks passed!`, clean boundary checks).

## 9. Relevant ECHO Architecture Constraints
- Keep `Sources/EchoBehaviour` zero-UI/zero-network (`Foundation` + `CoreGraphics` only) and `Sources/EchoPresence` zero-`EchoBridge`/`EchoPlatform`.

## 10. Quality and Verification Requirements
- Zero warnings on `swift build`, zero Ruff errors, and clean static boundary `grep` outputs after final edits.

## 11. Token-Efficiency Instructions
- Run targeted single-command static checks and inspect only files with diagnostics.

## 12. Examples of Appropriate Usage
- *"Check all modified Swift and Python files for Swift 6 warnings, Ruff E501/import issues, and boundary violations."*
