"""Multi-step `ExecutionEngine` and `TaskManager` with approval & cancel support (`N3`)."""

from __future__ import annotations

import asyncio
from collections.abc import Awaitable, Callable, Mapping, Sequence
from contextlib import suppress
from dataclasses import dataclass
from pathlib import Path
from typing import Any

from echo_core.agents.planner import PlannedStep, Planner, TaskPlan
from echo_core.agents.reporter import Reporter
from echo_core.agents.state_machine import TaskStateMachine
from echo_core.agents.store import TaskNotFoundError, TaskStore
from echo_core.agents.types import TaskRecord, TaskStatus, TaskStepDraft, TaskStepStatus
from echo_core.agents.verifier import Verifier
from echo_core.cognitive.types import ModelTier
from echo_core.logging_utils import redact_secrets
from echo_core.memory.procedural import ProceduralMemory
from echo_core.memory.types import ProceduralMemoryRecord
from echo_core.security.approval import ApprovalDecisionError
from echo_core.security.gate import GuardedToolExecutor
from echo_core.tools.project_builder import compute_unified_diff_preview
from echo_core.tools.types import RiskTier

StatusEventCallback = Callable[[dict[str, Any]], Awaitable[None] | None]


def _behaviour_cue_for_status(status: TaskStatus) -> str:
    mapping = {
        TaskStatus.PLANNING: "thinking",
        TaskStatus.AWAITING_APPROVAL: "attentive",
        TaskStatus.RUNNING: "work_focus",
        TaskStatus.VERIFYING: "work_focus",
        TaskStatus.COMPLETED: "completed",
        TaskStatus.FAILED: "failed",
        TaskStatus.CANCELLED: "cancelled",
    }
    return mapping[status]


@dataclass(frozen=True, slots=True)
class PendingApprovalResolution:
    """Outcome delivered when UI/API resolves a suspended `ApprovalRequest`."""

    approved: bool
    approval_token: str | None = None
    reason: str | None = None


