# ECHO — Verified Changelog

> Entries are added only after verification completes (`./scripts/verify.sh`, static checks, codesign, and smoke tests). Historical details through `G4` remain preserved in [`docs/CHANGELOG.md`](../docs/CHANGELOG.md).

---

## Post-v1.0 V2.4 — Workspace Folder Browser, Inline File Editor & Sandboxed Run Console (`2026-12-18`)
- **Added:** `backend/echo_core/tools/code_runner.py` (`run_sandboxed_code`, `list_directory_tree`, non-shell `python3 -I`/`node`/`swift` isolation, secret scrubbing & timeout kill) and `backend/tests/test_v2_4_workspace_editor_and_runner.py`.
- **Modified:** Registered `fs.list_tree` (`READ_ONLY`) & `code.run` (`GUI_AUTOMATION`, `tools=13`) across `builtin.py`, `tools/__init__.py`, `planner.py`, and `reporter.py`; added step `output` decoding on `BridgeAgentTaskStepResponse` (`BridgeDTOs.swift`); upgraded Workspace (`820x590`, folder open, inline `TextEditor`, Save/Run toolbar, collapsible Console) across `ChatWorkspaceSupport.swift`, `ChatPopoverController.swift`, `ChatPopoverViewModel.swift`, `ChatPopoverView.swift`, and `AppDelegate.swift`; added tests in `test_builtin_tools_and_scenario_f.py`, `test_v2_2b_web_research.py`, and `EchoAppLaptopActionTests.swift` (`ADR-089`).
- **Verified:** `./scripts/verify.sh` passed (`BOUNDARY_CLEAN`, `254/254` Swift tests in `59` suites `27.177s`, `0` Swift warnings, Ruff clean, `138/138` `pytest` `60.49s`, `CODESIGN_STRICT_OK`); `./scripts/package-dmg.sh` built & verified `dist/ECHO-macOS.dmg` (`4.8M`); live `dist/Echo.app` (`PID 18242`, sidecar `PID 18244`) healthy (`0600` `echo.sock`, `tools=13`).

## Post-v1.0 V2.3 — Visual Polish, Launch at Login & Standalone `.dmg` (`2026-12-18`)
- **Added:** `Sources/EchoPlatform/System/LaunchAtLoginManager.swift` (`SMAppServiceLaunchAtLoginManager`, `InMemoryLaunchAtLoginManager`) and `scripts/package-dmg.sh` (`dist/ECHO-macOS.dmg`).
- **Modified:** Linked `ServiceManagement` on `EchoPlatform` (`Package.swift`); wired **"Launch ECHO at Login"** (`SettingsViewModel.swift`, `SettingsView.swift`, `AppDelegate.swift`); added visor/eye glow (`CharacterHeadNode.swift`) + chat bubble gradient polish (`ChatPopoverView.swift`); added Swift tests (`EchoAppLaptopActionTests.swift`) (`ADR-088`).
- **Verified:** `./scripts/verify.sh` passed (`BOUNDARY_CLEAN`, `253/253` Swift tests in `59` suites `30.579s`, `0` Swift warnings, Ruff clean, `137/137` `pytest` `60.11s`, `CODESIGN_STRICT_OK`); `./scripts/package-dmg.sh` built & verified `dist/ECHO-macOS.dmg` (`4.7M`); live `dist/Echo.app` (`PID 16571`) healthy (`0600` `echo.sock`, `tools=11`).

## Post-v1.0 V2.2D — Interactive VS-Code-Style Expandable Workspace Panel (`2026-12-18`)
- **Added:** `Sources/EchoApp/UI/ChatWorkspaceSupport.swift` (`ChatMessageSegment`, `WorkspaceFileEntry`, `ChatWorkspaceParser` streaming Markdown/code parser & Explorer scanner).
- **Modified:** Added `expandedWorkspaceSize` (`780x580`) + screen-clamped resizing (`ChatPopoverController.swift`), Workspace Explorer toggle + Copy/Save/VS Code actions + preview (`ChatPopoverViewModel.swift`), `235pt` collapsible Explorer sidebar + Markdown rendering + dark Code Cards (`ChatPopoverView.swift`), ApprovalSheet-gated `saveSnippetHandler` & `openInVSCodeHandler` (`AppDelegate.swift`), and unit/UI tests (`EchoAppLaptopActionTests.swift`) (`ADR-087`).
- **Verified:** `./scripts/verify.sh` passed (`BOUNDARY_CLEAN`, `252/252` Swift tests in `59` suites `26.710s`, `0` Swift warnings, Ruff clean, `137/137` `pytest` `60.17s`, `CODESIGN_STRICT_OK`); live `dist/Echo.app` (`PID 15463`) verified `0600` `echo.sock` and `/v1/health` `ok` (`tools=11`).

## Post-v1.0 V2.2C — Project & Game File Builder (`fs.write_file`, `project.create`) & Auto-Launch (`2026-12-18`)
- **Added:** `backend/echo_core/tools/project_builder.py` (traversal/extension validation, atomic UTF-8 writes, LLM + curated HTML5 game/app bundles) and `backend/tests/test_v2_2c_project_builder.py`.
- **Modified:** Registered Tier-2 `fs.write_file` & `project.create` (`builtin.py`, `tools/__init__.py`, `app.py`, `tools=11`) with approval gating, Verifier post-conditions, and auto-launch; added `_sanitize_execution_args` preserving multiline payloads (`store.py`); wired project generation & reporting (`planner.py`, `reporter.py`); wired imperative build detection & bounded approval view (`ChatPopoverViewModel.swift`, `ChatPopoverView.swift`, `ApprovalSheetView.swift`, `test_builtin_tools_and_scenario_f.py`, `test_v2_2b_web_research.py`, `EchoAppLaptopActionTests.swift`) (`ADR-086`).
- **Verified:** `./scripts/verify.sh` passed (`BOUNDARY_CLEAN`, `251/251` Swift tests in `59` suites `26.463s`, `0` Swift warnings, Ruff clean, `137/137` `pytest` `61.10s`, `CODESIGN_STRICT_OK`); live `dist/Echo.app` (`PID 13357`) verified `tools=11`.

## Post-v1.0 V2.2B — Free Wikipedia & SSRF-Hardened Internet Research (`2026-12-18`)
- **Added:** `backend/echo_core/tools/web_research.py` (`WebResearchClient`, `validate_public_web_url`, MediaWiki/DuckDuckGo/HTML page extractors, `decide_chat_web_research`) and `backend/tests/test_v2_2b_web_research.py`.
- **Modified:** Added `allow_public_web_read` + `validate_public_url` (`gate.py`); registered Tier-0 `web.wikipedia`, `web.search`, and `web.fetch_page` (`builtin.py`, `tools/__init__.py`, `tools=9`); added fast-path planning & formatting (`planner.py`, `reporter.py`); wired `/v1/cognitive/chat` live web grounding + clickable `https://` citations across `schemas.py`, `app.py`, `EchoSettings.swift`, `BridgeDTOs.swift`, `SettingsView.swift`, `ChatPopoverViewModel.swift`, `ChatPopoverView.swift`, `AppDelegate.swift`, `test_builtin_tools_and_scenario_f.py`, and `EchoAppLaptopActionTests.swift` (`ADR-085`).
- **Verified:** `./scripts/verify.sh` passed (`BOUNDARY_CLEAN`, `250/250` Swift tests in `59` suites `26.296s`, `0` Swift warnings, Ruff clean, `134/134` `pytest` `60.04s`, `CODESIGN_STRICT_OK`); live `dist/Echo.app` (`PID 12481`) verified `tools=9` and live Wikipedia/web lookups cleanly.

## Post-v1.0 V2.2A — Multi-Engine AI Routing, Long-Chat Idle-Stall Streaming & Text-First Defaults (`2026-12-18`)
- **Added:** `backend/tests/test_v2_2a_multi_engine_and_resilience.py` testing custom endpoint config, 503 primary -> fallback failover, 12-turn sliding memory cap, and idle-stall chunk streaming.
- **Modified:** Added `ProviderKind.CUSTOM` (`custom`), `fallback_provider` pre-first-token failover, idle-stall chunk timeouts, explicit `httpx.Timeout`, and `short_term_memory.to_chat_messages(..., limit=12)` (`types.py`, `openai_compatible.py`, `resilience.py`, `router.py`, `schemas.py`, `app.py`); added `.custom`, `supportsOptionalAPIKey`, `llmCustomBaseURL`, `llmFallbackProviderId`, `isAutoReadRepliesEnabled = false`, endpoint presets, fallback picker, `120.0s` UDS timeout, and TTS gate (`KeychainStore.swift`, `EchoSettings.swift`, `BridgeDTOs.swift`, `UDSClient.swift`, `SettingsViewModel.swift`, `SettingsView.swift`, `AppDelegate.swift`, `EchoAppLaptopActionTests.swift`, `EchoAppL3Tests.swift`) (`ADR-084`).
- **Verified:** `./scripts/verify.sh` passed (`BOUNDARY_CLEAN`, `249/249` Swift tests in `26.980s`, `0` warnings, Ruff clean, `131/131` `pytest` in `59.90s`, `CODESIGN_STRICT_OK`); live `dist/Echo.app` (`PID 10348`, `0600` `echo.sock`) verified `/v1/health` and `POST /v1/cognitive/config` (`custom` + `ollama_local` fallback).

## Post-v1.0 V2.1 — Deep Learning Control Panel in `BehaviourInspector` (`2026-12-18`)
- **Modified:** Added typed JSON helpers (`BridgeDTOs.swift`), `runDLBenchNow()` / `runContinualLearningNow()` (`BehaviourInspectorViewModel.swift`), Section 9 **Deep Learning Stack (`DL-1–DL-4`)** (`BehaviourInspectorView.swift`), live UDS handlers (`AppDelegate.swift`), and unit tests (`EchoAppLaptopActionTests.swift`) (`ADR-083`).
- **Verified:** `./scripts/verify.sh` passed (`BOUNDARY_CLEAN`, `248/248` Swift tests in `26.515s`, `0` warnings, Ruff clean, `129/129` `pytest` in `59.85s`, `CODESIGN_STRICT_OK`); live `Echo.app` (`PID 8710`) healthy.

