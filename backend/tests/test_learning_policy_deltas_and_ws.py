"""Tests for `PHASE-J J2`: PolicyDeltaEngine, Semantic/Preference routing & WS push."""

from __future__ import annotations

import asyncio
import hashlib
import sqlite3
from collections.abc import AsyncIterator, Sequence
from pathlib import Path

from fastapi.testclient import TestClient

from echo_core.cognitive.router import ModelTierRouter
from echo_core.cognitive.types import (
    ChatMessage,
    ChatRole,
    LLMRequestConfig,
    LLMStreamChunk,
    ProviderKind,
)
from echo_core.config import EchoCoreConfig
from echo_core.learning import (
    FeedbackEvent,
    FeedbackInterpreter,
    LearningAuditStore,
    PolicyDeltaEngine,
)
from echo_core.memory import MemoryRepository, PreferenceMemory
from echo_core.server.app import create_app
from echo_core.storage.sqlite import SQLiteDatabase


def test_v6_migration_and_policy_delta_clamping_with_context_scoping(tmp_path: Path) -> None:
    db_path = tmp_path / "j2_policy.sqlite3"
    db = SQLiteDatabase(db_path)
    assert db.run_migrations() == [1, 2, 3, 4, 5, 6, 7, 8, 9]

    engine = PolicyDeltaEngine(db)
    interpreter = FeedbackInterpreter()

    # 1. Context-scoped behaviour preference while coding -> clamped inside [-0.5, +0.5]
    interpreted = interpreter.interpret_text_rules(
        "Stop wandering while coding",
        source="chat_turn",
        context={"app_category": "coding"},
    )
    assert len(interpreted.events) == 1
    res1 = engine.apply_event(interpreted.events[0])
    assert res1.applied is True
    assert res1.policy_delta is not None
    assert res1.policy_delta.target_key == "wander"
    assert res1.policy_delta.context_scope == "development"
    assert -0.5 <= res1.policy_delta.delta < 0.0

    # 2. Repeated strong negative feedback stacks and strictly clamps at -0.50.
    res2 = engine.apply_event(
        FeedbackEvent(
            feedback_type="explicit_preference",
            target_domain="behaviour",
            source="chat_turn",
            signal_summary="Stop wandering immediately while coding",
            extracted_key="wander",
            extracted_value="Reduce autonomous wandering",
            polarity=-1.0,
            confidence=1.0,
            context={"app_category": "development"},
        )
    )
    assert res2.policy_delta is not None
    assert res2.policy_delta.delta == -0.5

    # 3. Positive max extreme polarity also strictly clamps at +0.50!
    res3 = engine.apply_event(
        FeedbackEvent(
            feedback_type="explicit_preference",
            target_domain="behaviour",
            source="chat_turn",
            signal_summary="Wander much more in browser",
            extracted_key="wander",
            extracted_value="Increase wandering",
            polarity=1.0,
            confidence=1.0,
            context={"app_category": "browser"},
        )
    )
    res4 = engine.apply_event(
        FeedbackEvent(
            feedback_type="explicit_preference",
            target_domain="behaviour",
            source="chat_turn",
            signal_summary="Wander even more in browser",
            extracted_key="wander",
            extracted_value="Increase wandering",
            polarity=1.0,
            confidence=1.0,
            context={"app_category": "browser"},
        )
    )
    assert res3.policy_delta is not None
    assert res4.policy_delta is not None
    assert res4.policy_delta.delta == 0.5

    # Verify audit trail + DB persistence across fresh store instance
    reopened = LearningAuditStore(SQLiteDatabase(db_path))
    active = reopened.list_active_policy_deltas()
    scopes = {(d.target_key, d.context_scope): d.delta for d in active}
    assert scopes[("wander", "development")] == -0.5
    assert scopes[("wander", "browser")] == 0.5
    events = reopened.list_events(limit=20)
    assert all(ev.applied for ev in events)
    assert events[0].after_state["delta"] == 0.5


def test_semantic_correction_supersedes_old_and_preserves_pinned(tmp_path: Path) -> None:
    db = SQLiteDatabase(tmp_path / "j2_semantic.sqlite3")
    db.run_migrations()
    repo = MemoryRepository(db)
    engine = PolicyDeltaEngine(db, repository=repo)
    interpreter = FeedbackInterpreter()

    old_fact = repo.create_semantic(
        subject="user.editor",
        fact="User's editor is VS Code",
        category="workspace",
        user_pinned=False,
    )
    pinned_fact = repo.create_semantic(
        subject="user.name",
        fact="User's name is Tharun",
        category="user_profile",
        user_pinned=True,
    )

    correction = interpreter.interpret_text_rules("My editor is Neovim", source="chat_turn")
    assert len(correction.events) == 1
    res = engine.apply_event(correction.events[0])

    assert res.applied is True
    assert res.semantic_record is not None
    assert "Neovim" in res.semantic_record.fact
    assert old_fact.id in res.superseded_semantic_ids

    with sqlite3.connect(db.db_path) as conn:
        row = conn.execute(
            "SELECT superseded_by FROM semantic_memories WHERE id = ?;",
            (old_fact.id,),
        ).fetchone()
    assert row is not None and row[0] == res.semantic_record.id

    active = repo.list_active_semantic(limit=50)
    active_ids = {item.id for item in active}
    assert res.semantic_record.id in active_ids
    assert pinned_fact.id in active_ids
    assert old_fact.id not in active_ids


