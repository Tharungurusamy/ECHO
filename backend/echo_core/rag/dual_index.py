"""Dual RAG indexing (SQLite `FTS5` lexical + `VectorIndex` cosine search) (`PHASE-I I2`).

Keeps `rag_chunks`, `rag_chunks_fts`, and `rag_chunk_vectors` strictly atomic
through SQLite foreign keys and triggers inside ``BEGIN IMMEDIATE`` writes,
exposing a clean `VectorIndex` abstraction so a future `sqlite-vec` or ANN
backend can swap in cleanly without changing upper retrieval/pipeline layers.
"""

from __future__ import annotations

import re
import sqlite3
import threading
from collections.abc import Sequence
from dataclasses import dataclass
from datetime import UTC, datetime
from typing import Protocol, runtime_checkable

import torch

from echo_core.rag.embedder import (
    LocalEmbedder,
    blob_to_tensor,
    l2_normalize_tensor,
)
from echo_core.storage.sqlite import SQLiteDatabase

_FTS_TERM_PATTERN = re.compile(r"[0-9A-Za-z_]+")


def _utc_now_iso() -> str:
    return datetime.now(UTC).isoformat()


def build_safe_fts_query(query: str) -> str:
    """Convert raw user text into an injection-safe SQLite FTS5 query string."""
    terms = _FTS_TERM_PATTERN.findall(query.strip())
    if not terms:
        return ""
    deduped: list[str] = []
    seen: set[str] = set()
    for term in terms:
        lowered = term.lower()
        if lowered not in seen:
            seen.add(lowered)
            deduped.append(f'"{lowered}"')
    return " OR ".join(deduped)


@dataclass(frozen=True, slots=True)
class VectorSearchHit:
    """Matched chunk and provenance returned from vector similarity search."""

    chunk_id: int
    source_id: int
    collection: str
    source_path: str
    section: str | None
    page_number: int | None
    chunk_index: int
    content: str
    score: float


@dataclass(frozen=True, slots=True)
class LexicalSearchHit:
    """Matched chunk and provenance returned from FTS5 BM25 search."""

    chunk_id: int
    source_id: int
    collection: str
    source_path: str
    section: str | None
    page_number: int | None
    chunk_index: int
    content: str
    bm25_score: float
    normalized_score: float


@dataclass(frozen=True, slots=True)
class DualIndexStats:
    """Consistency and inventory counts across primary chunks, FTS5, and vectors."""

    source_count: int
    chunk_count: int
    fts_count: int
    vector_count: int
    in_sync: bool
    collections: tuple[str, ...]


@dataclass(frozen=True, slots=True)
class VectorRecordInput:
    """Serialized vector payload queued for atomic storage."""

    chunk_id: int
    source_id: int
    collection: str
    model_id: str
    dims: int
    embedding: bytes
    norm: float = 1.0


@dataclass(frozen=True, slots=True)
class _CachedVectorRow:
    chunk_id: int
    source_id: int
    collection: str
    source_path: str
    section: str | None
    page_number: int | None
    chunk_index: int
    content: str
    model_id: str


@dataclass(frozen=True, slots=True)
class _CachedVectorSnapshot:
    signature: tuple[int, int, str]
    dims: int
    rows: tuple[_CachedVectorRow, ...]
    matrix: torch.Tensor


@runtime_checkable
class VectorIndex(Protocol):
    """Swappable dense vector storage and top-K search contract."""

    def upsert_in_transaction(
        self,
        conn: sqlite3.Connection,
        entries: Sequence[VectorRecordInput],
        *,
        now_iso: str | None = None,
    ) -> int:
        """Insert or replace vectors using the caller's open transaction."""
        ...

    def search(
        self,
        query_vector: bytes | torch.Tensor,
        *,
        limit: int = 8,
        collections: Sequence[str] | None = None,
        model_id: str | None = None,
    ) -> list[VectorSearchHit]:
        """Return up to ``limit`` highest-cosine-similarity chunks."""
        ...

    def count(self, *, collections: Sequence[str] | None = None) -> int:
        """Count indexed vectors optionally scoped by collection."""
        ...

    def invalidate(self) -> None:
        """Drop any in-memory tensor matrix cache."""
        ...


