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
├── Tests/                             # [Phase 1+] Swift Testing suites (using Testing.framework, no XCTest)
│   ├── EchoPresenceTests/             #   [Phase 1] Display clamping, hit-testing, kinematics, animation state tests
│   ├── EchoPlatformTests/             #   [Phase 1+] Settings serialization, permission policy checks
│   ├── EchoBehaviourTests/            #   [Phase 2] Behaviour priority, hysteresis, internal state bounds tests
│   └── EchoBridgeTests/               #   [Phase 3] IPC serialization, timeout, fallback & restart tests
└── backend/                           # [Phase 3+] Isolated Python 3.11+ AI backend (echo_core)
    ├── pyproject.toml                 #   uv/pip dependencies, Ruff/pytest config
    ├── echo_core/
    │   ├── server/                    #   [Phase 3] FastAPI app, UDS runner, health, WS /v1/events, parent watchdog
    │   ├── storage/                   #   [Phase 3+] SQLite connection manager, WAL migrations, repository helpers
    │   ├── behaviour_nn/              #   [Phase 3] Feature schema, PyTorch MLP, dataset builder, trainer, eval, inference
    │   ├── models/                    #   [Phase 3] Versioned NN checkpoints & manifests (or top-level App Support ref)
    │   ├── cognitive/                 #   [Phase 4] LLMProvider adapters, router, prompt builder, streaming controller
    │   ├── memory/                    #   [Phase 4] 5-tier memory manager (short-term, episodic, semantic, pref, procedural)
    │   ├── personality/               #   [Phase 4] Personality trait profiles, style prompt & behaviour prior export
    │   ├── rag/                       #   [Phase 5] Ingestion, parsers, chunker, embedder, FTS5+vector hybrid search
    │   ├── learning/                  #   [Phase 5] Rapid Learning engine, feedback classifier, policy deltas, rollback log
    │   ├── voice/                     #   [Phase 6] Optional Python STT/TTS provider adapters
    │   ├── perception/                #   [Phase 7] Sanitized context normalization & vision prompt helpers
    │   ├── security/                  #   [Phase 7–8] Risk-tier policy gate, allowlists, token verification, audit
    │   ├── tools/                     #   [Phase 8] Tool registry, Pydantic schemas, sandboxed executors
    │   └── agents/                    #   [Phase 8] TaskManager, Planner, TaskStateMachine, Verifier, Reporter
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
├── config/               # User preferences, personality profile, allowlists
├── db/
│   ├── echo.db           # SQLite WAL: memory, learning_events, tasks, tool_audit, telemetry
│   └── rag.db            # SQLite WAL + FTS5 + vector index data
├── models/               # Active & archived Behaviour NN bundles (vX.Y.Z/)
├── run/
│   └── echo.sock         # chmod 0600 Unix Domain Socket (ephemeral per run)
└── logs/                 # Rotating structured logs (redacted of secrets/PII)
```

Secrets (LLM API keys, optional speech API keys) live exclusively in **macOS Keychain**, never in JSON/SQLite files.