## Post-v1.0 Stage DL-4 — Continual Replay Learning & Offline DL Bench (`2026-12-17`)
- **Added:** `backend/echo_core/evaluation/{__init__.py,dl_bench.py}` (`run_deep_learning_bench`), `backend/echo_core/learning/continual.py` (`ContinualLearningCoordinator` with bounded `NeuralUCBBandit` adaptation & `>=80%`-anchor rehearsal fine-tuning + safety/golden/latency non-regression gates), and `backend/tests/test_dl4_continual_learning_and_bench.py`.
- **Modified:** Exported `ContinualLearningCoordinator` (`learning/__init__.py`); added `GET /v1/dl/bench` & `POST /v1/dl/continual/run` with hot-reload (`schemas.py`, `app.py`); added `BridgeDLBenchResponse`, `BridgeDLContinualRequest`/`Response`, `fetchDLBenchmark`, `runContinualLearning` (`BridgeDTOs.swift`, `UDSClient.swift`) + Swift Codable tests (`EchoAppLaptopActionTests.swift`) (`ADR-082`).
- **Verified:** Unified DL bench `all_gates_passed = true` (`0.955s` live / `1.024s` CLI); `./scripts/verify.sh` passed (`BOUNDARY_CLEAN`, `247/247` Swift tests in `26.608s`, `0` warnings, Ruff clean, `129/129` `pytest` in `59.85s`, `CODESIGN_STRICT_OK`); live `Echo.app` (`PID 6977`) verified `/v1/dl/bench` & `/v1/dl/continual/run`.

## Post-v1.0 Stage DL-3 — Fast Neural Intent, Tool & Slot Router (`2026-12-17`)
- **Added:** `backend/echo_core/routing/{__init__.py,corpus.py,model.py,slots.py,bundle.py,service.py,train_dl3.py}` (`15,600` train / `1,800` val / `32` golden utterances, `1,736,775`-param PyTorch multi-task `NeuralIntentRouterNet`, allowlist-strict slot & follow-up resolver, SHA-256 verified bundle loader) and `backend/tests/test_dl3_neural_intent_router.py`.
- **Modified:** Wired `NeuralRouterService` into `Planner` (`planner.py`), `RagQueryRouter` (`rag/router.py`), `POST /v1/routing/classify` + `/v1/health` (`schemas.py`, `app.py`), `EchoBridge` (`BridgeDTOs.swift`, `UDSClient.swift`), `ChatPopoverViewModel.swift` & `AppDelegate.swift`, plus Swift tests in `EchoAppLaptopActionTests.swift` (`ADR-081`).
- **Verified:** Promoted `models/router/v1.0.0/` (`94.61%` val intent acc vs `23.5%` baseline, Desktop F1 `0.9529` vs `0.3701`, `100%` golden / `100%` safety, `0.2343 ms` mean / `0.2687 ms` p95); `./scripts/verify.sh` passed (`BOUNDARY_CLEAN`, `246/246` Swift tests in `26.555s`, `0` warnings, Ruff clean, `128/128` `pytest` in `47.74s`, `CODESIGN_STRICT_OK`); live `Echo.app` (`PID 6047`) verified `/v1/routing/classify`.

## Post-v1.0 Stage DL-2 — Neural RAG Bi-Encoder & Cross-Encoder Reranker (`2026-12-17`)
- **Added:** `backend/echo_core/rag/corpus.py` (`build_semantic_retrieval_corpus`, `10,000` train / `1,400` val triplets), `backend/echo_core/rag/neural_models.py` (`NeuralSemanticBiEncoder`, `NeuralCrossEncoderReranker`, SHA-256 bundle verify/save), `backend/echo_core/rag/train_dl2.py`, and `backend/tests/test_dl2_neural_rag_and_corpus.py`.
- **Modified:** Added optional `RerankerBackend` reranking to `HybridRetriever` (`retriever.py`), exported Stage `DL-2` APIs in `rag/__init__.py`, and wired auto-loading + `reindex_missing()` into `server/app.py` (`ADR-080`).
- **Verified:** Promoted `models/rag/v1.0.0/` (`100%` val pair accuracy on both Bi-Encoder & Cross-Encoder, `Recall@5 = 0.9583` vs `0.7500` baseline, `MRR = 0.8090` vs `0.5069` baseline); `./scripts/verify.sh` passed (`BOUNDARY_CLEAN`, `244/244` Swift tests in `26.552s`, `0` warnings, Ruff clean, `125/125` `pytest` in `41.58s`, `CODESIGN_STRICT_OK`); live `Echo.app` (`PID 4697`) healthy.

## Post-v1.0 Stage DL-1 — `BehaviourSequenceNet v0.3.0`, 29K+ Corpus & `NeuralUCB` (`2026-12-17`)
- **Added:** `backend/echo_core/behaviour_nn/corpus.py` (`build_rich_behaviour_corpus`), `backend/echo_core/behaviour_nn/bandits/neural_ucb.py` (`NeuralUCBBandit`), `backend/echo_core/behaviour_nn/train_dl1.py`, and `backend/tests/test_dl1_sequence_model_and_corpus.py`.
- **Modified:** Added `BehaviourSequenceNet` (`GRU + Causal 4-Head Attention`) in `model.py`, joint sequence/value trainer `train_sequence_behaviour_model` in `train.py`, polymorphic eval in `eval.py`, `model_kind="sequence"` manifest & verification in `bundle.py`, and sliding `T=16` sequence inference in `service.py` (`ADR-079`).
- **Verified:** Promoted `BehaviourSequenceNet v0.3.0` (`24,204` train / `5,444` val frames + `8,816` train sequences: `94.54%` val top-1 vs `56.41%` `v0.2.0`, `99.82%` top-3, `ECE 0.00648`, `100%` golden / `0` safety violations, `0.0877 ms` single / `0.2326 ms` seq) + `NeuralUCB v0.3.0`; `./scripts/verify.sh` passed (`BOUNDARY_CLEAN`, `244/244` Swift tests in `26.784s`, `0` warnings, Ruff clean, `121/121` `pytest` in `15.59s`, `CODESIGN_STRICT_OK`); live `Echo.app` (`PID 3690`) verified `behaviour_nn version=v0.3.0`.

## Post-v1.0 — Chat Popover Remodel & Smart App Routing (`2026-12-16`)
- **Modified:** Remodeled `ChatPopoverView.swift` & `ChatPopoverController.swift` (`380x460`, Chat/`⚡ Action On` toggle pill, starter chips, `isActionTurn` progress badges, pill composer); expanded `DEFAULT_ALLOWED_APPS` (38 consumer apps) + `resolve_allowed_app_name` typo/alias resolution (`builtin.py`); added direct app planning (`planner.py`); added `"open it"` follow-up & typo detection (`ChatPopoverViewModel.swift`) and anti-hallucination chat prompt (`AppDelegate.swift`) (`ADR-078`).
- **Verified:** `./scripts/verify.sh` passed (`BOUNDARY_CLEAN`, `244/244` Swift tests in `27.321s`, `0` warnings, Ruff clean, `117/117` `pytest` in `12.94s`, `CODESIGN_STRICT_OK`); relaunched live `Echo.app` (`PID 76922`, `ok ollama_local ready`).

## Post-v1.0 — Conversational UX Polish & Approval Layering (`2026-12-16`)
- **Modified:** Warmed conversational system prompts (`prompt.py`, `AppDelegate.swift`), added `AppDelegate.formatHumanAgentOutcome` to format desktop action replies naturally, skipped hidden macOS dotfiles in `builtin.py` (`_handle_fs_search`), set `ApprovalSheetWindowController` window level to `.modalPanel`, and skipped `/v1/cognitive/chat/cancel` for `"agent_"` tasks (`ChatPopoverViewModel.swift`) (`ADR-077`).
- **Verified:** `./scripts/verify.sh` passed (`BOUNDARY_CLEAN`, `244/244` Swift tests in `26.499s`, `0` warnings, Ruff clean, `116/116` `pytest` in `12.92s`, `CODESIGN_STRICT_OK`); relaunched live `Echo.app` via `./scripts/run-dev.sh`.

## Post-v1.0 — Live Laptop Interaction Bridge (`2026-12-16`)
- **Added:** `SecurityPolicyConfig.default_desktop()` (`gate.py`), `backend/tests/test_laptop_interaction_wiring.py`, and `Tests/EchoAppTests/EchoAppLaptopActionTests.swift`.
- **Modified:** Wired `default_desktop()` into `runtime.py`; added runtime allowlists & balanced JSON parsing to `planner.py`; enriched step summaries in `reporter.py`; added ⚡ Action Mode & safe user-intent desktop action routing in `ChatPopoverViewModel.swift`, `ChatPopoverView.swift`, and `AppDelegate.swift` (`ADR-076`).
- **Verified:** `./scripts/verify.sh` passed (`BOUNDARY_CLEAN`, `242/242` Swift tests in `26.562s`, `0` warnings, Ruff clean, `115/115` `pytest` in `13.23s`, `CODESIGN_STRICT_OK`); live `Echo.app` verified local Ollama `fs.search` on `$HOME/Desktop` and blocked `~/.ssh/id_rsa` (`protected_system_path`).

## Post-v1.0 Stage 3 — `qwen2.5:14b` Reasoning, On-Device Voice & FIFO Sync (`2026-12-16`)
- **Modified:** Wired `qwen2.5:14b` as Ollama default `reasoning` tier (`KeychainStore.swift`, `EchoSettings.swift`, `types.py`, `EchoAppTests.swift`), serialized `AppDelegate.syncCognitiveConfigToSidecar` via `pendingCognitiveSyncTask`, and added on-device voice privacy caption in `SettingsView.swift` (`ADR-075`).
- **Verified:** Pulled `qwen2.5:14b` (`9.0 GB`), confirmed `ON_DEVICE_STT: true` & `180` macOS voices; `./scripts/verify.sh` passed (`BOUNDARY_CLEAN`, `240/240` Swift tests in `26.920s`, `0` warnings, Ruff clean, `113/113` `pytest` in `13.06s`, `CODESIGN_STRICT_OK`); live `Echo.app` streamed `qwen2.5:14b` reasoning (`"Reasoning model live, confirmed."`, `5031.91 ms`).

