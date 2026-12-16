"""Tests for `PHASE-I I4` query routing, collection endpoints, and offline Recall@K/MRR eval."""

from __future__ import annotations

import json
import zlib
from pathlib import Path

import httpx
from fastapi.testclient import TestClient

from echo_core.cognitive.router import ModelTierRouter
from echo_core.cognitive.types import ModelTier, ProviderKind
from echo_core.config import EchoCoreConfig
from echo_core.memory import MemoryRepository
from echo_core.rag import (
    DualIndexStore,
    HybridRetriever,
    LocalEmbedder,
    RagEvalCase,
    RagEvaluator,
    RagIngestionPipeline,
    RagQueryRouter,
    SourceRegistry,
)
from echo_core.server.app import create_app
from echo_core.storage.sqlite import SQLiteDatabase


def _build_pdf_bytes(page_texts: list[str]) -> bytes:
    """Construct a minimal multi-page PDF with FlateDecode streams for offline eval tests."""
    objects: list[bytes] = []
    # 1: Catalog, 2: Pages, 3: Font
    kids_refs = " ".join(f"{4 + idx * 2} 0 R" for idx in range(len(page_texts)))
    objects.append(b"<< /Type /Catalog /Pages 2 0 R >>")
    objects.append(f"<< /Type /Pages /Kids [ {kids_refs} ] /Count {len(page_texts)} >>".encode())
    objects.append(b"<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>")

    for idx, text in enumerate(page_texts):
        page_obj_num = 4 + idx * 2
        content_obj_num = page_obj_num + 1
        escaped = text.replace("\\", "\\\\").replace("(", "\\(").replace(")", "\\)")
        stream_data = f"BT /F1 12 Tf 72 720 Td ({escaped}) Tj ET".encode()
        compressed = zlib.compress(stream_data)
        objects.append(
            f"<< /Type /Page /Parent 2 0 R /Resources << /Font << /F1 3 0 R >> >> "
            f"/Contents {content_obj_num} 0 R >>".encode()
        )
        objects.append(
            f"<< /Length {len(compressed)} /Filter /FlateDecode >>\nstream\n".encode()
            + compressed
            + b"\nendstream"
        )

    out = bytearray(b"%PDF-1.4\n")
    offsets: list[int] = [0]
    for obj_id, body in enumerate(objects, start=1):
        offsets.append(len(out))
        out.extend(f"{obj_id} 0 obj\n".encode())
        out.extend(body)
        out.extend(b"\nendobj\n")
    xref_pos = len(out)
    out.extend(f"xref\n0 {len(objects) + 1}\n0000000000 65535 f \n".encode())
    for offset in offsets[1:]:
        out.extend(f"{offset:010d} 00000 n \n".encode())
    out.extend(
        f"trailer\n<< /Size {len(objects) + 1} /Root 1 0 R >>\n"
        f"startxref\n{xref_pos}\n%%EOF\n".encode()
    )
    return bytes(out)


def test_rag_query_router_distinguishes_social_empty_and_knowledge_turns(tmp_path: Path) -> None:
    db = SQLiteDatabase(tmp_path / "router.sqlite3")
    assert set([1, 2, 3, 4]).issubset(db.run_migrations())
    dual_index = DualIndexStore(db, LocalEmbedder(dims=128))
    router = RagQueryRouter(dual_index)

    # Empty corpus always skips retrieval cleanly.
    empty_dec = router.decide("How do we run verify.sh?")
    assert empty_dec.should_use_rag is False
    assert empty_dec.reason == "empty_index"

    doc = tmp_path / "notes.md"
    doc.write_text("# Notes\n\nRun ./scripts/verify.sh for EchoApp tests.\n", encoding="utf-8")
    pipeline = RagIngestionPipeline(
        SourceRegistry(db), allowed_roots=[tmp_path], dual_index=dual_index
    )
    pipeline.ingest_file(doc, collection="ops")

    for phrase in ("Hi!", "Thanks", "thank you!", "Ok", "how are you?", "good morning"):
        dec = router.decide(phrase, mode="auto")
        assert dec.should_use_rag is False
        assert dec.reason == "conversational_turn"

    forced = router.decide("Hi!", mode="always")
    assert forced.should_use_rag is True
    assert forced.reason == "forced_always"

    disabled = router.decide("How do we run verify.sh?", mode="off")
    assert disabled.should_use_rag is False
    assert disabled.reason == "routing_off"

    wrong_collection = router.decide("How do we run verify.sh?", collections=["nonexistent"])
    assert wrong_collection.should_use_rag is False
    assert wrong_collection.reason == "matching_collection_empty"

    knowledge = router.decide("How do we run verify.sh?", collections=["ops"])
    assert knowledge.should_use_rag is True
    assert knowledge.reason == "knowledge_query"