class ExecutionEngine:
    """Executes verified task steps sequentially via mandatory `GuardedToolExecutor`."""

    def __init__(
        self,
        *,
        task_store: TaskStore,
        executor: GuardedToolExecutor,
        verifier: Verifier | None = None,
        reporter: Reporter | None = None,
        approval_timeout_seconds: float = 120.0,
        status_callback: StatusEventCallback | None = None,
    ) -> None:
        self.task_store = task_store
        self.executor = executor
        self.verifier = verifier or Verifier()
        self.reporter = reporter or Reporter()
        self.approval_timeout_seconds = max(0.05, float(approval_timeout_seconds))
        self.status_callback = status_callback

        self._cancel_events: dict[str, asyncio.Event] = {}
        self._approval_waiters: dict[str, asyncio.Future[PendingApprovalResolution]] = {}
        self._approval_request_by_task: dict[str, str] = {}

    def request_cancel(self, task_id: str) -> None:
        """Signals cooperative cancellation and immediately unblocks any waiting approval."""
        ev = self._cancel_events.setdefault(task_id, asyncio.Event())
        ev.set()
        pending_req_id = self._approval_request_by_task.pop(task_id, None)
        if pending_req_id is not None:
            waiter = self._approval_waiters.pop(pending_req_id, None)
            if waiter is not None and not waiter.done():
                waiter.set_result(
                    PendingApprovalResolution(approved=False, reason="Task cancelled by user")
                )

    def notify_approval_resolved(
        self,
        request_id: str,
        *,
        approved: bool,
        approval_token: str | None = None,
        reason: str | None = None,
    ) -> bool:
        """Resumes the step coroutine awaiting `request_id`."""
        waiter = self._approval_waiters.pop(request_id, None)
        if waiter is None or waiter.done():
            return False
        waiter.set_result(
            PendingApprovalResolution(
                approved=approved,
                approval_token=approval_token,
                reason=reason,
            )
        )
        return True

    async def execute_task(
        self,
        task_id: str,
        *,
        expected_outputs_by_index: Mapping[int, tuple[str, ...]] | None = None,
        pre_approved_tokens: Mapping[str, str] | None = None,
    ) -> TaskRecord:
        task = self.task_store.get_task(task_id)
        if task is None:
            raise TaskNotFoundError(task_id)

        cancel_event = self._cancel_events.setdefault(task_id, asyncio.Event())
        expected_map = dict(expected_outputs_by_index or {})

        try:
            if cancel_event.is_set():
                return await self._cancel_remaining_and_finalize(
                    task_id=task_id,
                    reason="Cancelled before execution started.",
                )

            task = self.task_store.transition_task(task_id, TaskStatus.RUNNING)
            await self._emit_status(task)

            for step in task.steps:
                if cancel_event.is_set():
                    return await self._cancel_remaining_and_finalize(
                        task_id=task_id,
                        reason="Cancelled during task execution.",
                    )

                self.task_store.set_current_step_index(task_id, step.step_index)
                await self._emit_status(
                    self._require_task(task_id),
                    detail=f"Starting step {step.step_index + 1}: {step.title}",
                )

                token_to_use: str | None = (
                    pre_approved_tokens.get(step.id) if pre_approved_tokens else None
                )
                if step.risk_tier.requires_approval and not token_to_use:
                    approved, resolved_token, deny_reason = await self._await_step_approval(
                        task_id=task_id,
                        step_id=step.id,
                        tool_name=step.tool_name or "",
                        risk_tier=step.risk_tier,
                        tool_args=step.tool_args,
                    )
                    if cancel_event.is_set() or not approved:
                        self.task_store.transition_step(
                            step.id,
                            TaskStepStatus.CANCELLED,
                            error_message=deny_reason or "Approval denied by user.",
                        )
                        return await self._cancel_remaining_and_finalize(
                            task_id=task_id,
                            reason=deny_reason or "Approval denied or cancelled at step gate.",
                        )
                    token_to_use = resolved_token

                # Move step -> RUNNING
                current_step_state = self._require_step_status(task_id, step.id)
                if current_step_state != TaskStepStatus.RUNNING:
                    self.task_store.transition_step(step.id, TaskStepStatus.RUNNING)
                if self._require_task(task_id).status is not TaskStatus.RUNNING:
                    self.task_store.transition_task(
                        task_id,
                        TaskStatus.RUNNING,
                        current_step_index=step.step_index,
                    )
                else:
                    self.task_store.set_current_step_index(task_id, step.step_index)

                try:
                    raw_output = await self.executor.execute_authorized(
                        step.tool_name or "",
                        step.tool_args,
                        task_id=task_id,
                        step_id=step.id,
                        approval_token=token_to_use,
                    )
                except Exception as exc:
                    safe_err = redact_secrets(str(exc))
                    self.task_store.transition_step(
                        step.id,
                        TaskStepStatus.FAILED,
                        error_message=safe_err,
                    )
                    return await self._fail_remaining_and_finalize(
                        task_id=task_id,
                        error_message=safe_err,
                    )

                if cancel_event.is_set():
                    self.task_store.transition_step(
                        step.id,
                        TaskStepStatus.CANCELLED,
                        error_message="Cancelled after tool invocation.",
                    )
                    return await self._cancel_remaining_and_finalize(
                        task_id=task_id,
                        reason="Cancelled during execution.",
                    )

                # Step -> VERIFYING & Task -> VERIFYING
                self.task_store.transition_task(task_id, TaskStatus.VERIFYING)
                self.task_store.transition_step(
                    step.id,
                    TaskStepStatus.VERIFYING,
                    output=raw_output.model_dump(),
                )
                await self._emit_status(self._require_task(task_id))

                ver_result = self.verifier.verify_step_output(
                    tool_name=step.tool_name or "",
                    output=raw_output,
                    step_args=step.tool_args,
                    expected_output_keys=expected_map.get(step.step_index, ()),
                )
                if not ver_result.passed:
                    err_msg = ver_result.error_message or ver_result.summary
                    self.task_store.transition_step(
                        step.id,
                        TaskStepStatus.FAILED,
                        error_message=err_msg,
                    )
                    return await self._fail_remaining_and_finalize(
                        task_id=task_id,
                        error_message=err_msg,
                    )

                self.task_store.transition_step(
                    step.id,
                    TaskStepStatus.COMPLETED,
                    output=raw_output.model_dump(),
                )

                # Return Task -> RUNNING if there are additional steps remaining.
                if step.step_index + 1 < len(task.steps):
                    self.task_store.transition_task(task_id, TaskStatus.RUNNING)

            # All steps verified cleanly -> mark COMPLETED with Reporter summary.
            latest = self._require_task(task_id)
            if latest.status is not TaskStatus.VERIFYING:
                latest = self.task_store.transition_task(task_id, TaskStatus.VERIFYING)
            completed_task = self.task_store.transition_task(
                task_id,
                TaskStatus.COMPLETED,
                result_summary="Verified cleanly.",
            )
            report = self.reporter.build_report(completed_task)
            final_task = self._update_result_summary(task_id, report.summary)
            await self._emit_status(final_task)
            return final_task
        finally:
            self._cancel_events.pop(task_id, None)
            req_id = self._approval_request_by_task.pop(task_id, None)
            if req_id is not None:
                self._approval_waiters.pop(req_id, None)

    async def _await_step_approval(
        self,
        *,
        task_id: str,
        step_id: str,
        tool_name: str,
        risk_tier: RiskTier,
        tool_args: Mapping[str, Any],
    ) -> tuple[bool, str | None, str | None]:
        gate = self.executor.security_gate
        validated = self.executor.registry.validate_call(
            tool_name,
            tool_args,
            task_id=task_id,
            step_id=step_id,
            record_audit=False,
        )
        preflight = gate.inspect_and_check_containment(
            validated,
            task_id=task_id,
            step_id=step_id,
            record_blocked_audit=True,
        )
        approval_req = gate.approval_manager.create_request(
            tool_name=validated.spec.name,
            risk_tier=risk_tier,
            arguments=validated.validated_input.model_dump(),
            target_paths=[str(p) for p in preflight.authorized_paths],
            target_urls=list(preflight.authorized_urls),
            task_id=task_id,
            step_id=step_id,
            ttl_seconds=self.approval_timeout_seconds,
        )
        self.task_store.transition_step(step_id, TaskStepStatus.AWAITING_APPROVAL)
        awaiting_task = self.task_store.transition_task(task_id, TaskStatus.AWAITING_APPROVAL)

        loop = asyncio.get_running_loop()
        waiter: asyncio.Future[PendingApprovalResolution] = loop.create_future()
        self._approval_waiters[approval_req.request_id] = waiter
        self._approval_request_by_task[task_id] = approval_req.request_id

        summary_payload = dict(approval_req.arguments_summary)
        if (
            validated.spec.name == "fs.write_file"
            and bool(tool_args.get("overwrite"))
            and preflight.authorized_paths
        ):
            target_path = Path(preflight.authorized_paths[0])
            if target_path.is_file():
                with suppress(OSError, UnicodeDecodeError):
                    existing_text = target_path.read_text(encoding="utf-8")
                    proposed_text = str(tool_args.get("content") or "")
                    diff_text = compute_unified_diff_preview(
                        existing_text,
                        proposed_text,
                        target_path.name,
                    )
                    summary_payload["diff_preview"] = redact_secrets(diff_text)

        await self._emit_status(
            awaiting_task,
            approval_request={
                "request_id": approval_req.request_id,
                "task_id": approval_req.task_id,
                "step_id": approval_req.step_id,
                "tool_name": approval_req.tool_name,
                "risk_tier": int(approval_req.risk_tier),
                "risk_label": approval_req.risk_tier.label,
                "arguments_summary": summary_payload,
                "target_paths": list(approval_req.target_paths),
                "target_urls": list(approval_req.target_urls),
                "status": approval_req.status,
                "created_at": approval_req.created_at,
                "expires_at": approval_req.expires_at,
            },
        )

        try:
            resolution = await asyncio.wait_for(
                waiter,
                timeout=self.approval_timeout_seconds,
            )
        except TimeoutError:
            self._approval_waiters.pop(approval_req.request_id, None)
            self._approval_request_by_task.pop(task_id, None)
            with suppress(ApprovalDecisionError):
                gate.approval_manager.deny_request(
                    approval_req.request_id,
                    reason="Approval prompt timed out.",
                )
            return False, None, "Approval timed out waiting for user confirmation."

        self._approval_request_by_task.pop(task_id, None)
        return resolution.approved, resolution.approval_token, resolution.reason

    async def _fail_remaining_and_finalize(
        self,
        *,
        task_id: str,
        error_message: str,
    ) -> TaskRecord:
        current = self._require_task(task_id)
        for step in current.steps:
            if not TaskStateMachine.is_terminal_step_status(step.status):
                target = (
                    TaskStepStatus.SKIPPED
                    if step.status is TaskStepStatus.PENDING
                    else TaskStepStatus.FAILED
                )
                with suppress(Exception):
                    self.task_store.transition_step(
                        step.id,
                        target,
                        error_message="Skipped due to earlier step failure."
                        if target is TaskStepStatus.SKIPPED
                        else error_message,
                    )

        failed = self.task_store.transition_task(
            task_id,
            TaskStatus.FAILED,
            error_message=error_message,
        )
        report = self.reporter.build_report(failed)
        final_task = self._update_result_summary(task_id, report.summary)
        await self._emit_status(final_task)
        return final_task

    async def _cancel_remaining_and_finalize(
        self,
        *,
        task_id: str,
        reason: str,
    ) -> TaskRecord:
        current = self._require_task(task_id)
        for step in current.steps:
            if not TaskStateMachine.is_terminal_step_status(step.status):
                with suppress(Exception):
                    self.task_store.transition_step(
                        step.id,
                        TaskStepStatus.CANCELLED,
                        error_message=reason,
                    )

        if not TaskStateMachine.is_terminal_task_status(current.status):
            cancelled = self.task_store.transition_task(
                task_id,
                TaskStatus.CANCELLED,
                error_message=reason,
            )
        else:
            cancelled = current
        report = self.reporter.build_report(cancelled)
        final_task = self._update_result_summary(task_id, report.summary)
        await self._emit_status(final_task)
        return final_task

    def _require_task(self, task_id: str) -> TaskRecord:
        task = self.task_store.get_task(task_id)
        if task is None:
            raise TaskNotFoundError(task_id)
        return task

    def _require_step_status(self, task_id: str, step_id: str) -> TaskStepStatus:
        task = self._require_task(task_id)
        for step in task.steps:
            if step.id == step_id:
                return step.status
        return TaskStepStatus.PENDING

    def _update_result_summary(self, task_id: str, summary: str) -> TaskRecord:
        with self.task_store.database.connect() as conn:
            conn.execute(
                "UPDATE tasks SET result_summary = ? WHERE id = ?;",
                (redact_secrets(summary)[:2000], task_id),
            )
        return self._require_task(task_id)

    async def _emit_status(
        self,
        task: TaskRecord,
        *,
        detail: str | None = None,
        approval_request: dict[str, Any] | None = None,
    ) -> None:
        if self.status_callback is None:
            return
        payload: dict[str, Any] = {
            "task_id": task.id,
            "goal": task.goal,
            "status": task.status.value,
            "current_step_index": task.current_step_index,
            "behaviour_cue": _behaviour_cue_for_status(task.status),
            "result_summary": task.result_summary,
            "error_message": task.error_message,
            "detail": detail,
        }
        if approval_request is not None:
            payload["approval_request"] = approval_request
        result = self.status_callback(payload)
        if result is not None and hasattr(result, "__await__"):
            await result


