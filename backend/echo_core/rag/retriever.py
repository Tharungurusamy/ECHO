"""Hybrid RAG retriever combining FTS5 BM25 + dense VectorIndex via RRF (`PHASE-I I3`).

Executes lexical and semantic queries concurrently, fuses rankings deterministically
with Reciprocal Rank Fusion (RRF), filters out low-signal noise before prompt packing,
and optionally diversifies candidates via scaled Maximal Marginal Relevance (MMR).
"""

from __future__ import annotations

import asyncio
import re
from collections.abc import Sequence
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass, replace
from typing import TYPE_CHECKING

from echo_core.rag.dual_index import DualIndexStore, LexicalSearchHit, VectorSearchHit

if TYPE_CHECKING:
    from echo_core.rag.neural_models import RerankerBackend

_WORD_PATTERN = re.compile(r"[0-9A-Za-z_]+")


def _tokenize_for_diversity(text: str) -> frozenset[str]:
    return frozenset(_WORD_PATTERN.findall(text.lower()))


def _jaccard_similarity(left: frozenset[str], right: frozenset[str]) -> float:
    if not left or not right:
        return 0.0
    union = len(left | right)
    return len(left & right) / union if union > 0 else 0.0


@dataclass(frozen=True, slots=True)
class HybridSearchConfig:
    """Tunable parameters for parallel RRF fusion, noise gating, and MMR."""

    rrf_k: int = 60
    bm25_weight: float = 1.0
    vector_weight: float = 1.0
    candidate_pool_size: int = 24
    min_lexical_score: float = 0.05
    min_vector_similarity: float = 0.18
    min_rrf_score: float = 0.0
    enable_mmr: bool = True
    mmr_lambda: float = 0.75
    dedup_jaccard_threshold: float = 0.88
    enable_reranker: bool = True
    rerank_weight: float = 0.65

    def __post_init__(self) -> None:
        if self.rrf_k <= 0:
            raise ValueError(f"rrf_k must be positive, got {self.rrf_k}")
        if self.bm25_weight < 0.0 or self.vector_weight < 0.0:
            raise ValueError("bm25_weight and vector_weight must be non-negative")
        if self.bm25_weight == 0.0 and self.vector_weight == 0.0:
            raise ValueError("At least one of bm25_weight or vector_weight must be positive")
        if self.candidate_pool_size <= 0:
            raise ValueError(
                f"candidate_pool_size must be positive, got {self.candidate_pool_size}"
            )
        if not (0.0 <= self.min_lexical_score <= 1.0):
            raise ValueError(
                f"min_lexical_score must be in [0, 1], got {self.min_lexical_score}"
            )
        if not (-1.0 <= self.min_vector_similarity <= 1.0):
            raise ValueError(
                f"min_vector_similarity must be in [-1, 1], got {self.min_vector_similarity}"
            )
        if not (0.0 <= self.mmr_lambda <= 1.0):
            raise ValueError(f"mmr_lambda must be in [0, 1], got {self.mmr_lambda}")
        if not (0.0 < self.dedup_jaccard_threshold <= 1.0):
            raise ValueError(
                f"dedup_jaccard_threshold must be in (0, 1], got {self.dedup_jaccard_threshold}"
            )
        if not (0.0 <= self.rerank_weight <= 1.0):
            raise ValueError(f"rerank_weight must be in [0, 1], got {self.rerank_weight}")


@dataclass(frozen=True, slots=True)
class HybridSearchHit:
    """RRF-fused chunk hit carrying lexical, vector, and provenance metrics."""

    chunk_id: int
    source_id: int
    collection: str
    source_path: str
    section: str | None
    page_number: int | None
    chunk_index: int
    content: str
    rrf_score: float
    lexical_rank: int | None
    vector_rank: int | None
    bm25_score: float | None
    lexical_score: float
    vector_score: float | None
    matched_modes: tuple[str, ...]
    rerank_score: float | None = None


