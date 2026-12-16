"""Tests for `PHASE-I I3` hybrid RRF search, noise filtering, MMR, and cognitive citations."""

from __future__ import annotations

import json
from pathlib import Path

import httpx
from fastapi.testclient import TestClient

from echo_core.cognitive import PromptAssembler, PromptBudget
from echo_core.cognitive.router import ModelTierRouter
from echo_core.cognitive.types import ChatMessage, ChatRole, ModelTier, ProviderKind
from echo_core.config import EchoCoreConfig
from echo_core.rag import (
    ChunkDraft,
    DualIndexStore,
    HybridRetriever,
    HybridSearchConfig,
    LocalEmbedder,
    RAGContextPacker,
    RagIngestionPipeline,
    SourceRegistry,
    compute_sha256_text,
)
from echo_core.server.app import create_app
from echo_core.storage.sqlite import SQLiteDatabase


def _make_dual_store(
    tmp_path: Path,
    *,
    dims: int = 384,
) -> tuple[SQLiteDatabase, SourceRegistry, DualIndexStore]:
    db = SQLiteDatabase(tmp_path / "echo_rag_i3.sqlite3")
    assert set([1, 2, 3, 4]).issubset(db.run_migrations())
    embedder = LocalEmbedder(dims=dims)
    dual_index = DualIndexStore(db, embedder)
    registry = SourceRegistry(db)
    return db, registry, dual_index


def _parse_sse_events(body: str) -> list[tuple[str, dict[str, object]]]:
    events: list[tuple[str, dict[str, object]]] = []
    for raw_block in body.strip().split("\n\n"):
        if not raw_block.strip():
            continue
        event_name = "message"
        data_lines: list[str] = []
        for line in raw_block.splitlines():
            if line.startswith("event:"):
                event_name = line.split(":", 1)[1].strip()
            elif line.startswith("data:"):
                data_lines.append(line.split(":", 1)[1].lstrip())
        payload = json.loads("\n".join(data_lines))
        events.append((event_name, payload))
    return events


def test_rrf_hybrid_fusion_outperforms_single_mode_on_mixed_query(tmp_path: Path) -> None:
    _, registry, dual_index = _make_dual_store(tmp_path)

    docs = [
        (
            "lex_only_stub.md",
            "Identifier Log",
            "XR_KERNEL_941 xr_kernel_941 xr_kernel_941 build flag registry placeholder.",
        ),
        (
            "vector_only_note.md",
            "GPU Memory Architecture",
            (
                "Apple Silicon unified memory scheduling reduces GPU graphics frame "
                "latency for compositing pipelines."
            ),
        ),
        (
            "hybrid_target.md",
            "Graphics Scheduling",
            (
                "XR_KERNEL_941 configures Apple Silicon unified memory bandwidth scheduling "
                "to minimize GPU graphics frame latency."
            ),
        ),
    ]
    for idx, (filename, section, content) in enumerate(docs, start=1):
        registry.upsert_source_and_chunks(
            path=tmp_path / filename,
            collection="docs",
            media_type="markdown",
            sha256=compute_sha256_text(filename),
            mtime_ns=idx,
            file_size=len(content),
            drafts=[
                ChunkDraft(
                    chunk_index=0,
                    section=section,
                    page_number=None,
                    token_count=16,
                    char_start=0,
                    char_end=len(content),
                    content=content,
                    content_sha256=compute_sha256_text(content),
                )
            ],
            dual_index=dual_index,
        )

    retriever = HybridRetriever(dual_index)
    query = "Apple Silicon unified memory graphics frame latency XR_KERNEL_941"
    hits = retriever.search(query, limit=3)

    assert len(hits) == 3
    assert Path(hits[0].source_path).name == "hybrid_target.md"
    assert hits[0].matched_modes == ("lexical", "vector")
    assert hits[0].lexical_rank is not None
    assert hits[0].vector_rank is not None
    assert hits[0].rrf_score > hits[1].rrf_score


def test_relevance_gate_rejects_unrelated_noise_with_empty_context(tmp_path: Path) -> None:
    _, registry, dual_index = _make_dual_store(tmp_path)
    pipeline = RagIngestionPipeline(registry, allowed_roots=[tmp_path], dual_index=dual_index)

    tech_doc = tmp_path / "echo_rendering.md"
    tech_doc.write_text(
        "# Adaptive Rendering\n\n"
        "SpriteKit drops to 15 FPS idle throttling when cursor interaction stops on macOS.\n",
        encoding="utf-8",
    )
    pipeline.ingest_file(tech_doc, collection="architecture")

    retriever = HybridRetriever(
        dual_index,
        config=HybridSearchConfig(min_vector_similarity=0.22),
    )
    packer = RAGContextPacker()

    noise_hits = retriever.search("sourdough fermentation oven baking humidity sourdough_loaf")
    assert noise_hits == []

    packed_noise = packer.pack(noise_hits)
    assert packed_noise.context_blocks == ()
    assert packed_noise.citations == ()
    assert packed_noise.used_tokens == 0

    relevant_hits = retriever.search("SpriteKit 15 FPS idle throttling macOS")
    assert len(relevant_hits) == 1
    packed_real = packer.pack(relevant_hits)
    assert len(packed_real.context_blocks) == 1
    assert len(packed_real.citations) == 1
    assert packed_real.citations[0].file_uri.startswith("file://")


