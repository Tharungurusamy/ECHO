# ECHO — Active Tasks

> **Active Macro Phase:** **Phase 1** — Desktop Body & Visual Foundation  
> **Last Completed Milestone:** `A13` (`COMPLETED` — 2026-11-26)  
> **Next Milestone:** `A14` / Phase B (`READY` — Awaiting User Approval)  
> **Status Legend:** `[ ]` Pending | `[/]` In Progress | `[x]` Verified Complete | `[!]` Blocked

---

## Milestone `A13` Task Checklist (`COMPLETED`)

- [x] **A13.1 — Types, Normalization & Segmentation:** Created `MemoryIntelligenceTypes`, `MemoryTextNormalizer`, and `MemoryStatementSegmenter` enforcing input length/control-character bounds, Unicode NFC & contraction comparison normalization, and quote/abbreviation/decimal-safe segmentation.
- [x] **A13.2 — Signal Extraction, Classification & Scoring:** Created declarative `MemorySignalAnalyzer`, conservative `MemoryCategoryClassifier`, and bounded explainable `MemoryCandidateScorer` with typed `MemoryReasonCode`s and zero raw sensitive text logging.
- [x] **A13.3 — Eligibility, Deduplication & Engine Integration:** Created `MemoryCandidateEligibilityPolicy` (rejecting & redacting sensitive health/political/religious/identity/credential content, temporary context, uncertainty), `MemoryDuplicateAnalyzer` (exact/normalized/near-duplicate/contradiction/supersession while protecting `.explicitUser`), and `MemoryCandidateEngine` respecting `setAutomaticCandidateProcessingEnabled(_:)`, `dryRun`, and A12 `MemoryCoordinator` submission; wired programmatically into `AppDelegate`.
- [x] **A13.4 — Verification:** Added `EchoMemoryCandidateEngineTests` (`8` test suites covering A–I requirements) + updated `EchoAppTests` (`75/75` tests across `14` suites passed in `0.673s`), verified zero compiler warnings, zero network refs, zero direct SQLite in `Intelligence/`, signed `dist/Echo.app`, and live GUI launch (`PID 10931`, `5.6%` idle CPU, `69824 KB` RSS, WindowServer `id=1531`, clean quit).

---

## Completed Milestones in Macro Phase 1

- [x] **`A1`** — Application Bootstrap (`5/5` tests)
- [x] **`A2`** — Transparent Desktop Window Foundation (`9/9` tests)
- [x] **`A3`** — Rendering Surface & Renderer Foundation (`15/15` tests)
- [x] **`A4`** — Character Visual Foundation & Modular Character Rig (`19/19` tests)
- [x] **`A5`** — Character Animation Engine & Natural Idle Behaviour (`24/24` tests)
- [x] **`A6`** — Desktop Movement Engine & Navigation Foundation (`31/31` tests)
- [x] **`A7`** — Direct Pointer Interaction, Dragging & Cursor Awareness (`36/36` tests)
- [x] **`A8`** — Autonomous Presence & Behavior State Machine (`43/43` tests)
- [x] **`A9`** — Passive Desktop Context Awareness (`48/48` tests)
- [x] **`A10`** — Activity, Attention & Idle Awareness (`55/55` tests)
- [x] **`A11`** — Personality, Emotional Simulation & Behavioral Depth (`61/61` tests)
- [x] **`A12`** — Persistent Memory & Experience System (`67/67` tests)
- [x] **`A13`** — Intelligent Memory Candidate Engine (`75/75` tests)

---

## Upcoming Milestones (Not Yet Active)

- **`A14` / Phase B:** Awaiting user specification/approval.
