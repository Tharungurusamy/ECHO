# Milestone Completion Report: `PHASE-L` Milestone `L2` — `STTProvider` Abstraction, Streaming Transcription & Cognitive Wiring

- **Milestone:** `PHASE-L` / `L2`
- **Status:** `COMPLETED & VERIFIED` (`2026-12-10`)
- **Decision Record:** `ADR-055`
- **Baseline:** `202/202` Swift tests (`37` suites in `18.007s`, `0` Swift warnings) · `83/83` Python `pytest` (`7.51s`, 2 third-party warnings) · Ruff `All checks passed!` · `CODESIGN_STRICT_OK` · `BOUNDARY_CLEAN` · `NSSpeechRecognitionUsageDescription` present in `dist/Echo.app/Contents/Info.plist`

---

## 1. Delivered Components & Boundaries

1. **Swappable Native & Backend `STTProvider` Contracts:**
   - Added `NSSpeechRecognitionUsageDescription` to `Resources/Info.plist.template` and linked `Speech.framework` strictly onto `Sources/EchoPlatform/` (`Package.swift`).
   - Built `Sources/EchoPlatform/Voice/STTProvider.swift` with `STTProvider`, `TranscriptSegment`, `STTProviderError`, `SpeechRecognitionPermissionProviding` (`SystemSpeechRecognitionPermissionProvider` + `InMemorySpeechRecognitionPermissionProvider`), `TranscriptNoiseGuard`, `AppleSpeechSTTProvider` (`SFSpeechAudioBufferRecognitionRequest`, on-device preference, shared `onTermination` cancellation), and `MockSTTProvider`.
   - Built `backend/echo_core/voice/{__init__.py,stt.py}` (`VoiceService`, in-memory 16-bit mono WAV encoder `encode_mono_wav`, `normalize_and_filter_transcript`, `HTTPWhisperSTTProvider`), exposed `POST /v1/voice/transcribe` (`backend/echo_core/server/{schemas.py,app.py}`), added `EchoBridge` DTOs/UDS API (`BridgeVoiceTranscribeRequest`/`Response`, `UDSClient.transcribeVoice`), and added `BackendUDSSTTProvider` (`Sources/EchoApp/Voice/BackendUDSSTTProvider.swift`).

2. **Live Partial Streaming & Zero-LLM Noise Guard Wiring (`ChatPopover` & `AppDelegate`):**
   - `ChatPopoverViewModel` + `ChatPopoverView` render live `partialTranscript` captions while transcribing and run `TranscriptNoiseGuard.cleanAndValidate` inside `submitVoiceTranscript` before invoking `CognitiveEngine` (`submitMessage`), calling `finishVoiceTranscriptionWithEmptyOrNoise()` to return cleanly to `.idle` with `0` LLM calls when input is empty/noise-only.
   - `AppDelegate` runs `transcribeAndSubmitCapturedAudio` automatically when audio capture ends cleanly with speech energy, cancelling cleanly on user cancel, popover hide, or app termination.

---

## 2. Verification Summary

- `./scripts/verify.sh && codesign --verify --deep --strict "dist/Echo.app"` exited `0`:
  - **Swift Testing (`37` suites, `202/202` passed in `18.007s`, `0` Swift compiler warnings):**
    - `AudioVoiceL2Tests` (`+3`): `TranscriptNoiseGuard` empty/marker/low-RMS filtering, `MockSTTProvider` partial -> final incremental streaming, `AppleSpeechSTTProvider` non-crashing `.permissionDenied` (`Privacy_SpeechRecognition` URL) and `.emptyAudio`.
    - `EchoAppL2Tests` (`+2`): `AppDelegate` live partial -> final -> `CognitiveEngine` `.thinking -> .talking` turn execution (`llmCalls == 1`), and sub-floor silence + `[BLANK_AUDIO]` triggers returning cleanly to `.idle` with `0` LLM calls.
  - **Python `pytest` (`83/83` passed in `7.51s`):** `test_voice_stt.py` (`+2`) verifies RAM WAV encoding, noise-marker filtering, `/v1/voice/transcribe` silent short-circuit (`0` Whisper HTTP calls), `HTTPWhisperSTTProvider` upload & unconfigured `503` recovery.
  - **Ruff:** `All checks passed!`.
  - **Bundle & Codesign:** `CODESIGN_STRICT_OK`, `NSSpeechRecognitionUsageDescription` verified inside `dist/Echo.app/Contents/Info.plist`.
  - **Boundary Audit:** `BEHAVIOUR_EXIT=1`, `PRESENCE_EXIT=0`.

---

## 3. Next Milestone

- **`PHASE-L` Milestone `L3` — `TTSProvider` Abstraction, Audio Playback & Barge-In Interruption** (awaiting explicit user approval).
