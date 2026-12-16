# ECHO Core Invariants & Protected Repository Baseline

> Read this reference on demand instead of duplicating long constraints inside individual skills.

## 1. Verified Repository Baseline (`2026-12-06`, `PHASE-G G3`)

- **Host Toolchain:** macOS `26.6` (`arm64`), Apple Command Line Tools (`Swift 6.3.3`, SwiftPM, `codesign`, `sqlite3 3.51.0`, no Xcode/`XCTest`), `uv` + `CPython 3.12.16` in isolated `backend/.venv/`.
- **SwiftPM Targets (`Package.swift`):**
  - `EchoBehaviour`: Pure Swift rules, `HardSafetyGate`, `FeasibilityMask`, `HysteresisValidator`, `InterruptionResumeStack`, `InternalStateEngine`, `UtilityScorer`, `BehaviourArbitrator`, `FeatureSchema` (frozen `v1` `32` dims / `10` classes), `FeatureEncoder`.
  - `EchoPresence`: `DesktopWindowController` (`NSPanel`), `ScreenGeometry`, `DesktopRenderer` (`SpriteKit` + adaptive `15 FPS`/`60 FPS` pacing), `EchoCharacterNode`, 6-channel `CharacterAnimationCoordinator`, `EchoMovementController` (`CADisplayLink`), `EchoInteractionController`, `EchoBehaviorController`, `EchoContextMonitor`, `EchoActivityMonitor`, `PersonalityCoordinator` + `EmotionalStateEngine`, SQLite `MemoryCoordinator` (Schema `v3` + `MemoryCandidateEngine`), `EchoSettings` / `SettingsStore`.
  - `EchoPlatform`: `Security/KeychainStore.swift` (legacy `kSecClassGenericPassword` without `kSecUseDataProtectionKeychain` so ad-hoc CLT binaries avoid `-34018`).
  - `EchoBridge`: `UDSClient` (`AF_UNIX` HTTP/1.1, WS `/v1/events`, SSE `/v1/cognitive/chat`, `/cancel`), `SidecarSupervisor` (backoff + circuit breaker), `RemoteNNScoreProvider` (`25 ms` UDS timeout, SHA-256 handshake).
  - `EchoApp`: `AppDelegate`, `StatusBarController`, 3-tab `SettingsView` (`[.presence, .behavior, .memory]`), lazy `BehaviourInspectorView`.
- **Python Backend (`backend/echo_core/`):** `config.py` (`data_dir` containment, `0o700`), `logging_utils.py` (`redact_secrets`, `0o600`), `storage/sqlite.py` (WAL + FK + `telemetry`), `behaviour_nn/` (immutable `v0.1.0` bundle + `/v1/behaviour/score`), `cognitive/` (`LLMProvider`, `OpenAICompatibleProvider`, `ModelTierRouter`, `PromptAssembler`, `resilience.py`), `server/` (FastAPI/Uvicorn over `0o600` `echo.sock` + `--ppid` watchdog).
- **Verified Smoke Gate:** `155/155` Swift tests (`24` suites), `33/33` `pytest`, Ruff clean, `0` Swift warnings, `codesign --verify --deep --strict dist/Echo.app` (`CODESIGN_OK`).

## 2. Hard Privacy & Permission Boundaries

1. Zero `URLSession`, cloud HTTP, telemetry uploads, screenshots, clipboard (`NSPasteboard`), `AXUIElement`, `CGEventTap`, `ScreenCaptureKit`, or `AVAudioEngine` in `Sources/EchoBehaviour` or `Sources/EchoPresence` unless explicitly authorized in later milestones (`PHASE-L`/`PHASE-M`).
2. `EchoActivityMonitor` uses only coarse `CGEventSource` scalar inactivity timers (zero raw keystrokes or coordinates) and `NSWorkspace` notifications; `EchoContextMonitor` reads only coarse foreground app metadata (`NSWorkspace`, no window contents/URLs).
3. Secrets live strictly in macOS Keychain + `echo_core` RAM (`SecretStr`), never in `EchoSettings`, `UserDefaults`, SQLite, or logs.

## 3. Milestone Governance (10-Step Gate)

`1. Inspect -> 2. Understand -> 3. Plan -> 4. Identify Risks -> 5. Obtain User Approval -> 6. Implement -> 7. Test (./scripts/verify.sh) -> 8. Audit -> 9. Document (docs/README.md+) -> 10. Report.`

An architecture audit or plan NEVER counts as permission to implement code.
