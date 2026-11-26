# ECHO — System Data Flows

This document traces the exact end-to-end component sequences, data transformations, and boundary checks across eight core operational scenarios.

---

## Scenario A — Idle Desktop Behaviour

**Goal:** ECHO moves or rests naturally on the desktop with zero LLM calls and minimal energy usage.

1. **Signal Collection (`EchoPlatform`):** Every tick (or on event), cursor proximity, user idle duration, and optionally Tier 0 frontmost app category (`NSWorkspace`, if enabled) are sampled into a lightweight `ContextSnapshot`.
2. **State Update (`EchoBehaviour.InternalState`):** `energy`, `engagement`, and `curiosity` drift smoothly toward `PersonalitySnapshot` baselines based on elapsed time and current behaviour.
3. **Optional NN Advisory (`EchoBehaviour` → `EchoBridge` → `echo_core.behaviour_nn`):** If `echo_core` is healthy and the decision timer expires (e.g., every 1–3s, not every 60 Hz frame), Swift sends the normalized feature vector over `POST /v1/behaviour/score`. PyTorch runs inference and returns ranked behaviour probabilities (`{idle: 0.62, look: 0.25, wander: 0.13}`). If `echo_core` is offline, NN weight defaults to `0.0`.
4. **Validation & Arbitration (`EchoBehaviour`):**
   - Stage 1 checks user typing/focus rules (suppresses distracting movement).
   - Stage 2 masks cooled-down or disabled behaviours.
   - Stage 3 blends rule utility + bounded `RapidLearning` policy delta + NN advisory score.
   - Stage 4 applies hysteresis so ECHO doesn't flip-flop.
5. **Execution (`EchoPresence`):** `BehaviourDirective` flows to `MovementSystem` (clamps destination to `NSScreen.visibleFrame`) and `AnimationSystem` (interpolates to `idle` or `look`). `CharacterRenderer` updates pixels only as needed.
6. **Telemetry (`Storage`):** Decision snapshot is buffered locally for later offline evaluation.

---

## Scenario B — User Starts Interacting (Text or Click)

**Goal:** Instant visual responsiveness (<16 ms reaction) followed by grounded conversational streaming.

1. **Direct Input (`EchoPresence` → `EchoBehaviour`):** User clicks ECHO or triggers the global command hotkey. `EchoPresence` hits-tests the character bounds and notifies `EchoBehaviour`.
2. **Immediate Priority Override (`EchoBehaviour` → `EchoPresence`):** `EchoBehaviour` pushes any autonomous behaviour (`wander`/`sleep`) onto the interruption stack and emits `listen` / `greet` immediately—before any backend round-trip.
3. **User Utterance (`EchoApp` → `EchoBridge` → `echo_core.cognitive`):** User submits text in the lightweight popover. `EchoBridge` opens an SSE stream to `POST /v1/cognitive/chat`.
4. **Visual Thinking Cue (`EchoBehaviour` → `AnimationSystem`):** State transitions to `think` while `CognitiveEngine` gathers context.
5. **Context Assembly & Streaming (`CognitiveEngine`):** Queries `Memory` (short-term + preferences + relevant episodic/semantic), optional `RAG`, and `Personality` prompt directives; streams tokens from `LLMProvider`.
6. **Response Presentation (`EchoApp` + `AnimationSystem`):** Tokens render live in the popover while `AnimationSystem` reflects `talk`/attentive cues. Upon completion, `Memory` updates short-term session turns, and `EchoBehaviour` returns to `attentive_idle`.

---

## Scenario C — User Asks ECHO to Remember Something

**Goal:** Explicit, structured, inspectable memory creation with duplicate detection and user control.

1. **Intent Recognition (`CognitiveEngine`):** User says *"Remember that my thesis deadline is March 15 and I prefer concise bullet points."* `CognitiveEngine` detects explicit memory intent and produces structured candidate items (never raw unparsed blob dumps).
2. **Classification & Routing:**
   - *"thesis deadline is March 15"* → `SemanticMemory` candidate (`importance: high`, `source: explicit_user`, `confidence: 1.0`).
   - *"prefer concise bullet points"* → routed through `RapidLearning` → `PreferenceMemory` (`key: response.format`, `value: concise_bullets`).
