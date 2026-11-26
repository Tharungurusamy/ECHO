# ECHO — Active Tasks

> **Active Macro Phase:** **Phase 1** — Desktop Body & Visual Foundation  
> **Last Completed Milestone:** `A12` (`COMPLETED` — 2026-11-26)  
> **Next Milestone:** `A13` / Phase B (`READY` — Awaiting User Approval)  
> **Status Legend:** `[ ]` Pending | `[/]` In Progress | `[x]` Verified Complete | `[!]` Blocked

---

## Milestone `A12` Task Checklist (`COMPLETED`)

- [x] **A12.1 — Memory Types & Schema:** Created `MemoryCategory`, `MemorySource` (explicit vs coarse vs derived vs imported provenance), `MemoryStatus`, `MemoryRelationshipType`, `MemoryRelationship`, bounded `MemoryConfiguration`, `MemoryRecord`, `MemoryCandidate`, `MemoryExportEnvelope`, and `MemoryError`.
- [x] **A12.2 — Persistent SQLite Storage:** Created `MemoryRepository`, `InMemoryMemoryStore` fallback, and `SQLiteMemoryStore` using system `SQLite3` (`3.51.0`) under `~/Library/Application Support/ECHO/memory/` (`0700`/`0600`), WAL mode, atomic transactions, schema migration (`v1 -> v2`), and corruption quarantine recovery.
- [x] **A12.3 — Coordinator, Retrieval & Lifecycle:** Created `MemoryRetrievalService` (deterministic lexical + importance/confidence/recency/provenance scoring, deleted/expired exclusion, 1-hop relationships), `MemoryLifecyclePolicy` (expiration/stale archival, tombstone purge, authoritative-preserving capacity pruning), and `MemoryCoordinator` (controlled creation, dedup/conflict preservation, full CRUD, `clearAllMemories()`, validated JSON export/import, Phase B AI compatibility protocols).
- [x] **A12.4 — Lifecycle Integration & Verification:** Wired `memoryCoordinator` startup maintenance & `shutdown()` into `AppDelegate`; added `EchoMemoryTests` (`6` comprehensive suites) + updated `EchoAppTests` (`67/67` tests across `13` suites passed in `0.705s`), verified zero network API references, signed `dist/Echo.app`, and verified live GUI + Application Support SQLite permissions + 8s idle telemetry (`PID 10193`, `6.8%` idle CPU, `71744 KB` RSS, WindowServer `id=1287`, clean quit).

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

---

## Upcoming Milestones (Not Yet Active)

- **`A13` / Phase B:** Awaiting user specification/approval.
