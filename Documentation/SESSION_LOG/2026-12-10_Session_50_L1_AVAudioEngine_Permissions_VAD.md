# Session 50 — `PHASE-L` Milestone `L1`: `AVAudioEngine` Architecture, Mic Permissions, VAD & Activation

- **Date:** `2026-12-10`
- **Role:** `ECHO Principal Agent` (`echo_principal_engineer`)
- **Milestone:** `PHASE-L` / `L1` (`ADR-054`)
- **Status:** `COMPLETED & VERIFIED`

## 1. Summary of Changes

1. Added `NSMicrophoneUsageDescription` in `Resources/Info.plist.template` and linked `AVFoundation` + `Carbon` exclusively to `Sources/EchoPlatform/` (`Package.swift`).
2. Implemented `Sources/EchoPlatform/Voice/{AudioPermissionManager.swift,AudioSessionEngine.swift,PushToTalkHotkey.swift}` providing TCC grant/deny/restricted handling with `Privacy_Microphone` recovery URL, `AVAudioEngineInputCapture` + fixed-capacity RAM-only `AudioRingBuffer` with finite RMS/peak + speech-frame VAD onset + silence timeouts + `cancelSession()` wipe, and `CarbonPushToTalkHotkey` (`⌥Space` without `CGEventTap`).
3. Wired mic toggle button and `"Open Settings"` recovery button into `Sources/EchoApp/UI/{ChatPopoverViewModel.swift,ChatPopoverView.swift}`, plus `AppDelegate` `BehaviourID.listen` (`voiceOrChat`) coordination and dismiss/quit cleanup.
4. Added `Tests/EchoPlatformTests/AudioVoiceL1Tests.swift` (`+4`) and `Tests/EchoAppTests/EchoAppL1Tests.swift` (`+2`), and replaced a `30ms` sleep with deterministic first-token polling in `Tests/EchoAppTests/EchoAppTests.swift`.

## 2. Verification Observed

- `./scripts/verify.sh && codesign --verify --deep --strict "dist/Echo.app"` -> exit `0`
- Swift Testing: **`197 tests in 35 suites passed after 17.209 seconds`** (`0` Swift warnings)
- Python `pytest`: **`81 passed, 2 warnings in 7.38s`**
- Ruff: **`All checks passed!`**
- Bundle & Codesign: **`CODESIGN_STRICT_OK`** + `NSMicrophoneUsageDescription` in `dist/Echo.app/Contents/Info.plist`
- Module boundaries: **`BEHAVIOUR_EXIT=1`**, **`PRESENCE_EXIT=0`**

## 3. Next Step

- Await explicit user approval before starting **`PHASE-L` Milestone `L2` — `STTProvider` Abstraction, Streaming Transcription & Cognitive Wiring**.