## Post-v1.0 Stage 2 — Ollama Teacher Distillation & `BehaviourMLP v0.2.0` (`2026-12-16`)
- **Added:** `backend/echo_core/behaviour_nn/distill.py` (`OllamaBehaviourTeacher`, `collect_replay_teacher_samples`, `build_distilled_dataset_bundle`, `retrain_and_promote_bundle`, CLI entrypoint) and `backend/tests/test_ollama_teacher_and_retraining.py`.
- **Modified:** Updated `bundle.py` & `service.py` to auto-select highest verified semver bundle under `config.models_dir/behaviour/` while keeping shipped `v0.1.0` immutable; re-exported APIs in `__init__.py` (`ADR-074`).
- **Verified:** Live `qwen2.5:7b` distillation promoted `BehaviourMLP v0.2.0` (`99.375%` val top-1, `93.75%` golden top-1, `ECE 0.010276`); `./scripts/verify.sh` passed (`BOUNDARY_CLEAN`, `240/240` Swift tests in `27.529s`, `0` warnings, Ruff clean, `113/113` `pytest` in `13.55s`, `CODESIGN_STRICT_OK`); live `Echo.app` `/v1/health` verified `behaviour_nn version=v0.2.0`.

## Post-v1.0 — Keyless Local Ollama Default (`qwen2.5:7b`, `2026-12-16`)
- **Modified:** Switched clean-launch cognitive defaults to `ollama_local` (`qwen2.5:7b` for both `fast` and `reasoning` @ `http://127.0.0.1:11434/v1`) across `EchoSettings.swift`, `KeychainStore.swift`, `SettingsViewModel.swift`, `SettingsView.swift`, `AppDelegate.swift`, and `backend/echo_core/cognitive/types.py`; updated `Tests/EchoAppTests/EchoAppTests.swift` for keyless `.ollamaLocal` sync and cloud Keychain tests (`ADR-073`).
- **Verified:** Installed macOS `Ollama 0.40.22` + pulled `qwen2.5:7b`; `./scripts/verify.sh` passed (`BOUNDARY_CLEAN`, `240/240` Swift tests across `58` suites in `26.817s`, `0` Swift warnings, Ruff `All checks passed!`, `112/112` `pytest` in `12.68s`, `Build of product 'EchoApp' complete! (5.10s)`, `CODESIGN_STRICT_OK`); live `dist/Echo.app` verified Ollama health (`network_verified`, `has_api_key=false`), SSE chat (`1976.98 ms`), structured extraction, `ZERO_ORPHANS`, `LOGS_SECRET_FREE`.

## `PHASE-P` Milestone `P4` & Release Sign-Off — UI/Behaviour Polish, Documentation Sync & Final Review (`2026-12-16`)
- **Modified:** `Sources/EchoApp/UI/ChatPopoverController.swift` (`isFloatingPanel = true`, `hidesOnDeactivate = false`), `Sources/EchoApp/UI/StatusBarController.swift` (mode/visibility tooltip clarity), `Tests/EchoAppTests/EchoAppTests.swift`, `README.md`, `docs/*`, and `Documentation/*`.
- **Verified:** Clean `./scripts/verify.sh` (`BOUNDARY_CLEAN`, `240/240` Swift tests across `58` suites in `27.098s`, `0` Swift warnings, Ruff `All checks passed!`, `112/112` `pytest` in `13.04s`, `Build of product 'EchoApp' complete! (4.66s)`, `CODESIGN_STRICT_OK`) + live `open -g -n "dist/Echo.app"` `0600` `echo.sock` `/v1/health` + `osascript` clean quit (`ZERO_ORPHANS`, `LOGS_SECRET_FREE`).

## `PHASE-P` Milestone `P3` — Privacy, Security & TCC Boundary Audit (`2026-12-16`)
- **Added:** `backend/tests/test_security_privacy_audit_p3.py` (`test_adversarial_prompt_injection_via_rag_and_perceived_text_blocked` & `test_uds_socket_and_runtime_directory_strict_permissions`), `Tests/EchoAppTests/EchoAppSecurityAuditP3Tests.swift` (`EchoAppSecurityAuditP3Tests`), and `P3` security summary in `docs/TESTING.md` (`Section 3.3`).
- **Audited:** Verified `0` `URLSession`/`NSPasteboard`/`CGEventTap`/`SCStream`, `AXUIElement`/single-shot `ScreenCaptureKit` confined to `Sources/EchoPlatform/Perception/` behind `PerceptionGate`/`PerceptionDenylist`/`SecretRedactor`, `0700` `Application Support/ECHO` & `logs/` (`APP_SUPPORT_SECRETS_NONE`), `0600` `echo.sock`, strictly 3 `Info.plist` keys, and clean parameterized SQL queries.

## `PHASE-P` Milestone `P2` — Apple Silicon M5 Profiling & Optimization (`2026-12-16`)
- **Added:** `backend/tests/test_m5_performance_and_soak.py` (`2` live UDS latency & `3,000`-tick `tracemalloc` soak tests) and `Tests/EchoAppTests/EchoAppPerformanceP2Tests.swift` (`2,400`-tick Swift hot-path latency & bounded telemetry suite); live M5 benchmarks in `docs/TESTING.md` (`Section 3.2`).
- **Modified:** Added XNU `.tolerance` coalescing on repeating timers (`EchoContextMonitor.swift`, `EchoActivityMonitor.swift`, `AppDelegate.swift`); demoted per-tick `shadow.behaviour_comparison` logging to `DEBUG` in `backend/echo_core/behaviour_nn/bandits/shadow.py`.

## `PHASE-P` Milestone `P1` — End-to-End Scenario Integration Suite (`A`–`H`) & Regression (`2026-12-12`)
- **Added:**
  - `backend/tests/test_scenarios_a_to_h_e2e.py` (`test_scenarios_a_through_h_end_to_end_cohesiveness` covering all 8 `DATA_FLOW.md` scenarios in one live session) and `Tests/EchoAppTests/EchoAppScenariosAtoHP1Tests.swift` (native Swift Scenarios `A`–`H` integration suite).
- **Modified:** `scripts/verify.sh` (added Stage 0 `BOUNDARY_CLEAN`, `--no-parallel` sequential Swift Testing execution, Ruff + `pytest -q`, and strict `codesign --verify --deep --strict dist/Echo.app`).

## `PHASE-O` Milestone `O3` & Phase Closure — Controlled Shadow-Mode & Opt-In Policy Integration (`2026-12-12`)
- **Added:**
  - `backend/echo_core/behaviour_nn/bandits/shadow.py` (`ShadowComparisonRecord`, `ShadowComparisonSummary`, `PolicyRoutedScoreResult`, `build_default_audited_bandit`, `ShadowPolicyScorer`), `Sources/EchoBehaviour/BehaviourScoringMode.swift` (`BehaviourScoringPolicyMode`, `BehaviourPolicyRoutingOptions`), `backend/tests/test_behaviour_shadow_and_optin.py` (`2` tests), and `Tests/EchoAppTests/EchoAppO3Tests.swift` (`2` tests).
- **Modified:** `backend/echo_core/behaviour_nn/bandits/__init__.py`, `backend/echo_core/server/{schemas.py,app.py}` (`policy_mode`/`shadow_mode` on `POST /v1/behaviour/score`, `GET /v1/behaviour/shadow`), `Sources/EchoPresence/Settings/EchoSettings.swift`, `Sources/EchoBridge/{BridgeDTOs.swift,RemoteNNScoreProvider.swift}`, `Sources/EchoApp/AppDelegate.swift`, and `Sources/EchoApp/UI/{SettingsViewModel.swift,SettingsView.swift}`.

## `PHASE-O` Milestone `O2` — Contextual Bandit / Offline RL Experiments & Safety Evaluation (`2026-12-12`)
- **Added:**
  - `backend/echo_core/behaviour_nn/bandits/{__init__.py,linucb.py,evaluator.py}` (`LinUCBConfig`, `BanditActionScore`, `DisjointLinUCBBandit`, `CounterfactualMetrics`, `BanditPolicyComparisonReport`, `OfflinePolicyEvaluator`).
  - `backend/tests/test_bandit_offline_eval_and_safety.py` (`2` offline counterfactual eval & reward-hacking stress tests).
- **Modified:** `backend/echo_core/behaviour_nn/__init__.py` (re-exporting bandit classes).

## `PHASE-O` Milestone `O1` — Desktop-Behaviour Simulator, Reward Spec & Replay Dataset Builder (`2026-12-12`)
- **Added:**
  - `backend/echo_core/behaviour_nn/sim/{__init__.py,reward.py,environment.py,replay.py}` (`RewardWeights`, `RewardObservation`, `RewardBreakdown`, `RewardFunction`, `ScenarioArchetype`, `DesktopSimState`, `feasible_actions_for_state`, `DesktopBehaviourSimulator`, `HeuristicBaselinePolicy`, `BaselineMLPPolicy`, `SimulationMetrics`, `ReplayTransition`, `ReplayDataset`, `ReplayDatasetBuilder`, `save_replay_jsonl`, `load_replay_jsonl`).
  - `backend/tests/test_behaviour_simulator_and_replay.py` (`3` determinism, baseline reproduction & replay builder tests).
- **Modified:** `backend/echo_core/behaviour_nn/__init__.py` (re-exporting core `sim` types).

