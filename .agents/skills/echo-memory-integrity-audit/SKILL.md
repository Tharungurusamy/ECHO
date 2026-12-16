---
name: echo-memory-integrity-audit
description: Audits ECHO SQLite schemas, forward migrations, review-queue transactions, privacy eligibility gates, and export/import limits read-only.
---

# ECHO Memory Integrity Audit

## 1. Purpose
Independently verify data integrity, foreign-key safety, atomic transactions, sensitive-data exclusion, and backup/recovery behavior across ECHO's memory stores.

## 2. Scope of Responsibility
- Reviewing `SQLiteMemoryStore`, `MemoryCoordinator`, `MemoryCandidateEngine` eligibility/redaction, `backend/echo_core/storage/sqlite.py`, and memory test coverage.

## 3. Activation Conditions
- Before or after any schema migration, review-queue change, export/import update, or memory extraction integration.

## 4. Required Project Context
- Diff or target files in `Memory/` and `storage/sqlite.py`, plus `Tests/EchoPresenceTests/EchoMemory*.swift`.

## 5. Allowed Operations
- Read-only code inspection, `grep` verification (`Intelligence/` -> zero `SQLite3` imports), and running `./scripts/verify.sh`.

## 6. Prohibited Operations
- Strictly read-only; never alter database files, migrations, or production Swift/Python files during an audit.

## 7. Expected Inputs
- Proposed schema/migration diff or storage subsystem paths.

## 8. Expected Outputs
- Integrity audit report verifying migration idempotency, conflict/supersession safety, capacity bounds, and `0700`/`0600` file permissions.

## 9. Relevant ECHO Architecture Constraints
- Enforce stale-target supersession rejection, explicit confirmation requirement before superseding explicit records, and export size bounds.

## 10. Quality and Verification Requirements
- Verify corruption recovery, WAL integrity, and re-entrant queue resolution tests exist and pass.

## 11. Token-Efficiency Instructions
- Focus strictly on SQL transactions, `BEGIN IMMEDIATE` / `ROLLBACK` paths, `PRAGMA` settings, and conflict guards.

## 12. Examples of Appropriate Usage
- *"Audit whether memory deletion leaves dangling `matchedRecordID` pointers in `memory_review_queue`."*
