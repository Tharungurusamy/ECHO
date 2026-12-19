# ECHO — Project Master Control Document

> **Operating Policy:** Single-Agent Operating Policy (`ECHO Principal Agent` / `echo_principal_engineer`; zero second agent, zero parallel/background coding agents, zero Swarm).  
> **Source of Truth Priority:** `(1) Actual repository state -> (2) Verified tests & build results -> (3) Approved architecture decisions -> (4) Verified milestone reports -> (5) Session records & discussion summaries`.  
> **Last Verified Baseline (`2026-12-19`):** **`PHASE-A`–`PHASE-P` COMPLETED (`73/73` = `100.0%`, `v1.0`) + Complete Deep Learning Stack `DL-1`–`DL-4` + Full `V2.1`–`V2.6` Release (`ADR-073`–`ADR-091`)** — Multi-engine AI + failover, idle-stall streaming, text-first replies, SSRF-hardened free Wikipedia & Internet research (`web.*`), Approval-gated Project & Game Builder (`fs.write_file`, `project.create`), Interactive VS-Code-style Expandable Workspace (`860x600` Folder Explorer + Inline Editor + Embedded `WKWebView` Game/HTML Preview + `"Ask ECHO to edit…"` + Sandboxed `code.run` Console, `tools=13`), Opt-in Idle DL Replay Scheduler + History UI (`/v1/dl/continual/history`), Launch at Login + character/chat polish + `dist/ECHO-macOS.dmg` (`5.0M`), **`256/256` Swift tests (`59` suites in `27.636s` sequential `--no-parallel`, `0` warnings)** · **`141/141` `pytest` (`60.80s`)** · Ruff **`All checks passed!`** · **`CODESIGN_STRICT_OK`** · **`BOUNDARY_CLEAN`**.

---

## 1. Documentation Directory Map (`Documentation/`)

| Artifact | Purpose |
| :--- | :--- |
| [`PROJECT_MASTER.md`](PROJECT_MASTER.md) | Authoritative overview, baseline metrics, target architecture index, and governance rules. |
| [`ROADMAP.md`](ROADMAP.md) | 16-phase / 64-milestone dependency roadmap (`PHASE-A`–`PHASE-P`) and completion statuses. |
| [`ARCHITECTURE.md`](ARCHITECTURE.md) | Dual-runtime (`Echo.app` Swift 6 + `echo_core` Python 3.12) modules, IPC, and storage boundaries. |
| [`DECISION_LOG.md`](DECISION_LOG.md) | Chronological architectural and engineering decision registry (`ADR-001`–`ADR-091`). |
| [`CHANGELOG.md`](CHANGELOG.md) | Verified milestone changelog recording only tested and inspected implementations. |
| [`BUG_TRACKER.md`](BUG_TRACKER.md) | Observed defects, root causes, regressions, and verified resolutions. |
| [`TEST_HISTORY.md`](TEST_HISTORY.md) | Chronological build, Swift Testing, Ruff, pytest, codesign, and live smoke verification history. |
| [`PRIVACY_RULES.md`](PRIVACY_RULES.md) | Non-negotiable TCC, Keychain, offline desktop, redaction, and filesystem/UDS rules. |
| [`SESSION_LOG/`](SESSION_LOG/2026-12-06_Session_36_G4_H1_and_Knowledge_System.md) | Chronological engineering session records including lessons learned and failed attempts. |
| [`MILESTONE_REPORTS/`](MILESTONE_REPORTS/H1_SQLite_Memory_Schema_5_Types.md) | Verified milestone completion reports. |
| [`HANDOVER/`](HANDOVER/LATEST_HANDOVER.md) | Session handover baseline & reconciliation checklist for the next sequential task. |

> Historical pre-`Documentation/` detailed archives remain intact inside [`docs/README.md`](../docs/README.md).

---

## 2. Active System Modules (Verified on Disk)

