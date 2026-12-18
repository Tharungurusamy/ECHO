"""Tests for Stage V2.5A: AI-assisted file editing with SecurityGate & ApprovalSheet."""

from __future__ import annotations

import asyncio
import json
import tempfile
from pathlib import Path
from typing import Any

import httpx
from fastapi import FastAPI
from httpx import ASGITransport

from echo_core.cognitive.router import ModelTierRouter
from echo_core.cognitive.types import ProviderKind
from echo_core.config import EchoCoreConfig
from echo_core.security.gate import SecurityPolicyConfig
from echo_core.server.app import create_app
from echo_core.tools.project_builder import strip_outer_code_fences


def _run(coro: Any) -> Any:
    return asyncio.run(coro)


def _make_test_app(
    *,
    desktop_dir: Path,
    data_dir: Path,
    reply_text: str,
) -> tuple[FastAPI, list[str]]:
    seen_prompts: list[str] = []

    def handler(request: httpx.Request) -> httpx.Response:
        payload = json.loads(request.content.decode("utf-8"))
        messages = payload.get("messages") or []
        if messages:
            seen_prompts.append(str(messages[-1].get("content") or ""))
        chunk_obj = {
            "model": "qwen2.5:7b",
            "choices": [{"delta": {"content": reply_text}, "finish_reason": "stop"}],
        }
        sse = f"data: {json.dumps(chunk_obj)}\n\ndata: [DONE]\n\n"
        return httpx.Response(
            status_code=200,
            headers={"content-type": "text/event-stream"},
            content=sse.encode("utf-8"),
        )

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
    router = ModelTierRouter(transport=httpx.MockTransport(handler))
    router.configure(provider=ProviderKind.OLLAMA_LOCAL)
    return create_app(config, cognitive_router=router, security_policy=policy), seen_prompts


def test_strip_outer_code_fences_cleans_markdown_wrappers() -> None:
    fenced = "```html\n<!doctype html>\n<h1>Snake V2</h1>\n```"
    assert strip_outer_code_fences(fenced) == "<!doctype html>\n<h1>Snake V2</h1>"
    plain = "print('plain')"
    assert strip_outer_code_fences(plain) == "print('plain')"


def test_v25_ai_file_edit_approval_and_security_containment() -> None:
    async def scenario() -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            desktop = root / "Desktop"
            project_dir = desktop / "EchoProjects" / "snake-demo"
            project_dir.mkdir(parents=True)
            data_dir = root / "data"

            index_html = project_dir / "index.html"
            index_html.write_text("<h1>Snake V1</h1>\n", encoding="utf-8")
            outside_file = root / "outside.html"
            outside_file.write_text("<h1>Outside</h1>\n", encoding="utf-8")

            updated_html = "```html\n<h1>Snake V2 — Dark Mode</h1>\n```"
            app, seen_prompts = _make_test_app(
                desktop_dir=desktop,
                data_dir=data_dir,
                reply_text=updated_html,
            )

            async with (
                app.router.lifespan_context(app),
                httpx.AsyncClient(
                    transport=ASGITransport(app=app),
                    base_url="http://echo.local",
                ) as client,
            ):
                # 1. Start AI edit task -> pauses in awaiting_approval (Tier 2 fs.write_file).
                run_resp = await client.post(
                    "/v1/agent/run",
                    json={
                        "goal": f"Edit {index_html}: add Dark Mode heading",
                        "wait_for_completion": False,
                    },
                )
                assert run_resp.status_code == 200
                task_id = run_resp.json()["id"]
                assert len(seen_prompts) == 1
                assert "Snake V1" in seen_prompts[0]

                # File on disk must NOT change prior to human ApprovalSheet confirmation.
                assert index_html.read_text(encoding="utf-8") == "<h1>Snake V1</h1>\n"

                # Approve pending request.
                for _ in range(40):
                    app_resp = await client.get("/v1/agent/approvals")
                    pending = [
                        req for req in app_resp.json()["requests"] if req["task_id"] == task_id
                    ]
                    if pending:
                        assert pending[0]["tool_name"] == "fs.write_file"
                        await client.post(
                            "/v1/agent/approve",
                            json={
                                "request_id": pending[0]["request_id"],
                                "approved": True,
                                "reason": "v25_test",
                            },
                        )
                        break
                    await asyncio.sleep(0.025)

                final_body: dict[str, Any] | None = None
                for _ in range(60):
                    status_resp = await client.get(f"/v1/agent/tasks/{task_id}")
                    body = status_resp.json()
                    if body["status"] in {"completed", "failed", "cancelled"}:
                        final_body = body
                        break
                    await asyncio.sleep(0.04)

                assert final_body is not None
                assert final_body["status"] == "completed"
                assert index_html.read_text(encoding="utf-8") == "<h1>Snake V2 — Dark Mode</h1>"

                # 2. Outside-allowlist edit path is blocked cleanly with 403 before touching LLM.
                bad_resp = await client.post(
                    "/v1/agent/run",
                    json={
                        "goal": f"Edit {outside_file}: inject",
                        "wait_for_completion": False,
                    },
                )
                assert bad_resp.status_code == 403
                assert len(seen_prompts) == 1

    _run(scenario())
