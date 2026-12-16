# Milestone Completion Report: `PHASE-L` Milestone `L1` — `AVAudioEngine` Architecture, Mic Permissions, VAD & Activation

- **Milestone:** `PHASE-L` / `L1`
- **Status:** `COMPLETED & VERIFIED` (`2026-12-10`)
- **Decision Record:** `ADR-054`
- **Baseline:** `197/197` Swift tests (`35` suites in `17.209s`, `0` Swift warnings) · `81/81` Python `pytest` (`7.38s`) · Ruff `All checks passed!` · `CODESIGN_STRICT_OK` · `BOUNDARY_CLEAN` · `NSMicrophoneUsageDescription` present in `dist/Echo.app/Contents/Info.plist`

---

## 1. Delivered Architecture & Privacy Boundaries

1. **Bundle TCC Metadata & Isolated Platform Linkage:**
   - Added `NSMicrophoneUsageDescription` to `Resources/Info.plist.template` (copied into `dist/Echo.app/Contents/Info.plist` by `./scripts/bundle-app.sh`).
   - Linked `AVFoundation` and `Carbon` strictly on `Sources/EchoPlatform/` (`Package.swift`), keeping `Sources/EchoBehaviour/` and `Sources/EchoPresence/` completely isolated (`BEHAVIOUR_EXIT=1`, `PRESENCE_EXIT=0`).

2. **Microphone TCC Manager (`Sources/EchoPlatform/Voice/AudioPermissionManager.swift`):**
   - `AudioPermissionManager` backed by `MicrophonePermissionProviding` (`SystemMicrophonePermissionProvider` using `AVCaptureDevice` + `InMemoryMicrophonePermissionProvider` test double).
   - Non-crashing handling for `.notDetermined`, `.authorized`, `.denied`, and `.restricted`, surfacing actionable recovery copy and `x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone` when denied/restricted.

3. **RAM-Only `AVAudioEngine` Capture, RMS & VAD (`Sources/EchoPlatform/Voice/AudioSessionEngine.swift`):**
   - `AudioSessionEngine` wraps `AudioInputCaptureProviding` (`AVAudioEngineInputCapture` + `MockAudioInputCapture`), finite `computeRMSAndPeak`, speech-frame VAD onset (`vadMinSpeechFrames`), post-speech & idle silence timeouts, and a bounded circular `AudioRingBuffer` in volatile RAM with zero disk writes and full `clear()` zeroing on `cancelSession()`.

4. **Push-to-Talk Hotkey & Listen Priority Wiring (`PushToTalkHotkey.swift`, `ChatPopover`, `AppDelegate`):**
   - `CarbonPushToTalkHotkey` (`⌥Space` via `RegisterEventHotKey`, zero `CGEventTap` Accessibility/Input Monitoring TCC prompt) + `InMemoryPushToTalkHotkey`.
   - `ChatPopoverViewModel` + `ChatPopoverView` expose a composer mic toggle button and `"Open Settings"` recovery link in the error strip on denied permission.
   - `AppDelegate` routes mic/hotkey activation to `behaviorController.beginListening(allowDuringHover: true)` (`BehaviourID.listen`, `.voiceOrChat` priority) and tears down hotkey + RAM buffer on popover dismiss and `applicationWillTerminate`.

---

## 2. Verification Summary

- `./scripts/verify.sh && codesign --verify --deep --strict "dist/Echo.app"` exited `0`:
  - **Swift Testing (`35` suites, `197/197` passed in `17.209s`, `0` Swift compiler warnings):**
    - `AudioVoiceL1Tests` (`+4`): `.notDetermined`/grant/`.denied`/`.restricted` + `Privacy_Microphone` recovery URL, RMS/VAD onset + silence timeout + RAM ring capacity wrap + cancel zeroing, denied/hardware start rejection, `AudioRingBuffer` NaN/Inf clamping.
    - `EchoAppL1Tests` (`+2`): `⌥Space` push-to-talk + `AppDelegate` `.listen` (`voiceOrChat`) transition + live RMS propagation + quit cleanup, denied mic `"Open Settings"` recovery link without crash.
  - **Python `pytest`:** `81 passed, 2 warnings in 7.38s` (PyTorch/FastAPI third-party warnings only).
  - **Ruff:** `All checks passed!`.
  - **Bundle & Codesign:** `CODESIGN_STRICT_OK` + `NSMicrophoneUsageDescription` confirmed inside `dist/Echo.app/Contents/Info.plist`.
  - **Boundary Audit:** `BEHAVIOUR_EXIT=1`, `PRESENCE_EXIT=0`.

---

## 3. Next Milestone

- **`PHASE-L` Milestone `L2` — `STTProvider` Abstraction, Streaming Transcription & Cognitive Wiring** (awaiting explicit user approval).
