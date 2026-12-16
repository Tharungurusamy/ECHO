"""SQLite SourceRegistry & incremental RAG ingestion pipeline (`PHASE-I I1`)."""

from __future__ import annotations

import hashlib
import json
import sqlite3
from collections.abc import Callable, Sequence
from datetime import UTC, datetime
from pathlib import Path
from typing import TYPE_CHECKING, Any

from echo_core.rag.chunker import StructureAwareChunker

if TYPE_CHECKING:
    from echo_core.rag.dual_index import DualIndexStore
from echo_core.rag.normalizer import compute_sha256_bytes
from echo_core.rag.parsers import SUPPORTED_EXTENSIONS, parse_file
from echo_core.rag.types import (
    ChunkDraft,
    DocumentChunk,
    IngestionFileOutcome,
    IngestionReport,
    MediaType,
    ParsedDocument,
    RagIngestionError,
    RagParseError,
    SourceRecord,
)
from echo_core.storage.sqlite import SQLiteDatabase

_IGNORED_DIR_NAMES = frozenset({".git", "__pycache__", ".venv", "node_modules", ".mypy_cache"})


def _utc_now_iso() -> str:
    return datetime.now(tz=UTC).strftime("%Y-%m-%dT%H:%M:%S.%fZ")


def _make_source_key(canonical_path: Path) -> str:
    return hashlib.sha256(str(canonical_path).encode("utf-8")).hexdigest()[:24]


def _make_chunk_uid(source_key: str, chunk_index: int, file_sha256: str) -> str:
    raw = f"{source_key}:{chunk_index}:{file_sha256}".encode("utf-8")
    return hashlib.sha256(raw).hexdigest()[:24]


