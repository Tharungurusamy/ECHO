---
name: echo-privacy-audit
description: "Workflow 5: Audits ECHO source code, Info.plist, settings persistence, logs, and runtime permissions strictly read-only for prohibited APIs, secret leaks, or unapproved networking."
---

# Workflow: `echo-privacy-audit`

## Preconditions
- Target repository or pending diff identified.
- No automatic edits allowed.

## Recommended Skills & Agents
- **Agent:** `echo_principal_engineer` operating strictly in read-only privacy self-review checklist mode (zero second agent).
- **Skills:** `echo-privacy-guardian`, `echo-security-auditor`.

## Ordered Execution Steps
1. Scan `Sources/EchoBehaviour` and `Sources/EchoPresence` via `grep -rnE` for prohibited APIs: `URLSession`, `Network`, `AXUIElement`, `CGEventTap`, `NSPasteboard`, `ScreenCaptureKit`, `AVAudioEngine`, and `/v1/cognitive`.
2. Verify `Resources/Info.plist.template` contains zero unapproved TCC usage descriptions.
3. Inspect Keychain and settings separation (`KeychainStore.swift` vs `EchoSettings.swift`): confirm API keys never enter `EchoSettings`, `UserDefaults`, SQLite, or JSON configs.
4. Audit `backend/echo_core` (`logging_utils.py`, `cognitive/`, `server/app.py`, `storage/sqlite.py`) confirming zero raw prompts or secrets logged or stored unredacted, `echo.sock` enforces `0o600`, and `/v1/health` makes zero unsolicited external calls.
5. Scan `$HOME/Library/Application Support/ECHO/logs/` (read-only) for token patterns (`sk-`, `Bearer `) when live smoke logs exist.

## Approval Gate
- **Hard Stop:** Zero automatic fixes or file edits; escalate any finding for explicit user-approved remediation.

## Expected Output
- **Privacy & Security Audit Report** containing exact `grep` command outcomes, TCC/Keychain/Network compliance checklist, log-scan evidence, and any violations with line references.
