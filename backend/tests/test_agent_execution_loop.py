"""Tests for Planner, ToolSelector, ExecutionEngine, Verifier, Reporter (`PHASE-N N3`)."""

from __future__ import annotations

import asyncio
import json
import time
from pathlib import Path
from typing import Any

import httpx
import pytest
from fastapi.testclient import TestClient
from pydantic import BaseModel, ConfigDict, Field

from echo_core.agents import (
    ExecutionEngine,
    PlannedStep,
    Planner,
    PlannerError,
    Reporter,
    TaskManager,
    TaskStatus,
    TaskStepStatus,
    TaskStore,
    Verifier,
)
from echo_core.cognitive.providers.openai_compatible import OpenAICompatibleProvider
from echo_core.cognitive.router import CognitiveRoutingConfig, ModelTierRouter
from echo_core.cognitive.types import ModelTier, ProviderKind
from echo_core.config import EchoCoreConfig
from echo_core.security import (
    GuardedToolExecutor,
    SecurityGate,
    SecurityPolicyConfig,
)
from echo_core.server.app import create_app
from echo_core.storage.sqlite import SQLiteDatabase
from echo_core.tools import RiskTier, ToolAuditLogger, ToolRegistry, ToolSpec


class _NoteReadArgs(BaseModel):
    model_config = ConfigDict(extra="forbid")
    path: str = Field(min_length=1)


class _NoteReadOut(BaseModel):
    model_config = ConfigDict(extra="forbid")
    content: str
    ok: bool = True


class _SummaryArgs(BaseModel):
    model_config = ConfigDict(extra="forbid")
    text: str = Field(min_length=1)


class _SummaryOut(BaseModel):
    model_config = ConfigDict(extra="forbid")
    summary: str
    ok: bool = True


class _WriteNoteArgs(BaseModel):
    model_config = ConfigDict(extra="forbid")
    path: str = Field(min_length=1)
    body: str = Field(min_length=1)


class _WriteNoteOut(BaseModel):
    model_config = ConfigDict(extra="forbid")
    written: bool
    ok: bool = True


def _build_llm_router(plan_json: str) -> ModelTierRouter:
    def _handler(_request: httpx.Request) -> httpx.Response:
        chunk_obj = {"choices": [{"delta": {"content": plan_json}, "finish_reason": None}]}
        sse = (
            f"data: {json.dumps(chunk_obj)}\n\n"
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
        api_key="sk-planner-test",
        transport=httpx.MockTransport(_handler),
    )
    return ModelTierRouter(
        config=CognitiveRoutingConfig(
            provider=ProviderKind.OPENAI,
            default_tier=ModelTier.FAST,
            fast_model="gpt-4o-mini",
            reasoning_model="gpt-4o",
        ),
        providers={ProviderKind.OPENAI: provider},
    )


def test_llm_planner_tool_selector_verifier_and_reporter_success_loop(tmp_path: Path) -> None:
    ws = tmp_path / "workspace"
    ws.mkdir(parents=True)
    note_file = ws / "notes.md"
    note_file.write_text("ECHO builds cleanly", encoding="utf-8")

    cfg = EchoCoreConfig(data_dir=tmp_path / "echo_n3_plan")
    db = SQLiteDatabase.from_config(cfg)
    db.run_migrations()

    audit_logger = ToolAuditLogger(db)
    registry = ToolRegistry(audit_logger=audit_logger)
    gate = SecurityGate(
        policy=SecurityPolicyConfig(allowed_roots=(ws,)),
        audit_logger=audit_logger,
    )
    store = TaskStore(db)
    verifier = Verifier()
    verifier.register_post_condition("text.summarize", lambda out, _args: len(out.summary) > 0)

    registry.register(
        ToolSpec(
            name="fs.read_note",
            description="Read markdown notes inside workspace",
            risk_tier=RiskTier.READ_ONLY,
            input_model=_NoteReadArgs,
            output_model=_NoteReadOut,
            handler=lambda args: _NoteReadOut(
                content=Path(args.path).read_text(encoding="utf-8")
            ),  # type: ignore[arg-type,attr-defined]
        )
    )
    registry.register(
        ToolSpec(
            name="text.summarize",
            description="Summarize retrieved text",
            risk_tier=RiskTier.READ_ONLY,
            input_model=_SummaryArgs,
            output_model=_SummaryOut,
            handler=lambda args: _SummaryOut(summary=f"Summary: {args.text}"),  # type: ignore[arg-type,attr-defined]
        )
    )

    llm_plan = json.dumps(
        {
            "rationale": "Read notes.md then summarize content.",
            "steps": [
                {
                    "title": "Read notes.md",
                    "tool_name": "fs.read_note",
                    "tool_args": {"path": str(note_file)},
                    "expected_output_keys": ["content"],
                },
                {
                    "title": "Summarize notes",
                    "tool_name": "text.summarize",
                    "tool_args": {"text": "ECHO builds cleanly"},
                    "expected_output_keys": ["summary"],
                },
            ],
        }
    )
    planner = Planner(
        registry=registry,
        security_gate=gate,
        router=_build_llm_router(llm_plan),
    )
    emitted_cues: list[tuple[str, str]] = []
    engine = ExecutionEngine(
        task_store=store,
        executor=GuardedToolExecutor(
            registry=registry,
            security_gate=gate,
            audit_logger=audit_logger,
        ),
        verifier=verifier,
        reporter=Reporter(),
        status_callback=lambda ev: emitted_cues.append((ev["status"], ev["behaviour_cue"])),
    )
    manager = TaskManager(planner=planner, task_store=store, engine=engine)

    final_task = asyncio.run(manager.run_task("Read my notes and summarize them"))
    assert final_task.status is TaskStatus.COMPLETED
    assert final_task.completed_at is not None
    assert "2/2 steps verified cleanly" in (final_task.result_summary or "")
    assert [s.status for s in final_task.steps] == [
        TaskStepStatus.COMPLETED,
        TaskStepStatus.COMPLETED,
    ]
    assert ("running", "work_focus") in emitted_cues
    assert ("verifying", "work_focus") in emitted_cues
    assert emitted_cues[-1] == ("completed", "completed")

    # LLM hallucinating an unregistered tool fails planning loudly BEFORE creating task!
    bad_planner = Planner(
        registry=registry,
        security_gate=gate,
        router=_build_llm_router(
            json.dumps(
                {
                    "rationale": "bad",
                    "steps": [{"title": "Hack", "tool_name": "evil.rm", "tool_args": {}}],
                }
            )
        ),
    )
    with pytest.raises(PlannerError, match="rejected"):
        asyncio.run(bad_planner.build_plan("Do something unsafe"))