3. **Deduplication & Conflict Resolution (`MemoryEngine`):** Queries existing SQLite records via FTS5 + embedding similarity. If an older thesis deadline exists, it marks the old record `superseded_by = new_id` rather than silently corrupting history or keeping contradictory duplicates.
4. **Persistence & Confirmation (`Storage` → `EchoApp`):** Records commit to `echo.db` in SQLite `WAL` mode. `CognitiveEngine` confirms cleanly to the user what was saved, and the Memory Inspector UI reflects the new editable entries.

---

## Scenario D — User Asks a Question Requiring Previous Knowledge

**Goal:** Combine personal memories and local documents with strict attribution and no hallucinated sources.

1. **Query Analysis (`CognitiveEngine`):** User asks *"What did my notes say about the caching bug we discussed last week?"* `CognitiveEngine` generates parallel retrieval queries for `Memory` and `RAG`.
2. **Memory Recall (`MemoryEngine`):** Searches `EpisodicMemory` (filtered by recency ~last week + semantic/FTS5 match) and `SemanticMemory` + active `PreferenceMemory`.
3. **Hybrid RAG Retrieval (`RAGEngine`):**
   - Runs **BM25 lexical search** (`SQLite FTS5`) + **cosine vector similarity** over user-indexed notes.
   - Merges rankings via **Reciprocal Rank Fusion (RRF)** and drops chunks below relevance threshold.
4. **Budgeted Context Assembly (`CognitiveEngine`):** Packs system personality + preferences + top episodic hits + top grounded RAG chunks with explicit `[source_id, path, section]` tags within the prompt token budget.
5. **Grounded Generation & Attribution:** `LLMProvider` generates an answer instructed to distinguish remembered conversation context from cited note excerpts; `EchoApp` displays clickable citations alongside the response.

---

## Scenario E — User Corrects ECHO

**Goal:** Immediate, reversible behavioural/style adaptation without fragile online NN retraining.

1. **Feedback Capture (`CognitiveEngine` / `EchoBehaviour`):**
   - *Explicit:* User says *"Stop hovering near my cursor when I'm coding"* or *"That's wrong, use Swift Testing not XCTest."*
   - *Implicit:* User repeatedly drags ECHO away or closes a proactive prompt within 2 seconds.
2. **Interpretation (`RapidLearningEngine`):** Classifies feedback type (`behaviour_policy_correction` vs `factual_correction` vs `style_preference`) and computes confidence.
3. **Dual Update:**
   - Factual correction updates `SemanticMemory` (superseding the wrong fact).
   - Behavioural/style correction creates a bounded `BehaviourPolicyDelta` (e.g., `context(app_category=coding) -> cursor_follow: -0.5`) or `PreferenceMemory` rule (`testing_framework: swift-testing`).
4. **Live Push & Audit (`EchoBridge` WS → `EchoBehaviour` + `Storage`):** `learning_events` logs the exact `before/after` diff with an `event_id` for rollback. `WS /v1/events` pushes the new policy delta to Swift `EchoBehaviour`, taking effect on the very next decision tick.
5. **Reversibility:** User can inspect recent adaptations and click **Undo** (or say *"undo that rule"*), restoring the exact prior state.

---

## Scenario F — ECHO Executes a Task (Controlled Agent)

**Goal:** Safe, transparent multi-step execution with human approval before impactful actions.

