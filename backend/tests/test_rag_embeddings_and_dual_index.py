"""Unit, throughput, and cascade consistency tests for `PHASE-I I2` RAG dual indexing."""

from __future__ import annotations

import math
import time
from collections.abc import Sequence
from pathlib import Path

import pytest
import torch

from echo_core.rag import (
    ChunkConfig,
    ChunkDraft,
    DualIndexStore,
    LocalEmbedder,
    LocalSubwordProjectionBackend,
    RagIngestionPipeline,
    SourceRegistry,
    StructureAwareChunker,
    blob_to_tensor,
    compute_sha256_text,
)
from echo_core.storage.sqlite import DEFAULT_MIGRATIONS, SQLiteDatabase


def _make_v4_db(tmp_path: Path) -> SQLiteDatabase:
    db = SQLiteDatabase(tmp_path / "echo_rag_i2.sqlite3")
    assert set([1, 2, 3, 4]).issubset(db.run_migrations())
    return db


def test_v3_to_v4_migration_backfills_fts5_and_allows_reindex(tmp_path: Path) -> None:
    db_path = tmp_path / "upgrade_v3_v4.sqlite3"
    db_v3 = SQLiteDatabase(db_path, migrations=DEFAULT_MIGRATIONS[:3])
    assert db_v3.run_migrations() == [1, 2, 3]

    registry = SourceRegistry(db_v3)
    drafts = [
        ChunkDraft(
            chunk_index=0,
            section="Architecture",
            page_number=None,
            token_count=7,
            char_start=0,
            char_end=45,
            content="ECHO uses SpriteKit and Metal for rendering.",
            content_sha256=compute_sha256_text("ECHO uses SpriteKit and Metal for rendering."),
        ),
        ChunkDraft(
            chunk_index=1,
            section="Storage",
            page_number=None,
            token_count=7,
            char_start=46,
            char_end=92,
            content="SQLite WAL guarantees atomic local writes.",
            content_sha256=compute_sha256_text("SQLite WAL guarantees atomic local writes."),
        ),
    ]
    registry.upsert_source_and_chunks(
        path=tmp_path / "legacy.md",
        collection="legacy",
        media_type="markdown",
        sha256=compute_sha256_text("legacy"),
        mtime_ns=100,
        file_size=92,
        drafts=drafts,
    )

    # Upgrade to v4: should backfill rag_chunks_fts automatically from existing rag_chunks.
    db = SQLiteDatabase(db_path, migrations=DEFAULT_MIGRATIONS[:4])
    assert db.run_migrations() == [4]

    store = DualIndexStore(db, LocalEmbedder(dims=128))
    before_stats = store.stats()
    assert before_stats.chunk_count == 2
    assert before_stats.fts_count == 2
    assert before_stats.vector_count == 0
    assert before_stats.in_sync is False

    fts_hits = store.search_lexical("SpriteKit Metal", collections=["legacy"])
    assert len(fts_hits) == 1
    assert "SpriteKit" in fts_hits[0].content

    reindexed = store.reindex_missing()
    assert reindexed == 2
    after_stats = store.stats()
    assert after_stats.in_sync is True
    assert after_stats.vector_count == 2

    vec_hits = store.search_vector("atomic SQLite storage WAL", limit=2)
    assert len(vec_hits) == 2
    assert "SQLite WAL" in vec_hits[0].content


