"""Strict finite-state transition validation for `Task` and `TaskStep` (`PHASE-N N1`)."""

from __future__ import annotations

from echo_core.agents.types import TaskStatus, TaskStepStatus

TERMINAL_TASK_STATUSES: frozenset[TaskStatus] = frozenset(
    {
        TaskStatus.COMPLETED,
        TaskStatus.FAILED,
        TaskStatus.CANCELLED,
    }
)

TERMINAL_STEP_STATUSES: frozenset[TaskStepStatus] = frozenset(
    {
        TaskStepStatus.COMPLETED,
        TaskStepStatus.FAILED,
        TaskStepStatus.CANCELLED,
        TaskStepStatus.SKIPPED,
    }
)

ALLOWED_TASK_TRANSITIONS: dict[TaskStatus, frozenset[TaskStatus]] = {
    TaskStatus.PLANNING: frozenset(
        {
            TaskStatus.AWAITING_APPROVAL,
            TaskStatus.RUNNING,
            TaskStatus.FAILED,
            TaskStatus.CANCELLED,
        }
    ),
    TaskStatus.AWAITING_APPROVAL: frozenset(
        {
            TaskStatus.RUNNING,
            TaskStatus.FAILED,
            TaskStatus.CANCELLED,
        }
    ),
    TaskStatus.RUNNING: frozenset(
        {
            TaskStatus.AWAITING_APPROVAL,
            TaskStatus.VERIFYING,
            TaskStatus.FAILED,
            TaskStatus.CANCELLED,
        }
    ),
    TaskStatus.VERIFYING: frozenset(
        {
            TaskStatus.RUNNING,
            TaskStatus.COMPLETED,
            TaskStatus.FAILED,
            TaskStatus.CANCELLED,
        }
    ),
    TaskStatus.COMPLETED: frozenset(),
    TaskStatus.FAILED: frozenset(),
    TaskStatus.CANCELLED: frozenset(),
}

ALLOWED_STEP_TRANSITIONS: dict[TaskStepStatus, frozenset[TaskStepStatus]] = {
    TaskStepStatus.PENDING: frozenset(
        {
            TaskStepStatus.AWAITING_APPROVAL,
            TaskStepStatus.RUNNING,
            TaskStepStatus.CANCELLED,
            TaskStepStatus.SKIPPED,
            TaskStepStatus.FAILED,
        }
    ),
    TaskStepStatus.AWAITING_APPROVAL: frozenset(
        {
            TaskStepStatus.RUNNING,
            TaskStepStatus.CANCELLED,
            TaskStepStatus.SKIPPED,
            TaskStepStatus.FAILED,
        }
    ),
    TaskStepStatus.RUNNING: frozenset(
        {
            TaskStepStatus.VERIFYING,
            TaskStepStatus.COMPLETED,
            TaskStepStatus.FAILED,
            TaskStepStatus.CANCELLED,
        }
    ),
    TaskStepStatus.VERIFYING: frozenset(
        {
            TaskStepStatus.COMPLETED,
            TaskStepStatus.FAILED,
            TaskStepStatus.CANCELLED,
        }
    ),
    TaskStepStatus.COMPLETED: frozenset(),
    TaskStepStatus.FAILED: frozenset(),
    TaskStepStatus.CANCELLED: frozenset(),
    TaskStepStatus.SKIPPED: frozenset(),
}


class InvalidTaskTransitionError(ValueError):
    """Raised when a task or step attempts an illegal state transition."""

    def __init__(self, entity: str, from_state: str, to_state: str) -> None:
        super().__init__(
            f"Illegal {entity} transition from '{from_state}' to '{to_state}'."
        )
        self.entity = entity
        self.from_state = from_state
        self.to_state = to_state


class TaskStateMachine:
    """Stateless transition guard enforcing task and step lifecycle invariants."""

    @staticmethod
    def is_terminal_task_status(status: TaskStatus) -> bool:
        return status in TERMINAL_TASK_STATUSES

    @staticmethod
    def is_terminal_step_status(status: TaskStepStatus) -> bool:
        return status in TERMINAL_STEP_STATUSES

    @staticmethod
    def can_transition_task(from_status: TaskStatus, to_status: TaskStatus) -> bool:
        return to_status in ALLOWED_TASK_TRANSITIONS[from_status]

    @staticmethod
    def assert_task_transition(from_status: TaskStatus, to_status: TaskStatus) -> None:
        if not TaskStateMachine.can_transition_task(from_status, to_status):
            raise InvalidTaskTransitionError("task", from_status.value, to_status.value)

    @staticmethod
    def can_transition_step(from_status: TaskStepStatus, to_status: TaskStepStatus) -> bool:
        return to_status in ALLOWED_STEP_TRANSITIONS[from_status]

    @staticmethod
    def assert_step_transition(from_status: TaskStepStatus, to_status: TaskStepStatus) -> None:
        if not TaskStateMachine.can_transition_step(from_status, to_status):
            raise InvalidTaskTransitionError("task_step", from_status.value, to_status.value)