1. **Goal & Planning (`CognitiveEngine` → `AgentEngine`):** User requests *"Find my draft architecture PDFs in Documents and organize them into a `specs/` subfolder."* `TaskManager` creates a `Task` (`state: planning`), and `Planner` decomposes it into typed tool calls via `ToolRegistry` schemas.
2. **Step 1 — Read-Only Discovery (`ToolSystem`):** `ToolSelector` picks `fs.search(path=~/Documents, pattern=*arch*.pdf)` (`Tier 0: Read-Only`). `SecurityGate` verifies path is within user-allowed scope and executes. `BehaviourEngine` displays `working/focused` state.
3. **Step 2 — Approval Gate (`SecurityGate` → `EchoApp`):** Moving files is `Tier 1/2 (Side-Effecting)`. `AgentEngine` transitions to `awaiting_approval` and sends the exact file list + source/destination diff over `WS /v1/events`. `EchoApp` shows a native Swift approval sheet (`Approve` / `Cancel`), and ECHO shifts to an attentive waiting pose.
4. **Execution & Verification (`ExecutionEngine` → `Verifier`):** Upon explicit user approval (`POST /v1/agent/approve`), `ToolSystem` moves the files, logs every operation to `tool_audit_log`, and `Verifier` checks destination paths exist.
5. **Completion & Procedural Learning (`Reporter` → `Memory`):** `AgentEngine` reports results, records an `Episodic` summary (and optional `Procedural` recipe if confirmed), and `BehaviourEngine` performs a subtle completion nod before returning to idle.

---

## Scenario G — Voice Interaction

**Goal:** Low-latency audio loop with natural barge-in and synchronized character expression.

1. **Activation (`EchoPlatform.Voice`):** User presses the push-to-talk hotkey (or clicks mic button). `SecuritySystem` confirms Microphone (and Speech if local) TCC authorization.
2. **Listening & Animation (`AVAudioEngine` → `BehaviourEngine` & `AnimationSystem`):** Mic audio streams into `AVAudioEngine`. `BehaviourEngine` enforces top-priority `listen` state; live audio RMS levels subtly pulse ECHO's listening indicator/posture.
3. **Transcription (`STTProvider`):** Speech recognition (on-device `Speech` / local Whisper or streaming cloud STT) emits partial and final transcripts across `EchoBridge`.
4. **Cognition & Streaming TTS (`CognitiveEngine` → `TTSProvider`):** `CognitiveEngine` streams sentence-segmented text to `TTSProvider`. `EchoBehaviour` transitions `think -> talk`.
5. **Playback & Barge-In (`AVAudioEngine` ↔ `AnimationSystem`):** Playback audio envelopes drive smooth `talk` mouth/glow animation. If VAD detects the user speaking mid-reply (barge-in), `EchoPlatform.Voice` immediately stops `AVAudioEngine` playback, cancels the active SSE stream, and snaps cleanly back to `listen`.

---

## Scenario H — Desktop Perception (Opt-In & Privacy-Preserving)

**Goal:** Provide relevant workspace context only when permitted, preferring minimal local extraction over raw screenshots.

1. **Permission & Toggle Check (`SecuritySystem`):** Every perception read checks both (a) master user toggle and (b) macOS TCC authorization (`Accessibility` / `Screen Recording`). If disabled or denied, Perception returns `unavailable` cleanly with zero crashes.
2. **Denylist Gate (`EchoPlatform.Perception`):** Checks `NSWorkspace.frontmostApplication.bundleIdentifier` against sensitive apps (e.g., Keychain, 1Password, banking/private browser windows). If matched, perception yields `redacted_private_context` immediately.
3. **Tiered Extraction:**
   - *Tier 1 (Default when context requested):* `AXUIElement` reads active window title and explicitly selected text only; redacts likely secret patterns (API keys/tokens).
   - *Tier 2 (User-triggered visual query):* `ScreenCaptureKit` captures a single frame in memory → Apple `Vision` runs local OCR first. Only if visual layout reasoning is required and explicitly allowed is the cropped/downscaled image sent to a multimodal `LLMProvider`.
4. **Ephemeral Lifecycle:** Raw pixel buffers are zeroed/released immediately after OCR/inference and are **never** written to disk or RAG unless the user explicitly saves a note/capture. A persistent subtle indicator on ECHO signals whenever Perception is active.