## `PHASE-N` Milestone `N4` & Phase Closure — Initial Safe Tools & End-to-End Task Execution (`2026-12-12`)
- **Added:**
  - `backend/echo_core/tools/builtin.py` (`DEFAULT_ALLOWED_APPS`, `register_builtin_tools`, Tier 0 `fs.search`/`fs.read_excerpt`/`rag.query` & Tier 2 `fs.organize`/`app.open`/`browser.open_url`, `_verify_fs_organize`), `Sources/EchoPlatform/Security/AgentAllowlistValidator.swift` (`AgentWorkspaceAllowlist`, `AgentAllowlistValidator`), `backend/tests/test_builtin_tools_and_scenario_f.py` (`2` Scenario F & sandboxing tests), and `Tests/EchoPlatformTests/AgentAllowlistN4Tests.swift` (`1` test).
- **Modified:** `backend/echo_core/tools/__init__.py` (re-export built-in symbols), `backend/echo_core/agents/engine.py` (`procedural_memory`, `TaskManager.record_confirmed_workflow`), and `backend/echo_core/server/{schemas.py,app.py}` (`SaveTaskProcedureRequest`, `register_default_tools=True`, `POST /v1/agent/tasks/{task_id}/save-procedure`).

## `PHASE-N` Milestone `N3` — `Planner`, `ToolSelector`, `ExecutionEngine`, `Verifier` & `Reporter` (`2026-12-12`)
- **Added:**
  - `backend/echo_core/agents/{planner.py,verifier.py,reporter.py,engine.py}` (`ToolSelector`, `Planner`, `PlannedStep`, `TaskPlan`, `Verifier`, `VerificationResult`, `Reporter`, `TaskExecutionReport`, `ExecutionEngine`, `TaskManager`).
  - `Sources/EchoBehaviour/AgentTaskState.swift` (`AgentTaskPresenceState`), `backend/tests/test_agent_execution_loop.py` (`3` tests), and `Tests/EchoAppTests/EchoAppN3Tests.swift` (`1` test).
- **Modified:** `backend/echo_core/agents/{__init__.py,store.py}`, `backend/echo_core/server/{schemas.py,app.py}` (`/v1/agent/run`, `/v1/agent/tasks/{task_id}/cancel`, `TaskManager` approval wakeup, `WS agent.task_status`), `Sources/EchoPresence/Behavior/EchoBehaviorController.swift` (`activeAgentTaskState`, `updateAgentTaskState`), `Sources/EchoBridge/{BridgeDTOs.swift,UDSClient.swift}`, and `Sources/EchoApp/AppDelegate.swift`.

## `PHASE-N` Milestone `N2` — Security Policy Gate, Allowlists & Native Swift Approval Sheet (`2026-12-12`)
- **Added:**
  - `backend/echo_core/security/{__init__.py,approval.py,gate.py}` (`SecurityPolicyConfig`, `SecurityGate`, `GuardedToolExecutor`, `ApprovalManager`, `ApprovalRequest`, `ApprovalToken`, `canonical_arguments_digest`, `PathContainmentError`, `DomainNotAllowedError`).
  - `Sources/EchoApp/UI/{ApprovalSheetViewModel.swift,ApprovalSheetView.swift,ApprovalSheetWindowController.swift}`.
  - `backend/tests/test_security_gate_and_approvals.py` (`3` tests) and `Tests/EchoAppTests/EchoAppN2Tests.swift` (`1` test).
- **Modified:** `backend/echo_core/server/{schemas.py,app.py}` (`/v1/agent/approval/request`, `/v1/agent/approvals`, `/v1/agent/approve`, `/v1/tools/authorize`, `WS agent.approval_*`), `Sources/EchoBridge/{BridgeDTOs.swift,UDSClient.swift}`, and `Sources/EchoApp/AppDelegate.swift`.

## `PHASE-N` Milestone `N1` — Task Data Model, `TaskStateMachine` & Risk-Tiered `ToolRegistry` (`2026-12-12`)
- **Added:**
  - `backend/echo_core/tools/{__init__.py,types.py,audit.py,registry.py}` (`RiskTier` `0`–`3`, `ToolSpec`, `ValidatedToolCall`, `ToolRegistry`, `ToolAuditLogger`, `ToolAuditOutcome`, `sanitize_audit_value`).
  - `backend/echo_core/agents/{__init__.py,types.py,state_machine.py,store.py}` (`TaskStatus`, `TaskStepStatus`, `TaskStepDraft`, `TaskRecord`, `TaskStepRecord`, `TaskStateMachine`, `TaskStore`).
  - `backend/tests/test_agent_tasks_and_tool_registry.py` (`3` tests covering SQLite `v9`, transition invariants, `RiskTier` & Pydantic validation, secret redaction, and API routes).
- **Modified:** `backend/echo_core/storage/sqlite.py` (migration `v9`), `backend/echo_core/server/{schemas.py,app.py}` (`/v1/tools*`, `/v1/agent/tasks*`, `"agent_runtime"` health), and `[1..8]` -> `[1..9]` assertions in 5 migration test files.

## `PHASE-M` Milestone `M4` & Phase Closure — Visual "Perceiving" Indicator, Multimodal Opt-In & Privacy Audit (`2026-12-11`)
- **Added:**
  - `Sources/EchoPlatform/Perception/PerceptionPrivacyAuditLog.swift` (`PerceptionAuditOutcome`, `PerceptionAuditEntry`, bounded `0700`/`0600` JSONL `PerceptionPrivacyAuditLog`) and `backend/echo_core/perception/{__init__.py,audit.py}` (`PerceptionAuditStore`, `PerceptionAuditRecord`).
  - `backend/tests/test_perception_audit_and_multimodal.py` (`5` tests), `Tests/EchoPresenceTests/EchoM4IndicatorAndSettingsTests.swift` (`2` tests), `Tests/EchoPlatformTests/PerceptionMultimodalAndAuditM4Tests.swift` (`3` tests), and `Tests/EchoAppTests/EchoAppM4Tests.swift` (`1` E2E test).
- **Modified:** `Package.swift` (`ImageIO` + `UniformTypeIdentifiers` on `EchoPlatform`), `Sources/EchoPresence/` (`CharacterHeadNode.perceptionBadge`, `ActionKey.perceptionBadgePulse`, `CharacterAnimationCoordinator.setPerceivingActive`, default-off `EchoSettings.isPerceptionMultimodalConsentEnabled`), `Sources/EchoPlatform/` (`.multimodalConsentRequired` + `Tier2MultimodalImagePayload` / `captureConsentedMultimodalImage` in `ScreenCaptureProvider.swift`), `Sources/EchoBridge/` (`BridgeCognitiveImageAttachment`, `multimodalConsented`, `/v1/perception/audit`), `backend/echo_core/` (SQLite `v8` `perception_audit_events`, HTTP `403` multimodal gate, OpenAI `image_url`, `extra="forbid"` `/v1/perception/audit`), and `Sources/EchoApp/` (`StatusBarController` `"ECHO · Perceiving"`, `PerceptionOnboardingView`/`ViewModel` toggle & audit feed, `AppDelegate.captureOnDemandMultimodalImage` & audit forwarding).

## `PHASE-M` Milestone `M3` — Tier 2 On-Demand `ScreenCaptureKit` Capture & Local `Vision` OCR (`2026-12-11`)
- **Added:**
  - `Sources/EchoPlatform/Perception/ScreenCaptureProvider.swift` (`ScreenCaptureConfiguration`, `CapturedScreenFrame`, `ScreenFrameCaptureError`, `ScreenFrameCapturing`, `SingleShotCapturer`, `MockScreenFrameCapturer`, `LocalTextRecognizing`, `VisionTextRecognizer`, `Tier2ScreenContextSnapshot`, `ScreenContextReader`).
  - `Tests/EchoPlatformTests/PerceptionScreenOCRM3Tests.swift` (`2` tests) and `Tests/EchoAppTests/EchoAppM3Tests.swift` (`1` test).
- **Modified:** `Package.swift` (linked `ScreenCaptureKit` + `Vision` strictly on `EchoPlatform`) and `Sources/EchoApp/AppDelegate.swift` (`screenContextReader`, `captureOnDemandTier2Context()`).

## `PHASE-M` Milestone `M2` — Tier 0/1 Context (`NSWorkspace`, On-Trigger `AXUIElement` & `SecretRedactor`) (`2026-12-10`)
- **Added:**
  - `Sources/EchoPlatform/Security/SecretRedactor.swift` (`SecretRedactor`, `SecretRedactionResult` regex + Shannon-entropy scrubber).
  - `Sources/EchoPlatform/Perception/{AppContextProvider.swift,AXContextReader.swift}` (`PerceptionAppCategory`, `FrontmostAppProviding`, `MockFrontmostAppProvider`, `PerceptionReadOutcome`, `AppContextProvider`, `AXContextConfiguration`, `AXElementQuerying`, `SystemAXElementQuerier`, `MockAXElementQuerier`, `AXContextReader`, `Tier1AXContextSnapshot`) and `Sources/EchoApp/Perception/NSWorkspaceFrontmostAppProvider.swift`.
  - `Tests/EchoPlatformTests/PerceptionContextM2Tests.swift` (`3` tests) and `Tests/EchoAppTests/EchoAppM2Tests.swift` (`1` test).
- **Modified:** `Sources/EchoApp/AppDelegate.swift` (`appContextProvider`, `axContextReader`, `captureOnDemandTier0Context()`, `captureOnDemandTier1Context()`).

## `PHASE-M` Milestone `M1` — Perception Security Gate, TCC Onboarding & Sensitive-App Denylist (`2026-12-10`)
- **Added:**
  - `Sources/EchoPlatform/Security/PerceptionGate.swift` (`PerceptionTier`, `PerceptionPermissionStatus`, `PerceptionTCCProviding`, `SystemPerceptionTCCProvider`, `InMemoryPerceptionTCCProvider`, `PerceptionTierPolicy.allDisabled`, `PerceptionDenylist`, `PerceptionGateBlockReason`, `PerceptionGateDecision`, `PerceptionGate`).
  - `Sources/EchoApp/UI/{PerceptionOnboardingViewModel.swift,PerceptionOnboardingView.swift,PerceptionOnboardingWindowController.swift}` and `Tests/EchoPlatformTests/PerceptionGateM1Tests.swift` (`2` tests) + `Tests/EchoAppTests/EchoAppM1Tests.swift` (`2` tests).
