"""Tests for selective Episodic/Semantic extraction, dedup & conflict resolution (`H3`)."""

from __future__ import annotations

import asyncio
import json
from datetime import UTC, datetime, timedelta
from pathlib import Path

import httpx
from fastapi.testclient import TestClient

from echo_core.cognitive.router import CognitiveRoutingConfig, ModelTierRouter
from echo_core.cognitive.types import ChatMessage, ChatRole
from echo_core.config import EchoCoreConfig
from echo_core.memory import (
    ExtractedEpisodicCandidate,
    ExtractedSemanticCandidate,
    MemoryExtractionBatch,
    MemoryExtractor,
    MemoryRepository,
)
from echo_core.server.app import create_app
from echo_core.storage.sqlite import SQLiteDatabase


def test_trivial_chatter_skips_llm_and_creates_zero_records(tmp_path: Path) -> None:
    cfg = EchoCoreConfig(data_dir=tmp_path / "echo_h3_trivial")
    db = SQLiteDatabase.from_config(cfg)
    db.run_migrations()
    repo = MemoryRepository(db)

    llm_calls = 0

    def _fail_if_called(_: httpx.Request) -> httpx.Response:
        nonlocal llm_calls
        llm_calls += 1
        raise AssertionError("LLM should not be invoked for trivial chatter")

    router = ModelTierRouter(
        config=CognitiveRoutingConfig(provider="openai", fast_model="gpt-4o-mini"),
        transport=httpx.MockTransport(_fail_if_called),
    )
    router.configure(provider="openai", api_key="sk-test-h3")
    extractor = MemoryExtractor(repo, router=router)

    trivial_turns = [
        ChatMessage(role=ChatRole.USER, content="hi"),
        ChatMessage(role=ChatRole.ASSISTANT, content="Hello! How can I help?"),
        ChatMessage(role=ChatRole.USER, content="Thanks, ok cool!"),
    ]
    report = asyncio.run(extractor.extract_from_messages(trivial_turns))

    assert report.skipped_trivial is True
    assert llm_calls == 0
    assert repo.list_active_semantic() == []
    assert repo.list_active_episodic() == []


def test_extraction_filters_low_salience_secrets_and_deduplicates_without_clones(
    tmp_path: Path,
) -> None:
    cfg = EchoCoreConfig(data_dir=tmp_path / "echo_h3_dedup")
    db = SQLiteDatabase.from_config(cfg)
    db.run_migrations()
    repo = MemoryRepository(db)
    extractor = MemoryExtractor(repo)

    t0 = datetime(2026, 12, 6, 14, 0, tzinfo=UTC)
    t1 = t0 + timedelta(hours=3)

    batch1 = MemoryExtractionBatch(
        episodic=[
            ExtractedEpisodicCandidate(
                summary="Shipped ECHO G4 floating popover UI milestone cleanly.",
                context_tags=["swiftui", "g4"],
                confidence=0.80,
                importance=0.75,
            ),
            ExtractedEpisodicCandidate(
                summary="Small inconsequential comment.",
                confidence=0.80,
                importance=0.20,  # Below threshold -> rejected
            ),
        ],
        semantic=[
            ExtractedSemanticCandidate(
                subject="User Location",
                fact="User works from Austin, Texas.",
                category="profile",
                confidence=0.80,
                importance=0.75,
            ),
            ExtractedSemanticCandidate(
                subject="API Key",
                fact="sk-proj-LeakedSecret123456789",  # Rejected sensitive secret
                category="secrets",
                confidence=0.99,
                importance=0.99,
            ),
        ],
    )
    turns = [
        ChatMessage(role=ChatRole.USER, content="I work from Austin, Texas on ECHO G4.")
    ]
    r1 = asyncio.run(extractor.extract_from_messages(turns, pre_extracted=batch1, now=t0))

    assert len(r1.created_episodic_ids) == 1
    assert len(r1.created_semantic_ids) == 1
    assert r1.rejected_low_salience == 1
    assert r1.rejected_sensitive == 1

    first_sem_id = r1.created_semantic_ids[0]
    first_epi_id = r1.created_episodic_ids[0]
    initial_sem = repo.get_semantic(first_sem_id)
    assert initial_sem is not None

    # Repeated mention at later time updates `last_accessed_at` & confidence rather than cloning.
    batch2 = MemoryExtractionBatch(
        episodic=[
            ExtractedEpisodicCandidate(
                summary="Shipped the ECHO G4 floating popover UI milestone cleanly.",
                context_tags=["swiftui"],
                confidence=0.84,
                importance=0.75,
            )
        ],
        semantic=[
            ExtractedSemanticCandidate(
                subject="User Location",
                fact="User works from Austin Texas.",
                category="profile",
                confidence=0.85,
                importance=0.80,
            )
        ],
    )
    r2 = asyncio.run(extractor.extract_from_messages(turns, pre_extracted=batch2, now=t1))

    assert r2.created_semantic_ids == ()
    assert r2.created_episodic_ids == ()
    assert r2.deduplicated_semantic_ids == (first_sem_id,)
    assert r2.deduplicated_episodic_ids == (first_epi_id,)
    assert len(repo.list_active_semantic(now=t1)) == 1
    assert len(repo.list_active_episodic(now=t1)) == 1

    refreshed_sem = repo.get_semantic(first_sem_id)
    assert refreshed_sem is not None
    assert refreshed_sem.confidence > initial_sem.confidence
    assert refreshed_sem.last_accessed_at > initial_sem.last_accessed_at


