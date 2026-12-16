"""Human-readable, secret-redacted outcome reporting for agent tasks (`PHASE-N N3`)."""

from __future__ import annotations

from dataclasses import dataclass

from echo_core.agents.types import TaskRecord, TaskStatus, TaskStepStatus
from echo_core.logging_utils import redact_secrets


@dataclass(frozen=True, slots=True)
class TaskExecutionReport:
    """Structured final report summarizing executed, failed, or cancelled task steps."""

    task_id: str
    goal: str
    status: TaskStatus
    completed_steps: int
    total_steps: int
    summary: str


class Reporter:
    """Produces clean, non-secret task outcome summaries from `TaskRecord`."""

    def build_report(self, task: TaskRecord) -> TaskExecutionReport:
        total = len(task.steps)
        completed = sum(1 for step in task.steps if step.status is TaskStepStatus.COMPLETED)

        if task.status is TaskStatus.COMPLETED:
            summary = (
                f"Completed task '{task.goal}' ({completed}/{total} steps verified cleanly)."
            )
        elif task.status is TaskStatus.CANCELLED:
            reason = redact_secrets(task.error_message) if task.error_message else "Cancelled."
            summary = (
                f"Cancelled task '{task.goal}' after {completed}/{total} completed steps: "
                f"{reason}"
            )
        elif task.status is TaskStatus.FAILED:
            failed_step = next(
                (s for s in task.steps if s.status is TaskStepStatus.FAILED),
                None,
            )
            reason = redact_secrets(
                (failed_step.error_message if failed_step else None)
                or task.error_message
                or "Step execution failed."
            )
            step_label = (
                f"step {failed_step.step_index + 1} ('{failed_step.title}')"
                if failed_step
                else "execution"
            )
            summary = (
                f"Failed task '{task.goal}' at {step_label} "
                f"({completed}/{total} completed): {reason}"
            )
        else:
            summary = (
                f"Task '{task.goal}' is currently '{task.status.value}' ({completed}/{total})."
            )

        return TaskExecutionReport(
            task_id=task.id,
            goal=task.goal,
            status=task.status,
            completed_steps=completed,
            total_steps=total,
            summary=redact_secrets(summary),
        )
