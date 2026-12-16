# Session 41 — `PHASE-I` Milestone `I2`: Local Apple Silicon Embeddings & Dual Indexing (`2026-12-08`)

- **Policy Mode:** Single-Agent Operating Policy (`ECHO Principal Agent`, zero second agent, zero Swarm).
- **Status:** Completed & Verified (`I2` Closed, `ADR-045`).

---

## 1. Summary of Work Performed

1. **Environment & M5 Vector/Embedding Benchmark:**
   - Verified `backend/.venv` (`Python 3.12.16`, `SQLite 3.54.1` with `enable_load_extension=True`, `PyTorch 2.15.0` with MPS available, zero `numpy`/`sqlite-vec`/`lancedb`).
   - Benchmarked `1,200 x 384` float32 chunks on Apple M5 (`CPU = 32.4 ms` embed vs `185.9 ms` MPS; `5.5 ms` SQLite WAL BLOB insert; `3.6 ms` cold load; `0.017 ms` CPU top-5 cosine search vs `0.671 ms` MPS).
2. **SQLite Schema `v4` (`backend/echo_core/storage/sqlite.py`):**
   - Added `_V4_RAG_DUAL_INDEX_DDL_STATEMENTS` creating external-content `rag_chunks_fts` + `ai`/`ad`/`au` triggers + `VALUES ('rebuild')` and `rag_chunk_vectors` with `ON DELETE CASCADE` to `rag_chunks(id)` & `rag_sources(id)`.
3. **Offline Embedder & Dual Indexing (`backend/echo_core/rag/`):**
   - Created `embedder.py` (`LocalEmbedder`, `LocalSubwordProjectionBackend`, `blake2b` subword projection, `array('f')` zero-NumPy serialization, bounded LRU) and `dual_index.py` (`VectorIndex`, `SQLiteVectorIndex`, `DualIndexStore` verifying `rag_chunks_fts_docsize` parity).
   - Integrated optional transactional `dual_index` directly into `SourceRegistry.upsert_source_and_chunks` & `RagIngestionPipeline` (`registry.py`, `__init__.py`).
4. **Bugs Caught & Fixed During Testing:**
   - Replaced `WHERE id NOT IN (SELECT rowid FROM rag_chunks_fts)` in `v4` migration with `INSERT INTO rag_chunks_fts(rag_chunks_fts) VALUES ('rebuild')` and switched `DualIndexStore.stats()` from `COUNT(*) FROM rag_chunks_fts` to `rag_chunks_fts_docsize` because external-content FTS5 reads the backing table on `SELECT`.
   - Replaced erroneous `self._db.transaction()` in `reindex_missing()` with explicit `BEGIN IMMEDIATE` / `COMMIT` / `ROLLBACK` matching `SQLiteDatabase`.

---

## 2. Verification Results

- `"./scripts/verify.sh"`: **`164/164` Swift tests (`24` suites in `11.122s`, `0` warnings)** · Ruff **`All checks passed!`** · **`58/58` `pytest` (`6.29s`)**
- `codesign --verify --deep --strict "dist/Echo.app"`: **`CODESIGN_STRICT_OK`**
- Module Boundary Audit: **`BOUNDARY_CLEAN`**

---

## 3. Next Step

Await explicit user approval before starting **`PHASE-I` Milestone `I3` (Hybrid Search BM25 + Vector RRF, Filtering, Context Assembly & Citations)**.
