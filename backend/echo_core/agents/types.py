"""Task & TaskStep domain models and status enums (`PHASE-N N1`)."""

from __future__ import annotations

from dataclasses import dataclass, field
from enum import StrEnum
from typing import Any

from echo_core.tools.types import RiskTier


class TaskStatus(StrEnum):
    """Canonical lifecycle states persisted in SQLite `tasks.status` (`N1`)."""

    PLANNING = "planning"
    AWAITING_APPROVAL = "awaiting_approval"
    RUNNING = "running"
    VERIFYING = "verifying"
    COMPLETED = "completed"
    FAILED = "failed"
    CANCELLED = "cancelled"


class TaskStepStatus(StrEnum):
    """Canonical per-step lifecycle states persisted in SQLite `task_steps.status`."""

    PENDING = "pending"
    AWAITING_APPROVAL = "awaiting_approval"
    RUNNING = "running"
    VERIFYING = "verifying"
    COMPLETED = "completed"
    FAILED = "failed"
    CANCELLED = "cancelled"
    SKIPPED = "skipped"


@dataclass(frozen=True, slots=True)
class TaskStepDraft:
    """Input definition used when queueing a step on a new or planned task."""

    title: str
    tool_name: str | None = None
    tool_args: dict[str, Any] = field(default_factory=dict)
    risk_tier: RiskTier = RiskTier.READ_ONLY
    step_id: str | None = None


@dataclass(frozen=True, slots=True)
class TaskStepRecord:
    """Persisted step belonging to a `TaskRecord`."""

    id: str
    task_id: str
    step_index: int
    title: str
    tool_name: str | None
    tool_args: dict[str, Any]
    risk_tier: RiskTier
    status: TaskStepStatus
    output: dict[str, Any] | None
    error_message: str | None
    created_at: str
    updated_at: str


@dataclass(frozen=True, slots=True)
class TaskRecord:
    """Persisted agent task aggregate with ordered `TaskStepRecord`s."""

    id: str
    goal: str
    status: TaskStatus
    current_step_index: int
    error_message: str | None
    result_summary: str | None
    metadata: dict[str, Any]
    created_at: str
    updated_at: str
    completed_at: str | None
    steps: tuple[TaskStepRecord, ...] = ()
