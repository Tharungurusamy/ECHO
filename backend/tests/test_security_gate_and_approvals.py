"""Adversarial security gate, containment, and ApprovalToken tests (`PHASE-N N2`)."""

from __future__ import annotations

import asyncio
from pathlib import Path

import pytest
from fastapi.testclient import TestClient
from pydantic import BaseModel, ConfigDict, Field

from echo_core.agents import TaskStatus, TaskStepDraft, TaskStepStatus, TaskStore
from echo_core.config import EchoCoreConfig
from echo_core.security import (
    ApprovalManager,
    DomainNotAllowedError,
    GuardedToolExecutor,
    PathContainmentError,
    SecurityGate,
    SecurityGateError,
    SecurityPolicyConfig,
)
from echo_core.server.app import create_app
from echo_core.storage.sqlite import SQLiteDatabase
from echo_core.tools import (
    RiskTier,
    ToolAuditLogger,
    ToolAuditOutcome,
    ToolRegistry,
    ToolSpec,
)


class _ReadFileArgs(BaseModel):
    model_config = ConfigDict(extra="forbid")
    path: str = Field(min_length=1)


class _ReadFileOut(BaseModel):
    model_config = ConfigDict(extra="forbid")
    bytes_read: int


class _MoveFileArgs(BaseModel):
    model_config = ConfigDict(extra="forbid")
    source_path: str = Field(min_length=1)
    dest_path: str = Field(min_length=1)


class _MoveFileOut(BaseModel):
    model_config = ConfigDict(extra="forbid")
    moved: bool


class _OpenUrlArgs(BaseModel):
    model_config = ConfigDict(extra="forbid")
    url: str = Field(min_length=1)


class _OpenUrlOut(BaseModel):
    model_config = ConfigDict(extra="forbid")
    opened: bool


class _ManualClock:
    def __init__(self, initial: float = 1000.0) -> None:
        self.now = initial

    def __call__(self) -> float:
        return self.now


def test_security_gate_path_traversal_symlink_escape_and_domain_allowlists(
    tmp_path: Path,
) -> None:
    workspace = tmp_path / "workspace"
    outside = tmp_path / "outside"
    workspace.mkdir(parents=True)
    outside.mkdir(parents=True)
    safe_file = workspace / "notes.md"
    safe_file.write_text("ok", encoding="utf-8")
    outside_secret = outside / "secret.txt"
    outside_secret.write_text("top-secret", encoding="utf-8")

    # Symlink inside workspace escaping to outside folder MUST be caught via realpath!
    symlink_escape = workspace / "escape_link.txt"
    symlink_escape.symlink_to(outside_secret)

    gate = SecurityGate(
        policy=SecurityPolicyConfig(
            allowed_roots=(workspace,),
            allowed_domains=("docs.python.org", "github.com"),
        )
    )

    assert gate.validate_path(str(safe_file)) == safe_file.resolve()
    assert gate.validate_path("notes.md") == safe_file.resolve()

    for bad_path in (
        "../outside/secret.txt",
        "../../etc/passwd",
        str(workspace / ".." / "outside" / "secret.txt"),
        str(symlink_escape),
        "/etc/passwd",
        "~/.ssh/id_rsa",
        "notes\x00.txt",
        "",
    ):
        with pytest.raises(PathContainmentError):
            gate.validate_path(bad_path)

    # Root '/' must never be accepted as an allowed_roots entry.
    bad_policy = SecurityPolicyConfig(allowed_roots=(Path("/"),))
    with pytest.raises(PathContainmentError, match="Refusing filesystem root"):
        bad_policy.resolved_roots()

    # URL / domain allowlist tests
    assert gate.validate_url("https://docs.python.org/3/library/") == (
        "https://docs.python.org/3/library/"
    )
    assert gate.validate_url("https://gist.github.com/echo") == "https://gist.github.com/echo"

    for bad_url in (
        "https://evil.example.com/phish",
        "http://127.0.0.1:8000/admin",
        "http://169.254.169.254/latest/meta-data",
        "file:///etc/passwd",
        "javascript:alert(1)",
        "https://user:pass@docs.python.org/",
        "",
    ):
        with pytest.raises(DomainNotAllowedError):
            gate.validate_url(bad_url)


