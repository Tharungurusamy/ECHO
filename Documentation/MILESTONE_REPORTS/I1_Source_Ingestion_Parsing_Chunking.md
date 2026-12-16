# Milestone Report: `PHASE-I` Milestone `I1` — Source Ingestion, Parsing, Normalization & Structure-Aware Chunking (`2026-12-08`)

- **Status:** `COMPLETED & VERIFIED` (`ADR-044`)
- **Objective:** Build deterministic, containment-safe ingestion for user-selected `.md`, `.txt`, and `.pdf` files/folders with `sha256`/`mtime_ns` incremental skipping, Unicode normalization, and structure-aware chunking preserving headings and 1-based page numbers.
- **Files Created / Modified:**
  - Created: [`backend/echo_core/rag/{__init__.py,types.py,normalizer.py,parsers.py,chunker.py,registry.py}`](../../backend/echo_core/rag/__init__.py), [`backend/tests/test_rag_ingestion_and_chunking.py`](../../backend/tests/test_rag_ingestion_and_chunking.py) (`+4` tests).
  - Modified: [`backend/echo_core/storage/sqlite.py`](../../backend/echo_core/storage/sqlite.py) (`MigrationSpec` `v3` `rag_sources` & `rag_chunks`), [`backend/tests/test_sqlite_bootstrap.py`](../../backend/tests/test_sqlite_bootstrap.py), [`backend/tests/test_memory_schema_and_repository.py`](../../backend/tests/test_memory_schema_and_repository.py).
- **Verification Results:**
  - `./scripts/verify.sh && codesign --verify --deep --strict "dist/Echo.app"`: **`164/164` Swift tests (`24` suites in `11.416s`, `0` warnings)**, Ruff **`All checks passed!`**, **`51/51` `pytest` (`5.68s`)**, **`CODESIGN_STRICT_OK`**, module boundary audit **`BOUNDARY_CLEAN`**.
- **Next Sequential Milestone:** **`PHASE-I` Milestone `I2` — Local Apple Silicon Embeddings & Dual Indexing (`FTS5` + `VectorIndex` Benchmark)** (awaiting user approval).
