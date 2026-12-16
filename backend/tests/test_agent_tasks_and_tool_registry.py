"""Tests for Task, TaskStateMachine, RiskTier ToolRegistry, and tool_audit_log (`PHASE-N N1`)."""

from __future__ import annotations

import json
from pathlib import Path

import pytest
from fastapi.testclient import TestClient
from pydantic import BaseModel, ConfigDict, Field

from echo_core.agents import (
    InvalidTaskTransitionError,
    TaskNotFoundError,
    TaskStateMachine,
    TaskStatus,
    TaskStepDraft,
    TaskStepNotFoundError,
    TaskStepStatus,
    TaskStore,
)
from echo_core.config import EchoCoreConfig
from echo_core.server.app import create_app
from echo_core.storage.sqlite import SQLiteDatabase
from echo_core.tools import (
    RiskTier,
    ToolAlreadyRegisteredError,
    ToolAuditLogger,
    ToolAuditOutcome,
    ToolOutputValidationError,
    ToolRegistry,
    ToolSpec,
    ToolValidationError,
    UnregisteredToolError,
)


class SearchFilesInput(BaseModel):
    model_config = ConfigDict(extra="forbid")

    root: str = Field(min_length=1)
    max_results: int = Field(default=20, ge=1, le=200)


class SearchFilesOutput(BaseModel):
    model_config = ConfigDict(extra="forbid")

    paths: list[str]
    truncated: bool = False


class MoveFilesInput(BaseModel):
    model_config = ConfigDict(extra="forbid")

    source_path: str = Field(min_length=1)
    dest_path: str = Field(min_length=1)
    api_key: str | None = None


class MoveFilesOutput(BaseModel):
    model_config = ConfigDict(extra="forbid")

    moved: bool


def test_sqlite_v9_task_lifecycle_and_state_machine_invariants(tmp_path: Path) -> None:
    cfg = EchoCoreConfig(data_dir=tmp_path / "echo_n1_tasks")
    db = SQLiteDatabase.from_config(cfg)
    assert db.run_migrations() == [1, 2, 3, 4, 5, 6, 7, 8, 9]

    store = TaskStore(db)
    task = store.create_task(
        goal="Search project notes and organize docs",
        steps=[
            TaskStepDraft(
                title="Search markdown files",
                tool_name="fs.search",
                tool_args={"root": "~/Notes", "max_results": 10},
                risk_tier=RiskTier.READ_ONLY,
            ),
            TaskStepDraft(
                title="Move archived notes",
                tool_name="fs.move",
                tool_args={"source_path": "a", "dest_path": "b", "secret": "sk-proj-secret123456"},
                risk_tier=RiskTier.DESTRUCTIVE_EXTERNAL,
            ),
        ],
        metadata={"source": "chat_popover"},
    )
    assert task.status is TaskStatus.PLANNING
    assert task.completed_at is None
    assert len(task.steps) == 2
    assert task.steps[0].risk_tier is RiskTier.READ_ONLY
    assert task.steps[1].risk_tier is RiskTier.DESTRUCTIVE_EXTERNAL
    # Secret keys scrubbed before persisting tool_args_json in task_steps
    assert task.steps[1].tool_args["secret"] == "[REDACTED]"

    # Illegal jump from planning directly to completed must fail cleanly.
    with pytest.raises(InvalidTaskTransitionError):
        store.transition_task(task.id, TaskStatus.COMPLETED)
    assert store.get_task(task.id) is not None
    assert store.get_task(task.id).status is TaskStatus.PLANNING  # type: ignore[union-attr]

    # Illegal step jump pending -> completed must fail cleanly.
    step0 = task.steps[0]
    with pytest.raises(InvalidTaskTransitionError):
        store.transition_step(step0.id, TaskStepStatus.COMPLETED)

    # Execute full legal workflow lifecycle.
    task = store.transition_task(task.id, TaskStatus.RUNNING, current_step_index=0)
    step0_running = store.transition_step(step0.id, TaskStepStatus.RUNNING)
    assert step0_running.status is TaskStepStatus.RUNNING
    step0_verifying = store.transition_step(
        step0.id,
        TaskStepStatus.VERIFYING,
        output={"paths": ["README.md"]},
    )
    assert step0_verifying.status is TaskStepStatus.VERIFYING
    step0_done = store.transition_step(step0.id, TaskStepStatus.COMPLETED)
    assert step0_done.status is TaskStepStatus.COMPLETED

    # Transition to awaiting approval before Tier 2 step, then run, verify, complete.
    task = store.transition_task(task.id, TaskStatus.AWAITING_APPROVAL, current_step_index=1)
    assert task.status is TaskStatus.AWAITING_APPROVAL
    task = store.transition_task(task.id, TaskStatus.RUNNING)
    task = store.transition_task(task.id, TaskStatus.VERIFYING)
    task = store.transition_task(
        task.id,
        TaskStatus.COMPLETED,
        result_summary="Completed 2 steps successfully.",
    )
    assert task.status is TaskStatus.COMPLETED
    assert task.completed_at is not None

    # Terminal states cannot transition again.
    for target in (TaskStatus.RUNNING, TaskStatus.CANCELLED, TaskStatus.FAILED):
        with pytest.raises(InvalidTaskTransitionError):
            store.transition_task(task.id, target)
    assert TaskStateMachine.is_terminal_task_status(TaskStatus.COMPLETED)
    assert TaskStateMachine.is_terminal_task_status(TaskStatus.CANCELLED)

    # Missing IDs raise typed NotFound errors.
    with pytest.raises(TaskNotFoundError):
        store.transition_task("nonexistent-task", TaskStatus.RUNNING)
    with pytest.raises(TaskStepNotFoundError):
        store.transition_step("nonexistent-step", TaskStepStatus.RUNNING)

    # Cancelled lifecycle also locks terminal state.
    t2 = store.create_task(goal="Cancelable check")
    t2 = store.transition_task(t2.id, TaskStatus.CANCELLED, error_message="User aborted")
    assert t2.status is TaskStatus.CANCELLED
    assert t2.completed_at is not None
    with pytest.raises(InvalidTaskTransitionError):
        store.transition_task(t2.id, TaskStatus.PLANNING)