def test_local_embedder_deterministic_lru_cache_and_batching() -> None:
    embedder_a = LocalEmbedder(dims=384, max_cache_entries=2, batch_size=2)
    embedder_b = LocalEmbedder(dims=384, max_cache_entries=2, batch_size=2)

    blob_a = embedder_a.embed_text("Deterministic Apple Silicon RAG chunk")
    blob_b = embedder_b.embed_text("Deterministic Apple Silicon RAG chunk")
    assert blob_a == blob_b
    assert len(blob_a) == 384 * 4

    tensor = blob_to_tensor(blob_a, 384)
    norm = float(tensor.norm(p=2).item())
    assert math.isclose(norm, 1.0, rel_tol=1e-4, abs_tol=1e-4)

    empty_tensor = embedder_a.embed_text_tensor("   ")
    assert empty_tensor.shape == (384,)
    assert bool(torch.isfinite(empty_tensor).all())

    # Deduplicated misses within a single batch + LRU eviction verification.
    blobs = embedder_a.embed_texts(["chunk one", "chunk two", "chunk one", "chunk three"])
    assert len(blobs) == 4
    assert blobs[0] == blobs[2]

    stats = embedder_a.stats()
    assert stats.cache_size == 2
    assert stats.cache_capacity == 2
    assert stats.cache_hits == 0
    assert stats.cache_misses == 6  # 1 initial + 1 empty-text + 4 in batch

    embedder_a.embed_text("chunk three")
    assert embedder_a.stats().cache_hits == 1


def test_local_embedder_cpu_and_mps_parity() -> None:
    cpu_backend = LocalSubwordProjectionBackend(dims=384, device="cpu")
    mps_backend = LocalSubwordProjectionBackend(dims=384, device="mps")

    samples = [
        "macOS Keychain API secrets must never enter log files",
        "SpriteKit adapts between 15 FPS idle and 60 FPS active interaction",
    ]
    cpu_vecs = cpu_backend.encode_batch(samples)
    mps_vecs = mps_backend.encode_batch(samples)

    assert cpu_vecs.device.type == "cpu"
    assert mps_vecs.device.type == "cpu"  # Returned tensor is normalized CPU float32.
    sims = (cpu_vecs * mps_vecs).sum(dim=-1)
    assert float(sims.min().item()) >= 0.9999


def test_dual_index_lexical_safe_query_and_vector_similarity(tmp_path: Path) -> None:
    db = _make_v4_db(tmp_path)
    docs_dir = tmp_path / "docs"
    docs_dir.mkdir()

    sprite_doc = docs_dir / "rendering.md"
    sqlite_doc = docs_dir / "storage.md"
    sec_doc = docs_dir / "security.txt"

    sprite_doc.write_text(
        "# Rendering Pipeline\n\n"
        "SpriteKit and Metal handle transparent desktop character compositing at 60 FPS "
        "during active user interaction and drop cleanly to 15 FPS idle pacing.\n",
        encoding="utf-8",
    )
    sqlite_doc.write_text(
        "# SQLite Dual Indexing\n\n"
        "FTS5 BM25 lexical scoring pairs with cosine vector similarity inside atomic "
        "BEGIN IMMEDIATE transactions with foreign key cascade guarantees.\n",
        encoding="utf-8",
    )
    sec_doc.write_text(
        "Keychain Security.framework protects OAuth and provider tokens using 0600 file "
        "permissions on Unix domain sockets.\n",
        encoding="utf-8",
    )

    embedder = LocalEmbedder(dims=384)
    dual_index = DualIndexStore(db, embedder)
    pipeline = RagIngestionPipeline(
        SourceRegistry(db),
        allowed_roots=[docs_dir],
        dual_index=dual_index,
    )

    assert pipeline.ingest_file(sprite_doc, collection="architecture").action == "ingested"
    assert pipeline.ingest_file(sqlite_doc, collection="architecture").action == "ingested"
    assert pipeline.ingest_file(sec_doc, collection="security").action == "ingested"

    stats = dual_index.stats()
    assert stats.source_count == 3
    assert stats.chunk_count == 3
    assert stats.fts_count == 3
    assert stats.vector_count == 3
    assert stats.in_sync is True
    assert stats.collections == ("architecture", "security")

    # Malformed FTS5 operator syntax in natural user query must not throw OperationalError.
    lex_hits = dual_index.search_lexical('SpriteKit: AND OR NOT * () "Metal" -60')
    assert len(lex_hits) >= 1
    assert lex_hits[0].source_path == str(sprite_doc.resolve())
    assert 0.0 < lex_hits[0].normalized_score < 1.0

    # Vector cosine ranking should put relevant document at rank 0 and obey collection filter.
    vec_hits = dual_index.search_vector("Metal compositing 60 FPS rendering", limit=3)
    assert len(vec_hits) == 3
    assert vec_hits[0].source_path == str(sprite_doc.resolve())

    sec_only = dual_index.search_vector(
        "Unix domain sockets Keychain",
        limit=5,
        collections=["security"],
    )
    assert len(sec_only) == 1
    assert sec_only[0].collection == "security"


