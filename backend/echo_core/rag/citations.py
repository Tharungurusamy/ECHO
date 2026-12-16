"""Grounded RAG citation formatting and token-budgeted context packing (`PHASE-I I3`)."""

from __future__ import annotations

from collections.abc import Sequence
from dataclasses import dataclass
from pathlib import Path
from typing import Any

from echo_core.cognitive.prompt import PromptContextBlock
from echo_core.rag.retriever import HybridSearchHit


def format_citation_snippet(content: str, *, max_chars: int = 220) -> str:
    """Collapse internal whitespace and build a compact display snippet."""
    collapsed = " ".join(content.split())
    if max_chars <= 0:
        return ""
    if len(collapsed) <= max_chars:
        return collapsed
    cutoff = max(1, max_chars - 3)
    sliced = collapsed[:cutoff].rstrip()
    if " " in sliced and cutoff > 24:
        sliced = sliced.rsplit(" ", 1)[0]
    return f"{sliced}..."


def _estimate_text_tokens(text: str) -> int:
    stripped = text.strip()
    if not stripped:
        return 0
    return max(1, (len(stripped) + 3) // 4)


@dataclass(frozen=True, slots=True)
class RagCitation:
    """Explicit grounded source attribution emitted alongside cognitive answers."""

    citation_index: int
    chunk_id: int
    source_id: int
    collection: str
    source_path: str
    section: str | None
    page_number: int | None
    chunk_index: int
    snippet: str
    rrf_score: float
    lexical_score: float
    vector_score: float | None
    matched_modes: tuple[str, ...]

    @property
    def file_uri(self) -> str:
        """Clickable local `file://` URL with optional `#page=N` fragment."""
        try:
            uri = Path(self.source_path).as_uri()
        except ValueError:
            uri = f"file://{self.source_path}"
        if self.page_number is not None and self.page_number >= 1:
            return f"{uri}#page={self.page_number}"
        return uri

    def to_dict(self) -> dict[str, Any]:
        """Serialize into a JSON/SSE-ready dictionary preserving full provenance."""
        return {
            "citation_index": self.citation_index,
            "chunk_id": self.chunk_id,
            "source_id": self.source_id,
            "collection": self.collection,
            "source_path": self.source_path,
            "file_uri": self.file_uri,
            "section": self.section,
            "page_number": self.page_number,
            "chunk_index": self.chunk_index,
            "snippet": self.snippet,
            "rrf_score": self.rrf_score,
            "lexical_score": self.lexical_score,
            "vector_score": self.vector_score,
            "matched_modes": list(self.matched_modes),
        }


@dataclass(frozen=True, slots=True)
class PackedRagContext:
    """Packed prompt context blocks paired cleanly with matching `[1..N]` citations."""

    context_blocks: tuple[PromptContextBlock, ...]
    citations: tuple[RagCitation, ...]
    formatted_context: str
    used_tokens: int
    truncated_hits: int


class RAGContextPacker:
    """Packs gated hybrid RAG chunks within a strict token budget with 1-to-1 citations."""

    _HEADER = (
        "Ground factual answers in these retrieved local sources when relevant, "
        "citing supporting claims inline as [1], [2], etc. Only cite sources listed below:"
    )

    def pack(
        self,
        hits: Sequence[HybridSearchHit],
        *,
        max_tokens: int = 900,
        max_chunks: int = 5,
        max_snippet_chars: int = 220,
        block_priority: int = 700,
        label: str = "Retrieved Knowledge Context",
    ) -> PackedRagContext:
        """Build a budgeted `PromptContextBlock` and matching `RagCitation` list."""
        if max_tokens <= 0:
            raise ValueError(f"max_tokens must be positive, got {max_tokens}")
        if max_chunks <= 0:
            raise ValueError(f"max_chunks must be positive, got {max_chunks}")
        if not hits:
            return PackedRagContext(
                context_blocks=(),
                citations=(),
                formatted_context="",
                used_tokens=0,
                truncated_hits=0,
            )

        selected_hits = list(hits[:max_chunks])
        sections: list[str] = [self._HEADER]
        citations: list[RagCitation] = []
        truncated = max(0, len(hits) - len(selected_hits))

        for idx, hit in enumerate(selected_hits, start=1):
            filename = Path(hit.source_path).name or hit.source_path
            meta_parts = [f"source={filename}", f"path={hit.source_path}"]
            if hit.section:
                meta_parts.append(f"section={hit.section}")
            if hit.page_number is not None:
                meta_parts.append(f"page={hit.page_number}")
            entry_text = f"[{idx}] ({', '.join(meta_parts)})\n{hit.content.strip()}"

            candidate_body = "\n\n".join([*sections, entry_text])
            candidate_tokens = _estimate_text_tokens(f"[{label}]\n{candidate_body}")
            if candidate_tokens > max_tokens:
                if citations:
                    truncated += len(selected_hits) - (idx - 1)
                    break
                # Guarantee top-ranked chunk fits tight budgets by trimming body text cleanly.
                overhead_tokens = _estimate_text_tokens(
                    f"[{label}]\n{self._HEADER}\n\n[{idx}] ({', '.join(meta_parts)})\n"
                )
                remaining_tokens = max(16, max_tokens - overhead_tokens - 2)
                max_body_chars = max(48, remaining_tokens * 4)
                trimmed_body = format_citation_snippet(
                    hit.content,
                    max_chars=max_body_chars,
                )
                entry_text = f"[{idx}] ({', '.join(meta_parts)})\n{trimmed_body}"

            sections.append(entry_text)
            citations.append(
                RagCitation(
                    citation_index=idx,
                    chunk_id=hit.chunk_id,
                    source_id=hit.source_id,
                    collection=hit.collection,
                    source_path=hit.source_path,
                    section=hit.section,
                    page_number=hit.page_number,
                    chunk_index=hit.chunk_index,
                    snippet=format_citation_snippet(hit.content, max_chars=max_snippet_chars),
                    rrf_score=hit.rrf_score,
                    lexical_score=hit.lexical_score,
                    vector_score=hit.vector_score,
                    matched_modes=hit.matched_modes,
                )
            )

        if not citations:
            return PackedRagContext(
                context_blocks=(),
                citations=(),
                formatted_context="",
                used_tokens=0,
                truncated_hits=len(hits),
            )

        formatted = "\n\n".join(sections)
        block = PromptContextBlock(label=label, content=formatted, priority=block_priority)
        used_tokens = _estimate_text_tokens(f"[{label}]\n{formatted}")
        return PackedRagContext(
            context_blocks=(block,),
            citations=tuple(citations),
            formatted_context=formatted,
            used_tokens=used_tokens,
            truncated_hits=truncated,
        )


__all__ = [
    "PackedRagContext",
    "RAGContextPacker",
    "RagCitation",
    "format_citation_snippet",
]
