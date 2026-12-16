"""Tests for SQLite v8 perception audit logs and multimodal chat gating (`PHASE-M M4`)."""

from __future__ import annotations

import base64
import json
from pathlib import Path

import httpx
import pytest
from fastapi.testclient import TestClient

from echo_core.cognitive.providers.openai_compatible import OpenAICompatibleProvider
from echo_core.cognitive.router import CognitiveRoutingConfig, ModelTierRouter
from echo_core.cognitive.types import (
    ChatImageAttachment,
    ChatMessage,
    ChatRole,
    LLMRequestConfig,
    ModelTier,
    ProviderKind,
)
from echo_core.config import EchoCoreConfig
from echo_core.perception import PerceptionAuditStore
from echo_core.server.app import create_app
from echo_core.storage.sqlite import SQLiteDatabase


def test_sqlite_v8_perception_audit_stores_only_non_content_metadata(tmp_path: Path) -> None:
    cfg = EchoCoreConfig(data_dir=tmp_path / "echo_audit")
    db = SQLiteDatabase.from_config(cfg)
    assert db.run_migrations() == [1, 2, 3, 4, 5, 6, 7, 8, 9]

    store = PerceptionAuditStore(db)
    entry = store.record_event(
        event_id="evt-m4-001",
        tier="tier1",
        app_name="Xcode sk-proj-ABCDEFGHIJKLMNOPQRSTUVWXYZ123456",
        bundle_identifier="COM.APPLE.DT.XCODE",
        outcome="captured",
        used_multimodal_image=False,
        redaction_count=2,
    )
    assert entry.tier == "tier1"
    assert entry.bundle_identifier == "com.apple.dt.xcode"
    assert "ABCDEFGHIJKLMNOPQRSTUVWXYZ123456" not in (entry.app_name or "")
    assert entry.redaction_count == 2

    items, total = store.list_events(limit=10)
    assert total == 1
    assert len(items) == 1
    assert items[0].event_id == "evt-m4-001"
    assert items[0].used_multimodal_image is False


def test_perception_audit_endpoint_rejects_raw_screen_content_fields(tmp_path: Path) -> None:
    cfg = EchoCoreConfig(data_dir=tmp_path / "echo_api_audit")
    app = create_app(cfg)

    with TestClient(app) as client:
        # Valid non-content event succeeds.
        ok = client.post(
            "/v1/perception/audit",
            json={
                "event_id": "evt-m4-api-1",
                "tier": "tier2",
                "app_name": "Safari",
                "bundle_identifier": "com.apple.Safari",
                "outcome": "captured",
                "used_multimodal_image": False,
                "redaction_count": 1,
            },
        )
        assert ok.status_code == 200
        assert ok.json()["bundle_identifier"] == "com.apple.safari"

        # Any attempt to log raw screen text / window title / pixels is rejected cleanly.
        for forbidden_key, sample_val in (
            ("ocr_text", "secret screen text"),
            ("selected_text", "private buffer"),
            ("window_title", "Bank Account"),
            ("image_base64", "AAAA"),
        ):
            bad = client.post(
                "/v1/perception/audit",
                json={
                    "tier": "tier2",
                    "outcome": "captured",
                    forbidden_key: sample_val,
                },
            )
            assert bad.status_code == 422

        listed = client.get("/v1/perception/audit?limit=10")
        assert listed.status_code == 200
        payload = listed.json()
        assert payload["total_count"] == 1
        serialized_all = json.dumps(payload)
        assert "secret screen text" not in serialized_all
        assert "private buffer" not in serialized_all
        assert "Bank Account" not in serialized_all


@pytest.mark.parametrize("consented", [False, True])
def test_cognitive_chat_multimodal_gate_and_openai_image_url_serialization(
    tmp_path: Path, consented: bool
) -> None:
    captured_bodies: list[dict[str, object]] = []

    def _mock_handler(request: httpx.Request) -> httpx.Response:
        captured_bodies.append(json.loads(request.content.decode("utf-8")))
        sse = (
            'data: {"choices":[{"delta":{"content":"Looked at image."},"finish_reason":null}]}\n\n'
            'data: {"choices":[{"delta":{},"finish_reason":"stop"}]}\n\n'
            "data: [DONE]\n\n"
        )
        return httpx.Response(
            status_code=200,
            headers={"content-type": "text/event-stream"},
            content=sse.encode("utf-8"),
        )

    provider = OpenAICompatibleProvider(
        provider=ProviderKind.OPENAI,
        base_url="https://api.openai.com/v1",
        api_key="sk-test-valid-key",
        transport=httpx.MockTransport(_mock_handler),
    )
    cog_cfg = CognitiveRoutingConfig(
        provider=ProviderKind.OPENAI,
        default_tier=ModelTier.FAST,
        fast_model="gpt-4o-mini",
        reasoning_model="gpt-4o",
    )
    router = ModelTierRouter(
        config=cog_cfg,
        providers={ProviderKind.OPENAI: provider},
    )
    cfg = EchoCoreConfig(data_dir=tmp_path / f"echo_mm_{consented}")
    app = create_app(cfg, cognitive_router=router)

    fake_b64 = base64.b64encode(b"\xff\xd8\xff\xe0fake-jpeg-bytes").decode("ascii")
    body = {
        "messages": [{"role": "user", "content": "Describe this region."}],
        "images": [
            {
                "mime_type": "image/jpeg",
                "data_base64": fake_b64,
                "detail": "low",
                "width": 640,
                "height": 360,
            }
        ],
        "multimodal_consented": consented,
        "include_memory_context": False,
        "include_rag_context": False,
        "include_personality_style": False,
    }

    with TestClient(app) as client:
        resp = client.post("/v1/cognitive/chat", json=body)
        if not consented:
            assert resp.status_code == 403
            err = resp.json()["error"]
            assert err["code"] == "multimodal_consent_required"
            assert captured_bodies == []
        else:
            assert resp.status_code == 200
            assert "Looked at image." in resp.text
            assert len(captured_bodies) == 1
            sent_messages = captured_bodies[0]["messages"]
            assert isinstance(sent_messages, list)
            user_msg = sent_messages[-1]
            assert isinstance(user_msg["content"], list)
            assert user_msg["content"][0] == {"type": "text", "text": "Describe this region."}
            assert user_msg["content"][1] == {
                "type": "image_url",
                "image_url": {
                    "url": f"data:image/jpeg;base64,{fake_b64}",
                    "detail": "low",
                },
            }


def test_openai_provider_text_only_messages_remain_plain_strings() -> None:
    msg = ChatMessage(role=ChatRole.USER, content="Hello text only")
    provider = OpenAICompatibleProvider(
        provider=ProviderKind.OPENAI,
        api_key="sk-test",
    )
    serialized = provider._serialize_messages([msg], config=LLMRequestConfig())
    assert serialized == [{"role": "user", "content": "Hello text only"}]
    with pytest.raises(ValueError):
        ChatImageAttachment(data_base64="data:image/jpeg;base64,AAAA")
