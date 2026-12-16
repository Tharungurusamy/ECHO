"""Unit, classification precision, and audit tests for `PHASE-J J1`."""

from __future__ import annotations

import asyncio
import hashlib
import json
from pathlib import Path

import httpx
from fastapi.testclient import TestClient

from echo_core.cognitive.router import ModelTierRouter
from echo_core.cognitive.types import ModelTier, ProviderKind
from echo_core.config import EchoCoreConfig
from echo_core.learning import (
    DesktopFeedbackInput,
    FeedbackEvent,
    FeedbackInterpreter,
    LearningAuditStore,
    TaskOutcomeInput,
)
from echo_core.server.app import create_app
from echo_core.storage.sqlite import SQLiteDatabase


def test_v5_learning_events_migration_audit_store_and_revert(tmp_path: Path) -> None:
    db_path = tmp_path / "learning_j1.sqlite3"
    db = SQLiteDatabase(db_path)
    assert db.run_migrations() == [1, 2, 3, 4, 5, 6, 7, 8, 9]

    store = LearningAuditStore(db)
    rec1 = store.record_event(
        FeedbackEvent(
            feedback_type="explicit_preference",
            target_domain="preference",
            source="chat_turn",
            signal_summary="Be more concise",
            extracted_key="response_brevity",
            extracted_value="Keep answers concise and brief",
            polarity=0.92,
            confidence=0.94,
            before_state={"response_brevity": None},
            after_state={"response_brevity": "concise"},
        )
    )
    rec2 = store.record_event(
        FeedbackEvent(
            feedback_type="implicit_dismissal",
            target_domain="behaviour",
            source="desktop_signal",
            signal_summary="dragged_shortly_after_autonomous_action on wander",
            extracted_key="wander",
            extracted_value="dragged_shortly_after_autonomous_action",
            polarity=-0.75,
            confidence=0.78,
            classifier_method="desktop_detector",
        )
    )

    assert store.count_events() == 2
    pref_rows = store.list_events(target_domain="preference")
    assert len(pref_rows) == 1
    assert pref_rows[0].before_state == {"response_brevity": None}
    assert pref_rows[0].after_state == {"response_brevity": "concise"}

    reverted = store.mark_reverted(rec1.id)
    assert reverted is not None
    assert reverted.reverted_at is not None

    active = store.list_events(include_reverted=False)
    assert [row.id for row in active] == [rec2.id]
    assert store.count_events() == 2  # Audit record remains preserved cleanly.

    reopened = LearningAuditStore(SQLiteDatabase(db_path))
    assert reopened.get_event(rec1.id) is not None


def test_feedback_interpreter_curated_phrase_classification_precision() -> None:
    interpreter = FeedbackInterpreter()

    labeled_cases: list[tuple[str, bool, str | None, str | None]] = [
        ("Stop following my cursor while I code", True, "explicit_preference", "behaviour"),
        ("Don't wander while I'm typing please", True, "explicit_preference", "behaviour"),
        ("Be more concise in your answers", True, "explicit_preference", "preference"),
        ("Always use bullet points for summaries", True, "explicit_preference", "preference"),
        ("Stop using emojis in replies", True, "explicit_preference", "preference"),
        ("From now on respond in Spanish", True, "explicit_preference", "preference"),
        ("Actually, I live in Bengaluru, not Chennai", True, "explicit_correction", "semantic"),
        ("No, my framework is Swift 6", True, "explicit_correction", "semantic"),
        ("My city is Hyderabad", True, "explicit_correction", "semantic"),
        ("That script worked cleanly!", True, "task_outcome", "task"),
        ("That command failed immediately", True, "task_outcome", "task"),
        ("Hello!", False, None, None),
        ("Thanks", False, None, None),
        ("Save my secret api_key=sk-secretvalue123456789 please", False, None, None),
    ]

    correct = 0
    for phrase, expected_match, expected_type, expected_domain in labeled_cases:
        result = interpreter.interpret_text_rules(phrase)
        if not expected_match:
            if not result.matched and not result.events:
                correct += 1
            continue
        if (
            result.matched
            and len(result.events) == 1
            and result.events[0].feedback_type == expected_type
            and result.events[0].target_domain == expected_domain
        ):
            correct += 1

    precision = correct / len(labeled_cases)
    assert precision == 1.0

    # Verify structured desktop dismissal and task outcome helpers.
    desktop_evt = interpreter.interpret_desktop_signal(
        DesktopFeedbackInput(
            cue_kind="dragged_shortly_after_autonomous_action",
            related_behaviour="wander",
            elapsed_seconds=0.9,
            context_category="coding",
            confidence=0.81,
            polarity=-0.75,
        )
    )
    assert desktop_evt.feedback_type == "implicit_dismissal"
    assert desktop_evt.target_domain == "behaviour"
    assert desktop_evt.classifier_method == "desktop_detector"

    task_evt = interpreter.interpret_task_outcome(
        TaskOutcomeInput(task_name="fs.search", succeeded=True, detail="Found 4 files")
    )
    assert task_evt.feedback_type == "task_outcome"
    assert task_evt.polarity == 1.0


