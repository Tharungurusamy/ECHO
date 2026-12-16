"""Tests for SQLite v3 RAG ingestion, Markdown/Text/PDF parsing, normalization & chunking (`I1`)."""

from __future__ import annotations

import os
import zlib
from pathlib import Path

import pytest

from echo_core.config import EchoCoreConfig
from echo_core.rag import (
    ChunkConfig,
    ParsedDocument,
    RagIngestionError,
    RagIngestionPipeline,
    RagParseError,
    SourceRegistry,
    StructureAwareChunker,
    decode_utf8_bytes,
    normalize_text,
    parse_file,
)
from echo_core.storage.sqlite import SQLiteDatabase


def _build_two_page_pdf_bytes(page1_text: str, page2_text: str) -> bytes:
    """Assemble a valid multi-page PDF fixture with uncompressed page 1 & FlateDecode page 2."""

    def _pdf_escape(s: str) -> bytes:
        return (
            s.replace("\\", "\\\\")
            .replace("(", "\\(")
            .replace(")", "\\)")
            .encode("latin-1")
        )

    stream1 = b"BT /F1 12 Tf 72 720 Td (" + _pdf_escape(page1_text) + b") Tj ET\n"
    raw_stream2 = b"BT /F1 12 Tf 72 720 Td (" + _pdf_escape(page2_text) + b") Tj ET\n"
    compressed2 = zlib.compress(raw_stream2)

    objects: list[bytes] = [
        b"1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n",
        b"2 0 obj\n<< /Type /Pages /Kids [3 0 R 5 0 R] /Count 2 >>\nendobj\n",
        (
            b"3 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] "
            b"/Contents 4 0 R >>\nendobj\n"
        ),
        (
            f"4 0 obj\n<< /Length {len(stream1)} >>\nstream\n".encode("ascii")
            + stream1
            + b"endstream\nendobj\n"
        ),
        (
            b"5 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] "
            b"/Contents 6 0 R >>\nendobj\n"
        ),
        (
            f"6 0 obj\n<< /Length {len(compressed2)} /Filter /FlateDecode >>\nstream\n".encode(
                "ascii"
            )
            + compressed2
            + b"\nendstream\nendobj\n"
        ),
    ]

    buf = bytearray(b"%PDF-1.4\n")
    offsets: list[int] = [0]
    for obj in objects:
        offsets.append(len(buf))
        buf.extend(obj)
    xref_pos = len(buf)
    buf.extend(f"xref\n0 {len(offsets)}\n".encode("ascii"))
    buf.extend(b"0000000000 65535 f \n")
    for off in offsets[1:]:
        buf.extend(f"{off:010d} 00000 n \n".encode("ascii"))
    buf.extend(
        f"trailer\n<< /Size {len(offsets)} /Root 1 0 R >>\nstartxref\n{xref_pos}\n%%EOF\n".encode(
            "ascii"
        )
    )
    return bytes(buf)


def _init_rag(tmp_path: Path) -> tuple[SQLiteDatabase, SourceRegistry]:
    cfg = EchoCoreConfig(data_dir=tmp_path / "echo_rag")
    db = SQLiteDatabase.from_config(cfg)
    db.run_migrations()
    return db, SourceRegistry(db)


def test_normalizer_and_markdown_hierarchical_chunking(tmp_path: Path) -> None:
    md_path = tmp_path / "architecture.md"
    # Includes NFD decomposed accent, BOM, CRLF, extra blank lines, and `#` inside code fence.
    decomposed = "Cafe\u0301"
    content = (
        f"# ECHO Design\r\n\r\nIntro sentence for {decomposed}.\r\n\r\n"
        "## Memory Layer\r\n"
        "```bash\r\n# code comment is not a heading\r\necho hello\r\n```\r\n\r\n"
        + " ".join(["Structured sentence about local retrieval."] * 22)
    )
    md_path.write_bytes(b"\xef\xbb\xbf" + content.encode("utf-8"))

    assert normalize_text("a\x00b   c\r\n\r\n\r\nd") == "ab c\n\nd"
    with pytest.raises(RagParseError):
        decode_utf8_bytes(b"abc\x00def", source_name="bad.txt")

    parsed = parse_file(md_path)
    assert parsed.media_type == "markdown"
    assert parsed.title == "ECHO Design"
    assert parsed.blocks[0].section == "ECHO Design"
    assert parsed.blocks[1].section == "ECHO Design > Memory Layer"
    assert "Café" in parsed.blocks[0].text  # NFC normalized

    chunker = StructureAwareChunker(ChunkConfig(target_tokens=60, max_tokens=90, overlap_tokens=15))
    chunks = chunker.chunk_document(parsed, collection="docs")
    assert len(chunks) >= 3
    assert chunks[0].section == "ECHO Design"
    assert all(c.section == "ECHO Design > Memory Layer" for c in chunks[1:])
    assert all(c.token_count <= 90 for c in chunks)
    assert all(c.page_number is None for c in chunks)


