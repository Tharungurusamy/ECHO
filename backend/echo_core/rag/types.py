"""Typed DTOs and configuration models for ECHO's RAG Ingestion & Chunking (`PHASE-I I1`)."""

from __future__ import annotations

from dataclasses import dataclass, field
from pathlib import Path
from typing import Any, Literal

MediaType = Literal["markdown", "text", "pdf"]
IngestionAction = Literal["ingested", "updated", "skipped_unchanged", "error"]


class RagIngestionError(RuntimeError):
    """Base error for deterministic RAG parsing, validation, and storage failures."""


class RagParseError(RagIngestionError):
    """Raised when a document cannot be decoded or parsed safely."""


@dataclass(frozen=True, slots=True)
class ParsedBlock:
    """Single structurally attributed text block emitted by a document parser."""

    section: str
    page_number: int | None
    text: str
    char_start: int
    char_end: int


@dataclass(frozen=True, slots=True)
class ParsedDocument:
    """Normalized structured document produced before chunking."""

    path: Path
    media_type: MediaType
    title: str
    blocks: tuple[ParsedBlock, ...]
    total_pages: int | None = None


@dataclass(frozen=True, slots=True)
class ChunkConfig:
    """Bounds and overlap tuning for structure-aware hierarchical chunking."""

    target_tokens: int = 200
    max_tokens: int = 320
    overlap_tokens: int = 40

    def __post_init__(self) -> None:
        if self.target_tokens < 16:
            raise ValueError("target_tokens must be >= 16")
        if self.max_tokens < self.target_tokens:
            raise ValueError("max_tokens must be >= target_tokens")
        if self.overlap_tokens < 0 or self.overlap_tokens >= self.max_tokens:
            raise ValueError("overlap_tokens must be in [0, max_tokens)")


@dataclass(frozen=True, slots=True)
class ChunkDraft:
    """Unsaved chunk emitted by `StructureAwareChunker` prior to persistence."""

    chunk_index: int
    section: str
    page_number: int | None
    token_count: int
    char_start: int
    char_end: int
    content: str
    content_sha256: str
    metadata: dict[str, Any] = field(default_factory=dict)


@dataclass(frozen=True, slots=True)
class SourceRecord:
    """Persisted metadata row from `rag_sources`."""

    id: int
    source_key: str
    path: str
    collection: str
    media_type: MediaType
    sha256: str
    mtime_ns: int
    file_size: int
    chunk_count: int
    ingested_at: str
    updated_at: str
    metadata: dict[str, Any]


@dataclass(frozen=True, slots=True)
class DocumentChunk:
    """Persisted chunk row joined with canonical provenance from `rag_sources`."""

    id: int
    chunk_uid: str
    source_id: int
    source_key: str
    path: str
    collection: str
    media_type: MediaType
    sha256: str
    mtime_ns: int
    chunk_index: int
    section: str
    page_number: int | None
    token_count: int
    char_start: int
    char_end: int
    content: str
    content_sha256: str
    created_at: str
    metadata: dict[str, Any]


@dataclass(frozen=True, slots=True)
class IngestionFileOutcome:
    """Per-file outcome returned from `RagIngestionPipeline`."""

    path: str
    collection: str
    action: IngestionAction
    source_id: int | None
    chunk_count: int
    reason: str | None = None


@dataclass(frozen=True, slots=True)
class IngestionReport:
    """Batch ingestion summary across files or directories."""

    collection: str
    ingested_count: int
    updated_count: int
    skipped_count: int
    error_count: int
    outcomes: tuple[IngestionFileOutcome, ...]
