---
name: echo-swift-concurrency
description: Enforces safe Swift 6 Sendable isolation, @MainActor boundaries, structured Task cancellation, and lock/FD discipline across EchoApp, EchoPresence, and EchoBridge.
---

# ECHO Swift Concurrency

## 1. Purpose
Eliminate data races, `@MainActor` stalls, detached task leaks, and socket/timer teardown bugs under Swift 6 strict concurrency.

## 2. Scope of Responsibility
- `@MainActor` isolation (`AppDelegate`, ViewModels, `SidecarSupervisor`, `EchoBehaviorController`), `@unchecked Sendable` NSLock wrappers (`UDSClient`, `SSEStreamState`, `RemoteNNScoreProvider`), and structured `Task` / `AsyncThrowingStream` cancellation.

## 3. Activation Conditions
- Adding async UDS/SSE calls, background timers, `CADisplayLink` callbacks, or cross-actor snapshots.

## 4. Required Project Context
- Target async/concurrent Swift file + Swift 6 compiler diagnostics from `./scripts/verify.sh`.

## 5. Allowed Operations
- Design `Sendable` DTOs, lock-protected thread-safe snapshot readers (`currentThreadSafeHealthSnapshot`), cooperative cancellation handlers (`onTermination`), and timer invalidation hooks.

## 6. Prohibited Operations
- Never perform blocking POSIX `recv`/`poll` or synchronous subprocess teardown (`waitUntilExit`) inside `@MainActor` loops during active runtime turns.
- Never capture non-`Sendable` references across `@Sendable` closures or leak uncancelled `Task`/`Timer`/`NSObjectProtocol` tokens.

## 7. Expected Inputs
- Async data flow or cross-thread callback requirement (e.g., UDS stream -> UI update -> behaviour transition).

## 8. Expected Outputs
- Warning-free Swift 6 concurrency design verified clean on `deinit` and cancellation paths.

## 9. Relevant ECHO Architecture Constraints
- `AppDelegate` teardown (`applicationWillTerminate`) MUST clean timers cleanly; `UDSClient` streaming MUST close socket FD and propagate `/cancel` immediately upon `Task.cancel()`.

## 10. Quality and Verification Requirements
- Zero Swift 6 concurrency compiler warnings; add deterministic cancellation/cleanup tests under `Swift Testing`.

## 11. Token-Efficiency Instructions
- Trace only the actor/thread hop boundaries (`DispatchQueue` <-> `@MainActor` <-> `Task`) for the changed component.

## 12. Examples of Appropriate Usage
- *"Audit `ChatPopoverViewModel` task cancellation when the user dismisses the popover mid-SSE token stream."*
