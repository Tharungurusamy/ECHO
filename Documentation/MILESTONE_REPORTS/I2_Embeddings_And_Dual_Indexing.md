# Milestone Report — `PHASE-I` Milestone `I2`: Local Apple Silicon Embeddings & Dual Indexing (`FTS5` + `VectorIndex`)

- **Date Completed:** `2026-12-08`
- **Decision Reference:** `ADR-045`
- **Status:** `COMPLETED & VERIFIED`

---

## 1. Benchmark Summary (`Apple Silicon M5`, `N = 1,200` chunks, `dim = 384`, `float32`)

Environment verified inside isolated `backend/.venv`: `Python 3.12.16`, `SQLite 3.54.1` (`enable_load_extension: True`), `PyTorch 2.15.0` (`MPS built & available: True`). `numpy`, `sqlite-vec`, `lancedb`, and `sentence-transformers` are not installed.

| Stage | CPU (`float32`) | MPS (`float32`) | Winner & Architectural Outcome |
| :--- | :--- | :--- | :--- |
| **Batched Local Embed (`1,200` chunks)** | **`32.4 ms`** (`37,069 chunks/s`) | `185.9 ms` (`6,454 chunks/s`) | **CPU** (avoids MPS dispatch/copy overhead on local RAG batch sizes) |
| **SQLite WAL BLOB Insert (`1,200` rows)** | **`5.5 ms`** (`BEGIN IMMEDIATE`) | N/A | **SQLite BLOB** (`ON DELETE CASCADE` ACID parity inside `echo.db`) |
| **Cold Matrix Load (`1,200 x 384`)** | **`3.6 ms`** | N/A | **SQLite + `torch.frombuffer`** (NumPy-free) |
| **Exact Cosine Top-5 Search** | **`0.017 ms`** (`17 µs`) | `0.671 ms` | **CPU** (~39x lower query latency than MPS on `N <= 10K`) |

Outcome recorded in [`docs/TECH_STACK.md`](../../docs/TECH_STACK.md) and [`docs/ARCHITECTURAL_DECISIONS.md`](../../docs/ARCHITECTURAL_DECISIONS.md) (`ADR-045`): use native SQLite `rag_chunk_vectors` BLOB + cached PyTorch CPU `SQLiteVectorIndex` behind a swappable `VectorIndex` protocol (`sqlite-vec` / `LanceDB` future seam for `100K+` scale) rather than introducing standalone wheels or uncoordinated sidecar directories.

---

## 2. Deliverables Implemented

1. **SQLite Migration `v4` (`backend/echo_core/storage/sqlite.py`):**
   - `rag_chunks_fts` external-content FTS5 (`unicode61`) with `rag_chunks_ai` / `rag_chunks_ad` / `rag_chunks_au` triggers and idempotent `INSERT INTO rag_chunks_fts(rag_chunks_fts) VALUES ('rebuild')`.
   - `rag_chunk_vectors` table (`chunk_id INTEGER PRIMARY KEY REFERENCES rag_chunks(id) ON DELETE CASCADE`, `source_id INTEGER NOT NULL REFERENCES rag_sources(id) ON DELETE CASCADE`, collection/model/dims/BLOB/norm).
2. **Offline `LocalEmbedder` (`backend/echo_core/rag/embedder.py`):**
   - Cross-process deterministic `LocalSubwordProjectionBackend` (`echo-local-subword-v1`, `blake2b` unigram + bigram + char 3–5-gram hashing with Rademacher sign bit), `torch.inference_mode()`, NumPy-free `array('f')` / `torch.frombuffer` serialization, bounded `OrderedDict` LRU cache, and `EmbeddingBackend` swap protocol.
3. **Dual Index Engine (`backend/echo_core/rag/dual_index.py` & `registry.py`):**
   - `VectorIndex` protocol, `SQLiteVectorIndex` (signature-checked cached CPU `(N, D)` tensor snapshot + cosine top-K), `DualIndexStore` (operator-safe `build_safe_fts_query` BM25 search, vector search, `reindex_missing`, `rag_chunks_fts_docsize` sync verification).
   - Wired optional `dual_index` directly into `SourceRegistry.upsert_source_and_chunks` & `RagIngestionPipeline` inside single `BEGIN IMMEDIATE` transactions (rolling back cleanly on encoder error and cascading deletes across all three stores).
4. **Verification Suite (`backend/tests/test_rag_embeddings_and_dual_index.py`, `7` tests):**
   - `v3 -> v4` backfill migration + `reindex_missing()`, `LocalEmbedder` determinism/LRU/batching, CPU vs MPS cosine parity (`>= 0.9999`), operator-safe FTS5 + collection-scoped vector search, `100%` stale-chunk deletion integrity across edits/deletes/`prune_deleted`, atomic rollback on encoder failure, and `1,050`-chunk throughput benchmark.

---

## 3. Verification Results

- `"./scripts/verify.sh"`:
  - Swift Build & Tests: **`164/164` tests across `24` suites in `11.122s`**, **`0` warnings**
  - Ruff Lint: **`All checks passed!`**
  - Python `pytest`: **`58 passed, 2 warnings in 6.29s`**
- `codesign --verify --deep --strict "dist/Echo.app"`: **`CODESIGN_STRICT_OK`**
- Module Boundary Audit: **`BOUNDARY_CLEAN`**