class SourceRegistry:
    """Manages canonical RAG source fingerprints and atomic chunk persistence in SQLite."""

    def __init__(self, database: SQLiteDatabase) -> None:
        self.database = database

    def get_source_by_path(self, path: Path | str) -> SourceRecord | None:
        canonical = str(Path(path).expanduser().resolve())
        with self.database.connect() as conn:
            row = conn.execute(
                "SELECT * FROM rag_sources WHERE path = ?;", (canonical,)
            ).fetchone()
        return self._row_to_source(row) if row is not None else None

    def get_source(self, source_id: int) -> SourceRecord | None:
        with self.database.connect() as conn:
            row = conn.execute(
                "SELECT * FROM rag_sources WHERE id = ?;", (int(source_id),)
            ).fetchone()
        return self._row_to_source(row) if row is not None else None

    def list_sources(
        self, *, collection: str | None = None, limit: int = 500
    ) -> list[SourceRecord]:
        clamped = min(max(1, int(limit)), 2000)
        with self.database.connect() as conn:
            if collection is not None:
                rows = conn.execute(
                    "SELECT * FROM rag_sources WHERE collection = ? ORDER BY id ASC LIMIT ?;",
                    (collection.strip(), clamped),
                ).fetchall()
            else:
                rows = conn.execute(
                    "SELECT * FROM rag_sources ORDER BY id ASC LIMIT ?;",
                    (clamped,),
                ).fetchall()
        return [self._row_to_source(r) for r in rows]

    def list_chunks(
        self,
        *,
        source_id: int | None = None,
        collection: str | None = None,
        limit: int = 2000,
    ) -> list[DocumentChunk]:
        clamped = min(max(1, int(limit)), 10_000)
        clauses: list[str] = []
        params: list[Any] = []
        if source_id is not None:
            clauses.append("c.source_id = ?")
            params.append(int(source_id))
        if collection is not None:
            clauses.append("c.collection = ?")
            params.append(collection.strip())
        where_sql = f"WHERE {' AND '.join(clauses)}" if clauses else ""
        params.append(clamped)

        with self.database.connect() as conn:
            rows = conn.execute(
                f"""
                SELECT c.*, s.source_key, s.path, s.media_type, s.sha256, s.mtime_ns
                FROM rag_chunks AS c
                JOIN rag_sources AS s ON s.id = c.source_id
                {where_sql}
                ORDER BY c.source_id ASC, c.chunk_index ASC
                LIMIT ?;
                """,
                tuple(params),
            ).fetchall()
        return [self._row_to_chunk(r) for r in rows]

    def upsert_source_and_chunks(
        self,
        *,
        path: Path,
        collection: str,
        media_type: MediaType,
        sha256: str,
        mtime_ns: int,
        file_size: int,
        drafts: Sequence[ChunkDraft],
        source_metadata: dict[str, Any] | None = None,
        now_iso: str | None = None,
        dual_index: DualIndexStore | None = None,
    ) -> SourceRecord:
        canonical = path.expanduser().resolve()
        source_key = _make_source_key(canonical)
        ts = now_iso or _utc_now_iso()
        meta_json = json.dumps(source_metadata or {}, sort_keys=True)

        with self.database.connect() as conn:
            conn.execute("BEGIN IMMEDIATE;")
            try:
                existing = conn.execute(
                    "SELECT id, ingested_at FROM rag_sources WHERE path = ?;",
                    (str(canonical),),
                ).fetchone()
                if existing is not None:
                    source_id = int(existing["id"])
                    conn.execute("DELETE FROM rag_chunks WHERE source_id = ?;", (source_id,))
                    conn.execute(
                        """
                        UPDATE rag_sources
                        SET source_key = ?, collection = ?, media_type = ?, sha256 = ?,
                            mtime_ns = ?, file_size = ?, chunk_count = ?, updated_at = ?,
                            metadata_json = ?
                        WHERE id = ?;
                        """,
                        (
                            source_key,
                            collection,
                            media_type,
                            sha256,
                            int(mtime_ns),
                            int(file_size),
                            len(drafts),
                            ts,
                            meta_json,
                            source_id,
                        ),
                    )
                else:
                    cursor = conn.execute(
                        """
                        INSERT INTO rag_sources (
                            source_key, path, collection, media_type, sha256, mtime_ns,
                            file_size, chunk_count, ingested_at, updated_at, metadata_json
                        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
                        """,
                        (
                            source_key,
                            str(canonical),
                            collection,
                            media_type,
                            sha256,
                            int(mtime_ns),
                            int(file_size),
                            len(drafts),
                            ts,
                            ts,
                            meta_json,
                        ),
                    )
                    source_id = int(cursor.lastrowid or 0)

                inserted_rows: list[tuple[int, int, str, str]] = []
                for draft in drafts:
                    chunk_uid = _make_chunk_uid(source_key, draft.chunk_index, sha256)
                    chunk_cursor = conn.execute(
                        """
                        INSERT INTO rag_chunks (
                            chunk_uid, source_id, collection, chunk_index, section,
                            page_number, token_count, char_start, char_end, content,
                            content_sha256, metadata_json, created_at
                        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
                        """,
                        (
                            chunk_uid,
                            source_id,
                            collection,
                            draft.chunk_index,
                            draft.section,
                            draft.page_number,
                            draft.token_count,
                            draft.char_start,
                            draft.char_end,
                            draft.content,
                            draft.content_sha256,
                            json.dumps(draft.metadata, sort_keys=True),
                            ts,
                        ),
                    )
                    if dual_index is not None:
                        chunk_id = int(chunk_cursor.lastrowid or 0)
                        text_for_embedding = (
                            f"{draft.section}\n{draft.content}"
                            if draft.section
                            else draft.content
                        )
                        inserted_rows.append((chunk_id, source_id, collection, text_for_embedding))

                if dual_index is not None and inserted_rows:
                    dual_index.index_chunk_rows(conn, inserted_rows, now_iso=ts)

                updated_row = conn.execute(
                    "SELECT * FROM rag_sources WHERE id = ?;", (source_id,)
                ).fetchone()
                conn.execute("COMMIT;")
                if dual_index is not None:
                    dual_index.vector_index.invalidate()
                assert updated_row is not None
                return self._row_to_source(updated_row)
            except Exception:
                conn.execute("ROLLBACK;")
                raise

    def update_source_stat(
        self,
        source_id: int,
        *,
        mtime_ns: int,
        file_size: int,
        now_iso: str | None = None,
    ) -> None:
        ts = now_iso or _utc_now_iso()
        with self.database.connect() as conn:
            conn.execute("BEGIN IMMEDIATE;")
            try:
                conn.execute(
                    """
                    UPDATE rag_sources
                    SET mtime_ns = ?, file_size = ?, updated_at = ?
                    WHERE id = ?;
                    """,
                    (int(mtime_ns), int(file_size), ts, int(source_id)),
                )
                conn.execute("COMMIT;")
            except Exception:
                conn.execute("ROLLBACK;")
                raise

    def remove_source_by_id(self, source_id: int) -> bool:
        with self.database.connect() as conn:
            conn.execute("BEGIN IMMEDIATE;")
            try:
                cur = conn.execute("DELETE FROM rag_sources WHERE id = ?;", (int(source_id),))
                deleted = int(cur.rowcount or 0) > 0
                conn.execute("COMMIT;")
                return deleted
            except Exception:
                conn.execute("ROLLBACK;")
                raise

    def remove_source_by_path(self, path: Path | str) -> bool:
        canonical = str(Path(path).expanduser().resolve())
        with self.database.connect() as conn:
            conn.execute("BEGIN IMMEDIATE;")
            try:
                cur = conn.execute("DELETE FROM rag_sources WHERE path = ?;", (canonical,))
                deleted = int(cur.rowcount or 0) > 0
                conn.execute("COMMIT;")
                return deleted
            except Exception:
                conn.execute("ROLLBACK;")
                raise

    def prune_missing(self, *, collection: str | None = None) -> int:
        """Delete stale sources whose backing files no longer exist on disk."""
        sources = self.list_sources(collection=collection, limit=2000)
        removed = 0
        for src in sources:
            if not Path(src.path).exists():
                if self.remove_source_by_path(src.path):
                    removed += 1
        return removed

    @staticmethod
    def _row_to_source(row: sqlite3.Row) -> SourceRecord:
        return SourceRecord(
            id=int(row["id"]),
            source_key=str(row["source_key"]),
            path=str(row["path"]),
            collection=str(row["collection"]),
            media_type=str(row["media_type"]),  # type: ignore[arg-type]
            sha256=str(row["sha256"]),
            mtime_ns=int(row["mtime_ns"]),
            file_size=int(row["file_size"]),
            chunk_count=int(row["chunk_count"]),
            ingested_at=str(row["ingested_at"]),
            updated_at=str(row["updated_at"]),
            metadata=json.loads(str(row["metadata_json"])),
        )

    @staticmethod
    def _row_to_chunk(row: sqlite3.Row) -> DocumentChunk:
        raw_page = row["page_number"]
        return DocumentChunk(
            id=int(row["id"]),
            chunk_uid=str(row["chunk_uid"]),
            source_id=int(row["source_id"]),
            source_key=str(row["source_key"]),
            path=str(row["path"]),
            collection=str(row["collection"]),
            media_type=str(row["media_type"]),  # type: ignore[arg-type]
            sha256=str(row["sha256"]),
            mtime_ns=int(row["mtime_ns"]),
            chunk_index=int(row["chunk_index"]),
            section=str(row["section"]),
            page_number=int(raw_page) if raw_page is not None else None,
            token_count=int(row["token_count"]),
            char_start=int(row["char_start"]),
            char_end=int(row["char_end"]),
            content=str(row["content"]),
            content_sha256=str(row["content_sha256"]),
            created_at=str(row["created_at"]),
            metadata=json.loads(str(row["metadata_json"])),
        )