def test_dual_index_atomic_update_and_stale_deletion_consistency(tmp_path: Path) -> None:
    db = _make_v4_db(tmp_path)
    workspace = tmp_path / "kb"
    workspace.mkdir()
    alpha = workspace / "alpha.md"
    beta = workspace / "beta.md"

    alpha.write_text(
        "# Old Telemetry Spec\n\n"
        + ("quasar_telemetry_signal unique phrase for chunk removal testing.\n" * 18),
        encoding="utf-8",
    )
    beta.write_text("# Keep File\n\nPersistent obsidian index marker.\n", encoding="utf-8")

    registry = SourceRegistry(db)
    dual_index = DualIndexStore(db, LocalEmbedder(dims=256))
    pipeline = RagIngestionPipeline(
        registry,
        chunker=StructureAwareChunker(
            ChunkConfig(target_tokens=30, max_tokens=45, overlap_tokens=6)
        ),
        allowed_roots=[workspace],
        dual_index=dual_index,
    )

    first_report = pipeline.ingest_directory(workspace, collection="kb")
    assert first_report.ingested_count == 2
    initial_stats = dual_index.stats()
    assert initial_stats.in_sync is True
    assert initial_stats.chunk_count >= 3
    assert len(dual_index.search_lexical("quasar_telemetry_signal")) >= 1

    # Rewrite alpha with completely different content & fewer chunks.
    alpha.write_text("# New Spec\n\nnebula_acoustics replacement chunk only.\n", encoding="utf-8")
    update_outcome = pipeline.ingest_file(alpha, collection="kb")
    assert update_outcome.action == "updated"

    updated_stats = dual_index.stats()
    assert updated_stats.in_sync is True
    assert updated_stats.chunk_count == 2  # 1 chunk for alpha + 1 chunk for beta

    assert dual_index.search_lexical("quasar_telemetry_signal") == []
    nebula_lex = dual_index.search_lexical("nebula_acoustics")
    assert len(nebula_lex) == 1
    assert nebula_lex[0].source_path == str(alpha.resolve())

    # Remove alpha directly -> cascades rag_chunks, FTS5 triggers, and rag_chunk_vectors.
    assert registry.remove_source_by_path(alpha) is True
    mid_stats = dual_index.stats()
    assert mid_stats.source_count == 1
    assert mid_stats.chunk_count == 1
    assert mid_stats.fts_count == 1
    assert mid_stats.vector_count == 1
    assert mid_stats.in_sync is True
    assert dual_index.search_lexical("nebula_acoustics") == []
    assert all(
        hit.source_path == str(beta.resolve())
        for hit in dual_index.search_vector("nebula", limit=5)
    )

    # Remove alpha from disk and remaining beta via directory pruning.
    alpha.unlink()
    beta.unlink()
    prune_report = pipeline.ingest_directory(workspace, collection="kb", prune_deleted=True)
    assert prune_report.skipped_count == 0
    assert prune_report.error_count == 0
    final_stats = dual_index.stats()
    assert final_stats.source_count == 0
    assert final_stats.chunk_count == 0
    assert final_stats.fts_count == 0
    assert final_stats.vector_count == 0
    assert final_stats.in_sync is True
    assert dual_index.search_vector("obsidian", limit=5) == []


