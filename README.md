# ECHO

ECHO v1.0 is a native macOS desktop companion uniting hardware-accelerated desktop presence (AppKit + SpriteKit), deterministic 4-stage behaviour arbitration + PyTorch scoring, provider-agnostic streaming LLM cognition, 5-type SQLite/FTS5 memory, offline hybrid RAG, reversible rapid learning, 8D personality & homeostatic state, push-to-talk voice (`AVAudioEngine` + STT/TTS + barge-in), opt-in privacy-gated perception (`NSWorkspace`/`AX`/single-shot `ScreenCaptureKit` + Apple `Vision`), and permission-gated desktop tool workflows.

## Requirements

- macOS 15+ (verified on macOS `26.6`, Apple Silicon `M5`)
- Apple Command Line Tools (`Swift 6.3.3+`, SwiftPM, `codesign`)
- Isolated Python `3.12+` backend managed via `uv` inside `backend/.venv`

## Build, Bundle & Verify

```bash
./scripts/verify.sh
```

Individual commands:

```bash
swift build
./scripts/bundle-app.sh
./scripts/run-dev.sh
```

*(Under Command Line Tools without full Xcode, `./scripts/verify.sh` verifies strict module/privacy boundaries, runs Swift build + sequential Swift Testing with `-F` / `-rpath` flags, runs Ruff + `pytest` inside `backend/.venv`, bundles `dist/Echo.app`, and checks `codesign --verify --deep --strict dist/Echo.app`.)*

## Documentation

Architecture, system boundaries, ADRs (`ADR-001`–`ADR-072`), roadmap/milestone trackers (`73/73` = `100%`), test history, and operational controls live in [`docs/`](docs/) (start at [`docs/README.md`](docs/README.md)) and [`Documentation/`](Documentation/PROJECT_MASTER.md).
