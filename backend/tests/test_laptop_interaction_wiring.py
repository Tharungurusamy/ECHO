"""Tests for desktop runtime SecurityPolicyConfig, Planner JSON extraction, and Reporter output."""

from __future__ import annotations

import asyncio
from pathlib import Path

import pytest

from echo_core.agents.planner import Planner, PlannerError
from echo_core.agents.reporter import Reporter
from echo_core.agents.types import TaskRecord, TaskStatus, TaskStepRecord, TaskStepStatus
from echo_core.security.gate import PathContainmentError, SecurityGate, SecurityPolicyConfig
from echo_core.tools.builtin import register_builtin_tools
from echo_core.tools.registry import ToolRegistry
from echo_core.tools.types import RiskTier


def test_default_desktop_security_policy_allows_user_folders_and_blocks_sensitive_paths(
    tmp_path: Path,
) -> None:
    fake_home = tmp_path / "home"
    desktop = fake_home / "Desktop"
    docs = fake_home / "Documents"
    downloads = fake_home / "Downloads"
    ssh_dir = fake_home / ".ssh"
    for folder in (desktop, docs, downloads, ssh_dir):
        folder.mkdir(parents=True)
    secret = ssh_dir / "id_rsa"
    secret.write_text("PRIVATE", encoding="utf-8")

    policy = SecurityPolicyConfig.default_desktop(home=fake_home)
    gate = SecurityGate(policy=policy)

    assert gate.validate_path(str(desktop / "notes.txt")) == (desktop / "notes.txt").resolve()
    assert gate.validate_path(str(downloads / "file.pdf")) == (downloads / "file.pdf").resolve()
    assert gate.validate_url("https://github.com/ollama/ollama").startswith("https://github.com")

    with pytest.raises(PathContainmentError):
        gate.validate_path(str(secret))
    with pytest.raises(PathContainmentError):
        gate.validate_path("/etc/passwd")
    with pytest.raises(Exception):
        gate.validate_url("http://169.254.169.254/latest/meta-data")


def test_planner_extracts_prose_wrapped_json_and_reporter_formats_step_highlights() -> None:
    planner = Planner(registry=ToolRegistry(), security_gate=SecurityGate())
    wrapped = (
        "Sure! Here is the plan:\n"
        '{"rationale": "Open Notes", "steps": ['
        '{"title": "Open Notes app", "tool_name": "app.open", '
        '"tool_args": {"app_name": "Notes"}, "expected_output_keys": []}'
        "]}\nLet me know if needed."
    )
    steps, rationale = planner._parse_llm_plan(wrapped)
    assert rationale == "Open Notes"
    assert len(steps) == 1
    assert steps[0].tool_name == "app.open"

    now = "2026-12-16T23:25:00Z"
    task = TaskRecord(
        id="t1",
        goal="Search Desktop and open Notes",
        status=TaskStatus.COMPLETED,
        current_step_index=2,
        error_message=None,
        result_summary=None,
        metadata={},
        created_at=now,
        updated_at=now,
        completed_at=now,
        steps=(
            TaskStepRecord(
                id="s1",
                task_id="t1",
                step_index=0,
                title="Search Desktop",
                tool_name="fs.search",
                tool_args={"root": "/Users/tharun/Desktop"},
                risk_tier=RiskTier.READ_ONLY,
                status=TaskStepStatus.COMPLETED,
                output={"matches": ["/Users/tharun/Desktop/todo.txt"]},
                error_message=None,
                created_at=now,
                updated_at=now,
            ),
            TaskStepRecord(
                id="s2",
                task_id="t1",
                step_index=1,
                title="Open Notes",
                tool_name="app.open",
                tool_args={"app_name": "Notes"},
                risk_tier=RiskTier.DESTRUCTIVE_EXTERNAL,
                status=TaskStepStatus.COMPLETED,
                output={"app_name": "Notes"},
                error_message=None,
                created_at=now,
                updated_at=now,
            ),
        ),
    )
    report = Reporter().build_report(task)
    assert "2/2 steps verified cleanly" in report.summary
    assert "Found 1 file(s): todo.txt" in report.summary
    assert "Opened Notes" in report.summary


def test_fs_search_skips_macos_hidden_dotfiles_unless_explicitly_requested(tmp_path: Path) -> None:
    desktop = tmp_path / "home" / "Desktop"
    desktop.mkdir(parents=True)
    (desktop / ".DS_Store").write_bytes(b"\x00\x01")
    (desktop / ".localized").write_text("", encoding="utf-8")
    (desktop / "notes.txt").write_text("hello", encoding="utf-8")

    gate = SecurityGate(policy=SecurityPolicyConfig.default_desktop(home=tmp_path / "home"))
    registry = ToolRegistry()
    register_builtin_tools(registry=registry, security_gate=gate)

    fs_search = registry.get("fs.search")
    default_call = registry.validate_call("fs.search", {"root": str(desktop), "pattern": "*"})
    default_res = fs_search.handler(default_call.validated_input)
    assert [Path(p).name for p in default_res.matches] == ["notes.txt"]

    dotfile_call = registry.validate_call("fs.search", {"root": str(desktop), "pattern": ".*"})
    dotfile_res = fs_search.handler(dotfile_call.validated_input)
    assert sorted(Path(p).name for p in dotfile_res.matches) == [".DS_Store", ".localized"]


def test_planner_resolves_app_typo_directly_and_blocks_terminal(tmp_path: Path) -> None:
    gate = SecurityGate(policy=SecurityPolicyConfig.default_desktop(home=tmp_path))
    registry = ToolRegistry()
    register_builtin_tools(registry=registry, security_gate=gate)

    planner = Planner(registry=registry, security_gate=gate)
    plan = asyncio.run(planner.build_plan("open whatsap"))
    assert len(plan.steps) == 1
    assert plan.steps[0].tool_name == "app.open"
    assert plan.steps[0].tool_args["app_name"] == "WhatsApp"

    # Terminal stays excluded from direct app resolution (fails before any router call).
    with pytest.raises(PlannerError, match="Cognitive router is unavailable") as exc_info:
        asyncio.run(planner.build_plan("open Terminal"))
    assert exc_info.value.code == "planner_unconfigured"


def test_agent_run_returns_503_envelope_when_llm_provider_offline(tmp_path: Path) -> None:
    import httpx
    from fastapi.testclient import TestClient

    from echo_core.cognitive.router import ModelTierRouter
    from echo_core.cognitive.types import ProviderKind
    from echo_core.config import EchoCoreConfig
    from echo_core.server.app import create_app

    def offline_handler(_request: httpx.Request) -> httpx.Response:
        raise httpx.ConnectError("Connection refused (Ollama offline)")

    router = ModelTierRouter(transport=httpx.MockTransport(offline_handler))
    router.configure(provider=ProviderKind.OLLAMA_LOCAL)
    cfg = EchoCoreConfig(data_dir=tmp_path / "agent_503_data")
    app = create_app(cfg, cognitive_router=router)

    with TestClient(app) as client:
        resp = client.post(
            "/v1/agent/run",
            json={"goal": "organize some custom workflow please", "wait_for_completion": True},
        )
        assert resp.status_code == 503
        body = resp.json()
        assert "ollama_local" in body["error"]["message"]
        assert "Settings" in body["error"]["message"]
