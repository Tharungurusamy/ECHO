"""Tests for Short-Term & Preference memory services, CRUD APIs & PromptAssembler wiring (`H2`)."""

from __future__ import annotations

import json
from datetime import UTC, datetime
from pathlib import Path

import httpx
from fastapi.testclient import TestClient

from echo_core.cognitive.router import CognitiveRoutingConfig, ModelTierRouter
from echo_core.config import EchoCoreConfig
from echo_core.memory import MemoryRepository, PreferenceMemory, ShortTermMemory
from echo_core.server.app import create_app
from echo_core.storage.sqlite import SQLiteDatabase


def _build_sse_chunk_bytes(chunks: list[dict[str, object]]) -> bytes:
    lines = [f"data: {json.dumps(item)}\n\n" for item in chunks]
    lines.append("data: [DONE]\n\n")
    return "".join(lines).encode("utf-8")


def test_short_term_window_restart_persistence_and_compaction(tmp_path: Path) -> None:
    cfg = EchoCoreConfig(data_dir=tmp_path / "echo_h2_stm")
    db = SQLiteDatabase.from_config(cfg)
    db.run_migrations()
    repo = MemoryRepository(db)
    stm = ShortTermMemory(repo, window_size=4)
    t0 = datetime(2026, 12, 6, 13, 0, tzinfo=UTC)

    for idx in range(6):
        stm.record_turn(
            session_id="chat-01",
            role="user" if idx % 2 == 0 else "assistant",
            content=f"Turn message #{idx}",
            now=t0,
        )

    # In-RAM sliding window bounds strictly to last 4 turns while SQLite retains all 6.
    window = stm.get_window("chat-01", now=t0)
    assert [t.content for t in window] == [
        "Turn message #2",
        "Turn message #3",
        "Turn message #4",
        "Turn message #5",
    ]

    # New instance simulates sidecar restart warming seamlessly from SQLite.
    restarted_db = SQLiteDatabase.from_config(cfg)
    restarted_stm = ShortTermMemory(MemoryRepository(restarted_db), window_size=4)
    restored_msgs = restarted_stm.to_chat_messages("chat-01", now=t0)
    assert [m.content for m in restored_msgs] == [
        "Turn message #2",
        "Turn message #3",
        "Turn message #4",
        "Turn message #5",
    ]

    # Closing session compacts into episodic_memories and empties short-term session turns.
    episodic = restarted_stm.close_and_compact_session("chat-01", now=t0)
    assert episodic is not None
    assert "6 turns" in episodic.summary
    assert restarted_stm.get_window("chat-01", now=t0) == []


def test_preference_memory_scoping_override_and_deletion(tmp_path: Path) -> None:
    cfg = EchoCoreConfig(data_dir=tmp_path / "echo_h2_pref")
    db = SQLiteDatabase.from_config(cfg)
    db.run_migrations()
    prefs = PreferenceMemory(MemoryRepository(db))

    global_pref = prefs.set_preference(
        pref_key="reply_tone",
        pref_value="warm and brief",
        scope="global",
        priority=5,
    )
    coding_pref = prefs.set_preference(
        pref_key="reply_tone",
        pref_value="terse with Swift examples",
        scope="coding",
        priority=10,
    )
    format_pref = prefs.set_preference(
        pref_key="use_markdown",
        pref_value="yes",
        scope="global",
        priority=1,
    )

    block = prefs.build_prompt_context_block(scopes=("global", "coding"))
    assert block is not None
    assert "terse with Swift examples" in block.content
    assert "warm and brief" not in block.content
    assert "use_markdown (global): yes" in block.content

    assert prefs.delete_preference(coding_pref.id) is True
    assert prefs.delete_preference(global_pref.id) is True
    assert prefs.delete_preference(format_pref.id) is True
    assert prefs.build_prompt_context_block(scopes=("global", "coding")) is None


