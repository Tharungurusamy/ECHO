"""Tests for Milestone V2.7 (Self-Improving Skills + Multi-File Workspace Diff Loop)."""

from __future__ import annotations

import asyncio
import json
from collections.abc import AsyncIterator, Sequence
from pathlib import Path
from typing import Any

import pytest

from echo_core.agents import (
    ExecutionEngine,
    PlannedStep,
    Planner,
    PlannerError,
    Reporter,
    TaskManager,
    TaskStatus,
    TaskStore,
    Verifier,
)
from echo_core.cognitive import (
    ChatMessage,
    CognitiveRoutingConfig,
    LLMRequestConfig,
    LLMStreamChunk,
    ModelTierRouter,
    ProviderHealthReport,
    ProviderKind,
)
from echo_core.config import EchoCoreConfig
from echo_core.memory import MemoryRepository, ProceduralMemory
from echo_core.security import (
    ApprovalManager,
    GuardedToolExecutor,
    SecurityGate,
    SecurityPolicyConfig,
)
from echo_core.storage.sqlite import SQLiteDatabase
from echo_core.tools import ToolRegistry, register_builtin_tools
from echo_core.tools.project_builder import (
    compute_unified_diff_preview,
    gather_workspace_context_excerpts,
)


class _MultiEditStubProvider:
    provider_kind = ProviderKind.CUSTOM
    base_url = "http://echo.local"
    has_api_key = False

    def __init__(self, payload: dict[str, Any]) -> None:
        self._payload = payload
        self.calls = 0

    async def health(
        self,
        *,
        active_models: dict[str, str] | None = None,
        verify_network: bool = False,
    ) -> ProviderHealthReport:
        del active_models
        return ProviderHealthReport(
            provider=ProviderKind.CUSTOM,
            status="ready",
            configured=True,
            requires_api_key=False,
            has_api_key=False,
            base_url=self.base_url,
            active_models={},
            reachability="reachable" if verify_network else "unchecked",
        )

    async def stream_chat(
        self,
        messages: Sequence[ChatMessage],
        *,
        model: str,
        config: LLMRequestConfig | None = None,
    ) -> AsyncIterator[LLMStreamChunk]:
        self.calls += 1
        yield LLMStreamChunk(
            provider=ProviderKind.CUSTOM,
            model=model,
            delta_text=json.dumps(self._payload),
            done=False,
        )
        yield LLMStreamChunk(
            provider=ProviderKind.CUSTOM,
            model=model,
            delta_text="",
            done=True,
            finish_reason="stop",
        )


def _make_runtime(
    tmp_path: Path,
    *,
    llm_payload: dict[str, Any] | None = None,
    emitted_events: list[dict[str, Any]] | None = None,
) -> tuple[TaskManager, ProceduralMemory, SecurityGate, ApprovalManager, Path]:
    workspace = tmp_path / "workspace"
    workspace.mkdir(parents=True, exist_ok=True)
    cfg = EchoCoreConfig(data_dir=tmp_path / "echo")
    cfg.ensure_directories()
    db = SQLiteDatabase.from_config(cfg)
    db.run_migrations()
    repo = MemoryRepository(db)
    proc_mem = ProceduralMemory(repo)

    policy = SecurityPolicyConfig(allowed_roots=(workspace,))
    approval_mgr = ApprovalManager()
    gate = SecurityGate(policy=policy, approval_manager=approval_mgr)
    registry = ToolRegistry()
    register_builtin_tools(registry=registry, security_gate=gate, verifier=Verifier())
    executor = GuardedToolExecutor(registry=registry, security_gate=gate)
    task_store = TaskStore(db)

    router: ModelTierRouter | None = None
    if llm_payload is not None:
        router = ModelTierRouter(
            config=CognitiveRoutingConfig(
                provider=ProviderKind.CUSTOM,
                fast_model="qwen2.5:7b",
                reasoning_model="qwen2.5:14b",
            ),
            providers={ProviderKind.CUSTOM: _MultiEditStubProvider(llm_payload)},
        )

    async def _status_cb(payload: dict[str, Any]) -> None:
        if emitted_events is not None:
            emitted_events.append(payload)

    engine = ExecutionEngine(
        task_store=task_store,
        executor=executor,
        verifier=Verifier(),
        reporter=Reporter(),
        approval_timeout_seconds=5.0,
        status_callback=_status_cb,
    )
    planner = Planner(
        registry=registry,
        security_gate=gate,
        router=router,
        procedural_memory=proc_mem,
    )
    manager = TaskManager(
        planner=planner,
        task_store=task_store,
        engine=engine,
        procedural_memory=proc_mem,
    )
    return manager, proc_mem, gate, approval_mgr, workspace


