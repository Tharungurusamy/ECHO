# Engineering Session 40 — `PHASE-I` Milestone `I1`: RAG Ingestion, Parsing, Normalization & Chunker (`2026-12-08`)

- **Role:** `ECHO Principal Agent` (`echo-sidecar-engineer`, `echo-qa-engineer`, `echo-security-auditor`, `echo-build-verification`)
- **Status:** Completed & Verified (`I1`).
- **Implemented:**
  - Extended `backend/echo_core/storage/sqlite.py` with idempotent migration `v3` (`rag_sources`, `rag_chunks` with `ON DELETE CASCADE`, isolated from Memory Engine).
  - Created `backend/echo_core/rag/` (`types.py`, `normalizer.py`, `parsers.py`, `chunker.py`, `registry.py`, `__init__.py`) supporting `.md`/`.markdown`, `.txt`, and `.pdf` (pure-Python stream/`FlateDecode`/`ObjStm` extractor with optional `pypdf` delegation), NFC cleanup, hierarchical heading & PDF page-preserving chunking, root containment, and zero-parse skip on unchanged files.
  - Added `backend/tests/test_rag_ingestion_and_chunking.py` (`+4` tests) and updated `test_sqlite_bootstrap.py` & `test_memory_schema_and_repository.py`.
- **Verification:** `./scripts/verify.sh && codesign --verify --deep --strict "dist/Echo.app"` passed (**`164/164` Swift tests in `11.416s`**, `0` warnings, Ruff `All checks passed!`, **`51/51` `pytest` in `5.68s`**, `CODESIGN_STRICT_OK`, `BOUNDARY_CLEAN`).
- **Next:** Await user approval before starting **`PHASE-I` Milestone `I2` (Local Apple Silicon Embeddings & Dual Indexing Benchmark)**.