- **Modified:** `Package.swift` (linked `ApplicationServices` + `CoreGraphics` strictly on `EchoPlatform`), `Resources/Info.plist.template` (`NSScreenCaptureUsageDescription`), `Sources/EchoPresence/Settings/EchoSettings.swift` (default-off Perception tier prefs & custom denylist array with legacy decode defaults), `Sources/EchoApp/UI/{StatusBarController.swift,SettingsViewModel.swift,SettingsView.swift}` (`"Perception & Privacy…"` tray entry & Behavior-tab access preserving 3 `SettingsTab`s), and `Sources/EchoApp/AppDelegate.swift` (`perceptionGate`, lazy `perceptionOnboardingWindowController`, `openPerceptionSettings()`, live settings sync, quit cleanup).

## `PHASE-L` Milestone `L4` & Phase Closure — Audio-Driven `listen`/`talk` Animations & Voice Error Recovery (`2026-12-10`)
- **Added:**
  - `Sources/EchoPlatform/Voice/AudioEnvelopeTracker.swift` (`AtomicAudioEnvelopeSmoother` via `Synchronization.Atomic<UInt32>`) and `Sources/EchoPlatform/Voice/AudioRouteMonitor.swift` (`AudioRouteChangeReason`, `AudioRouteObserving`, `SystemAudioRouteMonitor`, `MockAudioRouteMonitor`).
  - `Tests/EchoPlatformTests/AudioVoiceL4Tests.swift` (`3` tests), `Tests/EchoPresenceTests/EchoL4AnimationAndSettingsTests.swift` (`3` tests), and `Tests/EchoAppTests/EchoAppL4Tests.swift` (`2` tests).
- **Modified:** `Package.swift` (linked `CoreAudio` strictly on `EchoPlatform`), `Sources/EchoPlatform/Voice/{AudioSessionEngine.swift,TTSProvider.swift}` (`EnvelopeEmittingTTSProvider`, `handleAudioRouteChange`, smoothed RMS callbacks), `Sources/EchoApp/Voice/BackendUDSTTSProvider.swift`, `Sources/EchoPresence/Settings/EchoSettings.swift` (4 backward-compatible voice prefs), `Sources/EchoPresence/Animation/{CharacterAnimationActions.swift,CharacterAnimationCoordinator.swift}` (`applyListeningEnvelope`, `updateListeningIntensity` preserving `.face` blinks), `Sources/EchoPresence/Behavior/{BehaviorTypes.swift,EchoBehaviorController.swift}` (`listeningIntensityUpdated`), `Sources/EchoApp/UI/{StatusBarController.swift,SettingsViewModel.swift,SettingsView.swift}` (`"Mute Voice Output"`, Behavior-tab Voice section keeping 3 tabs), and `Sources/EchoApp/AppDelegate.swift` (`.listening`-guarded teardown, mute/hotkey/voice sync, route recovery).

## `PHASE-L` Milestone `L3` — `TTSProvider` Abstraction, Audio Playback & Barge-In Interruption (`2026-12-10`)
- **Added:**
  - `Sources/EchoPlatform/Voice/TTSProvider.swift` (`TTSProvider`, `TTSConfiguration` + `bargeInRmsFloor`, `SentenceChunkBuffer`, `AppleSpeechTTSProvider`, `SpeechPlaybackCoordinator`, `MockTTSProvider`).
  - `backend/echo_core/voice/tts.py` (`TTSService`, `HTTPNeuralTTSProvider`, `inspect_wav_sample_rate`) and `Sources/EchoApp/Voice/BackendUDSTTSProvider.swift` (`AVAudioEngine` + `AVAudioPlayerNode` RAM WAV player).
  - `backend/tests/test_voice_tts.py` (`1` test), `Tests/EchoPlatformTests/AudioVoiceL3Tests.swift` (`2` tests), and `Tests/EchoAppTests/EchoAppL3Tests.swift` (`2` tests).
- **Modified:** `backend/echo_core/voice/__init__.py`, `backend/echo_core/server/{schemas.py,app.py}` (`POST /v1/voice/synthesize`), `Sources/EchoBridge/{BridgeDTOs.swift,UDSClient.swift}` (`BridgeVoiceSynthesizeRequest`/`Response`, `synthesizeVoice`), `Sources/EchoApp/UI/ChatPopoverViewModel.swift` (sentence-chunked `onSpeakSentence`/`onInterruptSpeech`), and `Sources/EchoApp/AppDelegate.swift` (`triggerBargeIn()`, speaker-echo `bargeInRmsFloor` check, quit cleanup).

## `PHASE-L` Milestone `L2` — `STTProvider` Abstraction, Streaming Transcription & Cognitive Wiring (`2026-12-10`)
- **Added:**
  - `Sources/EchoPlatform/Voice/STTProvider.swift` (`STTProvider`, `TranscriptSegment`, `STTProviderError`, `SpeechRecognitionPermissionProviding`, `TranscriptNoiseGuard`, `AppleSpeechSTTProvider`, `MockSTTProvider`).
  - `backend/echo_core/voice/{__init__.py,stt.py}` (`VoiceService`, RAM `encode_mono_wav`, `normalize_and_filter_transcript`, `HTTPWhisperSTTProvider`) and `Sources/EchoApp/Voice/BackendUDSSTTProvider.swift`.
  - `backend/tests/test_voice_stt.py` (`2` tests), `Tests/EchoPlatformTests/AudioVoiceL2Tests.swift` (`3` tests), and `Tests/EchoAppTests/EchoAppL2Tests.swift` (`2` tests).
- **Modified:** `Resources/Info.plist.template` (`NSSpeechRecognitionUsageDescription`), `Package.swift` (`Speech.framework` on `EchoPlatform`), `backend/echo_core/server/{schemas.py,app.py}` (`POST /v1/voice/transcribe`), `Sources/EchoBridge/{BridgeDTOs.swift,UDSClient.swift}` (`BridgeVoiceTranscribeRequest`/`Response`, `transcribeVoice`), `Sources/EchoApp/UI/{ChatPopoverViewModel.swift,ChatPopoverView.swift}` (`partialTranscript` live preview, `submitVoiceTranscript`, `finishVoiceTranscriptionWithEmptyOrNoise`), and `Sources/EchoApp/AppDelegate.swift` (`transcribeAndSubmitCapturedAudio` + task cleanup).

## `PHASE-L` Milestone `L1` — `AVAudioEngine` Architecture, Mic Permissions, VAD & Activation (`2026-12-10`)
- **Added:**
  - `Sources/EchoPlatform/Voice/{AudioPermissionManager.swift,AudioSessionEngine.swift,PushToTalkHotkey.swift}` (`AudioPermissionManager` + `InMemoryMicrophonePermissionProvider` + `Privacy_Microphone` recovery URL, `AudioSessionEngine` + `AVAudioEngineInputCapture` + `MockAudioInputCapture` + RAM-only `AudioRingBuffer` + RMS/VAD silence timeout + `cancelSession()` wipe, `CarbonPushToTalkHotkey` `⌥Space` via `RegisterEventHotKey` + `InMemoryPushToTalkHotkey`).
  - `Tests/EchoPlatformTests/AudioVoiceL1Tests.swift` (`4` tests) and `Tests/EchoAppTests/EchoAppL1Tests.swift` (`2` tests).
- **Modified:** `Resources/Info.plist.template` (`NSMicrophoneUsageDescription`), `Package.swift` (`AVFoundation` + `Carbon` linked strictly on `EchoPlatform`), `Sources/EchoApp/UI/{ChatPopoverViewModel.swift,ChatPopoverView.swift}` (mic toggle button & `"Open Settings"` recovery link), `Sources/EchoApp/AppDelegate.swift` (`startVoiceCapture`, `stopVoiceCaptureIfActive`, `cancelVoiceCapture`, `toggleVoiceCapture`, `BehaviourID.listen`, quit/dismiss cleanup), and `Tests/EchoAppTests/EchoAppTests.swift` (deterministic first-token poll in `G4` cancel check).

## `PHASE-K` Milestone `K3` & Phase Closure — Personality & State User Controls & Cross-System Evaluation (`2026-12-10`)
- **Added:**
  - `Sources/EchoApp/UI/{PersonalitySettingsViewModel.swift,PersonalitySettingsView.swift,PersonalitySettingsWindowController.swift}` (`PersonalityTraitDimension` 8-slider layout, 5 starter presets, explicit `nonSentienceNotice`, derived `stylePreview` & motion priors badges, live 6-var `InternalState` sampling card).
  - `Tests/EchoAppTests/EchoAppK3Tests.swift` (`3` tests covering 8D NaN/clamped tuning, offline banner, lazy window lifecycle & Rapid Learning `cursor_gaze` non-regression), `Tests/EchoBridgeTests/EchoBridgeTests.swift` (`+1` `k3LiveCrossSystemCoherenceEvaluation` live UDS+WS+OpenAI E2E coherence test), and `backend/tests/test_personality_cross_system_eval.py` (`1` cross-system preset/preference/MLP-checksum evaluation test).
- **Modified:** `Sources/EchoApp/UI/StatusBarController.swift` (`MenuTag.openPersonalitySettings` `"Personality & Style…"`), `Sources/EchoApp/UI/SettingsViewModel.swift` & `Sources/EchoApp/UI/SettingsView.swift` (`"Tune 8D Personality & Style…"` button preserving `SettingsTab.allCases == [.presence, .behavior, .memory]`), `Sources/EchoBridge/BridgeDTOs.swift` (explicit `public init` on `BridgePersonalityBehaviourPriors` & `BridgePersonalityStateResponse`), `Sources/EchoApp/AppDelegate.swift` (lazy `personalitySettingsWindowController`, `openPersonalitySettings`, bidirectional `applyPersonalityUpdateFromSidecar`/`pushPresetToSidecarIfHealthy`), and `Tests/EchoAppTests/EchoAppTests.swift` (`Stage 2D regression` `startsSidecarOnLaunch: false` & `typingAgeProvider: { 5.0 }` stabilization).