def test_step_2_failure_recovery_skips_remaining_and_reports_cleanly(tmp_path: Path) -> None:
    ws = tmp_path / "workspace"
    ws.mkdir(parents=True)
    f = ws / "ok.txt"
    f.write_text("hi", encoding="utf-8")

    cfg = EchoCoreConfig(data_dir=tmp_path / "echo_n3_fail")
    db = SQLiteDatabase.from_config(cfg)
    db.run_migrations()

    audit_logger = ToolAuditLogger(db)
    registry = ToolRegistry(audit_logger=audit_logger)
    gate = SecurityGate(policy=SecurityPolicyConfig(allowed_roots=(ws,)), audit_logger=audit_logger)
    store = TaskStore(db)
    calls: list[str] = []

    registry.register(
        ToolSpec(
            name="fs.read_note",
            description="Read note",
            risk_tier=RiskTier.READ_ONLY,
            input_model=_NoteReadArgs,
            output_model=_NoteReadOut,
            handler=lambda args: (calls.append("step1"), _NoteReadOut(content="ok"))[1],
        )
    )

    def _failing_post_cond(_args: _SummaryArgs) -> _SummaryOut:
        calls.append("step2")
        return _SummaryOut(summary="bad", ok=False)

    registry.register(
        ToolSpec(
            name="text.summarize",
            description="Summarize note",
            risk_tier=RiskTier.READ_ONLY,
            input_model=_SummaryArgs,
            output_model=_SummaryOut,
            handler=_failing_post_cond,  # type: ignore[arg-type]
        )
    )

    manager = TaskManager(
        planner=Planner(registry=registry, security_gate=gate),
        task_store=store,
        engine=ExecutionEngine(
            task_store=store,
            executor=GuardedToolExecutor(
                registry=registry, security_gate=gate, audit_logger=audit_logger
            ),
            verifier=Verifier(),
            reporter=Reporter(),
        ),
    )

    result = asyncio.run(
        manager.run_task(
            "Three-step test where step 2 fails verification",
            explicit_steps=[
                PlannedStep(
                    title="Read ok.txt",
                    tool_name="fs.read_note",
                    tool_args={"path": str(f)},
                ),
                PlannedStep(
                    title="Summarize",
                    tool_name="text.summarize",
                    tool_args={"text": "x"},
                ),
                PlannedStep(
                    title="Never run",
                    tool_name="fs.read_note",
                    tool_args={"path": str(f)},
                ),
            ],
        )
    )

    assert calls == ["step1", "step2"]
    assert result.status is TaskStatus.FAILED
    assert result.steps[0].status is TaskStepStatus.COMPLETED
    assert result.steps[1].status is TaskStepStatus.FAILED
    assert result.steps[2].status is TaskStepStatus.SKIPPED
    assert "Failed task" in (result.result_summary or "")