def test_dual_index_rolls_back_atomically_on_embedder_failure(tmp_path: Path) -> None:
    class _FailingBackend:
        model_id = "failing-backend"
        dims = 64
        device = "cpu"

        def encode_batch(self, texts: Sequence[str]) -> torch.Tensor:
            raise RuntimeError("simulated embedder failure")

    db = _make_v4_db(tmp_path)
    doc = tmp_path / "atomic.md"
    doc.write_text("# Atomic Rollback\n\nEnsure partial chunks never commit.\n", encoding="utf-8")

    dual_index = DualIndexStore(db, LocalEmbedder(_FailingBackend()))
    pipeline = RagIngestionPipeline(SourceRegistry(db), dual_index=dual_index)

    with pytest.raises(RuntimeError, match="simulated embedder failure"):
        pipeline.ingest_file(doc, collection="default")

    stats = dual_index.stats()
    assert stats.source_count == 0
    assert stats.chunk_count == 0
    assert stats.fts_count == 0
    assert stats.vector_count == 0
    assert stats.in_sync is True


def test_1000_plus_chunk_throughput_and_query_benchmark(tmp_path: Path) -> None:
    db = _make_v4_db(tmp_path)
    registry = SourceRegistry(db)
    dual_index = DualIndexStore(db, LocalEmbedder(dims=384, batch_size=128))

    total_docs = 35
    chunks_per_doc = 30
    total_chunks = total_docs * chunks_per_doc  # 1,050 chunks >= 1,000 requirement

    started = time.perf_counter()
    for doc_idx in range(total_docs):
        drafts: list[ChunkDraft] = []
        for chunk_idx in range(chunks_per_doc):
            if doc_idx == 17 and chunk_idx == 14:
                body = (
                    "Target Needle: Apple Silicon SpriteKit Metal 15 FPS idle throttling "
                    "policy calibration token 99812."
                )
            else:
                body = (
                    f"Document {doc_idx} section {chunk_idx}: local offline RAG telemetry "
                    f"chunk verifying SQLite WAL and batched PyTorch projection throughput."
                )
            drafts.append(
                ChunkDraft(
                    chunk_index=chunk_idx,
                    section=f"Section {chunk_idx}",
                    page_number=None,
                    token_count=16,
                    char_start=chunk_idx * 120,
                    char_end=(chunk_idx + 1) * 120,
                    content=body,
                    content_sha256=compute_sha256_text(body),
                )
            )
        registry.upsert_source_and_chunks(
            path=tmp_path / f"doc_{doc_idx:03d}.md",
            collection="bench",
            media_type="markdown",
            sha256=compute_sha256_text(f"doc-{doc_idx}"),
            mtime_ns=doc_idx + 1,
            file_size=chunks_per_doc * 120,
            drafts=drafts,
            dual_index=dual_index,
        )
    ingest_elapsed_s = time.perf_counter() - started

    stats = dual_index.stats()
    assert stats.source_count == total_docs
    assert stats.chunk_count == total_chunks
    assert stats.fts_count == total_chunks
    assert stats.vector_count == total_chunks
    assert stats.in_sync is True
    assert ingest_elapsed_s < 5.0

    # Cold load + warm top-K vector search + FTS5 lexical search over 1,050 chunks.
    vec_hits = dual_index.search_vector(
        "Apple Silicon SpriteKit Metal 15 FPS calibration 99812",
        limit=5,
    )
    assert len(vec_hits) == 5
    assert "99812" in vec_hits[0].content

    warm_start = time.perf_counter()
    warm_hits = dual_index.search_vector("SpriteKit 15 FPS calibration", limit=5)
    warm_elapsed_ms = (time.perf_counter() - warm_start) * 1000.0
    assert len(warm_hits) == 5
    assert warm_elapsed_ms < 250.0

    lex_hits = dual_index.search_lexical("99812 calibration SpriteKit", limit=5)
    assert len(lex_hits) == 1
    assert "99812" in lex_hits[0].content
