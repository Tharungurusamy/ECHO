---
name: echo-migration-planner
description: Plans safe forward data/schema/runtime migrations (SQLite schemas, EchoSettings JSON, NN bundle versions, or isolated platform moves) with zero destructive rewrites.
---

# ECHO Migration Planner

## 1. Purpose
Ensure every forward evolution (SQLite schemas, persisted `EchoSettings` JSON, `feature_schema.json` versions, `uv.lock`/Python deps, or isolated future workspace setup) is atomic, reversible, and non-destructive.

## 2. Scope of Responsibility
- SQLite `PRAGMA user_version` / `schema_migrations` upgrades, `EchoSettings` `decodeIfPresent` evolution, `models/behaviour/vX.Y.Z` immutable bundle upgrades, and isolated future workspace setup.

## 3. Activation Conditions
- Planning any schema change, model version bump, persisted file format update, or future Android workspace bootstrap.

## 4. Required Project Context
- Current migration code (`SQLiteMemoryStore.swift` `v1->v2->v3`, `backend/echo_core/storage/sqlite.py`, `EchoSettings.swift`) and `docs/MILESTONES.md`.

## 5. Allowed Operations
- Design transactional forward migration steps, fallback/quarantine behavior, rollback checks, and fixture tests; require approval before running.

## 6. Prohibited Operations
- Never run unrequested repo-wide auto-migrations or drop/rewrite existing user SQLite tables/records silently.
- Never overwrite immutable model bundle versions (always stamp new semantic version dirs).

## 7. Expected Inputs
- Current schema/version + target fields/tables/runtime requirements.

## 8. Expected Outputs
- Step-by-step migration plan with backwards-compatibility strategy, failure/rollback test cases, and approval gate.

## 9. Relevant ECHO Architecture Constraints
- Preserve corruption quarantine recovery (`SQLiteMemoryStore`), `A14` legacy `EchoSettings` JSON decode compatibility, and SHA-256 model manifests.

## 10. Quality and Verification Requirements
- Plan must require real on-disk old-version-to-new-version migration test execution inside `./scripts/verify.sh`.

## 11. Token-Efficiency Instructions
- Inspect only existing migration blocks and `CodingKeys`/`init(from:)` instead of full repository trees.

## 12. Examples of Appropriate Usage
- *"Plan a safe `SQLiteDatabase` `v1 -> v2` migration in `backend/echo_core/storage/sqlite.py` for `PHASE-H` `session_turns`."*