class SQLiteVectorIndex:
    """SQLite ``rag_chunk_vectors`` BLOB store paired with a cached CPU tensor index."""

    def __init__(self, db: SQLiteDatabase, *, dims: int) -> None:
        if dims <= 0:
            raise ValueError(f"dims must be positive, got {dims}")
        self._db = db
        self._dims = int(dims)
        self._lock = threading.RLock()
        self._snapshot: _CachedVectorSnapshot | None = None

    def upsert_in_transaction(
        self,
        conn: sqlite3.Connection,
        entries: Sequence[VectorRecordInput],
        *,
        now_iso: str | None = None,
    ) -> int:
        """Upsert dense vector BLOBs inside the caller's open SQLite transaction."""
        if not entries:
            return 0
        timestamp = now_iso or _utc_now_iso()
        rows_to_write: list[tuple[int, int, str, str, int, sqlite3.Binary, float, str]] = []
        for entry in entries:
            if entry.dims != self._dims:
                raise ValueError(
                    f"Vector dims mismatch for chunk_id={entry.chunk_id}: "
                    f"expected {self._dims}, got {entry.dims}"
                )
            rows_to_write.append(
                (
                    entry.chunk_id,
                    entry.source_id,
                    entry.collection,
                    entry.model_id,
                    entry.dims,
                    sqlite3.Binary(entry.embedding),
                    float(entry.norm),
                    timestamp,
                )
            )
        conn.executemany(
            """
            INSERT INTO rag_chunk_vectors (
                chunk_id,
                source_id,
                collection,
                model_id,
                dims,
                embedding,
                norm,
                updated_at
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(chunk_id) DO UPDATE SET
                source_id = excluded.source_id,
                collection = excluded.collection,
                model_id = excluded.model_id,
                dims = excluded.dims,
                embedding = excluded.embedding,
                norm = excluded.norm,
                updated_at = excluded.updated_at
            """,
            rows_to_write,
        )
        return len(rows_to_write)

    def search(
        self,
        query_vector: bytes | torch.Tensor,
        *,
        limit: int = 8,
        collections: Sequence[str] | None = None,
        model_id: str | None = None,
    ) -> list[VectorSearchHit]:
        """Compute exact cosine top-K similarity over persisted chunk vectors."""
        if limit <= 0:
            raise ValueError(f"limit must be positive, got {limit}")

        snapshot = self._ensure_snapshot()
        if not snapshot.rows:
            return []

        if isinstance(query_vector, bytes):
            query_tensor = blob_to_tensor(query_vector, self._dims, device="cpu")
        else:
            query_tensor = query_vector.detach().to(device="cpu", dtype=torch.float32).reshape(-1)
        if query_tensor.numel() != self._dims:
            raise ValueError(f"Expected {self._dims}-dim query vector, got {query_tensor.numel()}")
        query_tensor = l2_normalize_tensor(query_tensor)

        collection_filter = {c.strip() for c in collections if c.strip()} if collections else None
        candidate_indices: list[int] | None = None
        if collection_filter is not None or model_id is not None:
            candidate_indices = [
                idx
                for idx, row in enumerate(snapshot.rows)
                if (collection_filter is None or row.collection in collection_filter)
                and (model_id is None or row.model_id == model_id)
            ]
            if not candidate_indices:
                return []

        with torch.inference_mode():
            if candidate_indices is None:
                scores = snapshot.matrix @ query_tensor
                k = min(limit, len(snapshot.rows))
                top_scores, top_positions = torch.topk(scores, k=k, largest=True, sorted=True)
                matched_indices = top_positions.tolist()
            else:
                index_tensor = torch.tensor(candidate_indices, dtype=torch.long)
                sub_matrix = snapshot.matrix.index_select(0, index_tensor)
                scores = sub_matrix @ query_tensor
                k = min(limit, len(candidate_indices))
                top_scores, top_local = torch.topk(scores, k=k, largest=True, sorted=True)
                matched_indices = [candidate_indices[pos] for pos in top_local.tolist()]

        hits: list[VectorSearchHit] = []
        for idx, raw_score in zip(matched_indices, top_scores.tolist(), strict=True):
            row = snapshot.rows[idx]
            clamped = max(-1.0, min(1.0, float(raw_score)))
            hits.append(
                VectorSearchHit(
                    chunk_id=row.chunk_id,
                    source_id=row.source_id,
                    collection=row.collection,
                    source_path=row.source_path,
                    section=row.section,
                    page_number=row.page_number,
                    chunk_index=row.chunk_index,
                    content=row.content,
                    score=clamped,
                )
            )
        return hits

    def count(self, *, collections: Sequence[str] | None = None) -> int:
        normalized = [c.strip() for c in collections if c.strip()] if collections else []
        with self._db.connect() as conn:
            if not normalized:
                row = conn.execute("SELECT COUNT(*) FROM rag_chunk_vectors").fetchone()
            else:
                placeholders = ", ".join("?" for _ in normalized)
                row = conn.execute(
                    f"SELECT COUNT(*) FROM rag_chunk_vectors WHERE collection IN ({placeholders})",
                    normalized,
                ).fetchone()
        return int(row[0]) if row is not None else 0

    def invalidate(self) -> None:
        with self._lock:
            self._snapshot = None

    def _ensure_snapshot(self) -> _CachedVectorSnapshot:
        with self._lock:
            with self._db.connect() as conn:
                sig_row = conn.execute(
                    """
                    SELECT
                        COUNT(*),
                        COALESCE(SUM(chunk_id), 0),
                        COALESCE(MAX(updated_at), '')
                    FROM rag_chunk_vectors
                    """
                ).fetchone()
                signature = (
                    (int(sig_row[0]), int(sig_row[1]), str(sig_row[2]))
                    if sig_row is not None
                    else (0, 0, "")
                )
                if self._snapshot is not None and self._snapshot.signature == signature:
                    return self._snapshot

                if signature[0] == 0:
                    empty_snapshot = _CachedVectorSnapshot(
                        signature=signature,
                        dims=self._dims,
                        rows=(),
                        matrix=torch.empty((0, self._dims), dtype=torch.float32),
                    )
                    self._snapshot = empty_snapshot
                    return empty_snapshot

                db_rows = conn.execute(
                    """
                    SELECT
                        v.chunk_id,
                        v.source_id,
                        v.collection,
                        s.path,
                        c.section,
                        c.page_number,
                        c.chunk_index,
                        c.content,
                        v.model_id,
                        v.dims,
                        v.embedding
                    FROM rag_chunk_vectors v
                    JOIN rag_chunks c ON c.id = v.chunk_id
                    JOIN rag_sources s ON s.id = v.source_id
                    ORDER BY v.chunk_id ASC
                    """
                ).fetchall()

            cached_rows: list[_CachedVectorRow] = []
            tensors: list[torch.Tensor] = []
            for db_row in db_rows:
                row_dims = int(db_row["dims"])
                if row_dims != self._dims:
                    continue
                cached_rows.append(
                    _CachedVectorRow(
                        chunk_id=int(db_row["chunk_id"]),
                        source_id=int(db_row["source_id"]),
                        collection=str(db_row["collection"]),
                        source_path=str(db_row["path"]),
                        section=db_row["section"],
                        page_number=int(db_row["page_number"])
                        if db_row["page_number"] is not None
                        else None,
                        chunk_index=int(db_row["chunk_index"]),
                        content=str(db_row["content"]),
                        model_id=str(db_row["model_id"]),
                    )
                )
                tensors.append(blob_to_tensor(bytes(db_row["embedding"]), self._dims, device="cpu"))

            matrix = (
                torch.stack(tensors, dim=0)
                if tensors
                else torch.empty((0, self._dims), dtype=torch.float32)
            )
            snapshot = _CachedVectorSnapshot(
                signature=signature,
                dims=self._dims,
                rows=tuple(cached_rows),
                matrix=matrix,
            )
            self._snapshot = snapshot
            return snapshot


