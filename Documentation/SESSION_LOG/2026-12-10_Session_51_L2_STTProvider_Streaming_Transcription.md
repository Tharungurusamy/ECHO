# Session 51 — `PHASE-L` Milestone `L2`: `STTProvider` Abstraction, Streaming Transcription & Cognitive Wiring

- **Date:** `2026-12-10`
- **Role:** `ECHO Principal Agent` (`echo_principal_engineer`)
- **Milestone:** `PHASE-L` / `L2` (`ADR-055`)
- **Status:** `COMPLETED & VERIFIED`

## 1. Summary of Changes

1. Added `NSSpeechRecognitionUsageDescription` (`Resources/Info.plist.template`) and linked `Speech.framework` strictly onto `Sources/EchoPlatform/` (`Package.swift`).
2. Implemented `Sources/EchoPlatform/Voice/STTProvider.swift` (`STTProvider`, `TranscriptSegment`, `STTProviderError`, `SpeechRecognitionPermissionProviding`, `TranscriptNoiseGuard`, `AppleSpeechSTTProvider`, `MockSTTProvider`).
3. Implemented `backend/echo_core/voice/{__init__.py,stt.py}` (`VoiceService`, RAM `encode_mono_wav`, `normalize_and_filter_transcript`, `HTTPWhisperSTTProvider`), exposed `POST /v1/voice/transcribe` (`backend/echo_core/server/{schemas.py,app.py}`), added `EchoBridge` DTOs + `UDSClient.transcribeVoice`, and added `BackendUDSSTTProvider` (`Sources/EchoApp/Voice/BackendUDSSTTProvider.swift`).
4. Wired live `partialTranscript` display, `submitVoiceTranscript`, and `finishVoiceTranscriptionWithEmptyOrNoise` into `Sources/EchoApp/UI/{ChatPopoverViewModel.swift,ChatPopoverView.swift}`, plus `AppDelegate.transcribeAndSubmitCapturedAudio` + task cancellation.
5. Added `backend/tests/test_voice_stt.py` (`+2`), `Tests/EchoPlatformTests/AudioVoiceL2Tests.swift` (`+3`), and `Tests/EchoAppTests/EchoAppL2Tests.swift` (`+2`).

## 2. Verification Observed

- `./scripts/verify.sh && codesign --verify --deep --strict "dist/Echo.app"` -> exit `0`
- Swift Testing: **`202 tests in 37 suites passed after 18.007 seconds`** (`0` Swift warnings)
- Python `pytest`: **`83 passed, 2 warnings in 7.51s`**
- Ruff: **`All checks passed!`**
- Bundle & Codesign: **`CODESIGN_STRICT_OK`**, `NSMicrophoneUsageDescription` & `NSSpeechRecognitionUsageDescription` verified in `dist/Echo.app/Contents/Info.plist`
- Module boundaries: **`BEHAVIOUR_EXIT=1`**, **`PRESENCE_EXIT=0`**

## 3. Next Step

- Await explicit user approval before starting **`PHASE-L` Milestone `L3` — `TTSProvider` Abstraction, Audio Playback & Barge-In Interruption**.
