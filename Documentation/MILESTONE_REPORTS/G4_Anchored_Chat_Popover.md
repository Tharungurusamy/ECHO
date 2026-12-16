# Milestone Report: `PHASE-G` Milestone `G4` — Native Chat Popover UI & `listen`/`think`/`talk` Hooks (`2026-12-06`)

- **Status:** `COMPLETED & VERIFIED` (**Closes `PHASE-G`** · `ADR-039`)
- **Scope Delivered:**
  - Floating lazy SwiftUI popover (`ChatPopoverViewModel`, `ChatPopoverView`, `ChatPopoverController`) anchored via `ScreenGeometry.anchoredPopoverOrigin` across primary edges, Dock/menu insets, and negative multi-display coordinates.
  - Tray `"Ask ECHO…"` (`⌘K`) + tap-to-toggle + `Esc` process-local dismiss + `window = nil` teardown when closed.
  - Live conversation phase hooks (`open -> listen -> submit -> think -> token -> talk -> listen -> dismiss -> idle`) via `EchoBehaviorController` (`allowDuringHover`, `isPointerDragging`), `AppDelegate`, and `StatusBarController`.
- **Verification:** `./scripts/verify.sh` (`160/160` Swift tests across `24` suites in `9.826s`, `0` Swift warnings, `33/33` `pytest` in `5.13s`, Ruff clean, `CODESIGN_STRICT_OK`), `MODULE_ISOLATION_CLEAN`, live `dist/Echo.app` launch/quit check passed (`STDERR_LEN: 0`).