def test_guarded_tool_executor_enforces_single_use_ttl_and_parameter_bound_tokens(
    tmp_path: Path,
) -> None:
    workspace = tmp_path / "ws"
    workspace.mkdir(parents=True)
    src = workspace / "draft.txt"
    dst = workspace / "archived.txt"
    src.write_text("hello", encoding="utf-8")

    cfg = EchoCoreConfig(data_dir=tmp_path / "echo_n2_sec")
    db = SQLiteDatabase.from_config(cfg)
    db.run_migrations()

    audit_logger = ToolAuditLogger(db)
    task_store = TaskStore(db)
    task_record = task_store.create_task(
        goal="Organize draft",
        steps=[
            TaskStepDraft(
                title="Move draft",
                tool_name="fs.organize",
                tool_args={"source_path": str(src), "dest_path": str(dst)},
                risk_tier=RiskTier.DESTRUCTIVE_EXTERNAL,
            )
        ],
    )
    step_record = task_record.steps[0]
    clock = _ManualClock(500.0)
    manager = ApprovalManager(default_ttl_seconds=60.0, clock=clock)
    gate = SecurityGate(
        policy=SecurityPolicyConfig(allowed_roots=(workspace,), allowed_domains=("github.com",)),
        approval_manager=manager,
        audit_logger=audit_logger,
    )
    registry = ToolRegistry(audit_logger=audit_logger)

    handler_calls: list[str] = []

    def _read_handler(args: _ReadFileArgs) -> _ReadFileOut:
        handler_calls.append(f"read:{args.path}")
        return _ReadFileOut(bytes_read=5)

    def _move_handler(args: _MoveFileArgs) -> _MoveFileOut:
        handler_calls.append(f"move:{args.source_path}->{args.dest_path}")
        return _MoveFileOut(moved=True)

    registry.register(
        ToolSpec(
            name="fs.read",
            description="Read allowlisted file",
            risk_tier=RiskTier.READ_ONLY,
            input_model=_ReadFileArgs,
            output_model=_ReadFileOut,
            handler=_read_handler,  # type: ignore[arg-type]
        )
    )
    registry.register(
        ToolSpec(
            name="fs.organize",
            description="Move allowlisted file",
            risk_tier=RiskTier.DESTRUCTIVE_EXTERNAL,
            input_model=_MoveFileArgs,
            output_model=_MoveFileOut,
            handler=_move_handler,  # type: ignore[arg-type]
        )
    )
    executor = GuardedToolExecutor(
        registry=registry,
        security_gate=gate,
        audit_logger=audit_logger,
    )

    # 1. Tier 0 executes safely inside allowlist without ApprovalToken
    out0 = asyncio.run(executor.execute_authorized("fs.read", {"path": str(src)}))
    assert isinstance(out0, _ReadFileOut)
    assert handler_calls == [f"read:{src}"]

    # 2. Tier 2 without token fails 100% before handler executes
    with pytest.raises(SecurityGateError) as exc_missing:
        asyncio.run(
            executor.execute_authorized(
                "fs.organize",
                {"source_path": str(src), "dest_path": str(dst)},
                task_id=task_record.id,
                step_id=step_record.id,
            )
        )
    assert exc_missing.value.code == "approval_required"
    assert len(handler_calls) == 1

    # 3. Issue token bound strictly to task-1/step-1 + exact arguments
    req = manager.create_request(
        tool_name="fs.organize",
        risk_tier=RiskTier.DESTRUCTIVE_EXTERNAL,
        arguments={"source_path": str(src), "dest_path": str(dst)},
        target_paths=[str(src), str(dst)],
        task_id=task_record.id,
        step_id=step_record.id,
    )
    token = manager.approve_request(req.request_id)

    # Parameter tampering after approval is rejected BEFORE consuming token or executing handler!
    with pytest.raises(SecurityGateError) as exc_tamper:
        asyncio.run(
            executor.execute_authorized(
                "fs.organize",
                {"source_path": str(src), "dest_path": str(workspace / "tampered.txt")},
                task_id=task_record.id,
                step_id=step_record.id,
                approval_token=token.secret_token,
            )
        )
    assert exc_tamper.value.code == "approval_scope_mismatch"
    assert len(handler_calls) == 1

    # Matching exact parameters succeeds ONCE!
    out2 = asyncio.run(
        executor.execute_authorized(
            "fs.organize",
            {"source_path": str(src), "dest_path": str(dst)},
            task_id=task_record.id,
            step_id=step_record.id,
            approval_token=token.secret_token,
        )
    )
    assert isinstance(out2, _MoveFileOut)
    assert out2.moved is True
    assert len(handler_calls) == 2

    # Replay of same single-use ApprovalToken fails cleanly!
    with pytest.raises(SecurityGateError) as exc_replay:
        asyncio.run(
            executor.execute_authorized(
                "fs.organize",
                {"source_path": str(src), "dest_path": str(dst)},
                task_id=task_record.id,
                step_id=step_record.id,
                approval_token=token.secret_token,
            )
        )
    assert exc_replay.value.code == "approval_token_already_used"
    assert len(handler_calls) == 2

    # 4. Expired token fails after TTL elapses
    req_exp = manager.create_request(
        tool_name="fs.organize",
        risk_tier=RiskTier.GUI_AUTOMATION,
        arguments={"source_path": str(src), "dest_path": str(dst)},
        ttl_seconds=10.0,
    )
    tok_exp = manager.approve_request(req_exp.request_id, ttl_seconds=10.0)
    clock.now += 25.0
    with pytest.raises(SecurityGateError) as exc_expired:
        asyncio.run(
            executor.execute_authorized(
                "fs.organize",
                {"source_path": str(src), "dest_path": str(dst)},
                approval_token=tok_exp.secret_token,
            )
        )
    assert exc_expired.value.code == "approval_token_expired"

    # Audit log captured both blocked & executed events
    events, _ = audit_logger.list_events(limit=30)
    assert any(ev.outcome == ToolAuditOutcome.REJECTED_BLOCKED for ev in events)
    assert any(
        ev.outcome == ToolAuditOutcome.EXECUTED and ev.approval_token_id == token.token_id
        for ev in events
    )


