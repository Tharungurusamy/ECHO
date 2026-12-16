---
name: echo-android-architecture-review
description: "Workflow 9: Explores an isolated future Android architecture alongside shared echo_core contracts while strictly preserving native macOS ECHO sources unchanged."
---

# Workflow: `echo-android-architecture-review`

## Preconditions
- Exploration/design-only task; macOS ECHO codebase (`/Users/tharun/projects/ai agent/Sources/`) must remain completely untouched.

## Recommended Skills & Agents
- **Primary:** `echo-android-architect`, `echo-cross-platform-architect`, `echo-api-boundary-auditor`, `echo-migration-planner`.

## Ordered Execution Steps
1. Inspect shared schema/server contracts only (`backend/echo_core/server/schemas.py`, `Resources/Config/{feature_schema,default_behaviour}.json`, `docs/SYSTEM_BOUNDARIES.md`).
2. Design Android client layer separation (Overlay/Presence, Keystore secrets, WorkManager/Foreground Service pacing, API transport client) targeting a **separate future repository/directory** — never mixing Kotlin/Dart/Flutter into `Sources/`.
3. Check API boundary compatibility (`echo-api-boundary-auditor`) and note macOS vs Android divergences cleanly (`NSPanel` vs `SYSTEM_ALERT_WINDOW`, Keychain vs Android Keystore).
4. Verify zero macOS application files or `Package.swift` targets were modified.

## Approval Gate
- **Hard Stop:** Do NOT initialize a Flutter/Dart/Android build or modify macOS ECHO files during architecture review without explicit user authorization and a dedicated isolated workspace path.

## Expected Output
- Isolated **Android Companion Architecture Spec**, shared `echo_core` API compatibility matrix, and explicit confirmation that macOS ECHO remains unchanged.
