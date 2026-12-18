"""Tests for Stage V2.4A: sandboxed code.run, fs.list_tree, and workspace editing."""

from __future__ import annotations

import asyncio
import os
import tempfile
from pathlib import Path
from typing import Any

import httpx
from fastapi import FastAPI
from httpx import ASGITransport

from echo_core.config import EchoCoreConfig
from echo_core.security.gate import SecurityGate, SecurityPolicyConfig
from echo_core.server.app import create_app
from echo_core.tools import ToolRegistry, register_builtin_tools


def _run(coro: Any) -> Any:
    return asyncio.run(coro)


def _configure_test_app(
    *,
    desktop_dir: Path,
    data_dir: Path,
) -> FastAPI:
    config = EchoCoreConfig(
        data_dir=data_dir,
        socket_path=data_dir / "run" / "echo.sock",
        pid_file=data_dir / "run" / "echo.pid",
        log_dir=data_dir / "logs",
    )
    policy = SecurityPolicyConfig(
        allowed_roots=(desktop_dir,),
        allowed_domains=("en.wikipedia.org",),
    )
    return create_app(config, security_policy=policy)


def test_v24_code_run_sandbox_isolation_timeout_and_security() -> None:
    async def scenario() -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            desktop = root / "Desktop"
            project_dir = desktop / "EchoProjects" / "demo-py"
            project_dir.mkdir(parents=True)
            data_dir = root / "data"

            script_ok = project_dir / "hello.py"
            script_ok.write_text(
                "import os\n"
                "print('hello-v24')\n"
                "print('env_key=' + os.environ.get('OPENAI_API_KEY', 'NONE'))\n",
                encoding="utf-8",
            )
            script_err = project_dir / "broken.py"
            script_err.write_text(
                "import sys\n"
                "print('partial-out')\n"
                "print('boom-err', file=sys.stderr)\n"
                "sys.exit(2)\n",
                encoding="utf-8",
            )
            script_slow = project_dir / "slow.py"
            script_slow.write_text("import time\ntime.sleep(5)\n", encoding="utf-8")
            bad_sh = project_dir / "bad.sh"
            bad_sh.write_text("echo nope\n", encoding="utf-8")
            dot_py = project_dir / ".hidden.py"
            dot_py.write_text("print('hidden')\n", encoding="utf-8")
            outside = root / "outside.py"
            outside.write_text("print('escape')\n", encoding="utf-8")
            symlink_py = project_dir / "link.py"
            symlink_py.symlink_to(script_ok)

            app = _configure_test_app(desktop_dir=desktop, data_dir=data_dir)
            previous_key = os.environ.get("OPENAI_API_KEY")
            os.environ["OPENAI_API_KEY"] = "sk-test-must-not-leak-into-runner"
            try:
                async with (
                    app.router.lifespan_context(app),
                    httpx.AsyncClient(
                        transport=ASGITransport(app=app),
                        base_url="http://echo.local",
                    ) as client,
                ):
                    # 1. Confirm fs.list_tree skips dotfiles & symlinks cleanly.
                    tree_resp = await client.post(
                        "/v1/agent/run",
                        json={
                            "goal": "List workspace files",
                            "steps": [
                                {
                                    "title": "List EchoProjects tree",
                                    "tool_name": "fs.list_tree",
                                    "tool_args": {"path": str(project_dir)},
                                    "expected_output_keys": ["items"],
                                }
                            ],
                            "wait_for_completion": True,
                        },
                    )
                    assert tree_resp.status_code == 200
                    tree_data = tree_resp.json()
                    assert tree_data["status"] == "completed"
                    listed_names = {
                        item["name"] for item in tree_data["steps"][0]["output"]["items"]
                    }
                    assert "hello.py" in listed_names
                    assert ".hidden.py" not in listed_names
                    assert "link.py" not in listed_names

                    async def _approve_and_wait(task_id: str) -> dict[str, Any]:
                        for _ in range(40):
                            approvals_resp = await client.get("/v1/agent/approvals")
                            pending = [
                                req
                                for req in approvals_resp.json()["requests"]
                                if req["task_id"] == task_id
                            ]
                            if pending:
                                await client.post(
                                    "/v1/agent/approve",
                                    json={
                                        "request_id": pending[0]["request_id"],
                                        "approved": True,
                                        "reason": "test_approved",
                                    },
                                )
                                break
                            await asyncio.sleep(0.025)

                        for _ in range(60):
                            task_resp = await client.get(f"/v1/agent/tasks/{task_id}")
                            body = task_resp.json()
                            if body["status"] in {"completed", "failed", "cancelled"}:
                                return body
                            await asyncio.sleep(0.05)
                        raise AssertionError("code.run task did not finish in time")

                    async def _run_with_approval(
                        script_path: Path, **extra_args: Any
                    ) -> dict[str, Any]:
                        start_resp = await client.post(
                            "/v1/agent/run",
                            json={
                                "goal": f"Run {script_path.name}",
                                "steps": [
                                    {
                                        "title": f"Execute {script_path.name}",
                                        "tool_name": "code.run",
                                        "tool_args": {"path": str(script_path), **extra_args},
                                        "expected_output_keys": ["exit_code"],
                                    }
                                ],
                                "wait_for_completion": False,
                            },
                        )
                        assert start_resp.status_code == 200
                        return await _approve_and_wait(start_resp.json()["id"])

                    ok_task = await _run_with_approval(script_ok)
                    assert ok_task["status"] == "completed"
                    ok_out = ok_task["steps"][0]["output"]
                    assert ok_out["exit_code"] == 0
                    assert ok_out["interpreter"] == "python3"
                    assert "hello-v24" in ok_out["stdout"]
                    assert "env_key=NONE" in ok_out["stdout"]
                    assert "sk-test-must-not-leak-into-runner" not in ok_out["stdout"]

                    # 3. Non-zero exit captures exit_code=2 & stderr cleanly without crashing.
                    err_task = await _run_with_approval(script_err)
                    assert err_task["status"] == "completed"
                    err_out = err_task["steps"][0]["output"]
                    assert err_out["exit_code"] == 2
                    assert "partial-out" in err_out["stdout"]
                    assert "boom-err" in err_out["stderr"]

                    # 4. Timeout kills runaway script cleanly.
                    slow_task = await _run_with_approval(script_slow, timeout_seconds=1.0)
                    assert slow_task["status"] == "completed"
                    slow_out = slow_task["steps"][0]["output"]
                    assert slow_out["timed_out"] is True
                    assert "timed out" in slow_out["stderr"].lower()

                    # 5. Reject outside paths, shell scripts, and hidden dotfiles.
                    for bad_path in (outside, bad_sh, dot_py):
                        rej_resp = await client.post(
                            "/v1/agent/run",
                            json={
                                "goal": f"Reject {bad_path.name}",
                                "steps": [
                                    {
                                        "title": "Blocked run",
                                        "tool_name": "code.run",
                                        "tool_args": {"path": str(bad_path)},
                                    }
                                ],
                                "wait_for_completion": False,
                            },
                        )
                        if rej_resp.status_code == 200:
                            bad_res = await _approve_and_wait(rej_resp.json()["id"])
                            assert bad_res["status"] == "failed"
                        else:
                            assert rej_resp.status_code in {403, 422}

                    # Also ensure ToolRegistry count = 13 cleanly.
                    reg = ToolRegistry()
                    gate = SecurityGate(SecurityPolicyConfig(allowed_roots=(desktop,)))
                    assert len(register_builtin_tools(registry=reg, security_gate=gate)) == 13
            finally:
                if previous_key is None:
                    os.environ.pop("OPENAI_API_KEY", None)
                else:
                    os.environ["OPENAI_API_KEY"] = previous_key

    _run(scenario())