class RagIngestionPipeline:
    """Orchestrates path containment, incremental skip, parsing, chunking, and storage."""

    def __init__(
        self,
        registry: SourceRegistry,
        *,
        chunker: StructureAwareChunker | None = None,
        parser_fn: Callable[[Path, bytes | None], ParsedDocument] = parse_file,
        allowed_roots: Sequence[Path] | None = None,
        dual_index: DualIndexStore | None = None,
    ) -> None:
        self.registry = registry
        self.chunker = chunker or StructureAwareChunker()
        self.parser_fn = parser_fn
        self.allowed_roots = (
            tuple(Path(r).expanduser().resolve() for r in allowed_roots)
            if allowed_roots is not None
            else None
        )
        self.dual_index = dual_index

    def _validate_containment(self, candidate: Path) -> Path:
        resolved = candidate.expanduser().resolve()
        if self.allowed_roots is not None:
            for root in self.allowed_roots:
                try:
                    resolved.relative_to(root)
                    return resolved
                except ValueError:
                    continue
            raise RagIngestionError(f"Path {resolved} is outside configured allowed RAG roots")
        return resolved

    def ingest_file(
        self,
        file_path: Path | str,
        *,
        collection: str = "default",
    ) -> IngestionFileOutcome:
        clean_collection = collection.strip() or "default"
        resolved = self._validate_containment(Path(file_path))
        if not resolved.is_file():
            raise RagIngestionError(f"RAG source file does not exist: {resolved}")

        stat_info = resolved.stat()
        existing = self.registry.get_source_by_path(resolved)
        if (
            existing is not None
            and existing.collection == clean_collection
            and existing.mtime_ns == stat_info.st_mtime_ns
            and existing.file_size == stat_info.st_size
        ):
            return IngestionFileOutcome(
                path=str(resolved),
                collection=clean_collection,
                action="skipped_unchanged",
                source_id=existing.id,
                chunk_count=existing.chunk_count,
                reason="unchanged_stat_and_collection",
            )

        raw_bytes = resolved.read_bytes()
        digest = compute_sha256_bytes(raw_bytes)
        if (
            existing is not None
            and existing.collection == clean_collection
            and existing.sha256 == digest
        ):
            # File stat changed (e.g. touch) without content changes: update stat & skip parsing.
            self.registry.update_source_stat(
                existing.id,
                mtime_ns=stat_info.st_mtime_ns,
                file_size=stat_info.st_size,
            )
            return IngestionFileOutcome(
                path=str(resolved),
                collection=clean_collection,
                action="skipped_unchanged",
                source_id=existing.id,
                chunk_count=existing.chunk_count,
                reason="unchanged_sha256",
            )

        parsed = self.parser_fn(resolved, raw_bytes)
        drafts = self.chunker.chunk_document(parsed, collection=clean_collection)
        action = "updated" if existing is not None else "ingested"
        saved = self.registry.upsert_source_and_chunks(
            path=resolved,
            collection=clean_collection,
            media_type=parsed.media_type,
            sha256=digest,
            mtime_ns=stat_info.st_mtime_ns,
            file_size=stat_info.st_size,
            drafts=drafts,
            source_metadata={
                "title": parsed.title,
                "total_pages": parsed.total_pages,
            },
            dual_index=self.dual_index,
        )
        return IngestionFileOutcome(
            path=str(resolved),
            collection=clean_collection,
            action=action,
            source_id=saved.id,
            chunk_count=saved.chunk_count,
        )

    def ingest_directory(
        self,
        directory: Path | str,
        *,
        collection: str = "default",
        recursive: bool = True,
        prune_deleted: bool = False,
    ) -> IngestionReport:
        clean_collection = collection.strip() or "default"
        resolved_dir = self._validate_containment(Path(directory))
        if not resolved_dir.is_dir():
            raise RagIngestionError(f"RAG directory does not exist: {resolved_dir}")

        candidates = sorted(self._discover_files(resolved_dir, recursive=recursive))
        outcomes: list[IngestionFileOutcome] = []
        ingested = 0
        updated = 0
        skipped = 0
        errors = 0

        for path in candidates:
            try:
                outcome = self.ingest_file(path, collection=clean_collection)
            except (RagParseError, RagIngestionError, OSError) as exc:
                errors += 1
                outcomes.append(
                    IngestionFileOutcome(
                        path=str(path),
                        collection=clean_collection,
                        action="error",
                        source_id=None,
                        chunk_count=0,
                        reason=str(exc),
                    )
                )
                continue

            outcomes.append(outcome)
            if outcome.action == "ingested":
                ingested += 1
            elif outcome.action == "updated":
                updated += 1
            elif outcome.action == "skipped_unchanged":
                skipped += 1

        if prune_deleted:
            pruned = self.registry.prune_missing(collection=clean_collection)
            if pruned > 0 and self.dual_index is not None:
                self.dual_index.vector_index.invalidate()

        return IngestionReport(
            collection=clean_collection,
            ingested_count=ingested,
            updated_count=updated,
            skipped_count=skipped,
            error_count=errors,
            outcomes=tuple(outcomes),
        )

    def _discover_files(self, root: Path, *, recursive: bool) -> list[Path]:
        discovered: list[Path] = []
        iterator = root.rglob("*") if recursive else root.iterdir()
        for entry in iterator:
            parts = entry.relative_to(root).parts
            if any(part.startswith(".") or part in _IGNORED_DIR_NAMES for part in parts):
                continue
            if entry.is_symlink():
                # Only follow symlinks that still resolve inside root (and allowed_roots).
                try:
                    resolved = entry.resolve()
                    resolved.relative_to(root)
                    self._validate_containment(resolved)
                except (OSError, ValueError, RagIngestionError):
                    continue
            if entry.is_file() and entry.suffix.lower() in SUPPORTED_EXTENSIONS:
                discovered.append(entry)
        return discovered