## `PHASE-K` Milestone `K2` — Full Homeostatic `InternalState` (6 Variables, Drift & Checkpoint Persistence) (`2026-12-10`)
- **Added:**
  - `Sources/EchoBehaviour/InternalStateCheckpoint.swift` (`InternalStateCheckpoint`, `InternalStateCheckpointStore` atomic `0700`/`0600` JSON persistence + offline catch-up decay restore on launch).
  - `Tests/EchoBehaviourTests/EchoBehaviourK2Tests.swift` (`3` tests verifying 6-variable `[0, 1]` clamping & legacy 3-field `Codable` decode, 500-tick homeostatic drift & activity dynamics toward `PersonalityBehaviourPriors`, and 8-hour offline catch-up decay restore) and `Tests/EchoPresenceTests/EchoBehaviorK2Tests.swift` (`1` integration test covering shutdown/relaunch checkpoint survival and personality baseline updates).
- **Modified:** `Sources/EchoBehaviour/InternalState.swift` (added `focus`, `playfulness`, `calmness`, safe legacy `init(from:)`, `updatingBaselines(from:)`, `updateConfiguration(_:)`, `restore(state:)`, `applyOfflineCatchUpDecay(to:)`, updated `advance`/`applyStimulus`), `Sources/EchoBehaviour/BehaviourConfigLoader.swift` (optional `baselineFocus`, `baselinePlayfulness`, `baselineCalmness`), `Sources/EchoBehaviour/BehaviourArbitrator.swift` (`initialState`, `updateInternalStateConfiguration`, `restoreInternalState`), `Sources/EchoPresence/Behavior/EchoBehaviorController.swift` (optional `internalStateCheckpointURL`, launch checkpoint restore, throttled persistence, pre-`reset` shutdown save, `applyPersonalityPriors` baseline drift update), `Sources/EchoApp/AppDelegate.swift` (`internalStateCheckpointURL` + close `learningHistoryWindowController` on termination), `Sources/EchoApp/UI/BehaviourInspectorView.swift` (all 6 labeled simulated bars under explicit non-sentience note), and `Tests/EchoAppTests/EchoAppTests.swift` (`F4` mock `EchoActivityMonitor` `typingAgeProvider: { 10.0 }`).

## `PHASE-K` Milestone `K1` — `PersonalityEngine` Trait Model & Cognitive Style Integration (`2026-12-10`)
- **Added:**
  - `backend/echo_core/personality/{__init__.py,types.py,presets.py,translator.py,engine.py}` (`PersonalityTraits`, `STARTER_PRESETS`, `compute_behaviour_priors`, `PersonalityPromptTranslator`, `PersonalityEngine`) and `backend/tests/test_personality_engine_and_style.py` (`3` tests verifying 8-trait clamping & presets, `v7` restart persistence, `[User Preferences]` > `[Personality Style]` prompt precedence & tight-budget drop order, and `WS` push).
  - `Sources/EchoBehaviour/PersonalityPriors.swift` (`PersonalityBehaviourPriors`), `Tests/EchoBehaviourTests/EchoBehaviourK1Tests.swift` (`2` tests), and `Tests/EchoAppTests/EchoAppK1Tests.swift` (`1` test).
- **Modified:** `backend/echo_core/storage/sqlite.py` (`v7` `personality_state` + updated bootstrap/`J1`/`J2` migration assertions), `backend/echo_core/server/{schemas.py,app.py}` (`GET`/`PUT /v1/personality`, `WS personality.updated`, `[Personality Style]` injection inside `/v1/cognitive/chat`), `Sources/EchoBehaviour/UtilityScorer.swift`, `Sources/EchoPresence/Behavior/EchoBehaviorController.swift`, `Sources/EchoBridge/{BridgeDTOs.swift,UDSClient.swift}`, `Sources/EchoApp/AppDelegate.swift`, `Tests/EchoBridgeTests/EchoBridgeTests.swift` (added live `K1` UDS+WS sync test & consolidated `J2`/`J3`/`K1` sequentially), and `test_cognitive_prompt_and_chat_sse.py` (`include_personality_style=False` on bare token formula check).

## `PHASE-J` Milestone `J3` & Phase Closure — Confidence Gating, Rollback UI & Non-Destabilization Tests (`2026-12-10`)
- **Added:**
  - `Sources/EchoApp/UI/{LearningHistoryViewModel.swift,LearningHistoryView.swift,LearningHistoryWindowController.swift}`, `Tests/EchoBridgeTests/EchoBridgeJ3Tests.swift` (`1` live UDS+WS rollback test), and `Tests/EchoAppTests/EchoAppJ3Tests.swift` (`2` ViewModel Undo & lazy lifecycle tests).
  - `backend/tests/test_learning_gating_and_rollback.py` (`3` tests verifying `< 0.40` noise rejection, `1800s` implicit repetition decay, stacked behaviour + preference + semantic round-trip undo equality, live WS reversion & unchanged `BehaviourMLP` SHA-256).
- **Modified:** `backend/echo_core/learning/{policy.py,__init__.py,store.py}` (`ConfidenceGateConfig`, `rollback_learning_event`, `rollback_policy_delta_state`), `backend/echo_core/memory/repository.py` (`clear_superseded`), `backend/echo_core/server/{schemas.py,app.py}` (`POST /v1/learning/events/{id}/rollback`, unconditional WS revert broadcast), `Sources/EchoBridge/{BridgeDTOs.swift,UDSClient.swift}` (`BridgeLearningEventsListResponse`, `BridgeLearningRollbackResponse`, `fetchLearningEvents`, `rollbackLearningEvent`), `Sources/EchoApp/UI/StatusBarController.swift`, and `Sources/EchoApp/AppDelegate.swift` (`"What ECHO Learned…"`).

## `PHASE-J` Milestone `J2` — Preference Updates, Bounded `BehaviourPolicyDelta` & Live `WS` Push (`2026-12-09`)
- **Added:**
  - `backend/echo_core/learning/policy.py` (`PolicyDeltaEngine`, `PolicyApplicationResult`, `PolicyApplicationBatchResult`) and `backend/tests/test_learning_policy_deltas_and_ws.py` (`4` tests verifying `v6` migration & `[-0.5, +0.5]` clamp/scoping, `SemanticMemory` `superseded_by` sparing `user_pinned`, immediate next-turn `PreferenceMemory` injection into `/v1/cognitive/chat`, live `WS /v1/events` broadcast, and untouched `BehaviourMLP` SHA-256).
  - `Sources/EchoBehaviour/PolicyDeltas.swift` (`BehaviourPolicyDelta`, `BehaviourPolicyDeltaStore`) plus `EchoBehaviourJ2Tests.swift` (`3` tests), `EchoBehaviorJ2Tests.swift` (`2` tests), `EchoBridgeJ2Tests.swift` (`1` live `0600` UDS+WS E2E test), and `EchoAppJ2Tests.swift` (`1` test).
- **Modified:** `backend/echo_core/storage/sqlite.py` (`v6` `behaviour_policy_deltas`), `backend/echo_core/learning/{__init__.py,types.py,store.py}` (`PolicyDeltaRecord`, `clamp_policy_delta`, ACID delta upsert/list & revert deactivation), `backend/echo_core/server/{schemas.py,app.py}` (`POST /v1/learning/apply`, `GET /v1/learning/deltas`, `apply_policy` on `/v1/learning/interpret`, `WS /v1/events` `learning.policy_delta_updated` broadcast), `Sources/EchoPresence/Behavior/EchoBehaviorController.swift` (Stage 3 `learningDeltas`, propensity multipliers, `allowsCursorGaze`), `Sources/EchoBridge/{BridgeDTOs.swift,UDSClient.swift}`, `Sources/EchoApp/AppDelegate.swift` (startup/reconnect sync, live `WS` delta handling, gaze guard, implicit signal forwarding), and `v5 -> v6` assertions in `test_sqlite_bootstrap.py` & `test_learning_feedback_and_audit.py`.

## `PHASE-J` Milestone `J1` — Feedback Model, Classifier & `learning_events` Audit Store (`2026-12-09`)
- **Added:**
  - `backend/echo_core/learning/{__init__.py,types.py,store.py,interpreter.py}` (`FeedbackEvent`, `LearningEventRecord`, `LearningAuditStore`, `FeedbackInterpreter` hybrid deterministic rules + optional `ModelTier.FAST` structured fallback with `_contains_secret` guard) and `backend/tests/test_learning_feedback_and_audit.py` (`4` tests verifying `v5` audit/revert, `1.0` curated phrase precision across all 4 feedback classes, fast-LLM fallback, and `BehaviourMLP` bundle checksum immutability).
  - `Sources/EchoBehaviour/FeedbackSignals.swift` (`BehaviourFeedbackType`, `ImplicitDesktopCueKind`, `ImplicitDesktopFeedbackSignal`, `ImplicitFeedbackDetector`).
- **Modified:** `backend/echo_core/storage/sqlite.py` (`v5` `learning_events`), `backend/echo_core/server/{schemas.py,app.py}` (`POST /v1/learning/interpret`, `GET /v1/learning/events`), `Sources/EchoPresence/Behavior/EchoBehaviorController.swift` (implicit drag/wander/cancel signal capture without mutating NN weights), `Tests/EchoBehaviourTests/EchoBehaviourE4Tests.swift` (`+1`), `Tests/EchoPresenceTests/EchoBehaviorTests.swift` (`+1`), and Python migration assertions in `test_sqlite_bootstrap.py` & RAG suites.
- **Verified:** `./scripts/verify.sh && codesign --verify --deep --strict "dist/Echo.app"` passed (**`169/169` Swift tests across `24` suites in `13.205s`**, `0` Swift warnings, Ruff `All checks passed!`, **`70/70` `pytest` in `7.20s`**, `CODESIGN_STRICT_OK`), module boundary check **`BOUNDARY_CLEAN`**.

