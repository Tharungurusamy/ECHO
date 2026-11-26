# ECHO

ECHO is a native macOS desktop entity built progressively in verified milestones.

## Requirements

- macOS 15+ (verified on macOS 26.6, Apple M5)
- Apple Command Line Tools (Swift 6.3.3+, SwiftPM, `codesign`)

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

*(Note: Under Command Line Tools without full Xcode, `./scripts/verify.sh` passes `-F` and `-rpath` flags from `$(xcode-select -p)/Library/Developer/{Frameworks,usr/lib}` so `swift test` resolves `Testing.framework` and `lib_TestingInterop.dylib`.)*

## Documentation

Architecture, system boundaries, roadmap, and milestone tracking live in [`docs/`](docs/).