def test_tool_registry_risk_tiers_validation_and_redacted_audit_log(tmp_path: Path) -> None:
    cfg = EchoCoreConfig(data_dir=tmp_path / "echo_n1_tools")
    db = SQLiteDatabase.from_config(cfg)
    db.run_migrations()

    audit_logger = ToolAuditLogger(db)
    registry = ToolRegistry(audit_logger=audit_logger)

    # Reject invalid specifications.
    with pytest.raises(ValueError, match="Invalid tool name"):
        ToolSpec(
            name="BadTool",
            description="bad",
            risk_tier=RiskTier.READ_ONLY,
            input_model=SearchFilesInput,
            output_model=SearchFilesOutput,
        )
    with pytest.raises(TypeError, match="RiskTier"):
        ToolSpec(
            name="fs.search",
            description="bad tier",
            risk_tier=0,  # type: ignore[arg-type]
            input_model=SearchFilesInput,
            output_model=SearchFilesOutput,
        )

    assert not RiskTier.READ_ONLY.requires_approval
    assert not RiskTier.REVERSIBLE_LOCAL.requires_approval
    assert RiskTier.DESTRUCTIVE_EXTERNAL.requires_approval
    assert RiskTier.GUI_AUTOMATION.requires_approval

    search_spec = ToolSpec(
        name="fs.search",
        description="Read-only file search within allowlisted directory.",
        risk_tier=RiskTier.READ_ONLY,
        input_model=SearchFilesInput,
        output_model=SearchFilesOutput,
    )
    move_spec = ToolSpec(
        name="fs.move",
        description="Move or rename files inside approved folders.",
        risk_tier=RiskTier.DESTRUCTIVE_EXTERNAL,
        input_model=MoveFilesInput,
        output_model=MoveFilesOutput,
    )
    registry.register(search_spec)
    registry.register(move_spec)

    with pytest.raises(ToolAlreadyRegisteredError):
        registry.register(search_spec)

    assert [s.name for s in registry.list_specs(max_risk_tier=RiskTier.REVERSIBLE_LOCAL)] == [
        "fs.search"
    ]

    # 1. Valid call passes Pydantic schema and logs 'validated'
    validated = registry.validate_call(
        "fs.search",
        {"root": "/tmp/demo", "max_results": 15},
    )
    assert isinstance(validated.validated_input, SearchFilesInput)
    assert validated.validated_input.max_results == 15

    # 2. Unregistered tool fails cleanly BEFORE execution & logs rejected_unregistered
    with pytest.raises(UnregisteredToolError):
        registry.validate_call("shell.exec", {"cmd": "rm -rf /"})

    # 3. Extra/missing/out-of-range fields fail schema validation & redact secrets in audit log
    with pytest.raises(ToolValidationError):
        registry.validate_call("fs.search", {"root": "/tmp/demo", "unexpected": True})
    with pytest.raises(ToolValidationError):
        registry.validate_call("fs.search", {"root": "", "max_results": 9999})
    with pytest.raises(ToolValidationError):
        registry.validate_call(
            "fs.move",
            {
                "source_path": "",
                "dest_path": "out",
                "api_key": "sk-proj-ToolAuditLeak1234567890",
            },
        )

    # 4. Output validation enforces output_model cleanly
    ok_out = registry.validate_output("fs.search", {"paths": ["a.md"], "truncated": False})
    assert isinstance(ok_out, SearchFilesOutput)
    with pytest.raises(ToolOutputValidationError):
        registry.validate_output("fs.search", {"wrong_key": 123})

    # Inspect persisted SQLite tool_audit_log
    events, total = audit_logger.list_events(limit=20)
    assert total == 5
    outcomes = {ev.outcome for ev in events}
    assert outcomes == {
        ToolAuditOutcome.VALIDATED,
        ToolAuditOutcome.REJECTED_UNREGISTERED,
        ToolAuditOutcome.REJECTED_INVALID_ARGS,
    }
    serialized_events = json.dumps(
        [
            {"args": ev.arguments_summary, "err": ev.error_message}
            for ev in events
        ]
    )
    assert "ToolAuditLeak1234567890" not in serialized_events


