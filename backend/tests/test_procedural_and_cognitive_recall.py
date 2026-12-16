"""Procedural memory CRUD, unified recall ranking & end-to-end grounding tests (`H4`)."""

from __future__ import annotations

import asyncio
import json
from datetime import datetime, timedelta, timezone
from pathlib import Path
from typing import Any

import httpx
from fastapi.testclient import TestClient

from echo_core.cognitive.router import CognitiveRoutingConfig, ModelTierRouter
from echo_core.config import EchoCoreConfig
from echo_core.memory import MemoryRecallEngine, MemoryRepository, ProceduralMemory
from echo_core.server.app import create_app
from echo_core.storage.sqlite import SQLiteDatabase


def _make_config(tmp_path: Path) -> EchoCoreConfig:
    data_dir = (tmp_path / "echo_data").resolve()
    return EchoCoreConfig(
        data_dir=data_dir,
        socket_path=data_dir / "run" / "echo.sock",
        db_path=data_dir / "db" / "echo.db",
        log_path=data_dir / "logs" / "echo_core.log",
    )


def _seed_memory_db(tmp_path: Path) -> tuple[SQLiteDatabase, MemoryRepository]:
    cfg = _make_config(tmp_path)
    cfg.ensure_directories()
    db = SQLiteDatabase.from_config(cfg)
    db.run_migrations()
    return db, MemoryRepository(db)


def test_procedural_memory_crud_outcomes_and_trigger_matching(tmp_path: Path) -> None:
    _, repo = _seed_memory_db(tmp_path)
    proc = ProceduralMemory(repo)
    t0 = datetime(2026, 12, 6, 10, 0, tzinfo=timezone.utc)

    created = proc.create_procedure(
        title="Release Verification Flow",
        trigger_pattern="verify release build",
        steps=["run verify.sh", "run strict codesign", "launch dist/Echo.app"],
        source="learned_workflow",
        confidence=0.70,
        importance=0.80,
        now=t0,
    )
    assert created.success_count == 0
    assert created.failure_count == 0
    assert created.last_verified_at is None
    assert len(created.steps) == 3

    after_ok = proc.record_outcome(created.id, succeeded=True, now=t0 + timedelta(minutes=5))
    assert after_ok is not None
    assert after_ok.success_count == 1
    assert after_ok.failure_count == 0
    assert after_ok.last_verified_at == "2026-12-06T10:05:00.000000Z"

    after_fail = proc.record_outcome(created.id, succeeded=False, now=t0 + timedelta(minutes=10))
    assert after_fail is not None
    assert after_fail.success_count == 1
    assert after_fail.failure_count == 1
    assert after_fail.last_verified_at == "2026-12-06T10:10:00.000000Z"

    matches = proc.match_procedures("how should I verify my release build?")
    assert len(matches) == 1
    assert matches[0][0].id == created.id

    assert proc.delete_procedure(created.id) is True
    assert proc.get_procedure(created.id) is None


def test_memory_recall_engine_blends_recency_importance_relevance_and_pins(tmp_path: Path) -> None:
    _, repo = _seed_memory_db(tmp_path)
    recall_engine = MemoryRecallEngine(repo)
    now = datetime(2026, 12, 6, 12, 0, tzinfo=timezone.utc)
    stale_time = now - timedelta(days=21)

    low_old = repo.create_semantic(
        subject="user",
        fact="Uses Swift for macOS desktop apps",
        category="tech",
        importance=0.35,
        confidence=0.70,
        user_pinned=False,
        now=stale_time,
    )
    high_fresh_pinned = repo.create_semantic(
        subject="user",
        fact="Prefers Swift Testing without Xcode on macOS",
        category="tech",
        importance=0.90,
        confidence=0.95,
        user_pinned=True,
        now=now - timedelta(hours=1),
    )
    expired = repo.create_episodic(
        summary="Temporary Swift scratch note",
        context_tags=["swift"],
        expires_at=now - timedelta(minutes=1),
        now=stale_time,
    )

    results = recall_engine.recall("macOS Swift setup", touch_accessed=False, now=now)
    returned_ids = [(r.memory_type, r.record_id) for r in results]
    assert ("episodic", expired.id) not in returned_ids
    assert returned_ids[0] == ("semantic", high_fresh_pinned.id)
    assert ("semantic", low_old.id) in returned_ids
    assert results[0].score > results[-1].score
    assert results[0].recency_score > 0.90