def test_agent_approval_ws_broadcast_and_http_authorize_roundtrip(tmp_path: Path) -> None:
    workspace = tmp_path / "notes"
    workspace.mkdir(parents=True)
    cfg = EchoCoreConfig(data_dir=tmp_path / "echo_n2_http")
    db = SQLiteDatabase.from_config(cfg)
    db.run_migrations()

    registry = ToolRegistry()
    registry.register(
        ToolSpec(
            name="fs.organize",
            description="Move files inside Workspace",
            risk_tier=RiskTier.DESTRUCTIVE_EXTERNAL,
            input_model=_MoveFileArgs,
            output_model=_MoveFileOut,
        )
    )
    registry.register(
        ToolSpec(
            name="browser.open_url",
            description="Open allowlisted web docs",
            risk_tier=RiskTier.DESTRUCTIVE_EXTERNAL,
            input_model=_OpenUrlArgs,
            output_model=_OpenUrlOut,
        )
    )

    store = TaskStore(db)
    task = store.create_task(
        goal="Organize notes safely",
        steps=[
            TaskStepDraft(
                title="Move report",
                tool_name="fs.organize",
                tool_args={"source_path": "a.md", "dest_path": "b.md"},
                risk_tier=RiskTier.DESTRUCTIVE_EXTERNAL,
            )
        ],
    )
    step = task.steps[0]

    app = create_app(
        cfg,
        database=db,
        tool_registry=registry,
        security_policy=SecurityPolicyConfig(
            allowed_roots=(workspace,),
            allowed_domains=("docs.python.org",),
        ),
    )

    with TestClient(app) as client, client.websocket_connect("/v1/events") as ws:
        hello = ws.receive_json()
        assert hello["type"] == "system.connected"

        # 1. Path traversal blocked BEFORE creating any approval request
        bad_req = client.post(
            "/v1/agent/approval/request",
            json={
                "tool_name": "fs.organize",
                "arguments": {"source_path": "../../etc/passwd", "dest_path": "b.md"},
                "task_id": task.id,
                "step_id": step.id,
            },
        )
        assert bad_req.status_code == 403
        assert bad_req.json()["error"]["code"] == "path_outside_allowlist"

        # 2. Valid Tier 2 request updates task/step & pushes WS event
        good_req = client.post(
            "/v1/agent/approval/request",
            json={
                "tool_name": "fs.organize",
                "arguments": {"source_path": "a.md", "dest_path": "b.md"},
                "task_id": task.id,
                "step_id": step.id,
            },
        )
        assert good_req.status_code == 200
        req_body = good_req.json()
        assert req_body["status"] == "pending"
        assert req_body["risk_label"] == "Destructive/External"

        ws_event = ws.receive_json()
        assert ws_event["type"] == "agent.approval_requested"
        assert ws_event["payload"]["request_id"] == req_body["request_id"]
        assert ws_event["payload"]["tool_name"] == "fs.organize"
        assert len(ws_event["payload"]["target_paths"]) == 2

        updated_task = store.get_task(task.id)
        assert updated_task is not None
        assert updated_task.status is TaskStatus.AWAITING_APPROVAL
        assert updated_task.steps[0].status is TaskStepStatus.AWAITING_APPROVAL

        # 3. Unapproved authorize call rejected (403)
        unapproved_auth = client.post(
            "/v1/tools/authorize",
            json={
                "tool_name": "fs.organize",
                "arguments": {"source_path": "a.md", "dest_path": "b.md"},
                "task_id": task.id,
                "step_id": step.id,
            },
        )
        assert unapproved_auth.status_code == 403
        assert unapproved_auth.json()["error"]["code"] == "approval_required"

        # 4. User approves via /v1/agent/approve -> WS broadcasts resolution (without token secret)
        approved = client.post(
            "/v1/agent/approve",
            json={"request_id": req_body["request_id"], "approved": True},
        )
        assert approved.status_code == 200
        approve_body = approved.json()
        assert approve_body["approved"] is True
        secret_token = approve_body["approval_token"]
        assert isinstance(secret_token, str) and len(secret_token) > 20

        ws_resolved = ws.receive_json()
        assert ws_resolved["type"] == "agent.approval_resolved"
        assert ws_resolved["payload"]["approved"] is True
        assert "approval_token" not in ws_resolved["payload"]

        # 5. Authorize succeeds ONCE with single-use token, then rejects replay!
        ok_auth = client.post(
            "/v1/tools/authorize",
            json={
                "tool_name": "fs.organize",
                "arguments": {"source_path": "a.md", "dest_path": "b.md"},
                "task_id": task.id,
                "step_id": step.id,
                "approval_token": secret_token,
            },
        )
        assert ok_auth.status_code == 200
        assert ok_auth.json()["authorized"] is True
        assert ok_auth.json()["approval_token_id"] == approve_body["token_id"]

        replay_auth = client.post(
            "/v1/tools/authorize",
            json={
                "tool_name": "fs.organize",
                "arguments": {"source_path": "a.md", "dest_path": "b.md"},
                "task_id": task.id,
                "step_id": step.id,
                "approval_token": secret_token,
            },
        )
        assert replay_auth.status_code == 403
        assert replay_auth.json()["error"]["code"] == "approval_token_already_used"

        # 6. Domain allowlist checks via /v1/tools/authorize
        bad_domain = client.post(
            "/v1/tools/authorize",
            json={
                "tool_name": "browser.open_url",
                "arguments": {"url": "https://evil.example.org"},
            },
        )
        assert bad_domain.status_code == 403
        assert bad_domain.json()["error"]["code"] == "domain_not_allowlisted"
