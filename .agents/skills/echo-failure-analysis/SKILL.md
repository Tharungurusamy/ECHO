---
name: echo-failure-analysis
description: Diagnoses root causes of failing Swift Testing tests, pytest failures, CLT linker/keychain errors (-34018), UDS sun_path limits, sidecar timeouts, and codesign failures.
---

# ECHO Failure Analysis

## 1. Purpose
Pinpoint true root causes behind build, test, runtime, or sidecar failures rapidly without trial-and-error guesswork or fragile assertion relaxation.

## 2. Scope of Responsibility
- Analyzing compiler errors, Swift Testing assertion diffs, pytest tracebacks, macOS Keychain `OSStatus`, `AF_UNIX` `sun_path` (`103`-byte limit), `SidecarSupervisor` restarts, and live `echo_core` logs.

## 3. Activation Conditions
- Any failing `./scripts/verify.sh` run, flaky test, crash recovery failure, or unexpected `UDSClientError` / `LLMProviderError`.

## 4. Required Project Context
- Exact error/log snippet (`task-*.log` or pytest traceback) and the implicated source/test lines.

## 5. Allowed Operations
- Read targeted stack-trace sites, inspect `echo_core.log` (read-only), run focused isolated tests (`swift test --filter ...` / `pytest -k ...`), and diagnose minimal root-cause fixes.

## 6. Prohibited Operations
- Never silence, delete, or arbitrarily weaken test assertions to make a failure disappear without identifying the real race/bug.

## 7. Expected Inputs
- Failure output/traceback + context of recent changes.

## 8. Expected Outputs
- Exact root cause explanation (`file:line`), why it failed under host/runtime constraints, and minimal surgical fix recommendation.

## 9. Relevant ECHO Architecture Constraints
- Recognize known host nuances: CLT-only `Testing.framework` `-F`/`-rpath`, legacy file keychain (no `kSecUseDataProtectionKeychain`), `httpx.ASGITransport` disconnect semantics, and parallel sidecar startup contention in `EchoBridgeTests`.

## 10. Quality and Verification Requirements
- Reproduce the failure deterministically when intermittent, verify the fix with full `./scripts/verify.sh`, and keep regression coverage intact.

## 11. Token-Efficiency Instructions
- Inspect only failing stack frames and direct dependencies rather than reading full files or re-running full suites during initial diagnosis.

## 12. Examples of Appropriate Usage
- *"Diagnose why `pytest` reported `Starlette`/missing-`asyncio` errors or why `EchoBridgeTests` latency spiked under parallel workers."*