def test_rag_collection_management_endpoints_and_routing_e2e(tmp_path: Path) -> None:
    captured_requests: list[dict[str, object]] = []

    def _handler(request: httpx.Request) -> httpx.Response:
        captured_requests.append(json.loads(request.content.decode("utf-8")))
        chunk = json.dumps(
            {
                "id": "1",
                "model": "mock-fast",
                "choices": [{"index": 0, "delta": {"content": "Ready."}, "finish_reason": "stop"}],
            }
        )
        return httpx.Response(
            status_code=200,
            text=f"data: {chunk}\n\ndata: [DONE]\n\n",
            headers={"content-type": "text/event-stream"},
        )

    router = ModelTierRouter(transport=httpx.MockTransport(_handler))
    router.configure(
        provider=ProviderKind.OPENAI,
        default_tier=ModelTier.FAST,
        fast_model="mock-fast",
        reasoning_model="mock-reason",
        base_url="https://mock.local/v1",
        api_key="sk-test-i4",
    )

    cfg = EchoCoreConfig(data_dir=tmp_path / "echo_data")
    app = create_app(cfg, cognitive_router=router)

    docs_dir = tmp_path / "docs"
    docs_dir.mkdir()
    arch_file = docs_dir / "architecture.md"
    arch_file.write_text(
        "# Module Separation\n\nEchoBehaviour imports only Foundation and CoreGraphics.\n",
        encoding="utf-8",
    )
    temp_file = docs_dir / "temp_notes.txt"
    temp_file.write_text("Temporary scratch pad note for pruning test.\n", encoding="utf-8")

    with TestClient(app) as client:
        # 1. Ingest folder via REST API.
        ingest_resp = client.post(
            "/v1/rag/ingest",
            json={"path": str(docs_dir), "collection": "specs", "recursive": True},
        )
        assert ingest_resp.status_code == 200
        ingest_data = ingest_resp.json()
        assert ingest_data["ingested_count"] == 2
        assert ingest_data["stats"]["in_sync"] is True

        # 2. List collections and inspect metadata.
        list_resp = client.get("/v1/rag/collections", params={"collection": "specs"})
        assert list_resp.status_code == 200
        list_data = list_resp.json()
        assert list_data["stats"]["source_count"] == 2
        assert len(list_data["sources"]) == 2

        # 3. Auto query router skips RAG retrieval for social greetings & runs on tech queries.
        hi_resp = client.post(
            "/v1/cognitive/chat",
            json={
                "messages": [{"role": "user", "content": "Hello!"}],
                "include_memory_context": False,
                "rag_routing_mode": "auto",
            },
        )
        assert hi_resp.status_code == 200
        assert "[Retrieved Knowledge Context]" not in str(
            captured_requests[0]["messages"][0]["content"]
        )

        tech_resp = client.post(
            "/v1/cognitive/chat",
            json={
                "messages": [{"role": "user", "content": "What does EchoBehaviour import?"}],
                "include_memory_context": False,
                "rag_routing_mode": "auto",
            },
        )
        assert tech_resp.status_code == 200
        assert "[Retrieved Knowledge Context]" in str(
            captured_requests[1]["messages"][0]["content"]
        )

        # 4. Unlink file on disk and trigger /v1/rag/reindex to prune automatically.
        temp_file.unlink()
        reindex_resp = client.post(
            "/v1/rag/reindex",
            json={"collection": "specs", "prune_missing": True},
        )
        assert reindex_resp.status_code == 200
        assert reindex_resp.json()["pruned_sources"] == 1
        assert reindex_resp.json()["stats"]["source_count"] == 1

        # 5. Explicitly delete remaining source via DELETE /v1/rag/sources/{id}.
        remaining_id = client.get("/v1/rag/collections").json()["sources"][0]["id"]
        del_resp = client.delete(f"/v1/rag/sources/{remaining_id}")
        assert del_resp.status_code == 200
        assert del_resp.json()["deleted"] is True
        assert del_resp.json()["stats"]["source_count"] == 0


