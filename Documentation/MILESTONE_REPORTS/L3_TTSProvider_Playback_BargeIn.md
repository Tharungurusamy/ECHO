# Milestone Completion Report: `PHASE-L` Milestone `L3` — `TTSProvider` Abstraction, Audio Playback & Barge-In Interruption

- **Milestone:** `PHASE-L` / `L3`
- **Status:** `COMPLETED & VERIFIED` (`2026-12-10`)
- **Decision Record:** `ADR-056`
- **Baseline:** `206/206` Swift tests (`39` suites in `18.387s`, `0` Swift warnings) · `84/84` Python `pytest` (`7.48s`, 2 third-party warnings) · Ruff `All checks passed!` · `CODESIGN_STRICT_OK` · `BOUNDARY_CLEAN`

---

## 1. Delivered Components & Barge-In Design

1. **`TTSProvider`, `SentenceChunkBuffer` & `SpeechPlaybackCoordinator` (`Sources/EchoPlatform/Voice/TTSProvider.swift`):**
   - `TTSProvider` protocol (`AppleSpeechTTSProvider` via `AVSpeechSynthesizer` + `MockTTSProvider`), `TTSConfiguration` (`bargeInRmsFloor = 0.06`), `SentenceChunkBuffer` splitting streamed tokens at sentence/newline/clause boundaries while keeping decimals (`3.14`) intact, and `SpeechPlaybackCoordinator` queuing sentences sequentially with generation-guarded `interruptImmediately()`.
   - `backend/echo_core/voice/tts.py` (`TTSService`, `HTTPNeuralTTSProvider` via `httpx`, RAM WAV rate reader), exposed over `POST /v1/voice/synthesize` (`schemas.py`, `app.py`), `EchoBridge` DTOs/UDS API (`BridgeVoiceSynthesizeRequest`/`Response`, `synthesizeVoice`), and `BackendUDSTTSProvider` (`AVAudioEngine` + `AVAudioPlayerNode` playing volatile RAM WAV buffers and halting synchronously on `stopImmediately()`).

2. **Streaming Reply Synthesis & `<150 ms` Barge-In Interruption:**
   - `ChatPopoverViewModel` feeds streamed tokens directly through `SentenceChunkBuffer` to `onSpeakSentence`, flushes trailing fragments cleanly on completion, and resets/interrupts playback on cancellation.
   - `AppDelegate.triggerBargeIn()` interrupts `SpeechPlaybackCoordinator`, cancels `activeTranscriptionTask`, calls `ChatPopoverViewModel.cancelActiveTurn(returnToListening: true)`, and enters `BehaviourID.listen` (`voiceOrChat`); `audioSessionEngine.onMetricsUpdated` enforces the speaker-echo `bargeInRmsFloor` threshold before triggering automatic VAD barge-in, alongside immediate push-to-talk / mic-button interruption.

---

## 2. Verification Summary

- `./scripts/verify.sh && codesign --verify --deep --strict "dist/Echo.app"` exited `0`:
  - **Swift Testing (`39` suites, `206/206` passed in `18.387s`, `0` Swift compiler warnings):**
    - `AudioVoiceL3Tests` (`+2`): `SentenceChunkBuffer` decimal preservation + boundary splitting; `SpeechPlaybackCoordinator` sequential queue & `<150 ms` `interruptImmediately()` discarding trailing queued sentences.
    - `EchoAppL3Tests` (`+2`): SSE token -> sentence-chunked TTS playback + `<150 ms` `triggerBargeIn()` cancelling SSE `/cancel` & switching to `.listen`; sub-floor speaker echo (`0.04 < 0.08`) ignored cleanly while loud user speech VAD (`0.14`) interrupts playback automatically.
  - **Python `pytest` (`84/84` passed in `7.48s`):** `test_voice_tts.py` (`+1`) verifies `POST /v1/voice/synthesize`, `HTTPNeuralTTSProvider`, blank-text rejection, and `503` unconfigured fallback.
  - **Ruff:** `All checks passed!`.
  - **Bundle & Codesign:** `CODESIGN_STRICT_OK`.
  - **Boundary Audit:** `BEHAVIOUR_EXIT=1`, `PRESENCE_EXIT=0`.

---

## 3. Next Milestone

- **`PHASE-L` Milestone `L4` — Audio-Driven `listen`/`talk` Animations & Voice Error Recovery** (awaiting explicit user approval).