def test_v2_7a_auto_saves_and_replays_procedural_skills_with_outcome_tracking(
    tmp_path: Path,
) -> None:
    manager, proc_mem, _gate, _approval, workspace = _make_runtime(tmp_path)
    note = workspace / "hello.txt"
    note.write_text("hello echo v2.7\n", encoding="utf-8")

    # 1) Completed 2-step read-only task auto-learns a structured ProceduralMemory skill.
    steps = [
        PlannedStep(
            title="List workspace files",
            tool_name="fs.list_tree",
            tool_args={"path": str(workspace), "max_depth": 2},
        ),
        PlannedStep(
            title="Read hello note",
            tool_name="fs.read_excerpt",
            tool_args={"path": str(note), "max_lines": 20},
        ),
    ]
    task1 = asyncio.run(
        manager.run_task(
            "Inspect hello workspace note",
            explicit_steps=steps,
        )
    )
    assert task1.status is TaskStatus.COMPLETED
    learned = proc_mem.list_procedures(limit=10)
    assert len(learned) == 1
    assert learned[0].source == "auto_learned_skill"
    assert learned[0].success_count == 1
    assert learned[0].failure_count == 0

    # 2) Re-running matching goal replays directly from ProceduralMemory without LLM router.
    task2 = asyncio.run(manager.run_task("Inspect hello workspace note"))
    assert task2.status is TaskStatus.COMPLETED
    assert task2.metadata.get("matched_procedure_id") == learned[0].id
    refreshed = proc_mem.get_procedure(learned[0].id)
    assert refreshed is not None
    assert refreshed.success_count == 2

    # 3) Secret goal text is never saved into ProceduralMemory.
    task_secret = asyncio.run(
        manager.run_task(
            f"Inspect workspace using {'sk-proj'}-{'1234567890abcdefghijklmnop'}",
            explicit_steps=steps,
        )
    )
    assert task_secret.status is TaskStatus.COMPLETED
    assert len(proc_mem.list_procedures(limit=10)) == 1


def test_v2_7b_workspace_multi_file_edit_diff_preview_and_verification(
    tmp_path: Path,
) -> None:
    emitted: list[dict[str, Any]] = []
    llm_payload = {
        "edits": [
            {
                "relative_path": "calc.py",
                "content": "def add(a: int, b: int) -> int:\n    return a + b + 0\n",
            },
            {
                "relative_path": "test_calc.py",
                "content": (
                    "import pathlib, sys\n"
                    "sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))\n"
                    "from calc import add\n\n"
                    "assert add(2, 3) == 5\n"
                    "print('CALC_OK')\n"
                ),
            },
        ],
        "verify_entry": "test_calc.py",
    }
    manager, _proc_mem, gate, _approval_mgr, workspace = _make_runtime(
        tmp_path,
        llm_payload=llm_payload,
        emitted_events=emitted,
    )
    (workspace / "calc.py").write_text(
        "def add(a: int, b: int) -> int:\n    return a - b\n",
        encoding="utf-8",
    )
    (workspace / "test_calc.py").write_text(
        "from calc import add\n\nassert add(2, 3) == 5\n",
        encoding="utf-8",
    )
    hidden_dot = workspace / ".env"
    hidden_dot.write_text("SECRET=1\n", encoding="utf-8")

    excerpts = gather_workspace_context_excerpts(
        workspace, "fix add in calc", security_gate=gate
    )
    assert all(p.name != ".env" for p, _ in excerpts)
    assert {p.name for p, _ in excerpts} == {"calc.py", "test_calc.py"}

    diff = compute_unified_diff_preview("a\nb\n", "a\nc\n", "calc.py")
    assert "-b" in diff and "+c" in diff

    async def _run_with_live_approval() -> Any:
        task, plan = await manager.submit_and_plan(
            f"Workspace edit {workspace}: fix add bug and print CALC_OK"
        )
        assert len(plan.steps) == 3  # 2 fs.write_file + 1 code.run verify_entry
        assert plan.steps[0].tool_name == "fs.write_file"
        assert plan.steps[2].tool_name == "code.run"

        bg = manager.start_background_task(task, plan)
        seen_diff = ""
        resolved_ids: set[str] = set()
        for _ in range(80):
            if bg.done():
                break
            for evt in list(emitted):
                ap = evt.get("approval_request")
                if isinstance(ap, dict) and ap["request_id"] not in resolved_ids:
                    resolved_ids.add(ap["request_id"])
                    if not seen_diff:
                        seen_diff = str(
                            ap["arguments_summary"].get("diff_preview") or ""
                        )
                    decision = gate.approval_manager.approve_request(ap["request_id"])
                    manager.notify_approval_decision(
                        ap["request_id"],
                        approved=True,
                        approval_token=decision.secret_token,
                    )
            await asyncio.sleep(0.02)
        final_task = await bg
        return final_task, seen_diff

    final_task, seen_diff = asyncio.run(_run_with_live_approval())
    assert final_task.status is TaskStatus.COMPLETED
    assert "--- a/calc.py" in seen_diff
    assert "+    return a + b + 0" in seen_diff
    assert "CALC_OK" in str(final_task.steps[2].output.get("stdout", ""))


def test_v2_7b_rejects_traversal_workspace_edits(tmp_path: Path) -> None:
    llm_payload = {
        "edits": [{"relative_path": "../escape.py", "content": "print(1)\n"}],
        "verify_entry": None,
    }
    manager, _proc_mem, _gate, _approval_mgr, workspace = _make_runtime(
        tmp_path, llm_payload=llm_payload
    )
    (workspace / "app.py").write_text("print('hi')\n", encoding="utf-8")

    with pytest.raises(PlannerError) as exc_info:
        asyncio.run(manager.run_task(f"Workspace edit {workspace}: escape parent"))
    assert exc_info.value.code == "invalid_workspace_edit"