def test_offline_rag_evaluation_suite_recall_mrr_citations_and_memory_isolation(
    tmp_path: Path,
) -> None:
    db = SQLiteDatabase(tmp_path / "rag_eval.sqlite3")
    assert set([1, 2, 3, 4]).issubset(db.run_migrations())
    dual_index = DualIndexStore(db, LocalEmbedder(dims=384))
    registry = SourceRegistry(db)
    pipeline = RagIngestionPipeline(registry, allowed_roots=[tmp_path], dual_index=dual_index)
    memory_repo = MemoryRepository(db)

    corpus = tmp_path / "curated"
    corpus.mkdir()
    (corpus / "rendering.md").write_text(
        "# SpriteKit Adaptive Pacing\n\n"
        "RenderPacingPolicy drops idle SpriteKit frame rates to 15 FPS and bursts to 60 FPS "
        "on pointer interaction using Apple Metal compositing.\n",
        encoding="utf-8",
    )
    (corpus / "security.md").write_text(
        "# Keychain Secret Hygiene\n\n"
        "SecurityKeychainStore uses legacy kSecClassGenericPassword Keychain entries and "
        "SecretMasker redacts tokens before logging.\n",
        encoding="utf-8",
    )
    (corpus / "ipc_uds.txt").write_text(
        "UDS_SOCKET_MODE_0600 binds echo.sock on AF_UNIX and pairs with --ppid watchdog exit.\n",
        encoding="utf-8",
    )
    (corpus / "behaviour_gates.md").write_text(
        "# Four-Stage Behaviour Engine\n\n"
        "HardSafetyGate blocks autonomous wandering whenever typingInactivityDuration is below "
        "3.0 seconds or Quiet Mode is enabled.\n",
        encoding="utf-8",
    )
    (corpus / "manual.pdf").write_bytes(
        _build_pdf_bytes(
            [
                "Page one covers EchoBridge initialization and launch checks.",
                "Page two documents SQLite WAL checkpoint maintenance and export recovery.",
            ]
        )
    )

    report = pipeline.ingest_directory(corpus, collection="handbook")
    assert report.ingested_count == 5
    assert dual_index.stats().in_sync is True

    # Confirm RAG ingestion leaves all Memory Engine tables strictly clean (0 cross-writes).
    assert memory_repo.list_active_semantic(limit=50) == []
    assert memory_repo.list_active_episodic(limit=50) == []

    eval_cases = [
        RagEvalCase(
            query="How does RenderPacingPolicy throttle idle FPS on SpriteKit?",
            expected_filename="rendering.md",
            expected_section="SpriteKit Adaptive Pacing",
        ),
        RagEvalCase(
            query="Which Keychain class does SecurityKeychainStore use?",
            expected_filename="security.md",
            expected_section="Keychain Secret Hygiene",
        ),
        RagEvalCase(
            query="What enforces UDS_SOCKET_MODE_0600 on echo.sock?",
            expected_filename="ipc_uds.txt",
        ),
        RagEvalCase(
            query="When does HardSafetyGate block autonomous wandering during typing?",
            expected_filename="behaviour_gates.md",
            expected_section="Four-Stage Behaviour Engine",
        ),
        RagEvalCase(
            query="SQLite WAL checkpoint maintenance and export recovery",
            expected_filename="manual.pdf",
        ),
        RagEvalCase(
            query="sourdough starter fermentation baking crust temperature",
            expected_filename=None,
            expect_empty=True,
        ),
        RagEvalCase(
            query="chocolate croissant pastry dough butter lamination",
            expected_filename=None,
            expect_empty=True,
        ),
    ]

    metrics = RagEvaluator(HybridRetriever(dual_index)).evaluate(eval_cases, k=5)
    assert metrics.positive_cases == 5
    assert metrics.noise_cases == 2
    assert metrics.recall_at_k >= 0.85
    assert metrics.mrr >= 0.75
    assert metrics.citation_accuracy >= 0.85
    assert metrics.noise_refusal_rate == 1.0
