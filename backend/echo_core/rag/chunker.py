"""Structure-aware hierarchical text chunker with bounded tokens & overlap (`PHASE-I I1`)."""

from __future__ import annotations

import re

from echo_core.rag.normalizer import compute_sha256_text, estimate_rag_tokens
from echo_core.rag.types import ChunkConfig, ChunkDraft, ParsedBlock, ParsedDocument

_SENTENCE_SPLIT_RE = re.compile(r"(?<=[.!?])\s+")


def _split_oversized_text(text: str, max_tokens: int) -> list[str]:
    """Split oversized prose along paragraphs -> lines -> sentences -> words under `max_tokens`."""
    if estimate_rag_tokens(text) <= max_tokens:
        return [text]

    pieces: list[str] = []

    def _split_words(segment: str) -> list[str]:
        words = segment.split()
        out: list[str] = []
        buf: list[str] = []
        for word in words:
            candidate = " ".join([*buf, word]) if buf else word
            if buf and estimate_rag_tokens(candidate) > max_tokens:
                out.append(" ".join(buf))
                buf = [word]
            else:
                buf.append(word)
        if buf:
            out.append(" ".join(buf))
        return out

    def _split_sentences(segment: str) -> list[str]:
        sentences = [s.strip() for s in _SENTENCE_SPLIT_RE.split(segment) if s.strip()]
        if len(sentences) <= 1:
            return _split_words(segment)
        out: list[str] = []
        buf: list[str] = []
        for sent in sentences:
            if estimate_rag_tokens(sent) > max_tokens:
                if buf:
                    out.append(" ".join(buf))
                    buf = []
                out.extend(_split_words(sent))
                continue
            candidate = " ".join([*buf, sent]) if buf else sent
            if buf and estimate_rag_tokens(candidate) > max_tokens:
                out.append(" ".join(buf))
                buf = [sent]
            else:
                buf.append(sent)
        if buf:
            out.append(" ".join(buf))
        return out

    def _split_lines(segment: str) -> list[str]:
        lines = [ln.strip() for ln in segment.split("\n") if ln.strip()]
        if len(lines) <= 1:
            return _split_sentences(segment)
        out: list[str] = []
        buf: list[str] = []
        for ln in lines:
            if estimate_rag_tokens(ln) > max_tokens:
                if buf:
                    out.append("\n".join(buf))
                    buf = []
                out.extend(_split_sentences(ln))
                continue
            candidate = "\n".join([*buf, ln]) if buf else ln
            if buf and estimate_rag_tokens(candidate) > max_tokens:
                out.append("\n".join(buf))
                buf = [ln]
            else:
                buf.append(ln)
        if buf:
            out.append("\n".join(buf))
        return out

    paragraphs = [p.strip() for p in text.split("\n\n") if p.strip()]
    buf: list[str] = []
    for para in paragraphs:
        if estimate_rag_tokens(para) > max_tokens:
            if buf:
                pieces.append("\n\n".join(buf))
                buf = []
            pieces.extend(_split_lines(para))
            continue
        candidate = "\n\n".join([*buf, para]) if buf else para
        if buf and estimate_rag_tokens(candidate) > max_tokens:
            pieces.append("\n\n".join(buf))
            buf = [para]
        else:
            buf.append(para)
    if buf:
        pieces.append("\n\n".join(buf))
    return pieces


def _trailing_overlap(text: str, overlap_tokens: int) -> str:
    if overlap_tokens <= 0:
        return ""
    words = text.split()
    if len(words) <= 1:
        return ""
    selected: list[str] = []
    for word in reversed(words):
        candidate = " ".join([word, *selected]) if selected else word
        if selected and estimate_rag_tokens(candidate) > overlap_tokens:
            break
        selected.insert(0, word)
        if estimate_rag_tokens(" ".join(selected)) >= overlap_tokens:
            break
    # Never carry the entire previous chunk verbatim if only 1 huge word matched.
    if len(selected) >= len(words):
        return " ".join(words[max(1, len(words) // 2) :])
    return " ".join(selected)


class StructureAwareChunker:
    """Builds bounded chunks respecting section headings and PDF page boundaries."""

    def __init__(self, config: ChunkConfig = ChunkConfig()) -> None:
        self.config = config

    def chunk_document(
        self,
        document: ParsedDocument,
        *,
        collection: str = "default",
    ) -> list[ChunkDraft]:
        """Chunk normalized blocks while never merging across sections or PDF pages."""
        if not document.blocks:
            return []

        drafts: list[ChunkDraft] = []
        grouped: list[tuple[str, int | None, list[ParsedBlock]]] = []
        for block in document.blocks:
            if (
                grouped
                and grouped[-1][0] == block.section
                and grouped[-1][1] == block.page_number
            ):
                grouped[-1][2].append(block)
            else:
                grouped.append((block.section, block.page_number, [block]))

        for section, page_number, blocks in grouped:
            base_start = blocks[0].char_start
            combined_text = "\n\n".join(b.text for b in blocks if b.text.strip())
            if not combined_text:
                continue

            sub_chunks = self._pack_group(combined_text)
            local_offset = 0
            for piece in sub_chunks:
                start = base_start + local_offset
                end = start + len(piece)
                local_offset += len(piece)
                drafts.append(
                    ChunkDraft(
                        chunk_index=len(drafts),
                        section=section,
                        page_number=page_number,
                        token_count=estimate_rag_tokens(piece),
                        char_start=start,
                        char_end=end,
                        content=piece,
                        content_sha256=compute_sha256_text(piece),
                        metadata={
                            "collection": collection,
                            "media_type": document.media_type,
                            "title": document.title,
                            "section": section,
                            "page_number": page_number,
                        },
                    )
                )

        return drafts

    def _pack_group(self, combined_text: str) -> list[str]:
        segments = _split_oversized_text(combined_text, self.config.target_tokens)
        if len(segments) <= 1:
            return [segments[0]] if segments and segments[0].strip() else []

        packed: list[str] = []
        current = ""
        for seg in segments:
            if not current:
                current = seg
                continue
            merged = f"{current}\n\n{seg}"
            if estimate_rag_tokens(merged) <= self.config.target_tokens:
                current = merged
            else:
                packed.append(current)
                overlap = _trailing_overlap(current, self.config.overlap_tokens)
                if overlap and estimate_rag_tokens(f"{overlap}\n{seg}") <= self.config.max_tokens:
                    current = f"{overlap}\n{seg}"
                else:
                    current = seg
        if current.strip():
            packed.append(current)
        return packed