class TaskManager:
    """High-level coordinator owning planning, execution, cancellation, and approval resume."""

    def __init__(
        self,
        *,
        planner: Planner,
        task_store: TaskStore,
        engine: ExecutionEngine,
        procedural_memory: ProceduralMemory | None = None,
    ) -> None:
        self.planner = planner
        self.task_store = task_store
        self.engine = engine
        self.procedural_memory = procedural_memory
        self._running_jobs: dict[str, asyncio.Task[TaskRecord]] = {}

    async def submit_and_plan(
        self,
        goal: str,
        *,
        explicit_steps: Sequence[PlannedStep | Mapping[str, Any]] | None = None,
        tier: ModelTier | None = None,
        max_risk_tier: RiskTier | None = None,
        metadata: dict[str, Any] | None = None,
    ) -> tuple[TaskRecord, TaskPlan]:
        plan = await self.planner.build_plan(
            goal,
            explicit_steps=explicit_steps,
            tier=tier,
            max_risk_tier=max_risk_tier,
        )
        drafts = [
            TaskStepDraft(
                title=step.title,
                tool_name=step.tool_name,
                tool_args=dict(step.tool_args),
                risk_tier=step.risk_tier,
            )
            for step in plan.steps
        ]
        task_meta = {**(metadata or {}), "rationale": plan.rationale}
        if plan.matched_procedure_id is not None:
            task_meta["matched_procedure_id"] = plan.matched_procedure_id
        task = self.task_store.create_task(
            goal=plan.goal,
            steps=drafts,
            metadata=task_meta,
        )
        await self.engine._emit_status(task)
        return task, plan

    async def run_task(
        self,
        goal: str,
        *,
        explicit_steps: Sequence[PlannedStep | Mapping[str, Any]] | None = None,
        tier: ModelTier | None = None,
        max_risk_tier: RiskTier | None = None,
        pre_approved_tokens: Mapping[str, str] | None = None,
        metadata: dict[str, Any] | None = None,
    ) -> TaskRecord:
        task, plan = await self.submit_and_plan(
            goal,
            explicit_steps=explicit_steps,
            tier=tier,
            max_risk_tier=max_risk_tier,
            metadata=metadata,
        )
        expected_map = {
            idx: step.expected_output_keys
            for idx, step in enumerate(plan.steps)
            if step.expected_output_keys
        }
        final_task = await self.engine.execute_task(
            task.id,
            expected_outputs_by_index=expected_map,
            pre_approved_tokens=pre_approved_tokens,
        )
        self._finalize_skill_learning(final_task)
        return final_task

    def start_background_task(
        self,
        task: TaskRecord,
        plan: TaskPlan,
    ) -> asyncio.Task[TaskRecord]:
        expected_map = {
            idx: step.expected_output_keys
            for idx, step in enumerate(plan.steps)
            if step.expected_output_keys
        }

        async def _run_and_learn() -> TaskRecord:
            final_task = await self.engine.execute_task(
                task.id, expected_outputs_by_index=expected_map
            )
            self._finalize_skill_learning(final_task)
            return final_task

        job = asyncio.create_task(_run_and_learn())
        self._running_jobs[task.id] = job
        job.add_done_callback(lambda _fut, tid=task.id: self._running_jobs.pop(tid, None))
        return job

    def _finalize_skill_learning(self, final_task: TaskRecord) -> None:
        """Record replay outcomes and auto-save non-secret multi-step skills (`V2.7A`)."""
        if self.procedural_memory is None:
            return
        matched_id = final_task.metadata.get("matched_procedure_id")
        if isinstance(matched_id, int):
            self.procedural_memory.record_outcome(
                matched_id,
                succeeded=(final_task.status is TaskStatus.COMPLETED),
            )
            return

        if final_task.status is not TaskStatus.COMPLETED:
            return
        if final_task.metadata.get("skip_auto_skill"):
            return
        cleaned_goal = final_task.goal.strip()
        if not cleaned_goal or redact_secrets(cleaned_goal) != cleaned_goal:
            return
        completed_steps = [
            step for step in final_task.steps if step.status is TaskStepStatus.COMPLETED
        ]
        if len(completed_steps) < 2:
            return

        # Skip if any step carries huge inline write payloads or secrets.
        planned_payload: list[dict[str, Any]] = []
        step_descriptions: list[str] = []
        for step in completed_steps:
            tool = (step.tool_name or "").strip()
            if not tool:
                continue
            args = dict(step.tool_args)
            serialized_args = str(args)
            if redact_secrets(serialized_args) != serialized_args or len(serialized_args) > 4096:
                return
            planned_payload.append({"title": step.title, "tool_name": tool, "tool_args": args})
            step_descriptions.append(redact_secrets(f"{tool}: {step.title}"))

        if len(planned_payload) < 2:
            return

        existing = next(
            (
                item
                for item in self.procedural_memory.list_procedures(limit=200)
                if item.trigger_pattern.strip().lower() == cleaned_goal.lower()
            ),
            None,
        )
        if existing is not None:
            self.procedural_memory.record_outcome(existing.id, succeeded=True)
            return

        with suppress(Exception):
            self.procedural_memory.create_procedure(
                title=cleaned_goal[:100],
                trigger_pattern=cleaned_goal[:160],
                steps=step_descriptions,
                success_count=1,
                source="auto_learned_skill",
                confidence=0.75,
                importance=0.70,
                metadata={"planned_steps": planned_payload},
            )

    def notify_approval_decision(
        self,
        request_id: str,
        *,
        approved: bool,
        approval_token: str | None = None,
        reason: str | None = None,
    ) -> bool:
        return self.engine.notify_approval_resolved(
            request_id,
            approved=approved,
            approval_token=approval_token,
            reason=reason,
        )

    async def cancel_task(self, task_id: str, *, wait_seconds: float = 2.0) -> TaskRecord:
        task = self.task_store.get_task(task_id)
        if task is None:
            raise TaskNotFoundError(task_id)
        if TaskStateMachine.is_terminal_task_status(task.status):
            return task

        self.engine.request_cancel(task_id)
        running = self._running_jobs.get(task_id)
        if running is not None and not running.done():
            with suppress(TimeoutError, asyncio.CancelledError):
                await asyncio.wait_for(asyncio.shield(running), timeout=wait_seconds)
            refreshed = self.task_store.get_task(task_id)
            if refreshed is not None:
                return refreshed

        return await self.engine._cancel_remaining_and_finalize(
            task_id=task_id,
            reason="Cancelled by user request.",
        )

    def record_confirmed_workflow(
        self,
        task_id: str,
        *,
        user_confirmed: bool,
        title: str | None = None,
        trigger_pattern: str | None = None,
    ) -> ProceduralMemoryRecord:
        """Persists a completed multi-step workflow into `ProceduralMemory` only on consent."""
        if not user_confirmed:
            raise PermissionError(
                "User confirmation is required before saving an agent workflow."
            )
        if self.procedural_memory is None:
            raise RuntimeError("ProceduralMemory is unavailable on TaskManager.")
        task = self.task_store.get_task(task_id)
        if task is None:
            raise TaskNotFoundError(task_id)
        if task.status is not TaskStatus.COMPLETED:
            raise ValueError(
                f"Cannot save workflow for task '{task_id}' in state '{task.status.value}'."
            )
        resolved_title = (title or "").strip() or redact_secrets(task.goal)[:120]
        resolved_trigger = (trigger_pattern or "").strip() or redact_secrets(task.goal)[:160]
        step_descriptions = [
            redact_secrets(
                f"{step.tool_name}: {step.title}" if step.tool_name else step.title
            )
            for step in task.steps
            if step.status is TaskStepStatus.COMPLETED
        ]
        if not step_descriptions:
            step_descriptions = [redact_secrets(task.goal)]

        return self.procedural_memory.create_procedure(
            title=resolved_title,
            trigger_pattern=resolved_trigger,
            steps=step_descriptions,
            success_count=1,
            last_verified_at=task.completed_at or task.updated_at,
            source="agent_workflow",
            metadata={"task_id": task.id},
        )
