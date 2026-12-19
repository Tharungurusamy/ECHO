"""Tests for Stage V2.6A: expanded replay collector & continual history API."""

from __future__ import annotations

import asyncio
import tempfile
from pathlib import Path
from typing import Any

import httpx
from fastapi import FastAPI
from httpx import ASGITransport

from echo_core.agents.store import TaskStore
from echo_core.agents.types import TaskStatus, TaskStepDraft, TaskStepStatus
from echo_core.config import EchoCoreConfig
from echo_core.learning.continual import ContinualLearningCoordinator
from echo_core.security.gate import SecurityPolicyConfig
from echo_core.server.app import create_app
from echo_core.storage.sqlite import SQLiteDatabase


def _run(coro: Any) -> Any:
    return asyncio.run(coro)


def _insert_completed_task(
    store: TaskStore,
    *,
    goal: str,
    tool_name: str,
    tool_args: dict[str, Any],
) -> None:
    task = store.create_task(
        goal=goal,
        steps=[
            TaskStepDraft(
                title=f"Run {tool_name}",
                tool_name=tool_name,
                tool_args=tool_args,
            )
        ],
    )
    store.transition_step(task.steps[0].id, TaskStepStatus.RUNNING)
    store.transition_step(task.steps[0].id, TaskStepStatus.COMPLETED)
    store.transition_task(task.id, TaskStatus.RUNNING)
    store.transition_task(task.id, TaskStatus.VERIFYING)
    store.transition_task(task.id, TaskStatus.COMPLETED)


def test_v26_expanded_replay_harvesting_secret_filter_and_history_api() -> None:
    async def scenario() -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            data_dir = root / "data"
            desktop = root / "Desktop"
            desktop.mkdir(parents=True)

            config = EchoCoreConfig(
                data_dir=data_dir,
                socket_path=data_dir / "run" / "echo.sock",
                pid_file=data_dir / "run" / "echo.pid",
                log_dir=data_dir / "logs",
            )
            db = SQLiteDatabase.from_config(config)
            db.run_migrations()
            store = TaskStore(db)

            # Populate completed V2.2B-V2.5 tool tasks + one secret-bearing task that must skip.
            _insert_completed_task(
                store,
                goal="Search Wikipedia for Ada Lovelace",
                tool_name="web.wikipedia",
                tool_args={"query": "Ada Lovelace"},
            )
            _insert_completed_task(
                store,
                goal="List Desktop EchoProjects tree",
                tool_name="fs.list_tree",
                tool_args={"path": str(desktop / "EchoProjects")},
            )
            _insert_completed_task(
                store,
                goal="Create a Snake game on Desktop",
                tool_name="project.create",
                tool_args={"directory": str(desktop / "EchoProjects" / "snake")},
            )
            _insert_completed_task(
                store,
                goal="Edit Desktop main.py: add logging",
                tool_name="fs.write_file",
                tool_args={"path": str(desktop / "main.py")},
            )
            _insert_completed_task(
                store,
                goal="Run hello.py in sandbox",
                tool_name="code.run",
                tool_args={"path": str(desktop / "hello.py")},
            )
            _insert_completed_task(
                store,
                goal="Search Desktop for sk-proj-MustNeverReplay1234567890",
                tool_name="fs.search",
                tool_args={"root": str(desktop)},
            )

            coordinator = ContinualLearningCoordinator(config=config, database=db)
            samples = coordinator._collect_router_replay_samples()
            utterances = {s.utterance: s for s in samples}
            assert len(samples) == 5
            assert utterances["Search Wikipedia for Ada Lovelace"].intent == "rag_knowledge_query"
            assert utterances["List Desktop EchoProjects tree"].intent == "fs_search"
            assert utterances["List Desktop EchoProjects tree"].root_hint == "desktop"
            assert utterances["Create a Snake game on Desktop"].intent == "general_chat"
            assert utterances["Run hello.py in sandbox"].intent == "general_chat"
            assert all("sk-proj-" not in s.utterance for s in samples)

            app: FastAPI = create_app(
                config,
                database=db,
                security_policy=SecurityPolicyConfig(allowed_roots=(desktop,)),
            )

            async with (
                app.router.lifespan_context(app),
                httpx.AsyncClient(
                    transport=ASGITransport(app=app),
                    base_url="http://echo.local",
                ) as client,
            ):
                # 1. Before first cycle: pending samples >= 5 and ready_for_auto_cycle == True.
                hist_before = await client.get("/v1/dl/continual/history")
                assert hist_before.status_code == 200
                before_body = hist_before.json()
                assert before_body["pending_router_replay_samples"] == 5
                assert before_body["ready_for_auto_cycle"] is True
                assert before_body["total_cycles"] == 0

                # 2. Trigger one non-fine-tune cycle and verify ledger + cooldown.
                run_resp = await client.post(
                    "/v1/dl/continual/run",
                    json={"fine_tune_router": False, "epochs": 1},
                )
                assert run_resp.status_code == 200

                hist_after = await client.get("/v1/dl/continual/history")
                assert hist_after.status_code == 200
                after_body = hist_after.json()
                assert after_body["total_cycles"] == 1
                assert after_body["last_cycle_at"] is not None
                assert after_body["cooldown_remaining_seconds"] > 0.0
                assert after_body["ready_for_auto_cycle"] is False
                assert after_body["history"][0]["replay_samples"] == 5

    _run(scenario())