def test_preference_feedback_immediately_affects_next_cognitive_turn_prompt(tmp_path: Path) -> None:
    seen_messages: list[ChatMessage] = []

    class _StubProvider:
        @property
        def provider_kind(self) -> ProviderKind:
            return ProviderKind.OPENAI

        @property
        def base_url(self) -> str:
            return "https://mock.echo.local/v1"

        @property
        def has_api_key(self) -> bool:
            return True

        async def stream_chat(
            self,
            messages: Sequence[ChatMessage],
            *,
            model: str,
            config: LLMRequestConfig | None = None,
        ) -> AsyncIterator[LLMStreamChunk]:
            seen_messages.extend(messages)
            yield LLMStreamChunk(
                delta_text="Short reply.",
                finish_reason="stop",
                model=model,
                provider=self.provider_kind,
            )

    router = ModelTierRouter()
    router.register_provider(_StubProvider())
    app = create_app(EchoCoreConfig(data_dir=tmp_path / "j2_pref"), cognitive_router=router)

    with TestClient(app) as client:
        # 1. Apply communication preference via /v1/learning/apply
        applied = client.post(
            "/v1/learning/apply",
            json={"text": "Be more concise and skip fluff", "source": "chat_turn"},
        )
        assert applied.status_code == 200
        applied_data = applied.json()
        assert applied_data["applied_count"] == 1
        assert len(applied_data["updated_preference_ids"]) == 1

        # Verify PreferenceMemory stores the rule immediately
        prefs = PreferenceMemory(app.state.memory_repository).list_preferences()
        assert any(
            p.pref_key == "response_brevity" and "concise" in p.pref_value.lower()
            for p in prefs
        )

        # 2. Run subsequent /v1/cognitive/chat turn and confirm updated preference is in prompt!
        with client.stream(
            "POST",
            "/v1/cognitive/chat",
            json={
                "messages": [{"role": "user", "content": "Explain asyncio quickly"}],
                "tier": "fast",
                "include_memory_context": True,
                "include_rag_context": False,
            },
        ) as resp:
            assert resp.status_code == 200
            _ = resp.read()

        assert len(seen_messages) >= 2
        system_prompt_joined = "\n".join(
            m.content for m in seen_messages if m.role == ChatRole.SYSTEM
        )
        assert "concise" in system_prompt_joined.lower()


def test_apply_endpoint_broadcasts_live_ws_event_and_leaves_nn_weights_untouched(
    tmp_path: Path,
) -> None:
    manifest_path = (
        Path(__file__).resolve().parents[1] / "models" / "behaviour" / "v0.1.0" / "manifest.json"
    )
    model_path = (
        Path(__file__).resolve().parents[1] / "models" / "behaviour" / "v0.1.0" / "model.pt"
    )
    manifest_before = hashlib.sha256(manifest_path.read_bytes()).hexdigest()
    model_before = hashlib.sha256(model_path.read_bytes()).hexdigest()

    app = create_app(EchoCoreConfig(data_dir=tmp_path / "j2_ws"))
    with TestClient(app) as client:
        with client.websocket_connect("/v1/events") as ws:
            welcome = ws.receive_json()
            assert welcome["type"] == "system.connected"

            resp = client.post(
                "/v1/learning/apply",
                json={
                    "text": "Stop following my cursor while coding",
                    "source": "chat_turn",
                    "context": {"app_category": "coding"},
                },
            )
            assert resp.status_code == 200
            body = resp.json()
            assert body["applied_count"] == 1
            assert len(body["deltas"]) == 1
            assert body["deltas"][0]["target_key"] == "cursor_gaze"
            assert body["deltas"][0]["context_scope"] == "development"
            assert -0.5 <= body["deltas"][0]["delta"] < 0.0

            event_msg = ws.receive_json()
            assert event_msg["type"] == "learning.policy_delta_updated"
            assert len(event_msg["payload"]["updated_deltas"]) == 1
            assert event_msg["payload"]["active_deltas"][0]["target_key"] == "cursor_gaze"

        listed = client.get("/v1/learning/deltas", params={"context_scope": "development"})
        assert listed.status_code == 200
        assert listed.json()["count"] == 1
        assert listed.json()["items"][0]["target_key"] == "cursor_gaze"

    assert hashlib.sha256(manifest_path.read_bytes()).hexdigest() == manifest_before
    assert hashlib.sha256(model_path.read_bytes()).hexdigest() == model_before
    assert asyncio.iscoroutinefunction(app.state.event_hub.broadcast)
