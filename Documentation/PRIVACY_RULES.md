# ECHO — Privacy, Security & Permission Rules

> Consolidated non-negotiable security & privacy invariants across `Echo.app` and `echo_core` (see [`SYSTEM_BOUNDARIES.md`](../docs/SYSTEM_BOUNDARIES.md) & [`core-invariants.md`](../.agents/plugins/echo-engineering/references/core-invariants.md)).

1. **Zero Unapproved TCC Prompts & Prohibited Desktop APIs:**
   - Do NOT introduce `AXUIElement`, `CGEventTap`, `NSEvent.addGlobalMonitorForEvents`, `NSPasteboard` monitoring, `ScreenCaptureKit`, `AVAudioEngine`, or microphone/camera/screen-recording `Info.plist` usage descriptions unless explicitly authorized in a dedicated future milestone (`PHASE-L`/`PHASE-M`).
   - Current permitted passive desktop signals: `NSWorkspace` foreground app bundle/fullscreen state (`EchoContextMonitor`) and scalar HID idle/keypress recency intervals (`CGEventSourceSecondsSinceLastEventType` in `EchoActivityMonitor` — never keystroke values).
2. **Offline-First Desktop Loops & Zero Idle LLM Calls:**
   - `EchoBehaviour` and `EchoPresence` prohibit `URLSession`, direct network sockets, and `/v1/cognitive` references.
   - Cloud LLM calls occur strictly inside `backend/echo_core/cognitive/` upon explicit user conversation requests (`ChatPopoverViewModel.submitMessage()`), never during autonomous desktop cycles or `/v1/health`.
3. **Keychain-Only Secret Storage & Redaction:**
   - API keys reside exclusively in macOS Keychain (`SecurityKeychainStore` using `kSecClassGenericPassword`) and transient RAM inside `echo_core`.
   - Zero plaintext API keys or raw user prompts may ever be persisted to `EchoSettings`, `UserDefaults`, rotating log files (`0600`), telemetry rows, or UI error banners.
   - `echo_core/logging_utils.py` (`redact_secrets`) and Swift `ChatPopoverViewModel.sanitizedErrorMessage` scrub `sk-...`, `AIza...`, `Bearer ...`, and `api_key`/`token`/`secret` fields case-insensitively.
4. **Filesystem Containment & Socket Isolation:**
   - All Python sidecar files (`db/`, `run/`, `logs/`, `config/`, `models/`) must validate relative containment strictly inside `EchoCoreConfig.data_dir` (rejecting `..` traversal or external symlinks).
   - Data directories enforce `0700`; SQLite files, logs, JSONL telemetry, and UDS `echo.sock` enforce pre-bind/creation `0600` owner-only permissions. Zero TCP network listeners.
5. **Parameterized SQL & Memory User Governance:**
   - All Swift & Python SQLite queries use parameterized placeholders (`?`) and whitelisted table maps (zero interpolated user values into SQL or FTS5 operators).
   - Automatic candidate extraction never silently overwrites `.explicit` or `user_pinned` records, and expiration sweeps spare `user_pinned = 1` by default.