def test_fastapi_agent_run_approval_resume_denial_and_mid_task_cancel(tmp_path: Path) -> None:
    ws = tmp_path / "ws"
    ws.mkdir(parents=True)
    f = ws / "notes.md"
    f.write_text("alpha", encoding="utf-8")

    cfg = EchoCoreConfig(data_dir=tmp_path / "echo_n3_api")
    db = SQLiteDatabase.from_config(cfg)
    db.run_migrations()

    registry = ToolRegistry()
    executed_writes: list[str] = []
    registry.register(
        ToolSpec(
            name="fs.read_note",
            description="Read note",
            risk_tier=RiskTier.READ_ONLY,
            input_model=_NoteReadArgs,
            output_model=_NoteReadOut,
            handler=lambda _a: _NoteReadOut(content="alpha"),
        )
    )
    registry.register(
        ToolSpec(
            name="fs.write_note",
            description="Modify file (requires approval)",
            risk_tier=RiskTier.DESTRUCTIVE_EXTERNAL,
            input_model=_WriteNoteArgs,
            output_model=_WriteNoteOut,
            handler=lambda args: (  # type: ignore[arg-type]
                executed_writes.append(args.path),  # type: ignore[attr-defined]
                Path(args.path).write_text(args.body, encoding="utf-8"),  # type: ignore[attr-defined]
                _WriteNoteOut(written=True),
            )[2],
        )
    )

    app = create_app(
        cfg,
        database=db,
        tool_registry=registry,
        security_policy=SecurityPolicyConfig(allowed_roots=(ws,)),
        approval_timeout_seconds=15.0,
    )

    def _wait_for_ws_event(ws_conn: Any, event_type: str) -> dict[str, Any]:
        for _ in range(15):
            msg = ws_conn.receive_json()
            if msg["type"] == event_type:
                return msg["payload"]
        raise AssertionError(f"Did not receive {event_type}")

    with TestClient(app) as client, client.websocket_connect("/v1/events") as ws_conn:
        assert ws_conn.receive_json()["type"] == "system.connected"

        # Case A: Step 1 (Tier 0) runs -> Step 2 (Tier 2) asks approval -> approve -> COMPLETED!
        run_a = client.post(
            "/v1/agent/run",
            json={
                "goal": "Read then update note",
                "wait_for_completion": False,
                "steps": [
                    {
                        "title": "Read file",
                        "tool_name": "fs.read_note",
                        "tool_args": {"path": str(f)},
                    },
                    {
                        "title": "Write updated note",
                        "tool_name": "fs.write_note",
                        "tool_args": {"path": str(f), "body": "beta"},
                    },
                ],
            },
        )
        assert run_a.status_code == 200
        task_a_id = run_a.json()["id"]

        req_payload_a = _wait_for_ws_event(ws_conn, "agent.approval_requested")
        assert req_payload_a["tool_name"] == "fs.write_note"
        assert req_payload_a["risk_tier"] == 2

        # Approve via HTTP endpoint -> ExecutionEngine consumes single-use token and finishes!
        approve_res = client.post(
            "/v1/agent/approve",
            json={"request_id": req_payload_a["request_id"], "approved": True},
        )
        assert approve_res.status_code == 200

        # Poll task status cleanly until completed
        final_a: dict[str, Any] = {}
        for _ in range(40):
            r = client.get(f"/v1/agent/tasks/{task_a_id}")
            if r.json()["status"] == "completed":
                final_a = r.json()
                break
            time.sleep(0.02)
        assert final_a.get("status") == "completed"
        assert f.read_text(encoding="utf-8") == "beta"
        assert executed_writes == [str(f)]

        # Case B: User denies Tier 2 approval -> task cancelled, Tier 2 handler NEVER runs!
        run_b = client.post(
            "/v1/agent/run",
            json={
                "goal": "Denied write check",
                "wait_for_completion": False,
                "steps": [
                    {
                        "title": "Attempt write",
                        "tool_name": "fs.write_note",
                        "tool_args": {"path": str(f), "body": "should-not-write"},
                    }
                ],
            },
        )
        task_b_id = run_b.json()["id"]
        req_payload_b = _wait_for_ws_event(ws_conn, "agent.approval_requested")

        deny_res = client.post(
            "/v1/agent/approve",
            json={"request_id": req_payload_b["request_id"], "approved": False, "reason": "No"},
        )
        assert deny_res.status_code == 200
        final_b: dict[str, Any] = {}
        for _ in range(40):
            r = client.get(f"/v1/agent/tasks/{task_b_id}")
            if r.json()["status"] == "cancelled":
                final_b = r.json()
                break
            time.sleep(0.02)
        assert final_b.get("status") == "cancelled"
        assert f.read_text(encoding="utf-8") == "beta"

        # Case C: Mid-task cancellation while paused at approval stops remaining steps immediately!
        run_c = client.post(
            "/v1/agent/run",
            json={
                "goal": "Cancel mid-task check",
                "wait_for_completion": False,
                "steps": [
                    {
                        "title": "Step 1 await approval",
                        "tool_name": "fs.write_note",
                        "tool_args": {"path": str(f), "body": "cancelled-write"},
                    },
                    {
                        "title": "Step 2 skipped on cancel",
                        "tool_name": "fs.read_note",
                        "tool_args": {"path": str(f)},
                    },
                ],
            },
        )
        task_c_id = run_c.json()["id"]
        _ = _wait_for_ws_event(ws_conn, "agent.approval_requested")

        cancel_res = client.post(f"/v1/agent/tasks/{task_c_id}/cancel")
        assert cancel_res.status_code == 200
        assert cancel_res.json()["status"] == "cancelled"
        assert all(s["status"] == "cancelled" for s in cancel_res.json()["steps"])
        assert f.read_text(encoding="utf-8") == "beta"