def test_pdf_fixture_parsing_preserves_page_attribution(tmp_path: Path) -> None:
    _, registry = _init_rag(tmp_path)
    pdf_path = tmp_path / "manual.pdf"
    pdf_path.write_bytes(
        _build_two_page_pdf_bytes(
            "Chapter One: Introduction\nECHO runs offline on Apple Silicon.",
            "Chapter Two: Security\nSockets are restricted to mode 0600.",
        )
    )

    pipeline = RagIngestionPipeline(registry)
    outcome = pipeline.ingest_file(pdf_path, collection="manuals")
    assert outcome.action == "ingested"
    assert outcome.chunk_count >= 2

    chunks = registry.list_chunks(source_id=outcome.source_id)
    assert [c.page_number for c in chunks] == [1, 2]
    assert "offline on Apple Silicon" in chunks[0].content
    assert "mode 0600" in chunks[1].content
    assert chunks[0].collection == "manuals"
    assert chunks[0].media_type == "pdf"


def test_incremental_skip_zero_parsing_and_modified_rechunk(tmp_path: Path) -> None:
    _, registry = _init_rag(tmp_path)
    docs_dir = tmp_path / "notes"
    docs_dir.mkdir()
    md_file = docs_dir / "todo.md"
    txt_file = docs_dir / "readme.txt"
    md_file.write_text("# Tasks\n\nShip RAG ingestion first.\n", encoding="utf-8")
    txt_file.write_text("Plain text reference note for testing.", encoding="utf-8")

    parse_calls: list[Path] = []

    def _counting_parser(path: Path, raw_bytes: bytes | None = None) -> ParsedDocument:
        parse_calls.append(path)
        return parse_file(path, raw_bytes)

    pipeline = RagIngestionPipeline(registry, parser_fn=_counting_parser)
    first = pipeline.ingest_directory(docs_dir, collection="notes")
    assert first.ingested_count == 2
    assert first.skipped_count == 0
    assert len(parse_calls) == 2

    # Unchanged re-scan performs 0 parsing calls.
    parse_calls.clear()
    second = pipeline.ingest_directory(docs_dir, collection="notes")
    assert second.skipped_count == 2
    assert second.ingested_count == 0
    assert len(parse_calls) == 0

    # Touch mtime without changing bytes -> updates mtime metadata with 0 parsing work.
    stat = txt_file.stat()
    os.utime(txt_file, ns=(stat.st_atime_ns, stat.st_mtime_ns + 1_000_000_000))
    third = pipeline.ingest_directory(docs_dir, collection="notes")
    assert third.skipped_count == 2
    assert len(parse_calls) == 0

    # Modifying markdown content triggers exactly 1 re-parse & updates stored chunks cleanly.
    md_file.write_text("# Tasks\n\n## Updated\nShip vector indexing next.\n", encoding="utf-8")
    fourth = pipeline.ingest_directory(docs_dir, collection="notes")
    assert fourth.updated_count == 1
    assert fourth.skipped_count == 1
    assert len(parse_calls) == 1
    updated_src = registry.get_source_by_path(md_file)
    assert updated_src is not None
    stored = registry.list_chunks(source_id=updated_src.id)
    assert len(stored) == 1
    assert stored[0].section == "Tasks > Updated"
    assert "vector indexing next" in stored[0].content


def test_directory_containment_error_isolation_and_prune_deleted(tmp_path: Path) -> None:
    _, registry = _init_rag(tmp_path)
    allowed_dir = tmp_path / "allowed"
    allowed_dir.mkdir()
    outside_file = tmp_path / "secret.txt"
    outside_file.write_text("do not ingest outside root", encoding="utf-8")

    good_txt = allowed_dir / "valid.txt"
    bad_pdf = allowed_dir / "corrupt.pdf"
    hidden_md = allowed_dir / ".hidden.md"
    escape_link = allowed_dir / "escape.txt"
    good_txt.write_text("Allowed document body.", encoding="utf-8")
    bad_pdf.write_bytes(b"NOT_A_VALID_PDF")
    hidden_md.write_text("# Hidden\nIgnored.", encoding="utf-8")
    os.symlink(outside_file, escape_link)

    pipeline = RagIngestionPipeline(registry, allowed_roots=(allowed_dir,))

    with pytest.raises(RagIngestionError):
        pipeline.ingest_file(outside_file)

    report = pipeline.ingest_directory(allowed_dir, collection="col1")
    assert report.ingested_count == 1
    assert report.error_count == 1  # corrupt.pdf isolated cleanly
    assert len(registry.list_sources(collection="col1")) == 1

    # Deleting source and pruning cascades cleanly to rag_chunks.
    good_txt.unlink()
    bad_pdf.unlink()
    prune_report = pipeline.ingest_directory(allowed_dir, collection="col1", prune_deleted=True)
    assert prune_report.error_count == 0
    assert registry.list_sources(collection="col1") == []
    assert registry.list_chunks(collection="col1") == []