def test_memory_crud_endpoints_prompt_injection_deletion_and_restart_survival(
    tmp_path: Path,
) -> None:
    cfg = EchoCoreConfig(data_dir=tmp_path / "echo_h2_api")
    captured_payloads: list[dict[str, object]] = []

    def _handler(request: httpx.Request) -> httpx.Response:
        if request.url.path.endswith("/chat/completions"):
            captured_payloads.append(json.loads(request.content.decode("utf-8")))
            stream_bytes = _build_sse_chunk_bytes(
                [
                    {
                        "id": "cmp-h2",
                        "model": "gpt-4o-mini",
                        "choices": [{"index": 0, "delta": {"content": "Noted cleanly."}}],
                    },
                    {
                        "id": "cmp-h2",
                        "model": "gpt-4o-mini",
                        "choices": [{"index": 0, "delta": {}, "finish_reason": "stop"}],
                    },
                ]
            )
            return httpx.Response(
                200,
                content=stream_bytes,
                headers={"content-type": "text/event-stream"},
            )
        raise AssertionError(f"Unexpected path: {request.url.path}")

    def _build_router() -> ModelTierRouter:
        routing_cfg = CognitiveRoutingConfig(
            provider="openai",
            default_tier="fast",
            fast_model="gpt-4o-mini",
            reasoning_model="o3-mini",
        )
        router = ModelTierRouter(
            config=routing_cfg,
            transport=httpx.MockTransport(_handler),
        )
        router.configure(
            provider="openai",
            default_tier="fast",
            fast_model="gpt-4o-mini",
            reasoning_model="o3-mini",
            api_key="sk-test-h2-key",
        )
        return router

    app1 = create_app(cfg, cognitive_router=_build_router())
    with TestClient(app1) as client1:
        health_res = client1.get("/v1/health")
        assert health_res.status_code == 200
        subsystems = {item["name"]: item for item in health_res.json()["subsystems"]}
        assert subsystems["memory"]["status"] == "ready"

        # 1. Create preference via /v1/memory & verify list + injection into chat prompt.
        create_res = client1.post(
            "/v1/memory",
            json={
                "memory_type": "preference",
                "scope": "global",
                "pref_key": "answer_style",
                "pref_value": "bullet points first",
                "priority": 10,
            },
        )
        assert create_res.status_code == 201
        pref_id = create_res.json()["id"]

        list_res = client1.get("/v1/memory", params={"memory_type": "preference"})
        assert list_res.status_code == 200
        assert list_res.json()["count"] == 1
        assert list_res.json()["items"][0]["pref_value"] == "bullet points first"

        # Turn 1 with session_id="sess-persist": preference injects, turns save to SQLite.
        chat1 = client1.post(
            "/v1/cognitive/chat",
            json={
                "session_id": "sess-persist",
                "messages": [{"role": "user", "content": "Hello ECHO"}],
            },
        )
        assert chat1.status_code == 200
        assert "Noted cleanly." in chat1.text
        first_system = captured_payloads[0]["messages"][0]["content"]  # type: ignore[index]
        assert "User Preferences" in first_system
        assert "bullet points first" in first_system

    # 2. Simulate full server restart against same cfg/SQLite:
    # Turn 2 with only new prompt receives Turn 1 history + updated preference, then delete test.
    app2 = create_app(cfg, cognitive_router=_build_router())
    with TestClient(app2) as client2:
        turns_after_restart = client2.get(
            "/v1/memory",
            params={"memory_type": "session_turn", "session_id": "sess-persist"},
        )
        assert turns_after_restart.status_code == 200
        assert [t["content"] for t in turns_after_restart.json()["items"]] == [
            "Hello ECHO",
            "Noted cleanly.",
        ]

        patch_res = client2.patch(
            f"/v1/memory/preference/{pref_id}",
            json={"pref_value": "single short paragraph"},
        )
        assert patch_res.status_code == 200
        assert patch_res.json()["pref_value"] == "single short paragraph"

        chat2 = client2.post(
            "/v1/cognitive/chat",
            json={
                "session_id": "sess-persist",
                "messages": [{"role": "user", "content": "Second question"}],
            },
        )
        assert chat2.status_code == 200
        sent_messages = captured_payloads[1]["messages"]  # type: ignore[index]
        assert "single short paragraph" in sent_messages[0]["content"]  # type: ignore[index]
        assert [m["content"] for m in sent_messages[1:]] == [  # type: ignore[index]
            "Hello ECHO",
            "Noted cleanly.",
            "Second question",
        ]

        # Delete preference -> immediately vanishes from next prompt assembly.
        del_res = client2.delete(f"/v1/memory/preference/{pref_id}")
        assert del_res.status_code == 200
        assert del_res.json()["deleted"] is True

        chat3 = client2.post(
            "/v1/cognitive/chat",
            json={
                "session_id": "sess-persist",
                "messages": [{"role": "user", "content": "Third question"}],
            },
        )
        assert chat3.status_code == 200
        third_system = captured_payloads[2]["messages"][0]["content"]  # type: ignore[index]
        assert "User Preferences" not in third_system
        assert "single short paragraph" not in third_system

        # Missing delete returns canonical 404 ErrorEnvelope.
        missing_del = client2.delete(f"/v1/memory/preference/{pref_id}")
        assert missing_del.status_code == 404
        assert missing_del.json()["error"]["code"] == "memory_not_found"

        # Clear short-term turns with compaction hook enabled.
        clear_res = client2.post(
            "/v1/memory/short-term/clear",
            json={"session_id": "sess-persist", "compact": True, "min_turns_to_compact": 2},
        )
        assert clear_res.status_code == 200
        clear_body = clear_res.json()
        assert clear_body["cleared_count"] == 6
        assert clear_body["compacted_episodic"]["memory_type"] == "episodic"

        after_clear = client2.get(
            "/v1/memory",
            params={"memory_type": "session_turn", "session_id": "sess-persist"},
        )
        assert after_clear.json()["count"] == 0