def test_mmr_suppresses_near_duplicate_chunks_while_preserving_diversity(tmp_path: Path) -> None:
    _, registry, dual_index = _make_dual_store(tmp_path)

    chunks = [
        (
            "sock_copy_1.md",
            "Unix Domain Socket Permissions enforce 0600 ownership on echo.sock before bind.",
        ),
        (
            "sock_copy_2.md",
            "Unix Domain Socket Permissions enforce 0600 ownership on echo.sock before bind!",
        ),
        (
            "watchdog_spec.md",
            "Unix Domain Socket server also pairs with ppid watchdog exit cleanup in under 2s.",
        ),
    ]
    for idx, (filename, text) in enumerate(chunks, start=1):
        registry.upsert_source_and_chunks(
            path=tmp_path / filename,
            collection="sec",
            media_type="markdown",
            sha256=compute_sha256_text(filename),
            mtime_ns=idx,
            file_size=len(text),
            drafts=[
                ChunkDraft(
                    chunk_index=0,
                    section="IPC Security",
                    page_number=None,
                    token_count=14,
                    char_start=0,
                    char_end=len(text),
                    content=text,
                    content_sha256=compute_sha256_text(text),
                )
            ],
            dual_index=dual_index,
        )

    retriever = HybridRetriever(dual_index)
    no_mmr = retriever.search(
        "Unix Domain Socket echo.sock 0600 watchdog",
        limit=3,
        config=HybridSearchConfig(enable_mmr=False),
    )
    with_mmr = retriever.search(
        "Unix Domain Socket echo.sock 0600 watchdog",
        limit=3,
        config=HybridSearchConfig(enable_mmr=True, dedup_jaccard_threshold=0.85),
    )

    assert len(no_mmr) == 3
    # Duplicate copy 2 is dropped cleanly when MMR duplicate suppression is enabled.
    with_names = [Path(hit.source_path).name for hit in with_mmr]
    assert "watchdog_spec.md" in with_names
    assert len(with_mmr) == 2


def test_rag_context_packer_budget_and_clickable_file_uri_citations(tmp_path: Path) -> None:
    _, registry, dual_index = _make_dual_store(tmp_path)

    long_a = (
        "Keychain SecurityKeychainStore stores provider tokens safely. "
        + ("Never persist raw API secrets to UserDefaults or logs. " * 10)
    )
    long_b = (
        "PDF page two provenance preserves page_number and section headings. "
        + ("Grounded answers cite file URIs explicitly with [1] and [2]. " * 10)
    )
    for idx, (filename, section, page, content) in enumerate(
        [
            ("keychain.md", "Keychain Rules", None, long_a),
            ("manual.pdf", "Citations", 2, long_b),
        ],
        start=1,
    ):
        registry.upsert_source_and_chunks(
            path=tmp_path / filename,
            collection="guides",
            media_type="pdf" if filename.endswith(".pdf") else "markdown",
            sha256=compute_sha256_text(filename),
            mtime_ns=idx,
            file_size=len(content),
            drafts=[
                ChunkDraft(
                    chunk_index=0,
                    section=section,
                    page_number=page,
                    token_count=40,
                    char_start=0,
                    char_end=len(content),
                    content=content,
                    content_sha256=compute_sha256_text(content),
                )
            ],
            dual_index=dual_index,
        )

    hits = HybridRetriever(dual_index).search("Keychain secrets PDF page provenance", limit=5)
    assert len(hits) == 2

    packer = RAGContextPacker()
    tight = packer.pack(hits, max_tokens=200, max_chunks=5, max_snippet_chars=120)
    assert len(tight.citations) == 1
    assert tight.truncated_hits == 1
    assert tight.used_tokens <= 200
    assert len(tight.citations[0].snippet) <= 120
    assert tight.citations[0].file_uri.startswith("file://")

    generous = packer.pack(hits, max_tokens=1200, max_chunks=5)
    assert len(generous.citations) == 2
    assert generous.truncated_hits == 0
    pdf_citations = [c for c in generous.citations if c.page_number == 2]
    assert len(pdf_citations) == 1
    assert pdf_citations[0].file_uri.endswith("#page=2")

    # Verify PromptAssembler respects RAG priority (700) cleanly alongside user preferences (1000).
    from echo_core.cognitive.prompt import PromptContextBlock

    pref_block = PromptContextBlock(
        label="User Preferences",
        content="Always answer crisply.",
        priority=1000,
    )
    assembled = PromptAssembler().assemble(
        [ChatMessage(role=ChatRole.USER, content="How does Keychain work?")],
        context_blocks=[*generous.context_blocks, pref_block],
        budget=PromptBudget(max_context_tokens=1600, reserved_output_tokens=200),
    )
    sys_content = assembled.messages[0].content
    assert sys_content.index("[User Preferences]") < sys_content.index(
        "[Retrieved Knowledge Context]"
    )


