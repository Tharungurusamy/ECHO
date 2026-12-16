---
name: echo-resource-lifecycle
description: Audits and enforces clean lifecycle teardown for Timers, CADisplayLink, NotificationCenter observers, POSIX file descriptors, SQLite handles, and sidecar subprocesses.
---

# ECHO Resource Lifecycle

## 1. Purpose
Prevent memory leaks, retain cycles, orphaned child processes (`echo_core.server`), stale Unix socket files (`echo.sock`), and dangling OS observers/FDs across ECHO.

## 2. Scope of Responsibility
- `deinit` and `stop()` cleanup in `AppDelegate`, `EchoContextMonitor`, `EchoActivityMonitor`, `EchoMovementController`, `SidecarSupervisor`, `UDSClient` (`SSEStreamState`, `UDSEventStreamTask`), `SQLiteMemoryStore`, and Python `lifespan`/`--ppid` watchdog.

## 3. Activation Conditions
- Adding any `Timer`, `CADisplayLink`, `NotificationCenter` token, background `Thread`/`Task`, POSIX socket FD, or subprocess handle.

## 4. Required Project Context
- Owner class lifecycle methods (`start`, `stop`, `deinit`, `applicationWillTerminate`, Python `lifespan`).

## 5. Allowed Operations
- Audit/add `[weak self]` captures, `invalidate()`/`removeObserver`, FD `close`/`SHUT_RDWR`, temp-file cleanup, and zero-orphan tests.

## 6. Prohibited Operations
- Never spawn detached subprocesses without parent watchdog (`--ppid`) or leave `echo.sock` stale after graceful quit.

## 7. Expected Inputs
- Resource-owning class or teardown failure trace (`fd` leak, lingering process).

## 8. Expected Outputs
- Verified symmetric acquire/release paths and lifecycle cleanup assertions in tests.

## 9. Relevant ECHO Architecture Constraints
- `AppDelegate.applicationWillTerminate` calls `sidecarSupervisor.stopBlocking()` synchronously and invalidates maintenance/demotion timers; `echo_core` exits `<2s` on parent loss.

## 10. Quality and Verification Requirements
- Verify `Tests/EchoAppTests` (`appDelegateLaunchesAndStopsSidecarCleanly`), `Tests/EchoBridgeTests`, and live quit `ps aux | grep echo_core.server` clean (`ZERO_ORPHANS`).

## 11. Token-Efficiency Instructions
- Inspect only constructors, `start()`, `stop()`, and `deinit` blocks of the owning classes.

## 12. Examples of Appropriate Usage
- *"Audit `ChatPopoverController` and `UDSClient.streamCognitiveChat` cleanup when closing the popover mid-turn."*