## `PHASE-I` Milestone `I4` & Phase Closure — RAG Collection UI, Cognitive Grounding & Retrieval Evaluation Suite (`2026-12-09`)
- **Added:**
  - `backend/echo_core/rag/{router.py,evaluation.py}` (`RagQueryRouter`, `RagRoutingDecision`, `RagEvaluator`, `RagEvalCase`, `RagEvalReport`) and `backend/tests/test_rag_routing_collections_and_eval.py` (`3` tests verifying router decisions, REST collection lifecycle, and offline eval `Recall@5 = 1.0` / `MRR = 1.0` / `citation_accuracy = 1.0` / `noise_refusal_rate = 1.0`).
  - `Sources/EchoApp/UI/KnowledgeCollections{ViewModel,View,WindowController}.swift` (lazy local RAG file/folder ingestion, index sync indicators, live search, delete, and re-index UI under `"Knowledge Collections…"`).
- **Modified:** `backend/echo_core/rag/{registry.py,__init__.py}` (`remove_source_by_id`, exports), `backend/echo_core/server/{schemas.py,app.py}` (`/v1/rag/{collections,ingest,sources/{id},reindex}` & `rag_routing_mode="auto"`), `Sources/EchoBridge/{BridgeDTOs.swift,UDSClient.swift}` (`BridgeRag*` management DTOs & UDS calls), `Sources/EchoApp/{AppDelegate.swift,UI/{ChatPopoverViewModel.swift,ChatPopoverView.swift,StatusBarController.swift}}` (clickable `file://` citation chips + lazy controller), `Tests/EchoBridgeTests/EchoBridgeTests.swift` (`+1` live UDS RAG lifecycle), and `Tests/EchoAppTests/EchoAppTests.swift` (`+2` ViewModel, citation & lazy window lifecycle).
- **Verified:** `./scripts/verify.sh && codesign --verify --deep --strict "dist/Echo.app"` passed (**`167/167` Swift tests across `24` suites in `14.513s`**, `0` Swift warnings, Ruff `All checks passed!`, **`66/66` `pytest` in `8.24s`**, `CODESIGN_STRICT_OK`), module boundary check **`BOUNDARY_CLEAN`**.

## `PHASE-I` Milestone `I3` — Hybrid Search (BM25 + Vector RRF), Filtering, Context Assembly & Citations (`2026-12-09`)
- **Added:**
  - `backend/echo_core/rag/retriever.py` (`HybridRetriever` concurrent BM25 + vector search fused with deterministic `rrf_k = 60`, noise gating, and scaled MMR diversity) & `backend/echo_core/rag/citations.py` (`RAGContextPacker`, `PackedRagContext`, `RagCitation` with clickable `#page=N` `file://` URIs, `format_citation_snippet`).
  - `backend/tests/test_rag_hybrid_and_citations.py` (`5` tests verifying RRF beating single-mode on mixed exact-ID + conceptual queries, noise gate empty context, MMR duplicate suppression, tight/generous budget packing + priority hierarchy, and E2E `/v1/rag/search` + `/v1/cognitive/chat` grounded citations & noise refusal).
- **Modified:** `backend/echo_core/rag/{dual_index.py,__init__.py}` (small-corpus query-term coverage normalization floor), `backend/echo_core/server/{schemas.py,app.py}` (`POST /v1/rag/search`, `/v1/health` `"rag"`, grounded `/v1/cognitive/chat` prompt injection + conditional SSE `citations`), `Sources/EchoBridge/BridgeDTOs.swift` (`BridgeRagCitation` + optional request/event fields), `Tests/EchoBridgeTests/EchoBridgeTests.swift` (citation DTO decode parity), `docs/ARCHITECTURAL_DECISIONS.md` (`ADR-046`).
- **Verified:** `./scripts/verify.sh && codesign --verify --deep --strict "dist/Echo.app"` passed (**`164/164` Swift tests across `24` suites in `12.518s`**, `0` Swift warnings, Ruff `All checks passed!`, **`63/63` `pytest` in `7.85s`**, `CODESIGN_STRICT_OK`), module boundary check **`BOUNDARY_CLEAN`**.

## `PHASE-I` Milestone `I2` — Local Apple Silicon Embeddings & Dual Indexing (`2026-12-08`)
- **Added:**
  - `backend/echo_core/rag/embedder.py` (`EmbeddingBackend`, `LocalSubwordProjectionBackend`, `LocalEmbedder`, `EmbedderStats`, `vector_to_blob`, `blob_to_tensor`, `l2_normalize_tensor`, `resolve_torch_device`).
  - `backend/echo_core/rag/dual_index.py` (`VectorIndex`, `SQLiteVectorIndex`, `DualIndexStore`, `DualIndexStats`, `VectorSearchHit`, `LexicalSearchHit`, `VectorRecordInput`, `build_safe_fts_query`).
  - `backend/tests/test_rag_embeddings_and_dual_index.py` (`7` tests: `v3 -> v4` FTS5 backfill & reindex, deterministic `LocalEmbedder` LRU + CPU/MPS parity, operator-safe FTS5 + cosine search, atomic rollback on encoder failure, `100%` stale-chunk cascade deletion, `1,050`-chunk throughput benchmark).
- **Modified:**
  - `backend/echo_core/storage/sqlite.py` (`_V4_RAG_DUAL_INDEX_DDL_STATEMENTS`, `_apply_v4_rag_dual_index_schemas`, `MigrationSpec(version=4, name="rag_fts5_and_vector_v1")`), `backend/echo_core/rag/{registry.py,__init__.py}`, `backend/tests/test_sqlite_bootstrap.py`, `docs/TECH_STACK.md`, and `docs/ARCHITECTURAL_DECISIONS.md` (`ADR-045`).
- **Verified:** `./scripts/verify.sh && codesign --verify --deep --strict "dist/Echo.app"` passed (**`164/164` Swift tests across `24` suites in `11.122s`**, `0` Swift warnings, Ruff `All checks passed!`, **`58/58` `pytest` in `6.29s`**, `CODESIGN_STRICT_OK`), module boundary check **`BOUNDARY_CLEAN`**.

## `PHASE-I` Milestone `I1` — Source Ingestion, Parsing, Normalization & Structure-Aware Chunking (`2026-12-08`)
- **Added:**
  - `backend/echo_core/rag/{__init__.py,types.py,normalizer.py,parsers.py,chunker.py,registry.py}` (`ParsedBlock`, `ParsedDocument`, `ChunkConfig`, `SourceRecord`, `DocumentChunk`, `normalize_text`, `decode_utf8_bytes`, `parse_markdown`, `parse_plain_text`, `parse_pdf`, `parse_file`, `StructureAwareChunker`, `SourceRegistry`, `RagIngestionPipeline`).
  - `backend/tests/test_rag_ingestion_and_chunking.py` (`4` tests covering Markdown hierarchical `#` breadcrumbs + NFC normalization + code-fence guard, binary 2-page PDF `FlateDecode` page-number attribution, incremental zero-parse skip on unchanged & touched files + re-chunk on edit, and symlink-escape containment + corrupt-file isolation + `prune_deleted` cascade).
- **Modified:** `backend/echo_core/storage/sqlite.py` (`_V3_RAG_DDL_STATEMENTS`, `_apply_v3_rag_schemas`, `MigrationSpec(version=3, name="rag_ingestion_and_chunks_v1")`), plus `test_sqlite_bootstrap.py` (`[1, 2, 3]`) and `test_memory_schema_and_repository.py` (`DEFAULT_MIGRATIONS[:2]` for isolated `v1->v2` check).
- **Verified:** `./scripts/verify.sh && codesign --verify --deep --strict "dist/Echo.app"` passed (**`164/164` Swift tests across `24` suites in `11.416s`**, `0` Swift warnings, Ruff `All checks passed!`, **`51/51` `pytest` in `5.68s`**, `CODESIGN_STRICT_OK`), module boundary check **`BOUNDARY_CLEAN`**.

## `PHASE-H` Milestone `H4` & Phase Closure — Procedural Memory, Memory Inspector UI & Cognitive Recall Integration (`2026-12-07`)
- **Added:**
  - `backend/echo_core/memory/procedural.py` (`ProceduralMemory` CRUD, Bayesian `record_outcome`, stemmed trigger matching, `build_prompt_context_block`) and `backend/echo_core/memory/recall.py` (`RecallWeights`, `RecalledMemoryItem`, `MemoryRecallEngine` blending recency + importance + FTS5/stemmed relevance + pins into prioritized `PromptContextBlock` entries + unified 5-type `search_records`)
  - `backend/tests/test_procedural_and_cognitive_recall.py` (`4` tests verifying procedural CRUD/outcomes, multi-factor recall ranking, E2E remember -> restart -> recall grounding -> edit/pin -> delete/forget across `CreateApp`/`TestClient`, and `404` procedural outcome guard)
  - `Sources/EchoApp/UI/{MemoryInspectorViewModel.swift,MemoryInspectorView.swift,MemoryInspectorWindowController.swift}` (lazy SwiftUI inspector over all 5 sidecar memory types with search, filter, provenance/confidence sliders, editing, pinning, deletion, creation, and recall simulation)
