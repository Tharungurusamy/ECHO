"""Security policy gate, containment checks, and single-use ApprovalTokens (`PHASE-N N2`)."""

from __future__ import annotations

from echo_core.security.approval import (
    ApprovalDecisionError,
    ApprovalError,
    ApprovalManager,
    ApprovalRequest,
    ApprovalRequiredError,
    ApprovalToken,
    ExpiredApprovalTokenError,
    InvalidApprovalTokenError,
    ReplayApprovalTokenError,
    ScopeMismatchApprovalTokenError,
    canonical_arguments_digest,
)
from echo_core.security.gate import (
    DomainNotAllowedError,
    GuardedToolExecutor,
    PathContainmentError,
    SecurityAuthorizationDecision,
    SecurityGate,
    SecurityGateError,
    SecurityPolicyConfig,
)

__all__ = [
    "ApprovalDecisionError",
    "ApprovalError",
    "ApprovalManager",
    "ApprovalRequest",
    "ApprovalRequiredError",
    "ApprovalToken",
    "DomainNotAllowedError",
    "ExpiredApprovalTokenError",
    "GuardedToolExecutor",
    "InvalidApprovalTokenError",
    "PathContainmentError",
    "ReplayApprovalTokenError",
    "ScopeMismatchApprovalTokenError",
    "SecurityAuthorizationDecision",
    "SecurityGate",
    "SecurityGateError",
    "SecurityPolicyConfig",
    "canonical_arguments_digest",
]