class HybridRetriever:
    """Runs parallel FTS5 + Vector cosine retrieval fused with RRF and relevance gating."""

    def __init__(
        self,
        dual_index: DualIndexStore,
        *,
        config: HybridSearchConfig | None = None,
        reranker: RerankerBackend | None = None,
    ) -> None:
        self._dual_index = dual_index
        self._config = config or HybridSearchConfig()
        self._reranker = reranker

    @property
    def dual_index(self) -> DualIndexStore:
        return self._dual_index

    @property
    def config(self) -> HybridSearchConfig:
        return self._config

    def search(
        self,
        query: str,
        *,
        limit: int = 8,
        collections: Sequence[str] | None = None,
        config: HybridSearchConfig | None = None,
    ) -> list[HybridSearchHit]:
        """Execute parallel BM25 + vector retrieval and return gated RRF results."""
        if limit <= 0:
            raise ValueError(f"limit must be positive, got {limit}")
        cleaned = query.strip()
        if not cleaned:
            return []

        cfg = config or self._config
        pool_limit = max(limit, cfg.candidate_pool_size)
        normalized_collections = (
            [col.strip() for col in collections if col.strip()] if collections else None
        )

        with ThreadPoolExecutor(max_workers=2) as executor:
            lexical_future = executor.submit(
                self._dual_index.search_lexical,
                cleaned,
                limit=pool_limit,
                collections=normalized_collections,
            )
            vector_future = executor.submit(
                self._dual_index.search_vector,
                cleaned,
                limit=pool_limit,
                collections=normalized_collections,
            )
            lexical_hits = lexical_future.result()
            vector_hits = vector_future.result()

        return self._finalize_hits(
            cleaned,
            lexical_hits,
            vector_hits,
            limit=limit,
            cfg=cfg,
        )

    async def search_async(
        self,
        query: str,
        *,
        limit: int = 8,
        collections: Sequence[str] | None = None,
        config: HybridSearchConfig | None = None,
    ) -> list[HybridSearchHit]:
        """Async variant executing BM25 and vector queries concurrently via threads."""
        if limit <= 0:
            raise ValueError(f"limit must be positive, got {limit}")
        cleaned = query.strip()
        if not cleaned:
            return []

        cfg = config or self._config
        pool_limit = max(limit, cfg.candidate_pool_size)
        normalized_collections = (
            [col.strip() for col in collections if col.strip()] if collections else None
        )

        lexical_hits, vector_hits = await asyncio.gather(
            asyncio.to_thread(
                self._dual_index.search_lexical,
                cleaned,
                limit=pool_limit,
                collections=normalized_collections,
            ),
            asyncio.to_thread(
                self._dual_index.search_vector,
                cleaned,
                limit=pool_limit,
                collections=normalized_collections,
            ),
        )
        return self._finalize_hits(
            cleaned,
            lexical_hits,
            vector_hits,
            limit=limit,
            cfg=cfg,
        )

    def _finalize_hits(
        self,
        query: str,
        lexical_hits: Sequence[LexicalSearchHit],
        vector_hits: Sequence[VectorSearchHit],
        *,
        limit: int,
        cfg: HybridSearchConfig,
    ) -> list[HybridSearchHit]:
        if self._reranker is None or not cfg.enable_reranker:
            return self._fuse_and_filter(lexical_hits, vector_hits, limit=limit, cfg=cfg)

        pool_cfg = replace(cfg, enable_mmr=False)
        candidates = self._fuse_and_filter(
            lexical_hits,
            vector_hits,
            limit=max(limit, cfg.candidate_pool_size),
            cfg=pool_cfg,
        )
        if len(candidates) <= 1:
            return candidates[:limit]

        scores = self._reranker.score_pairs(
            query,
            [f"{hit.section}: {hit.content}" if hit.section else hit.content for hit in candidates],
        )
        max_rrf = max(item.rrf_score for item in candidates) or 1e-9
        w_rerank = float(cfg.rerank_weight)

        reranked: list[HybridSearchHit] = []
        for hit, prob in zip(candidates, scores, strict=True):
            norm_rrf = hit.rrf_score / max_rrf
            blended = round((w_rerank * float(prob)) + ((1.0 - w_rerank) * norm_rrf), 8)
            reranked.append(replace(hit, rrf_score=blended, rerank_score=round(float(prob), 6)))

        reranked.sort(
            key=lambda item: (
                -item.rrf_score,
                -(item.rerank_score if item.rerank_score is not None else -1.0),
                item.chunk_id,
            )
        )
        if not cfg.enable_mmr:
            return reranked[:limit]
        return HybridRetriever._apply_mmr(reranked, limit=limit, cfg=cfg)

    @staticmethod
    def _fuse_and_filter(
        lexical_hits: Sequence[LexicalSearchHit],
        vector_hits: Sequence[VectorSearchHit],
        *,
        limit: int,
        cfg: HybridSearchConfig,
    ) -> list[HybridSearchHit]:
        lex_by_id: dict[int, tuple[int, LexicalSearchHit]] = {
            hit.chunk_id: (rank, hit) for rank, hit in enumerate(lexical_hits, start=1)
        }
        vec_by_id: dict[int, tuple[int, VectorSearchHit]] = {
            hit.chunk_id: (rank, hit) for rank, hit in enumerate(vector_hits, start=1)
        }

        all_chunk_ids = set(lex_by_id) | set(vec_by_id)
        if not all_chunk_ids:
            return []

        fused: list[HybridSearchHit] = []
        for chunk_id in all_chunk_ids:
            lex_entry = lex_by_id.get(chunk_id)
            vec_entry = vec_by_id.get(chunk_id)

            lexical_rank = lex_entry[0] if lex_entry is not None else None
            lexical_hit = lex_entry[1] if lex_entry is not None else None
            vector_rank = vec_entry[0] if vec_entry is not None else None
            vector_hit = vec_entry[1] if vec_entry is not None else None

            lexical_score = lexical_hit.normalized_score if lexical_hit is not None else 0.0
            bm25_score = lexical_hit.bm25_score if lexical_hit is not None else None
            vector_score = vector_hit.score if vector_hit is not None else None

            has_lexical_pass = (
                lexical_rank is not None and lexical_score >= cfg.min_lexical_score
            )
            has_vector_pass = (
                vector_rank is not None
                and vector_score is not None
                and vector_score >= cfg.min_vector_similarity
            )
            if not (has_lexical_pass or has_vector_pass):
                continue

            rrf_score = 0.0
            modes: list[str] = []
            if lexical_rank is not None:
                rrf_score += cfg.bm25_weight / (cfg.rrf_k + lexical_rank)
                modes.append("lexical")
            if vector_rank is not None:
                rrf_score += cfg.vector_weight / (cfg.rrf_k + vector_rank)
                modes.append("vector")

            if rrf_score < cfg.min_rrf_score:
                continue

            base = lexical_hit if lexical_hit is not None else vector_hit
            assert base is not None
            fused.append(
                HybridSearchHit(
                    chunk_id=base.chunk_id,
                    source_id=base.source_id,
                    collection=base.collection,
                    source_path=base.source_path,
                    section=base.section,
                    page_number=base.page_number,
                    chunk_index=base.chunk_index,
                    content=base.content,
                    rrf_score=round(rrf_score, 8),
                    lexical_rank=lexical_rank,
                    vector_rank=vector_rank,
                    bm25_score=bm25_score,
                    lexical_score=round(lexical_score, 6),
                    vector_score=round(vector_score, 6) if vector_score is not None else None,
                    matched_modes=tuple(modes),
                )
            )

        if not fused:
            return []

        fused.sort(
            key=lambda item: (
                -item.rrf_score,
                -(item.vector_score if item.vector_score is not None else -1.0),
                -item.lexical_score,
                item.chunk_id,
            )
        )

        if not cfg.enable_mmr or len(fused) <= 1:
            return fused[:limit]

        return HybridRetriever._apply_mmr(fused, limit=limit, cfg=cfg)

    @staticmethod
    def _apply_mmr(
        ranked: Sequence[HybridSearchHit],
        *,
        limit: int,
        cfg: HybridSearchConfig,
    ) -> list[HybridSearchHit]:
        max_rrf = max(item.rrf_score for item in ranked) or 1e-9
        tokens_by_id: dict[int, frozenset[str]] = {
            item.chunk_id: _tokenize_for_diversity(
                f"{item.section} {item.content}" if item.section else item.content
            )
            for item in ranked
        }

        remaining = list(ranked)
        selected: list[HybridSearchHit] = []
        lam = cfg.mmr_lambda

        while remaining and len(selected) < limit:
            if not selected:
                selected.append(remaining.pop(0))
                continue

            best_idx: int | None = None
            best_mmr = float("-inf")
            for idx, candidate in enumerate(remaining):
                cand_tokens = tokens_by_id[candidate.chunk_id]
                max_sim = max(
                    _jaccard_similarity(cand_tokens, tokens_by_id[chosen.chunk_id])
                    for chosen in selected
                )
                if max_sim >= cfg.dedup_jaccard_threshold:
                    continue
                normalized_rel = candidate.rrf_score / max_rrf
                mmr_value = lam * normalized_rel - (1.0 - lam) * max_sim
                if mmr_value > best_mmr:
                    best_mmr = mmr_value
                    best_idx = idx

            if best_idx is None:
                break
            selected.append(remaining.pop(best_idx))

        return selected


__all__ = [
    "HybridRetriever",
    "HybridSearchConfig",
    "HybridSearchHit",
]