def test_feedback_interpreter_fast_llm_fallback_and_unconfigured_safety() -> None:
    nuanced = "Lately your explanations have felt way too formal for quick desk chats."

    # Unconfigured / offline router cleanly returns unmatched without network calls.
    offline_router = ModelTierRouter()
    offline_res = asyncio.run(
        FeedbackInterpreter(offline_router).interpret_text_async(nuanced)
    )
    assert offline_res.matched is False
    assert offline_res.used_llm is False

    # Configured fast-tier router handles nuanced natural feedback accurately.
    captured_models: list[str] = []

    def _handler(request: httpx.Request) -> httpx.Response:
        body = json.loads(request.content.decode("utf-8"))
        captured_models.append(str(body.get("model")))
        payload = {
            "id": "chatcmpl-1",
            "model": "mock-fast",
            "choices": [
                {
                    "index": 0,
                    "message": {
                        "role": "assistant",
                        "content": json.dumps(
                            {
                                "is_feedback": True,
                                "feedback_type": "explicit_preference",
                                "target_domain": "preference",
                                "extracted_key": "tone_formality",
                                "extracted_value": "Use casual conversational tone for quick chats",
                                "polarity": -0.8,
                                "confidence": 0.87,
                                "summary": "User wants less formal tone in quick desk chats",
                            }
                        ),
                    },
                    "finish_reason": "stop",
                }
            ],
        }
        return httpx.Response(status_code=200, json=payload)

    router = ModelTierRouter(transport=httpx.MockTransport(_handler))
    router.configure(
        provider=ProviderKind.OPENAI,
        default_tier=ModelTier.REASONING,
        fast_model="mock-fast",
        reasoning_model="mock-reason",
        base_url="https://mock.local/v1",
        api_key="sk-test-j1",
    )
    llm_res = asyncio.run(FeedbackInterpreter(router).interpret_text_async(nuanced))
    assert llm_res.used_llm is True
    assert llm_res.matched is True
    assert captured_models == ["mock-fast"]  # Always forces ModelTier.FAST.
    assert llm_res.events[0].feedback_type == "explicit_preference"
    assert llm_res.events[0].target_domain == "preference"
    assert llm_res.events[0].classifier_method == "llm_fast"


def test_learning_endpoints_and_nn_bundle_weights_untouched(tmp_path: Path) -> None:
    manifest_path = (
        Path(__file__).resolve().parents[1] / "models" / "behaviour" / "v0.1.0" / "manifest.json"
    )
    model_path = (
        Path(__file__).resolve().parents[1] / "models" / "behaviour" / "v0.1.0" / "model.pt"
    )
    manifest_before = hashlib.sha256(manifest_path.read_bytes()).hexdigest()
    model_before = hashlib.sha256(model_path.read_bytes()).hexdigest()

    app = create_app(EchoCoreConfig(data_dir=tmp_path / "echo_data"))
    with TestClient(app) as client:
        resp_text = client.post(
            "/v1/learning/interpret",
            json={
                "text": "Stop following my cursor while I code",
                "source": "chat_turn",
                "persist": True,
            },
        )
        assert resp_text.status_code == 200
        text_data = resp_text.json()
        assert text_data["matched"] is True
        assert text_data["persisted"] is True
        assert text_data["events"][0]["feedback_type"] == "explicit_preference"
        assert text_data["events"][0]["target_domain"] == "behaviour"

        resp_desktop = client.post(
            "/v1/learning/interpret",
            json={
                "desktop_signal": {
                    "cue_kind": "dragged_shortly_after_autonomous_action",
                    "related_behaviour": "wander",
                    "elapsed_seconds": 0.75,
                    "context_category": "coding",
                    "confidence": 0.80,
                    "polarity": -0.75,
                },
                "source": "desktop_signal",
                "persist": True,
            },
        )
        assert resp_desktop.status_code == 200
        desktop_data = resp_desktop.json()
        assert desktop_data["events"][0]["feedback_type"] == "implicit_dismissal"

        listed = client.get("/v1/learning/events", params={"limit": 10})
        assert listed.status_code == 200
        assert listed.json()["count"] == 2

    # Assert BehaviourMLP bundle checksums and weights remain 100% immutable.
    assert hashlib.sha256(manifest_path.read_bytes()).hexdigest() == manifest_before
    assert hashlib.sha256(model_path.read_bytes()).hexdigest() == model_before
