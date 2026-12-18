"""Stage V2.2C tests: fs.write_file, project.create, ApprovalGate, and auto-launch."""

from __future__ import annotations

import asyncio
from pathlib import Path
from typing import Any

import httpx
import pytest
from httpx import ASGITransport

from echo_core.config import EchoCoreConfig
from echo_core.security import SecurityGate, SecurityPolicyConfig
from echo_core.security.gate import SecurityGateError
from echo_core.server import create_app
from echo_core.tools import ToolRegistry, register_builtin_tools
from echo_core.tools.project_builder import (
    detect_project_build_goal,
    validate_safe_relative_path,
)


def test_detect_project_build_goal_distinguishes_commands_from_questions() -> None:
    snake = detect_project_build_goal("Create a Snake game on Desktop")
    assert snake is not None
    assert snake.slug == "snake-game"
    assert snake.root_hint == "Desktop"

    calc = detect_project_build_goal("can you please build a calculator app in Documents")
    assert calc is not None
    assert calc.root_hint == "Documents"

    assert detect_project_build_goal("How do I create a snake game in Python?") is None
    assert detect_project_build_goal("Explain how to build a web app") is None
    assert detect_project_build_goal("Open WhatsApp") is None


def test_project_builder_blocks_unsafe_paths_extensions_and_symlinks(tmp_path: Path) -> None:
    fake_home = tmp_path / "home"
    desktop = fake_home / "Desktop"
    outside = tmp_path / "outside"
    desktop.mkdir(parents=True)
    outside.mkdir(parents=True)

    policy = SecurityPolicyConfig(allowed_roots=(desktop,))
    gate = SecurityGate(policy=policy)
    registry = ToolRegistry()
    register_builtin_tools(registry=registry, security_gate=gate)

    for bad_rel in (
        "/etc/passwd.txt",
        "../secret.html",
        ".hidden.html",
        "bin/run.sh",
        "payload.app",
    ):
        with pytest.raises(ValueError):
            validate_safe_relative_path(bad_rel)

    escape_call = registry.validate_call(
        "fs.write_file",
        {"path": str(outside / "evil.html"), "content": "<h1>hi</h1>"},
    )
    with pytest.raises(SecurityGateError):
        gate.inspect_and_check_containment(escape_call)

    bad_ext_call = registry.validate_call(
        "fs.write_file",
        {"path": str(desktop / "script.sh"), "content": "echo hi"},
    )
    req = gate.approval_manager.create_request(
        task_id="t1",
        step_id="s1",
        tool_name="fs.write_file",
        risk_tier=bad_ext_call.spec.risk_tier,
        arguments=bad_ext_call.validated_input.model_dump(),
    )
    token = gate.approval_manager.approve_request(req.request_id)

    # Without an ApprovalToken direct execution is always blocked.
    with pytest.raises(SecurityGateError, match="requires human approval"):
        gate.authorize_call(bad_ext_call, task_id="t1", step_id="s1")

    # Even with an explicit token, unsafe script extensions are blocked cleanly in handler.
    executor = gate
    assert executor.authorize_call(
        bad_ext_call,
        task_id="t1",
        step_id="s1",
        approval_token=token.secret_token,
    )
    with pytest.raises(SecurityGateError, match="safe text allowlist"):
        asyncio.run(bad_ext_call.spec.handler(bad_ext_call.validated_input))


def test_create_snake_game_project_requires_approval_creates_files_and_launches(
    tmp_path: Path,
) -> None:
    async def _run() -> None:
        fake_home = tmp_path / "home"
        desktop = fake_home / "Desktop"
        desktop.mkdir(parents=True)
        launched_targets: list[Path] = []

        def _record_launch(path: Path) -> bool:
            launched_targets.append(path)
            return True

        config = EchoCoreConfig(
            data_dir=tmp_path / "echo_v22c_data",
            log_level="INFO",
        )
        policy = SecurityPolicyConfig.default_desktop(home=fake_home)
        app = create_app(
            config,
            security_policy=policy,
            file_launcher=_record_launch,
        )

        async with (
            app.router.lifespan_context(app),
            httpx.AsyncClient(
                transport=ASGITransport(app=app),
                base_url="http://echo.local",
            ) as client,
        ):
            # Submit asynchronous project creation task (Tier 2 pauses for human ApprovalSheet).
            start_resp = await client.post(
                "/v1/agent/run",
                json={
                    "goal": "Create a Snake game on Desktop",
                    "wait_for_completion": False,
                },
            )
            assert start_resp.status_code == 200
            started = start_resp.json()
            task_id = started["id"]

            pending_req: dict[str, Any] | None = None
            for _ in range(40):
                await asyncio.sleep(0.05)
                pending = app.state.approval_manager.list_pending_requests()
                if pending:
                    pending_req = {
                        "request_id": pending[0].request_id,
                        "tool": pending[0].tool_name,
                    }
                    break
            assert pending_req is not None
            assert pending_req["tool"] == "project.create"

            # Before approval: zero project files have been written on disk.
            target_dir = desktop / "EchoProjects" / "snake-game"
            assert not target_dir.exists()

            approve_resp = await client.post(
                "/v1/agent/approve",
                json={"request_id": pending_req["request_id"], "approved": True},
            )
            assert approve_resp.status_code == 200

            final_task: dict[str, Any] | None = None
            for _ in range(40):
                await asyncio.sleep(0.05)
                poll = await client.get(f"/v1/agent/tasks/{task_id}")
                assert poll.status_code == 200
                body = poll.json()
                if body["status"] in {"completed", "failed", "cancelled"}:
                    final_task = body
                    break

            assert final_task is not None
            assert final_task["status"] == "completed"
            index_file = target_dir / "index.html"
            readme_file = target_dir / "README.md"
            assert index_file.is_file()
            assert readme_file.is_file()
            assert "<canvas" in index_file.read_text(encoding="utf-8")
            assert launched_targets == [index_file]
            assert "index.html" in (final_task["result_summary"] or "")

    asyncio.run(_run())
