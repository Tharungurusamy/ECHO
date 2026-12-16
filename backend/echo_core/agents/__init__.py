"""Persistent task models, planning, verification, execution & reporting (`PHASE-N N1`–`N3`)."""

from __future__ import annotations

from echo_core.agents.engine import (
    ExecutionEngine,
    PendingApprovalResolution,
    TaskManager,
)
from echo_core.agents.planner import (
    PlannedStep,
    Planner,
    PlannerError,
    TaskPlan,
    ToolSelector,
)
from echo_core.agents.reporter import Reporter, TaskExecutionReport
from echo_core.agents.state_machine import (
    ALLOWED_STEP_TRANSITIONS,
    ALLOWED_TASK_TRANSITIONS,
    TERMINAL_STEP_STATUSES,
    TERMINAL_TASK_STATUSES,
    InvalidTaskTransitionError,
    TaskStateMachine,
)
from echo_core.agents.store import TaskNotFoundError, TaskStepNotFoundError, TaskStore
from echo_core.agents.types import (
    TaskRecord,
    TaskStatus,
    TaskStepDraft,
    TaskStepRecord,
    TaskStepStatus,
)
from echo_core.agents.verifier import VerificationResult, Verifier

__all__ = [
    "ALLOWED_STEP_TRANSITIONS",
    "ALLOWED_TASK_TRANSITIONS",
    "ExecutionEngine",
    "InvalidTaskTransitionError",
    "PendingApprovalResolution",
    "PlannedStep",
    "Planner",
    "PlannerError",
    "Reporter",
    "TERMINAL_STEP_STATUSES",
    "TERMINAL_TASK_STATUSES",
    "TaskExecutionReport",
    "TaskManager",
    "TaskNotFoundError",
    "TaskPlan",
    "TaskRecord",
    "TaskStateMachine",
    "TaskStatus",
    "TaskStepDraft",
    "TaskStepNotFoundError",
    "TaskStepRecord",
    "TaskStepStatus",
    "TaskStore",
    "ToolSelector",
    "VerificationResult",
    "Verifier",
]