def test_conflict_resolution_supersedes_contradictions_while_sparing_pinned_and_complementary(
    tmp_path: Path,
) -> None:
    cfg = EchoCoreConfig(data_dir=tmp_path / "echo_h3_conflict")
    db = SQLiteDatabase.from_config(cfg)
    db.run_migrations()
    repo = MemoryRepository(db)
    extractor = MemoryExtractor(repo)

    t0 = datetime(2026, 12, 6, 14, 0, tzinfo=UTC)
    t1 = t0 + timedelta(hours=1)

    old_city = repo.create_semantic(
        subject="User Profile",
        fact="User lives in Seattle.",
        category="profile",
        confidence=0.80,
        importance=0.75,
        now=t0,
    )
    hobby = repo.create_semantic(
        subject="User Profile",
        fact="User enjoys gravel cycling.",
        category="profile",
        confidence=0.85,
        importance=0.70,
        now=t0,
    )
    pinned_rule = repo.create_semantic(
        subject="User Profile",
        fact="User primary editor is Emacs.",
        category="profile",
        confidence=0.90,
        importance=0.85,
        user_pinned=True,
        now=t0,
    )

    contradiction_batch = MemoryExtractionBatch(
        semantic=[
            ExtractedSemanticCandidate(
                subject="User Profile",
                fact="User lives in Austin.",
                category="profile",
                confidence=0.90,
                importance=0.85,
            )
        ]
    )
    msg = [ChatMessage(role=ChatRole.USER, content="I recently moved and now live in Austin.")]
    report = asyncio.run(
        extractor.extract_from_messages(msg, pre_extracted=contradiction_batch, now=t1)
    )

    assert len(report.created_semantic_ids) == 1
    new_city_id = report.created_semantic_ids[0]
    assert report.superseded_semantic_pairs == ((old_city.id, new_city_id),)

    # Historical contradicted row remains preserved in DB with `superseded_by = new_id`!
    old_row_audit = repo.get_semantic(old_city.id)
    assert old_row_audit is not None
    assert old_row_audit.superseded_by == new_city_id

    # Complementary & pinned rows remain active alongside new city fact.
    active_ids = {item.id for item in repo.list_active_semantic(now=t1)}
    assert new_city_id in active_ids
    assert hobby.id in active_ids
    assert pinned_rule.id in active_ids
    assert old_city.id not in active_ids


def test_fast_tier_llm_extract_endpoint_over_fastapi_testclient(tmp_path: Path) -> None:
    cfg = EchoCoreConfig(data_dir=tmp_path / "echo_h3_api")
    db = SQLiteDatabase.from_config(cfg)
    db.run_migrations()
    repo = MemoryRepository(db)
    prior = repo.create_semantic(
        subject="Editor",
        fact="User prefers VS Code.",
        category="tooling",
        confidence=0.75,
        importance=0.70,
    )

    seen_models: list[str] = []

    def _llm_handler(request: httpx.Request) -> httpx.Response:
        payload = json.loads(request.content.decode("utf-8"))
        seen_models.append(payload["model"])
        body_json = json.dumps(
            {
                "episodic": [
                    {
                        "summary": "User switched primary development editor to Antigravity.",
                        "context_tags": ["tooling", "editor"],
                        "confidence": 0.88,
                        "importance": 0.72,
                    }
                ],
                "semantic": [
                    {
                        "subject": "Editor",
                        "fact": "User prefers Antigravity.",
                        "category": "tooling",
                        "confidence": 0.92,
                        "importance": 0.85,
                        "contradicts_id": prior.id,
                    }
                ],
            }
        )
        return httpx.Response(
            200,
            json={
                "id": "chat-h3",
                "model": payload["model"],
                "choices": [{"index": 0, "message": {"role": "assistant", "content": body_json}}],
            },
        )

    router = ModelTierRouter(
        config=CognitiveRoutingConfig(
            provider="openai",
            default_tier="reasoning",  # Extractor must force FAST tier!
            fast_model="gpt-4o-mini",
            reasoning_model="o3-mini",
        ),
        transport=httpx.MockTransport(_llm_handler),
    )
    router.configure(
        provider="openai",
        default_tier="reasoning",
        fast_model="gpt-4o-mini",
        reasoning_model="o3-mini",
        api_key="sk-test-h3-key",
    )

    app = create_app(cfg, database=db, cognitive_router=router)
    with TestClient(app) as client:
        trivial_res = client.post(
            "/v1/memory/extract",
            json={"messages": [{"role": "user", "content": "hello"}]},
        )
        assert trivial_res.status_code == 200
        assert trivial_res.json()["skipped_trivial"] is True
        assert seen_models == []

        extract_res = client.post(
            "/v1/memory/extract",
            json={
                "messages": [
                    {
                        "role": "user",
                        "content": "Actually I switched from VS Code and prefer Antigravity now.",
                    }
                ]
            },
        )
        assert extract_res.status_code == 200
        body = extract_res.json()
        assert body["skipped_trivial"] is False
        assert len(body["created_episodic_ids"]) == 1
        assert len(body["created_semantic_ids"]) == 1
        new_id = body["created_semantic_ids"][0]
        assert body["superseded_semantic_pairs"] == [[prior.id, new_id]]
        assert seen_models == ["gpt-4o-mini"]