class DualIndexStore:
    """Coordinates SQLite `FTS5` lexical search and `VectorIndex` semantic retrieval."""

    def __init__(
        self,
        db: SQLiteDatabase,
        embedder: LocalEmbedder | None = None,
        vector_index: VectorIndex | None = None,
    ) -> None:
        self._db = db
        self._embedder = embedder or LocalEmbedder()
        self._vector_index: VectorIndex = vector_index or SQLiteVectorIndex(
            db,
            dims=self._embedder.dims,
        )

    @property
    def embedder(self) -> LocalEmbedder:
        return self._embedder

    @property
    def vector_index(self) -> VectorIndex:
        return self._vector_index

    def index_chunk_rows(
        self,
        conn: sqlite3.Connection,
        rows: Sequence[tuple[int, int, str, str]],
        *,
        now_iso: str | None = None,
    ) -> int:
        """Embed ``(chunk_id, source_id, collection, text)`` rows and write inside ``conn``."""
        if not rows:
            return 0
        texts = [item[3] for item in rows]
        blobs = self._embedder.embed_texts(texts)
        entries = [
            VectorRecordInput(
                chunk_id=chunk_id,
                source_id=source_id,
                collection=collection,
                model_id=self._embedder.model_id,
                dims=self._embedder.dims,
                embedding=blob,
                norm=1.0,
            )
            for (chunk_id, source_id, collection, _), blob in zip(rows, blobs, strict=True)
        ]
        return self._vector_index.upsert_in_transaction(conn, entries, now_iso=now_iso)

    def reindex_missing(
        self,
        *,
        collection: str | None = None,
        batch_size: int = 128,
    ) -> int:
        """Backfill missing or model-mismatched vectors for already ingested chunks."""
        if batch_size <= 0:
            raise ValueError(f"batch_size must be positive, got {batch_size}")

        with self._db.connect() as conn:
            params: list[object] = [self._embedder.model_id, self._embedder.dims]
            where_collection = ""
            if collection is not None and collection.strip():
                where_collection = "AND c.collection = ?"
                params.append(collection.strip())
            rows = conn.execute(
                f"""
                SELECT
                    c.id AS chunk_id,
                    c.source_id AS source_id,
                    c.collection AS collection,
                    c.section AS section,
                    c.content AS content
                FROM rag_chunks c
                LEFT JOIN rag_chunk_vectors v ON v.chunk_id = c.id
                WHERE (v.chunk_id IS NULL OR v.model_id != ? OR v.dims != ?)
                {where_collection}
                ORDER BY c.id ASC
                """,
                params,
            ).fetchall()

        if not rows:
            return 0

        indexed = 0
        timestamp = _utc_now_iso()
        for offset in range(0, len(rows), batch_size):
            batch = rows[offset : offset + batch_size]
            payload = [
                (
                    int(row["chunk_id"]),
                    int(row["source_id"]),
                    str(row["collection"]),
                    f"{row['section']}\n{row['content']}"
                    if row["section"]
                    else str(row["content"]),
                )
                for row in batch
            ]
            with self._db.connect() as conn:
                conn.execute("BEGIN IMMEDIATE;")
                try:
                    indexed += self.index_chunk_rows(conn, payload, now_iso=timestamp)
                    conn.execute("COMMIT;")
                except Exception:
                    conn.execute("ROLLBACK;")
                    raise

        self._vector_index.invalidate()
        return indexed

    def search_lexical(
        self,
        query: str,
        *,
        limit: int = 8,
        collections: Sequence[str] | None = None,
    ) -> list[LexicalSearchHit]:
        """Run BM25 full-text search over ``rag_chunks_fts`` with operator sanitization."""
        if limit <= 0:
            raise ValueError(f"limit must be positive, got {limit}")
        safe_query = build_safe_fts_query(query)
        if not safe_query:
            return []

        params: list[object] = [safe_query]
        collection_clause = ""
        normalized_collections = (
            [c.strip() for c in collections if c.strip()] if collections else []
        )
        if normalized_collections:
            placeholders = ", ".join("?" for _ in normalized_collections)
            collection_clause = f"AND c.collection IN ({placeholders})"
            params.extend(normalized_collections)
        params.append(limit)

        with self._db.connect() as conn:
            rows = conn.execute(
                f"""
                SELECT
                    c.id AS chunk_id,
                    c.source_id AS source_id,
                    c.collection AS collection,
                    s.path AS source_path,
                    c.section AS section,
                    c.page_number AS page_number,
                    c.chunk_index AS chunk_index,
                    c.content AS content,
                    bm25(rag_chunks_fts) AS bm25_score
                FROM rag_chunks_fts
                JOIN rag_chunks c ON c.id = rag_chunks_fts.rowid
                JOIN rag_sources s ON s.id = c.source_id
                WHERE rag_chunks_fts MATCH ?
                {collection_clause}
                ORDER BY bm25(rag_chunks_fts) ASC, c.id ASC
                LIMIT ?
                """,
                params,
            ).fetchall()

        query_terms = {term.lower() for term in _FTS_TERM_PATTERN.findall(query.strip())}
        hits: list[LexicalSearchHit] = []
        for row in rows:
            raw_bm25 = float(row["bm25_score"])
            relevance = max(0.0, -raw_bm25)
            bm25_norm = relevance / (1.0 + relevance) if relevance > 0.0 else 0.0
            doc_text = f"{row['section'] or ''} {row['content']}"
            doc_terms = {term.lower() for term in _FTS_TERM_PATTERN.findall(doc_text)}
            coverage = len(query_terms & doc_terms) / max(1, len(query_terms))
            normalized = min(1.0, max(bm25_norm, 0.25 * coverage))
            hits.append(
                LexicalSearchHit(
                    chunk_id=int(row["chunk_id"]),
                    source_id=int(row["source_id"]),
                    collection=str(row["collection"]),
                    source_path=str(row["source_path"]),
                    section=row["section"],
                    page_number=int(row["page_number"])
                    if row["page_number"] is not None
                    else None,
                    chunk_index=int(row["chunk_index"]),
                    content=str(row["content"]),
                    bm25_score=raw_bm25,
                    normalized_score=normalized,
                )
            )
        return hits

    def search_vector(
        self,
        query: str,
        *,
        limit: int = 8,
        collections: Sequence[str] | None = None,
        model_id: str | None = None,
    ) -> list[VectorSearchHit]:
        """Embed ``query`` locally and return cosine top-K vector matches."""
        if limit <= 0:
            raise ValueError(f"limit must be positive, got {limit}")
        if not query.strip():
            return []
        query_blob = self._embedder.embed_text(query)
        return self._vector_index.search(
            query_blob,
            limit=limit,
            collections=collections,
            model_id=model_id,
        )

    def stats(self) -> DualIndexStats:
        """Inspect counts and FTS5/vector synchronization parity."""
        with self._db.connect() as conn:
            source_count = int(conn.execute("SELECT COUNT(*) FROM rag_sources").fetchone()[0])
            chunk_count = int(conn.execute("SELECT COUNT(*) FROM rag_chunks").fetchone()[0])
            fts_count = int(
                conn.execute("SELECT COUNT(*) FROM rag_chunks_fts_docsize").fetchone()[0]
            )
            vector_count = int(
                conn.execute("SELECT COUNT(*) FROM rag_chunk_vectors").fetchone()[0]
            )
            col_rows = conn.execute(
                "SELECT DISTINCT collection FROM rag_chunks ORDER BY collection ASC"
            ).fetchall()
        collections = tuple(str(row[0]) for row in col_rows)
        return DualIndexStats(
            source_count=source_count,
            chunk_count=chunk_count,
            fts_count=fts_count,
            vector_count=vector_count,
            in_sync=(chunk_count == fts_count == vector_count),
            collections=collections,
        )


__all__ = [
    "DualIndexStats",
    "DualIndexStore",
    "LexicalSearchHit",
    "SQLiteVectorIndex",
    "VectorIndex",
    "VectorRecordInput",
    "VectorSearchHit",
    "build_safe_fts_query",
]