- **Swift (`Package.swift`, Swift `6.3.3` CLT):**
  - `Sources/EchoPlatform/` — macOS Keychain, Secret Redaction & Perception Security Gate (`Security/{KeychainStore.swift,SecretRedactor.swift,PerceptionGate.swift}`), Tier 0/1/2 Perception (`Perception/{AppContextProvider.swift,AXContextReader.swift,ScreenCaptureProvider.swift}`, `ApplicationServices` + `CoreGraphics` + `ScreenCaptureKit` single-shot + `Vision` local OCR), and isolated Voice primitives (`Voice/{AudioPermissionManager.swift,AudioSessionEngine.swift,PushToTalkHotkey.swift,STTProvider.swift,TTSProvider.swift,AudioEnvelopeTracker.swift,AudioRouteMonitor.swift}`, zero UI/network).
  - `Sources/EchoBehaviour/` — Pure Swift (`Foundation` + `CoreGraphics` only) 4-stage arbiter, 6-variable homeostatic `InternalState` + `0600` `InternalStateCheckpointStore`, utility scorer, 32-feature encoder, JSONL telemetry, config loader, `ImplicitFeedbackDetector`, clamped `BehaviourPolicyDelta` / `BehaviourPolicyDeltaStore`, and `PersonalityBehaviourPriors`.
  - `Sources/EchoPresence/` — AppKit borderless `NSPanel`, SpriteKit renderer/rig/6-channel animation (`CharacterAnimationCoordinator`), `CADisplayLink` movement, pointer interaction, `EchoBehaviorController` (checkpoint restore/shutdown persistence & personality baseline sync), passive context, coarse activity/typing recency, personality/emotion, local SQLite `v3` memory store, persisted `SettingsStore`.
  - `Sources/EchoBridge/` — POSIX `AF_UNIX` UDS HTTP/1.1 + SSE + RFC 6455 WS client (`UDSClient`), `@MainActor SidecarSupervisor`, `RemoteNNScoreProvider` (`25 ms` timeout).
  - `Sources/EchoApp/` — `AppDelegate`, `StatusBarController` (`"Ask ECHO…"` `⌘K`, `"What ECHO Learned…"`, `"Personality & Style…"`), lazy floating `ChatPopoverController`/`ChatPopoverViewModel`/`ChatPopoverView`, lazy `SettingsWindowController`, lazy `BehaviourInspectorWindowController`, lazy `MemoryInspectorWindowController`, lazy `KnowledgeCollectionsWindowController`, lazy `LearningHistoryWindowController`/`LearningHistoryViewModel`/`LearningHistoryView`, lazy `PersonalitySettingsWindowController`/`PersonalitySettingsViewModel`/`PersonalitySettingsView`.
- **Python Backend (`backend/`, isolated `uv` `3.12.16`, SQLite `3.54.1` with FTS5):**
  - `backend/echo_core/config.py`, `logging_utils.py`, `storage/sqlite.py` (`v1` telemetry + `v2` 5-type memory + `v3` RAG sources/chunks + `v4` `rag_chunks_fts`/`rag_chunk_vectors` + `v5` `learning_events` + `v6` `behaviour_policy_deltas` + `v7` `personality_state`).
  - `backend/echo_core/personality/{__init__.py,types.py,presets.py,translator.py,engine.py}` — 8D `PersonalityProfile`, 5 starter presets, `PersonalityPromptTranslator`, and `PersonalityEngine`.
  - `backend/echo_core/memory/{types.py,repository.py,short_term.py,preferences.py,extractor.py,procedural.py,recall.py}` — 5-type ACID memory store, `ShortTermMemory`, `PreferenceMemory`, `MemoryExtractor`, `ProceduralMemory`, `MemoryRecallEngine`.
  - `backend/echo_core/rag/{__init__.py,types.py,normalizer.py,parsers.py,chunker.py,registry.py,embedder.py,dual_index.py,retriever.py,citations.py,router.py,evaluation.py}` — Offline ingestion, `.md`/`.txt`/`.pdf` parsers, structure chunker, deterministic PyTorch `LocalEmbedder`, `SQLiteVectorIndex`, `DualIndexStore`, `HybridRetriever` RRF/MMR, `RAGContextPacker`, `RagQueryRouter`, `RagEvaluator`, clickable `file://` citations.
  - `backend/echo_core/learning/{__init__.py,types.py,store.py,interpreter.py,policy.py}` — Rapid Learning `FeedbackEvent`, SQLite `v5`/`v6` `LearningAuditStore`, hybrid `FeedbackInterpreter`, and bounded `PolicyDeltaEngine`.
  - `backend/echo_core/behaviour_nn/` — Frozen `v1` 32-feature schema, PyTorch MLP (`10,346` params, `v0.1.0`), `/v1/behaviour/score`.
  - `backend/echo_core/cognitive/` — `LLMProvider`, `OpenAICompatibleProvider`, `ModelTierRouter`, `PromptAssembler`, `resilience.py` (`RetryPolicy`, `<200 ms` cancel).
  - `backend/echo_core/server/` — FastAPI/Uvicorn over pre-chmod `0600` `echo.sock` + async `--ppid` watchdog.

---

## 3. Next Sequential Task Awaiting Approval

- **All Planned `V2.1`–`V2.6` Stages (`ADR-083`–`ADR-091`) COMPLETED & VERIFIED (`dist/ECHO-macOS.dmg` ready).** Any further enhancements require a new explicit user request.