- **Modified:** `backend/echo_core/memory/__init__.py`, `backend/echo_core/server/{schemas.py,app.py}` (`GET /v1/memory/search`, `POST /v1/memory/recall`, `POST /v1/memory/procedural/{id}/outcome`, `MemoryRecallEngine` grounding inside `/v1/cognitive/chat`), `Sources/EchoBridge/{BridgeDTOs.swift,UDSClient.swift}` (`BridgeMemory*` DTOs + UDS methods + optional `sessionId`/`includeMemoryContext`), `Sources/EchoApp/UI/{ChatPopoverViewModel.swift,StatusBarController.swift}`, `Sources/EchoApp/AppDelegate.swift`, `Tests/EchoBridgeTests/EchoBridgeTests.swift` (`+1` live UDS restart test), `Tests/EchoAppTests/EchoAppTests.swift` (`+2` Memory Inspector VM & lifecycle tests).
- **Verified:** `./scripts/verify.sh && codesign --verify --deep --strict "dist/Echo.app"` passed (**`164/164` Swift tests across `24` suites in `12.491s`**, `0` Swift warnings, Ruff `All checks passed!`, **`47/47` `pytest` in `6.05s`**, `CODESIGN_STRICT_OK`), module boundary check **`BOUNDARY_CLEAN`**.

## Hotfix `BUG-007` — Resume Autonomous Behavior After Pointer Hover Exit (`2026-12-06`)
- **Fixed:** Ordered `resetGazeIfNeeded()` and `state = .idle` before emitting `onInteractionEvent?(.hoverChanged(isHovering: false))` in `EchoInteractionController.handle(.hoverExited)` and `resetInteractionState()` (`Sources/EchoPresence/Interaction/EchoInteractionController.swift`), preventing `EchoBehaviorController` from remaining stuck in `.observing` (`isUserInteracting = true`) after mouse hover exit.
- **Added:** `hoverExitResumesAutonomousWanderingViaWiredInteractionCallback` regression test (`Tests/EchoPresenceTests/EchoBehaviorTests.swift`).
- **Verified:** `./scripts/verify.sh && codesign --verify --deep --strict "dist/Echo.app"` passed (**`161/161` Swift tests across `24` suites in `11.162s`**, `0` warnings, Ruff `All checks passed!`, **`43/43` `pytest` in `5.51s`**, `CODESIGN_STRICT_OK`).

## `PHASE-H` Milestone `H3` — Episodic & Semantic Extraction, Deduplication & Conflict Resolution (`2026-12-06`)
- **Added:**
  - `backend/echo_core/memory/extractor.py` (`is_trivially_non_salient`, `ExtractionConfig`, `ExtractedEpisodicCandidate`, `ExtractedSemanticCandidate`, `MemoryExtractionBatch`, `MemoryExtractionReport`, and `MemoryExtractor` forcing `ModelTier.FAST`, rejecting trivial chatter pre-LLM, dropping low-salience or secret-bearing items, deduplicating near-identical items via `last_accessed_at` + confidence updates, and marking contradicted semantic facts `superseded_by = new_id` while sparing `user_pinned` and complementary facts)
  - `backend/tests/test_memory_extraction_and_conflicts.py` (`4` tests verifying zero LLM/records for trivial chatter, secret/salience filtering + clone-free deduplication, `superseded_by` audit preservation sparing pinned/complementary rows, and `POST /v1/memory/extract`)
- **Modified:** `backend/echo_core/memory/__init__.py` (exported extractor symbols), `backend/echo_core/server/{schemas.py,app.py}` (added `MemoryExtractRequest`/`Response` and `POST /v1/memory/extract`).
- **Verified:** `ruff check backend` (`All checks passed!`), **`160/160` Swift tests (`24` suites in `9.192s`, `0` warnings)**, **`43/43` `pytest` (`5.46s`)**, `CODESIGN_STRICT_OK`, and live UDS `echo.sock` `/v1/memory/extract` (`LIVE_UDS_EXTRACT_OK: True ['cognitive_unconfigured']`).

## `PHASE-H` Milestone `H2` — Short-Term & Preference Memory + Explicit `/v1/memory/*` CRUD APIs (`2026-12-06`)
- **Added:**
  - `backend/echo_core/memory/short_term.py` (`ShortTermMemory` bounded in-RAM sliding window, cold-start SQLite warm reload, deterministic `close_and_compact_session` to `episodic_memories`, `update_turn`, `delete_turn`, `clear_session`)
  - `backend/echo_core/memory/preferences.py` (`PreferenceMemory` scoped `set_preference` with optional same-key superseding, `resolve_effective` deterministic ranking, and `build_prompt_context_block` returning `None` when empty)
  - `backend/tests/test_memory_short_term_and_preferences.py` (`3` tests verifying sliding window, restart survival, compaction, scoped override, and live `/v1/cognitive/chat` prompt injection, restart turn continuity, and immediate vanish upon delete)
- **Modified:**
  - `backend/echo_core/memory/{__init__.py,repository.py}` (`update_record` across all 5 stores, `UNSET` sentinel, optional `session_id` filter on `list_session_turns`)
  - `backend/echo_core/server/{schemas.py,app.py}` (added `MemoryRecordResponse`, `MemoryListResponse`, `MemoryCreateRequest`, `MemoryUpdateRequest`, `MemoryDeleteResponse`, `ClearShortTermRequest`/`Response`; exposed `GET /v1/memory`, `POST /v1/memory`, `PATCH /v1/memory/{memory_type}/{record_id}`, `DELETE /v1/memory/{memory_type}/{record_id}`, `POST /v1/memory/short-term/clear`, `/v1/health` `memory` subsystem, and automatic preference + session-turn wiring inside `POST /v1/cognitive/chat`)
- **Verified:** `ruff check backend` (`All checks passed!`), **`160/160` Swift tests (`24` suites in `9.921s`, `0` warnings)**, **`39/39` `pytest` (`5.29s`)**, `CODESIGN_STRICT_OK`, and live UDS `echo.sock` `/v1/memory/*` CRUD smoke check (`LIVE_UDS_MEMORY_CRUD_OK: 1`).

## `PHASE-H` Milestone `H1` — SQLite Memory Schema (5 Types) & Lifecycle Repository (`2026-12-06`)
- **Added:**
  - `backend/echo_core/memory/__init__.py`
  - `backend/echo_core/memory/types.py` (`MemoryType`, `TurnRole`, `SessionTurnRecord`, `EpisodicMemoryRecord`, `SemanticMemoryRecord`, `PreferenceMemoryRecord`, `ProceduralMemoryRecord`, `MemorySearchHit`, `ExpirationSweepReport`)
  - `backend/echo_core/memory/repository.py` (`MemoryRepository` — ACID CRUD, `[0, 1]` bounds clamping, non-empty validation, UTC `Z` timestamp normalization, `touch_accessed`, `set_user_pinned`, `supersede_memory`, `delete_memory`, `sweep_expired` preserving `user_pinned = 1` by default, and punctuation-safe FTS5 BM25 `search_lexical`)
  - `backend/tests/test_memory_schema_and_repository.py` (`3` comprehensive tests covering `v1 -> v2` upgrade, 5-table persistence & validation, and supersede/cascade/FTS5/sweep)
- **Modified:**
  - `backend/echo_core/storage/sqlite.py` (`_V2_MEMORY_DDL_STATEMENTS`, `_apply_v2_memory_engine_schemas`, and `MigrationSpec(version=2, name="memory_engine_v1_schemas", ...)` creating `session_turns`, `episodic_memories`, `semantic_memories`, `preference_memories`, `procedural_memories`, `episodic_memories_fts`, `semantic_memories_fts`, and `ai`/`ad`/`au` triggers inside atomic `BEGIN IMMEDIATE` execution)
  - `backend/tests/test_sqlite_bootstrap.py` (updated expected initial applied versions `[1]` -> `[1, 2]`)
- **Verified:** `ruff check backend` (`All checks passed!`), **`160/160` Swift tests (`24` suites in `9.752s`, `0` warnings)**, **`36/36` `pytest` (`5.33s`)**, `CODESIGN_STRICT_OK`, and live `echo_core.server` SQLite `v2` startup (`LIVE_SIDECAR_MIGRATIONS: [1, 2]`).

## `PHASE-G` Milestone `G4` & Phase Closure — Native Chat Popover & Behaviour Hooks (`2026-12-06`)
- **Added:** `ChatPopoverViewModel.swift`, `ChatPopoverView.swift`, `ChatPopoverController.swift`, `ScreenGeometry.anchoredPopoverOrigin`, `BridgeCognitiveCancelResponse.init`, `+5` Swift tests (`DesktopWindowTests`, `EchoBehaviorTests`, `EchoAppTests`), `ADR-039`.
- **Modified:** `EchoBehaviorController.swift` (`allowDuringHover` + `isPointerDragging`), `StatusBarController.swift` (`"Ask ECHO…"` `⌘K`), `AppDelegate.swift` (`listen -> think -> talk -> idle` sync & lifecycle cleanup).
- **Verified:** `160/160` Swift tests (`24` suites in `9.826s`, `0` warnings), `33/33` `pytest` (`5.13s`), Ruff clean, `CODESIGN_STRICT_OK`, live `dist/Echo.app` launch/SIGTERM check (`ALIVE_BEFORE_TERM: True`, `STDERR_LEN: 0`).

## Governance — Single-Agent Operating Policy & Management/Knowledge Skills (`2026-12-06`)
- **Added:** `8` management & permanent knowledge skills (`echo-project-manager`, `echo-knowledge-keeper`, `echo-session-recorder`, `echo-roadmap-guardian`, `echo-change-tracker`, `echo-decision-logger`, `echo-project-handover`, `echo-knowledge-auditor`) and dedicated `Documentation/` directory (`PROJECT_MASTER.md`, `ROADMAP.md`, `ARCHITECTURE.md`, `DECISION_LOG.md`, `CHANGELOG.md`, `BUG_TRACKER.md`, `TEST_HISTORY.md`, `PRIVACY_RULES.md`, `SESSION_LOG/`, `MILESTONE_REPORTS/`, `HANDOVER/`).
- **Changed:** Reconfigured `.agents/plugins/echo-engineering/` exclusively to Single-Agent Operating Policy (`echo_principal_engineer`, removed `echo_independent_auditor.md`, zero Swarm, zero second agent).

## Prior Verified Milestones (`A1`–`G3`)
- Complete historical changelog records from `A1` through `G3` are archived chronologically in [`docs/CHANGELOG.md`](../docs/CHANGELOG.md).
