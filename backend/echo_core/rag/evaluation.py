"""Offline RAG retrieval evaluation suite (`Recall@K`, `MRR`, citation & noise accuracy) (`I4`)."""

from __future__ import annotations

from collections.abc import Sequence
from dataclasses import dataclass
from pathlib import Path

from echo_core.rag.citations import RAGContextPacker
from echo_core.rag.retriever import HybridRetriever


@dataclass(frozen=True, slots=True)
class RagEvalCase:
    """Curated evaluation query paired with expected document/section attribution."""

    query: str
    expected_filename: str | None
    expected_section: str | None = None
    collections: tuple[str, ...] | None = None
    expect_empty: bool = False


@dataclass(frozen=True, slots=True)
class RagCaseResult:
    """Per-case measured retrieval and citation evaluation result."""

    query: str
    expect_empty: bool
    found_rank: int | None
    reciprocal_rank: float
    recalled: bool
    citation_accurate: bool
    returned_filenames: tuple[str, ...]


@dataclass(frozen=True, slots=True)
class RagEvalReport:
    """Aggregate offline RAG retrieval quality report (`Recall@K`, `MRR`, citations)."""

    k: int
    total_cases: int
    positive_cases: int
    noise_cases: int
    recall_at_k: float
    mrr: float
    citation_accuracy: float
    noise_refusal_rate: float
    case_results: tuple[RagCaseResult, ...]


class RagEvaluator:
    """Computes `Recall@K`, `MRR`, citation alignment, and noise refusal offline."""

    def __init__(
        self,
        retriever: HybridRetriever,
        *,
        packer: RAGContextPacker | None = None,
    ) -> None:
        self._retriever = retriever
        self._packer = packer or RAGContextPacker()

    def evaluate(
        self,
        cases: Sequence[RagEvalCase],
        *,
        k: int = 5,
    ) -> RagEvalReport:
        """Evaluate ``cases`` against the currently indexed RAG corpus."""
        if k <= 0:
            raise ValueError(f"k must be positive, got {k}")
        if not cases:
            return RagEvalReport(
                k=k,
                total_cases=0,
                positive_cases=0,
                noise_cases=0,
                recall_at_k=0.0,
                mrr=0.0,
                citation_accuracy=0.0,
                noise_refusal_rate=0.0,
                case_results=(),
            )

        results: list[RagCaseResult] = []
        positive_count = 0
        recall_hits = 0
        rr_sum = 0.0
        citation_hits = 0
        noise_count = 0
        noise_refused = 0

        for case in cases:
            hits = self._retriever.search(
                case.query,
                limit=k,
                collections=case.collections,
            )
            packed = self._packer.pack(hits, max_chunks=k)
            returned_names = tuple(Path(hit.source_path).name for hit in hits)

            if case.expect_empty:
                noise_count += 1
                refused = len(hits) == 0 and len(packed.citations) == 0
                if refused:
                    noise_refused += 1
                results.append(
                    RagCaseResult(
                        query=case.query,
                        expect_empty=True,
                        found_rank=None,
                        reciprocal_rank=0.0,
                        recalled=refused,
                        citation_accurate=refused,
                        returned_filenames=returned_names,
                    )
                )
                continue

            positive_count += 1
            found_rank: int | None = None
            for rank, hit in enumerate(hits, start=1):
                if case.expected_filename and Path(hit.source_path).name == case.expected_filename:
                    if case.expected_section is None or hit.section == case.expected_section:
                        found_rank = rank
                        break

            recalled = found_rank is not None
            rr = (1.0 / found_rank) if found_rank is not None else 0.0
            if recalled:
                recall_hits += 1
                rr_sum += rr

            citation_ok = False
            if packed.citations and case.expected_filename:
                citation_ok = any(
                    Path(cit.source_path).name == case.expected_filename
                    and cit.file_uri.startswith("file://")
                    and (case.expected_section is None or cit.section == case.expected_section)
                    for cit in packed.citations
                )
            if citation_ok:
                citation_hits += 1

            results.append(
                RagCaseResult(
                    query=case.query,
                    expect_empty=False,
                    found_rank=found_rank,
                    reciprocal_rank=round(rr, 4),
                    recalled=recalled,
                    citation_accurate=citation_ok,
                    returned_filenames=returned_names,
                )
            )

        recall_at_k = (recall_hits / positive_count) if positive_count > 0 else 1.0
        mrr = (rr_sum / positive_count) if positive_count > 0 else 1.0
        citation_accuracy = (citation_hits / positive_count) if positive_count > 0 else 1.0
        noise_refusal = (noise_refused / noise_count) if noise_count > 0 else 1.0

        return RagEvalReport(
            k=k,
            total_cases=len(cases),
            positive_cases=positive_count,
            noise_cases=noise_count,
            recall_at_k=round(recall_at_k, 4),
            mrr=round(mrr, 4),
            citation_accuracy=round(citation_accuracy, 4),
            noise_refusal_rate=round(noise_refusal, 4),
            case_results=tuple(results),
        )


__all__ = [
    "RagCaseResult",
    "RagEvalCase",
    "RagEvalReport",
    "RagEvaluator",
]
