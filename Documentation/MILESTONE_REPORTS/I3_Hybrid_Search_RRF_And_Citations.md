# Milestone Report — `PHASE-I` Milestone `I3`: Hybrid Search (`BM25 + Vector RRF`), Filtering, Context Assembly & Citations

- **Date Completed:** `2026-12-09`
- **Decision Reference:** `ADR-046`
- **Status:** `COMPLETED & VERIFIED`

---

## 1. Hybrid Retrieval & Context Assembly Architecture

1. **Parallel BM25 + Vector RRF (`backend/echo_core/rag/retriever.py`):**
   - `HybridRetriever` executes `DualIndexStore.search_lexical` and `DualIndexStore.search_vector` concurrently (`ThreadPoolExecutor(max_workers=2)` / `asyncio.gather(asyncio.to_thread(...))`) and merges candidates with Reciprocal Rank Fusion (`rrf_k = 60`).
   - Added a bounded query-term coverage normalization floor in `DualIndexStore.search_lexical` (`max(bm25_norm, 0.25 * coverage)`) so single- or two-document user collections—where SQLite `FTS5` IDF `log((N - n + 0.5) / (n + 0.5))` evaluates to `<= 0`—retain non-zero lexical scores on exact `MATCH` hits.
   - Added strict noise gating (`(lexical_score >= 0.05) OR (vector_score >= 0.18)`): unrelated conversational queries return `[]` instead of low-cosine random projection matches.
   - Added scaled Maximal Marginal Relevance (`mmr_lambda = 0.75`, normalizing `rrf_score / max_rrf` onto `[0, 1]` with `dedup_jaccard_threshold = 0.88`) to suppress overlapping near-duplicate chunks while preserving diverse evidence.
2. **Token-Budgeted Packing & Clickable Citations (`backend/echo_core/rag/citations.py`):**
   - `RAGContextPacker.pack(...)` builds a single prioritized `PromptContextBlock` (`[Retrieved Knowledge Context]`, `priority = 700` below `[User Preferences]` at `1000`) within strict `max_tokens` budgets paired 1-to-1 with `RagCitation` metadata (`citation_index`, `source_path`, `file_uri` with `#page=N`, `section`, `page_number`, `snippet`, `rrf_score`, `matched_modes`).
3. **Cognitive Chat Grounding & UDS Routes (`backend/echo_core/server/{schemas.py,app.py}` & `Sources/EchoBridge/BridgeDTOs.swift`):**
   - Exposed `POST /v1/rag/search` (`RagSearchRequest` / `RagSearchResponse`) and `"rag"` subsystem health on `GET /v1/health`.
   - Wired grounded RAG injection into `POST /v1/cognitive/chat` and emitted structured `citations` on SSE `metadata` & `done` events only when relevant chunks match (omitted cleanly when empty to preserve strict Swift `Equatable` parity).
   - Added `BridgeRagCitation` + defaulted request/event fields in `Sources/EchoBridge/BridgeDTOs.swift`.

---

## 2. Verification Summary (`test_rag_hybrid_and_citations.py` + Full Suite)

- **RRF vs Single-Mode (`test_rrf_hybrid_fusion_outperforms_single_mode_on_mixed_query`):** Mixed exact-identifier + conceptual query ranked the dual-matched chunk `#1` (`matched_modes == ("lexical", "vector")`, higher RRF score than both lexical-only trap and vector-only candidate).
- **Noise Refusal (`test_relevance_gate_rejects_unrelated_noise_with_empty_context` & E2E):** Unrelated baking query returned `[]`, produced zero prompt context blocks, injected zero `[Retrieved Knowledge Context]`, and emitted zero SSE `citations`.
- **MMR & Token Packing (`test_mmr_suppresses_near_duplicate_chunks_while_preserving_diversity`, `test_rag_context_packer_budget_and_clickable_file_uri_citations`):** Near-duplicate chunks were dropped in favor of distinct relevant chunks; tight vs generous budgets enforced 1-to-1 `file://` (`#page=N`) citations and `[User Preferences]` priority ordering.
- **Full Pipeline (`"./scripts/verify.sh" && codesign --verify --deep --strict "dist/Echo.app"`):**
  - Swift Build & Tests: **`164/164` tests across `24` suites in `12.518s`**, **`0` warnings**
  - Ruff Lint: **`All checks passed!`**
  - Python `pytest`: **`63 passed, 2 warnings in 7.85s`**
  - Code Signing & Boundaries: **`CODESIGN_STRICT_OK`**, **`BOUNDARY_CLEAN`**
