# ECHO — Project Structure

This document defines the target modular repository layout for ECHO. Directories are introduced **incrementally by phase**—no empty placeholder directories or premature modules are created ahead of their phase.

---

## Target Repository Layout

```text
ECHO/
├── Package.swift                      # [Phase 1] SwiftPM manifest (macOS 26/15+, Swift 6, Testing)
├── README.md                          # [Phase 1] Project overview, build/run instructions, phase status
├── docs/                              # [Step 2] Architecture, boundaries, data flow, tech stack, ADRs
│   ├── ARCHITECTURE.md
│   ├── SYSTEM_BOUNDARIES.md
│   ├── DATA_FLOW.md
│   ├── TECH_STACK.md
│   ├── PROJECT_STRUCTURE.md
│   └── ARCHITECTURAL_DECISIONS.md
├── scripts/                           # [Phase 1+] Build, .app bundling, codesign, and verification scripts
│   ├── bundle-app.sh                  #   Compiles SwiftPM binary -> Echo.app + Info.plist + codesign
│   ├── run-dev.sh                     #   Builds and launches bundled Echo.app
│   └── verify.sh                      #   Runs swift test (+ pytest in Phase 3+)
├── Resources/                         # [Phase 1+] App metadata, visual assets, default configs
│   ├── Info.plist.template            #   Bundle ID, LSUIElement, TCC usage descriptions
│   ├── Assets/                        #   Character rig/textures/icons (added in Phase 1+)
│   └── Config/                        #   Default personality & behaviour configs (Phase 2+)
├── Sources/                           # [Phase 1+] Native macOS Swift 6 modules
│   ├── EchoApp/                       #   [Phase 1] Entrypoint, NSApplicationDelegate, status menu, SwiftUI settings/popovers
│   ├── EchoPresence/                  #   [Phase 1] DesktopWindow (NSPanel), MultiDisplay, Renderer, Animation, Movement
│   ├── EchoPlatform/                  #   [Phase 1+] Cursor/idle/display monitors; later Audio/Voice, AX, ScreenCaptureKit, Keychain
│   ├── EchoBehaviour/                 #   [Phase 2] BehaviourEngine, InternalState, priorities, cooldowns, guardrails
│   └── EchoBridge/                    #   [Phase 3] UDS HTTP/SSE/WS client, Python sidecar supervisor, versioned DTOs
│   ├── Tests/                         # Swift Testing suites (using Testing.framework, no XCTest)
│   ├── EchoAppTests/                  #   App lifecycle, Popover, Inspector, Onboarding, Approval, P1–P3 E2E/Perf/Security tests
│   ├── EchoPresenceTests/             #   Display clamping, hit-testing, kinematics, animation, M4/L4/K2/J2/behaviour tests
│   ├── EchoPlatformTests/             #   Keychain, Allowlist (`N4`), Voice (`L1`–`L4`), Perception (`M1`–`M3`) tests
│   ├── EchoBehaviourTests/            #   Behaviour priority, hysteresis, internal state bounds, `E1`/`E4`/`K1` tests
│   └── EchoBridgeTests/               #   IPC serialization, SSE/WS, timeout, fallback & restart tests
└── backend/                           # Isolated Python 3.12.16 AI backend (echo_core, uv)
    ├── pyproject.toml                 #   uv dependencies, Ruff/pytest config
    ├── models/behaviour/v0.1.0/       #   Frozen feature_schema.json, manifest.json, metrics.json, model.pt, scaler.json
    ├── echo_core/
    │   ├── config.py, logging_utils.py
    │   ├── server/                    #   FastAPI app, UDS runner, health, WS /v1/events, parent watchdog
    │   ├── storage/                   #   SQLite connection manager, WAL migrations v1–v9, helpers
    │   ├── behaviour_nn/              #   Schema, dataset, PyTorch MLP, trainer, eval, inference, sim/, bandits/
    │   ├── cognitive/                 #   LLMProvider adapters, router, prompt builder, resilience, SSE cancel
    │   ├── memory/                    #   5-type memory manager (short-term, episodic, semantic, pref, procedural)
    │   ├── personality/               #   8D PersonalityProfile, starter presets, prompt translator & engine
    │   ├── rag/                       #   Ingestion, parsers, chunker, PyTorch embedder, FTS5+vector RRF search, eval
    │   ├── learning/                  #   Rapid Learning engine, feedback classifier, policy deltas, rollback log
    │   ├── voice/                     #   STT/TTS provider adapters (`/v1/voice/transcribe`, `/v1/voice/synthesize`)
    │   ├── perception/                #   Metadata-only `PerceptionAuditStore` (`/v1/perception/audit`)
    │   ├── security/                  #   Risk-tier policy gate, allowlists, HMAC approval tokens, audit
    │   ├── tools/                     #   Tool registry, Pydantic schemas, sandboxed built-in executors
    │   └── agents/                    #   TaskManager, Planner, TaskStateMachine, Verifier, Reporter, ExecutionEngine
    └── tests/                         # [Phase 3+] pytest suites (unit, mock LLM, memory, RAG, safety gates)
```

---

## Directory Responsibilities & Phase Introduction

### Phase 1 (Immediate Implementation Target When Approved)
- `Package.swift`, `README.md`, `scripts/bundle-app.sh`, `scripts/run-dev.sh`, `scripts/verify.sh`
- `Resources/Info.plist.template`, `Resources/Assets/`
- `Sources/EchoApp/`, `Sources/EchoPresence/`, `Sources/EchoPlatform/` (display, cursor, settings only)
- `Tests/EchoPresenceTests/`, `Tests/EchoPlatformTests/`

### Phase 2
- `Sources/EchoBehaviour/` (Behaviour Engine, Internal State, interruption stack, telemetry emitter)
- `Tests/EchoBehaviourTests/`
- `Resources/Config/` (default behaviour/personality baseline config)

### Phase 3
- `Sources/EchoBridge/` & `Tests/EchoBridgeTests/`
- `backend/` (`pyproject.toml`, `echo_core/server/`, `echo_core/storage/`, `echo_core/behaviour_nn/`, `backend/tests/`)

### Phases 4–8 (Added Incrementally)
- **Phase 4:** `echo_core/cognitive/`, `echo_core/memory/`, `echo_core/personality/`
- **Phase 5:** `echo_core/rag/`, `echo_core/learning/`
- **Phase 6:** `EchoPlatform/Voice/` + optional `echo_core/voice/`
- **Phase 7:** `EchoPlatform/Perception/` + `EchoPlatform/Security/` + `echo_core/perception/` + `echo_core/security/`
- **Phase 8:** `echo_core/tools/` + `echo_core/agents/`

---

## Runtime Data Layout (Outside Repository)

All mutable user data, databases, sockets, logs, and trained personal checkpoints live in standard macOS Application Support rather than polluting the source tree:

```text
~/Library/Application Support/ECHO/
├── db/
│   └── echo.db           # SQLite WAL (v1–v9): memory, RAG FTS5+vectors, learning_events, tasks, tool_audit, telemetry
├── models/               # Archived / fine-tuned Behaviour NN bundles
├── run/
│   └── echo.sock         # chmod 0600 Unix Domain Socket (ephemeral per run, 0700 parent dir)
└── logs/                 # chmod 0700 / 0600 rotating structured logs (redacted of secrets/PII)
```

Secrets (LLM API keys, optional speech API keys) live exclusively in **macOS Keychain**, never in JSON/SQLite files.