def test_cognitive_chat_grounds_prompt_and_emits_citations_and_refuses_noise_e2e(
    tmp_path: Path,
) -> None:
    captured_requests: list[dict[str, object]] = []

    def _handler(request: httpx.Request) -> httpx.Response:
        body = json.loads(request.content.decode("utf-8"))
        captured_requests.append(body)
        chunk_1 = json.dumps(
            {
                "id": "1",
                "model": "mock-gpt",
                "choices": [{"index": 0, "delta": {"content": "Indexed answer [1]."}}],
            }
        )
        chunk_2 = json.dumps(
            {
                "id": "1",
                "model": "mock-gpt",
                "choices": [{"index": 0, "delta": {}, "finish_reason": "stop"}],
                "usage": {"prompt_tokens": 20, "completion_tokens": 4, "total_tokens": 24},
            }
        )
        sse = f"data: {chunk_1}\n\ndata: {chunk_2}\n\ndata: [DONE]\n\n"
        return httpx.Response(
            status_code=200,
            text=sse,
            headers={"content-type": "text/event-stream"},
        )

    transport = httpx.MockTransport(_handler)
    router = ModelTierRouter(transport=transport)
    router.configure(
        provider=ProviderKind.OPENAI,
        default_tier=ModelTier.FAST,
        fast_model="mock-fast",
        reasoning_model="mock-reason",
        base_url="https://mock.local/v1",
        api_key="sk-test-12345",
    )

    cfg = EchoCoreConfig(data_dir=tmp_path / "echo_data")
    app = create_app(cfg, cognitive_router=router)
    kb_dir = tmp_path / "kb"
    kb_dir.mkdir()
    guide = kb_dir / "deploy_guide.md"
    guide.write_text(
        "# Deployment & Recovery\n\n"
        "Use ./scripts/verify.sh followed by codesign --verify --deep --strict dist/Echo.app.\n",
        encoding="utf-8",
    )

    with TestClient(app) as client:
        # Index document directly via app.state RAG pipeline.
        rag_pipeline: RagIngestionPipeline = app.state.rag_pipeline
        outcome = rag_pipeline.ingest_file(guide, collection="devops")
        assert outcome.action == "ingested"

        # Verify /v1/health reports synced RAG subsystem and /v1/rag/search works.
        health_resp = client.get("/v1/health").json()
        rag_sub = [item for item in health_resp["subsystems"] if item["name"] == "rag"]
        assert len(rag_sub) == 1
        assert rag_sub[0]["status"] == "ready"
        assert "chunks=1,sync=True" in rag_sub[0]["detail"]

        search_resp = client.post(
            "/v1/rag/search",
            json={
                "query": "verify.sh codesign dist/Echo.app",
                "collections": ["devops"],
                "include_packed_context": True,
            },
        )
        assert search_resp.status_code == 200
        search_data = search_resp.json()
        assert search_data["count"] == 1
        assert search_data["citations"][0]["section"] == "Deployment & Recovery"
        assert search_data["citations"][0]["file_uri"].startswith("file://")
        assert "[1]" in (search_data["packed_context"] or "")

        # Grounded chat turn should inject RAG context and emit citations on metadata & done.
        grounded_resp = client.post(
            "/v1/cognitive/chat",
            json={
                "messages": [{"role": "user", "content": "How do we run verify.sh and codesign?"}],
                "include_memory_context": False,
                "include_rag_context": True,
                "rag_collections": ["devops"],
            },
        )
        assert grounded_resp.status_code == 200
        grounded_events = _parse_sse_events(grounded_resp.text)
        meta_evt = next(payload for name, payload in grounded_events if name == "metadata")
        done_evt = next(payload for name, payload in grounded_events if name == "done")
        assert "citations" in meta_evt
        assert "citations" in done_evt
        assert meta_evt["citations"][0]["source_path"] == str(guide.resolve())
        assert meta_evt["citations"][0]["file_uri"].startswith("file://")

        outbound_sys = str(captured_requests[0]["messages"][0]["content"])
        assert "[Retrieved Knowledge Context]" in outbound_sys
        assert "./scripts/verify.sh" in outbound_sys

        # Unrelated query must NOT inject RAG context or emit citations.
        noise_resp = client.post(
            "/v1/cognitive/chat",
            json={
                "messages": [{"role": "user", "content": "Give me a vanilla pancake recipe"}],
                "include_memory_context": False,
                "include_rag_context": True,
                "rag_collections": ["devops"],
            },
        )
        assert noise_resp.status_code == 200
        noise_events = _parse_sse_events(noise_resp.text)
        noise_meta = next(payload for name, payload in noise_events if name == "metadata")
        noise_done = next(payload for name, payload in noise_events if name == "done")
        assert "citations" not in noise_meta
        assert "citations" not in noise_done

        outbound_noise_sys = str(captured_requests[1]["messages"][0]["content"])
        assert "[Retrieved Knowledge Context]" not in outbound_noise_sys
