---
name: echo-privacy-guardian
description: Enforces ECHO privacy-first boundaries across Swift and Python: offline desktop loops, zero unapproved TCC APIs (AXUIElement/CGEventTap/NSPasteboard/ScreenCaptureKit/AVAudioEngine), and zero secret/prompt logging.
---

# ECHO Privacy Guardian

## 1. Purpose
Guarantee ECHO stays strictly offline-first in autonomous desktop loops and never collects sensitive personal content, secrets, or unapproved OS surveillance data.

## 2. Scope of Responsibility
- Auditing Swift & Python sources for forbidden TCC/capture APIs (`AXUIElement`, `CGEventTap`, `NSPasteboard`, `ScreenCaptureKit`, `AVAudioEngine`), unsolicited network calls (`URLSession`, idle `/v1/cognitive/*`), sensitive memory candidate filtering, and log/DB redaction.

## 3. Activation Conditions
- Reviewing OS monitors (`Context`/`Activity`), Settings/Keychain persistence, LLM prompts/telemetry, or running privacy audits.

## 4. Required Project Context
- [core-invariants.md](file:///Users/tharun/projects/ai%20agent/.agents/plugins/echo-engineering/references/core-invariants.md), `Sources/`, `backend/echo_core/`, `Resources/Info.plist.template`.

## 5. Allowed Operations
- Run targeted `grep -rnE` privacy scans across `Sources/`, `backend/`, and `$HOME/Library/Application Support/ECHO/logs`, inspect data flows, and author privacy compliance findings.

## 6. Prohibited Operations
- Never bypass or weaken `MemoryCandidateEligibilityPolicy` sensitivity rejection, `redact_secrets`, or TCC/permission gates.
- Never run unapproved network probes or auto-rewrite source files during a read-only privacy audit.

## 7. Expected Inputs
- Code diff, subsystem scope, or runtime log directory to inspect.

## 8. Expected Outputs
- Concrete Pass/Fail privacy report verifying zero prohibited APIs, zero raw prompt dumps, zero secrets on disk, and zero idle network traffic.

## 9. Relevant ECHO Architecture Constraints
- `EchoSettings` (`UserDefaults`) stores non-secret routing identifiers only; `KeychainStore` (`Security.framework`) + RAM hold credentials exclusively; `cognitive_turn` SQLite rows contain counts/latency only.

## 10. Quality and Verification Requirements
- Execute `grep` verification scans covering prohibited APIs and API key patterns (`sk-proj-`, `Bearer `) across code and Application Support logs.

## 11. Token-Efficiency Instructions
- Run deterministic `grep -rnE` scans first and read only matched call sites.

## 12. Examples of Appropriate Usage
- *"Audit `G4` `ChatPopoverViewModel` to confirm typed user messages are never logged or leaked outside `/v1/cognitive/chat`."*