def test_agent_and_tools_fastapi_endpoints_e2e(tmp_path: Path) -> None:
    cfg = EchoCoreConfig(data_dir=tmp_path / "echo_n1_api")
    db = SQLiteDatabase.from_config(cfg)
    db.run_migrations()

    registry = ToolRegistry()
    registry.register(
        ToolSpec(
            name="fs.search",
            description="Search files cleanly.",
            risk_tier=RiskTier.READ_ONLY,
            input_model=SearchFilesInput,
            output_model=SearchFilesOutput,
        )
    )
    registry.register(
        ToolSpec(
            name="browser.open_url",
            description="Open a web page safely.",
            risk_tier=RiskTier.DESTRUCTIVE_EXTERNAL,
            input_model=MoveFilesInput,
            output_model=MoveFilesOutput,
        )
    )

    task_store = TaskStore(db)
    created_task = task_store.create_task(
        goal="Inspect repo docs",
        steps=[
            TaskStepDraft(
                title="Find docs",
                tool_name="fs.search",
                tool_args={"root": "docs"},
                risk_tier=RiskTier.READ_ONLY,
            )
        ],
    )

    app = create_app(cfg, database=db, tool_registry=registry)
    with TestClient(app) as client:
        health = client.get("/v1/health")
        assert health.status_code == 200
        subsystems = {item["name"]: item for item in health.json()["subsystems"]}
        assert subsystems["agent_runtime"]["status"] == "ready"
        assert "tools=2" in subsystems["agent_runtime"]["detail"]

        tools_res = client.get("/v1/tools")
        assert tools_res.status_code == 200
        assert tools_res.json()["count"] == 2
        assert tools_res.json()["tools"][0]["name"] == "fs.search"
        assert tools_res.json()["tools"][0]["requires_approval"] is False
        assert tools_res.json()["tools"][1]["requires_approval"] is True

        # Reject unregistered tool (404)
        bad_unreg = client.post(
            "/v1/tools/validate",
            json={"tool_name": "evil.rm", "arguments": {"path": "/"}},
        )
        assert bad_unreg.status_code == 404
        assert bad_unreg.json()["error"]["code"] == "unregistered_tool"

        # Reject malformed args (422)
        bad_args = client.post(
            "/v1/tools/validate",
            json={
                "tool_name": "fs.search",
                "arguments": {"root": "/ok", "extra_bogus": 1},
                "task_id": created_task.id,
            },
        )
        assert bad_args.status_code == 422
        assert bad_args.json()["error"]["code"] == "invalid_tool_arguments"

        # Accept valid call (200)
        ok_call = client.post(
            "/v1/tools/validate",
            json={
                "tool_name": "fs.search",
                "arguments": {"root": "/ok", "max_results": 5},
                "task_id": created_task.id,
            },
        )
        assert ok_call.status_code == 200
        assert ok_call.json()["valid"] is True
        assert ok_call.json()["validated_input"] == {"root": "/ok", "max_results": 5}

        audit_res = client.get(f"/v1/tools/audit?task_id={created_task.id}")
        assert audit_res.status_code == 200
        assert audit_res.json()["total_count"] == 2

        tasks_res = client.get("/v1/agent/tasks")
        assert tasks_res.status_code == 200
        assert tasks_res.json()["total_count"] == 1
        assert tasks_res.json()["tasks"][0]["id"] == created_task.id

        task_res = client.get(f"/v1/agent/tasks/{created_task.id}")
        assert task_res.status_code == 200
        assert task_res.json()["steps"][0]["tool_name"] == "fs.search"

        missing_task = client.get("/v1/agent/tasks/missing-id")
        assert missing_task.status_code == 404

        bad_filter = client.get("/v1/agent/tasks?status=bogus")
        assert bad_filter.status_code == 422