def test_cognitive_chat_end_to_end_remember_restart_recall_edit_delete(tmp_path: Path) -> None:
    cfg = _make_config(tmp_path)
    captured_prompts: list[list[dict[str, Any]]] = []

    def handler(request: httpx.Request) -> httpx.Response:
        body = json.loads(request.content.decode("utf-8"))
        captured_prompts.append(body["messages"])
        reply = (
            'data: {"choices":[{"delta":{"content":"Using uv and pytest!"}}]}\n\n'
            'data: {"choices":[{"delta":{},"finish_reason":"stop"}]}\n\n'
            "data: [DONE]\n\n"
        ).encode()
        return httpx.Response(200, content=reply, headers={"content-type": "text/event-stream"})

    def _build_router() -> ModelTierRouter:
        routing_cfg = CognitiveRoutingConfig(
            provider="openai",
            default_tier="fast",
            fast_model="gpt-4o-mini",
            reasoning_model="o3-mini",
        )
        router = ModelTierRouter(
            config=routing_cfg,
            transport=httpx.MockTransport(handler),
        )
        router.configure(
            provider="openai",
            default_tier="fast",
            fast_model="gpt-4o-mini",
            reasoning_model="o3-mini",
            api_key="sk-test-memory-123",
        )
        return router

    # 1. Remember semantic fact + procedural workflow in app lifecycle 1
    app1 = create_app(cfg, cognitive_router=_build_router())
    with TestClient(app1) as client1:
        sem_res = client1.post(
            "/v1/memory",
            json={
                "memory_type": "semantic",
                "subject": "backend",
                "fact": "Python backend uses uv and pytest for testing",
                "category": "toolchain",
                "importance": 0.9,
            },
        )
        assert sem_res.status_code == 201
        sem_id = sem_res.json()["id"]

        proc_res = client1.post(
            "/v1/memory",
            json={
                "memory_type": "procedural",
                "title": "Run Backend Suite",
                "trigger_pattern": "backend tests",
                "steps": ["run ruff check", "run pytest"],
                "importance": 0.85,
            },
        )
        assert proc_res.status_code == 201
        proc_id = proc_res.json()["id"]

    # 2. Fresh app instance (simulated restart) recalls grounded memories on /v1/cognitive/chat
    app2 = create_app(cfg, cognitive_router=_build_router())
    with TestClient(app2) as client2:
        chat_res = client2.post(
            "/v1/cognitive/chat",
            json={
                "session_id": "e2e-session",
                "messages": [{"role": "user", "content": "How do I run backend tests?"}],
            },
        )
        assert chat_res.status_code == 200
        assert "Using uv and pytest!" in chat_res.text

        first_system = "\n".join(
            m["content"] for m in captured_prompts[-1] if m["role"] == "system"
        )
        assert "Python backend uses uv and pytest" in first_system
        assert "Run Backend Suite" in first_system

        # Search across all types, edit + pin semantic record, record procedural outcome
        search_res = client2.get("/v1/memory/search", params={"query": "pytest"})
        assert search_res.status_code == 200
        assert any(item["id"] == sem_id for item in search_res.json()["items"])

        patch_res = client2.patch(
            f"/v1/memory/semantic/{sem_id}",
            json={"fact": "Python backend strictly uses ruff and uv", "user_pinned": True},
        )
        assert patch_res.status_code == 200
        assert patch_res.json()["user_pinned"] is True

        outcome_res = client2.post(
            f"/v1/memory/procedural/{proc_id}/outcome",
            json={"succeeded": True},
        )
        assert outcome_res.status_code == 200
        assert outcome_res.json()["success_count"] == 1
        assert outcome_res.json()["last_verified_at"] is not None

        # Delete semantic fact & procedural workflow -> confirm forgotten on next chat
        assert client2.delete(f"/v1/memory/semantic/{sem_id}").json()["deleted"] is True
        assert client2.delete(f"/v1/memory/procedural/{proc_id}").json()["deleted"] is True

        recall_after = client2.post(
            "/v1/memory/recall", json={"query": "How do I run backend tests?"}
        )
        assert recall_after.status_code == 200
        assert recall_after.json()["count"] == 0

        chat_after = client2.post(
            "/v1/cognitive/chat",
            json={
                "session_id": "e2e-session-2",
                "messages": [{"role": "user", "content": "How do I run backend tests?"}],
            },
        )
        assert chat_after.status_code == 200
        second_system = "\n".join(
            m["content"] for m in captured_prompts[-1] if m["role"] == "system"
        )
        assert "Python backend strictly uses ruff and uv" not in second_system
        assert "Run Backend Suite" not in second_system


def test_procedural_outcome_not_found_returns_404(tmp_path: Path) -> None:
    cfg = _make_config(tmp_path)
    app = create_app(cfg)

    async def _run() -> httpx.Response:
        transport = httpx.ASGITransport(app=app)
        async with app.router.lifespan_context(app):
            async with httpx.AsyncClient(
                transport=transport, base_url="http://echo.uds"
            ) as client:
                return await client.post(
                    "/v1/memory/procedural/9999/outcome", json={"succeeded": True}
                )

    res = asyncio.run(_run())
    assert res.status_code == 404
    assert res.json()["error"]["code"] == "memory_not_found"
