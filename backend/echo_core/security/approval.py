"""Cryptographic single-use, session-scoped `ApprovalToken` lifecycle (`PHASE-N N2`)."""

from __future__ import annotations

import hashlib
import hmac
import json
import secrets
import threading
import time
import uuid
from collections.abc import Callable, Mapping, Sequence
from dataclasses import dataclass
from datetime import UTC, datetime, timedelta
from typing import Any, Literal

from echo_core.tools.audit import sanitize_audit_value
from echo_core.tools.types import RiskTier

ApprovalRequestStatus = Literal["pending", "approved", "denied", "expired"]


def _utc_now_iso(offset_seconds: float = 0.0) -> str:
    dt = datetime.now(UTC) + timedelta(seconds=offset_seconds)
    return dt.isoformat(timespec="milliseconds").replace("+00:00", "Z")


def canonical_arguments_digest(arguments: Mapping[str, Any]) -> str:
    """Compute a deterministic SHA-256 hex digest over normalized tool arguments."""
    encoded = json.dumps(
        dict(arguments),
        ensure_ascii=False,
        sort_keys=True,
        separators=(",", ":"),
        default=str,
    ).encode("utf-8")
    return hashlib.sha256(encoded).hexdigest()


class ApprovalError(PermissionError):
    """Base error raised for approval token or approval request violations."""

    def __init__(self, code: str, message: str) -> None:
        super().__init__(message)
        self.code = code
        self.message = message


class ApprovalRequiredError(ApprovalError):
    """Raised when a Tier 2/3 tool call lacks a required ApprovalToken."""

    def __init__(self, tool_name: str, risk_tier: RiskTier) -> None:
        super().__init__(
            "approval_required",
            f"Tool '{tool_name}' (RiskTier {int(risk_tier)}) requires human approval.",
        )


class InvalidApprovalTokenError(ApprovalError):
    """Raised when an ApprovalToken is missing from store or fails HMAC verification."""

    def __init__(self, message: str = "Approval token is unknown or invalid.") -> None:
        super().__init__("approval_token_invalid", message)


class ExpiredApprovalTokenError(ApprovalError):
    """Raised when an ApprovalToken or ApprovalRequest exceeded its TTL."""

    def __init__(self, message: str = "Approval token has expired.") -> None:
        super().__init__("approval_token_expired", message)


class ReplayApprovalTokenError(ApprovalError):
    """Raised when an ApprovalToken is reused after prior consumption."""

    def __init__(self, token_id: str) -> None:
        super().__init__(
            "approval_token_already_used",
            f"Approval token '{token_id}' has already been consumed.",
        )


class ScopeMismatchApprovalTokenError(ApprovalError):
    """Raised when an ApprovalToken does not match target task, step, tool, or args."""

    def __init__(self, message: str) -> None:
        super().__init__("approval_scope_mismatch", message)


class ApprovalDecisionError(ValueError):
    """Raised when approving/denying an unknown or already resolved ApprovalRequest."""

    def __init__(self, code: str, message: str) -> None:
        super().__init__(message)
        self.code = code
        self.message = message


@dataclass(slots=True)
class ApprovalRequest:
    """Pending or resolved human approval prompt for a sensitive tool call."""

    request_id: str
    task_id: str | None
    step_id: str | None
    tool_name: str
    risk_tier: RiskTier
    arguments_summary: dict[str, Any]
    arguments_digest: str
    target_paths: tuple[str, ...]
    target_urls: tuple[str, ...]
    status: ApprovalRequestStatus
    created_at: str
    expires_at: str
    expires_monotonic: float
    decision_reason: str | None = None


@dataclass(slots=True)
class ApprovalToken:
    """Single-use HMAC-authenticated ApprovalToken issued strictly on user approval."""

    token_id: str
    secret_token: str
    signature: str
    request_id: str
    task_id: str | None
    step_id: str | None
    tool_name: str
    risk_tier: RiskTier
    arguments_digest: str
    issued_at: str
    expires_at: str
    expires_monotonic: float
    consumed: bool = False


class ApprovalManager:
    """In-memory RAM coordinator for ApprovalRequests and single-use HMAC tokens."""

    def __init__(
        self,
        *,
        default_ttl_seconds: float = 120.0,
        clock: Callable[[], float] = time.monotonic,
        signing_secret: bytes | None = None,
    ) -> None:
        self._lock = threading.Lock()
        self._clock = clock
        self._default_ttl = max(5.0, min(float(default_ttl_seconds), 900.0))
        self._signing_secret = signing_secret or secrets.token_bytes(32)
        self._requests: dict[str, ApprovalRequest] = {}
        self._tokens_by_secret: dict[str, ApprovalToken] = {}

    def _compute_signature(
        self,
        *,
        token_id: str,
        request_id: str,
        task_id: str | None,
        step_id: str | None,
        tool_name: str,
        risk_tier: RiskTier,
        arguments_digest: str,
        expires_monotonic: float,
    ) -> str:
        payload = "|".join(
            [
                token_id,
                request_id,
                task_id or "",
                step_id or "",
                tool_name,
                str(int(risk_tier)),
                arguments_digest,
                f"{expires_monotonic:.6f}",
            ]
        ).encode("utf-8")
        return hmac.new(self._signing_secret, payload, hashlib.sha256).hexdigest()

    def create_request(
        self,
        *,
        tool_name: str,
        risk_tier: RiskTier,
        arguments: Mapping[str, Any],
        target_paths: Sequence[str] = (),
        target_urls: Sequence[str] = (),
        task_id: str | None = None,
        step_id: str | None = None,
        ttl_seconds: float | None = None,
        request_id: str | None = None,
    ) -> ApprovalRequest:
        effective_ttl = max(1.0, min(float(ttl_seconds or self._default_ttl), 900.0))
        now_mono = self._clock()
        resolved_id = (request_id or "").strip().lower() or str(uuid.uuid4())
        safe_args = sanitize_audit_value(dict(arguments))
        if not isinstance(safe_args, dict):
            safe_args = {}
        digest = canonical_arguments_digest(arguments)

        req = ApprovalRequest(
            request_id=resolved_id,
            task_id=task_id,
            step_id=step_id,
            tool_name=tool_name.strip(),
            risk_tier=RiskTier(int(risk_tier)),
            arguments_summary=safe_args,
            arguments_digest=digest,
            target_paths=tuple(str(p) for p in target_paths),
            target_urls=tuple(str(u) for u in target_urls),
            status="pending",
            created_at=_utc_now_iso(),
            expires_at=_utc_now_iso(effective_ttl),
            expires_monotonic=now_mono + effective_ttl,
        )
        with self._lock:
            self._requests[resolved_id] = req
        return req

    def list_pending_requests(self) -> list[ApprovalRequest]:
        now_mono = self._clock()
        with self._lock:
            pending: list[ApprovalRequest] = []
            for req in self._requests.values():
                if req.status == "pending":
                    if now_mono > req.expires_monotonic:
                        req.status = "expired"
                    else:
                        pending.append(req)
            return sorted(pending, key=lambda item: item.created_at)

    def get_request(self, request_id: str) -> ApprovalRequest | None:
        now_mono = self._clock()
        with self._lock:
            req = self._requests.get(request_id)
            if req is not None and req.status == "pending" and now_mono > req.expires_monotonic:
                req.status = "expired"
            return req

    def approve_request(
        self,
        request_id: str,
        *,
        ttl_seconds: float | None = None,
    ) -> ApprovalToken:
        now_mono = self._clock()
        with self._lock:
            req = self._requests.get(request_id)
            if req is None:
                raise ApprovalDecisionError(
                    "approval_request_not_found",
                    f"Approval request '{request_id}' was not found.",
                )
            if req.status == "pending" and now_mono > req.expires_monotonic:
                req.status = "expired"
                raise ApprovalDecisionError(
                    "approval_request_expired",
                    f"Approval request '{request_id}' has expired.",
                )
            if req.status != "pending":
                raise ApprovalDecisionError(
                    "approval_request_already_resolved",
                    f"Approval request '{request_id}' is already '{req.status}'.",
                )

            req.status = "approved"
            token_ttl = (
                max(1.0, min(float(ttl_seconds), 900.0))
                if ttl_seconds is not None
                else max(1.0, req.expires_monotonic - now_mono)
            )
            token_expires_mono = now_mono + token_ttl
            token_id = str(uuid.uuid4())
            secret_token = secrets.token_urlsafe(32)
            signature = self._compute_signature(
                token_id=token_id,
                request_id=req.request_id,
                task_id=req.task_id,
                step_id=req.step_id,
                tool_name=req.tool_name,
                risk_tier=req.risk_tier,
                arguments_digest=req.arguments_digest,
                expires_monotonic=token_expires_mono,
            )
            token = ApprovalToken(
                token_id=token_id,
                secret_token=secret_token,
                signature=signature,
                request_id=req.request_id,
                task_id=req.task_id,
                step_id=req.step_id,
                tool_name=req.tool_name,
                risk_tier=req.risk_tier,
                arguments_digest=req.arguments_digest,
                issued_at=_utc_now_iso(),
                expires_at=_utc_now_iso(token_ttl),
                expires_monotonic=token_expires_mono,
                consumed=False,
            )
            self._tokens_by_secret[secret_token] = token
            return token

    def deny_request(self, request_id: str, *, reason: str | None = None) -> ApprovalRequest:
        now_mono = self._clock()
        with self._lock:
            req = self._requests.get(request_id)
            if req is None:
                raise ApprovalDecisionError(
                    "approval_request_not_found",
                    f"Approval request '{request_id}' was not found.",
                )
            if req.status == "pending" and now_mono > req.expires_monotonic:
                req.status = "expired"
                raise ApprovalDecisionError(
                    "approval_request_expired",
                    f"Approval request '{request_id}' has expired.",
                )
            if req.status != "pending":
                raise ApprovalDecisionError(
                    "approval_request_already_resolved",
                    f"Approval request '{request_id}' is already '{req.status}'.",
                )
            req.status = "denied"
            req.decision_reason = reason.strip()[:240] if reason else None
            return req

    def verify_and_consume_token(
        self,
        raw_token: str | None,
        *,
        task_id: str | None,
        step_id: str | None,
        tool_name: str,
        risk_tier: RiskTier,
        arguments_digest: str,
    ) -> ApprovalToken:
        if raw_token is None or not raw_token.strip():
            raise ApprovalRequiredError(tool_name, risk_tier)

        candidate = raw_token.strip()
        now_mono = self._clock()
        with self._lock:
            token = self._tokens_by_secret.get(candidate)
            if token is None:
                raise InvalidApprovalTokenError()

            expected_sig = self._compute_signature(
                token_id=token.token_id,
                request_id=token.request_id,
                task_id=token.task_id,
                step_id=token.step_id,
                tool_name=token.tool_name,
                risk_tier=token.risk_tier,
                arguments_digest=token.arguments_digest,
                expires_monotonic=token.expires_monotonic,
            )
            if not hmac.compare_digest(token.signature, expected_sig):
                raise InvalidApprovalTokenError("Approval token signature mismatch.")
            if token.consumed:
                raise ReplayApprovalTokenError(token.token_id)
            if now_mono > token.expires_monotonic:
                raise ExpiredApprovalTokenError()
            if token.tool_name != tool_name:
                raise ScopeMismatchApprovalTokenError(
                    f"Token authorized '{token.tool_name}', not '{tool_name}'."
                )
            if int(token.risk_tier) != int(risk_tier):
                raise ScopeMismatchApprovalTokenError("Token risk tier mismatch.")
            if token.task_id != task_id or token.step_id != step_id:
                raise ScopeMismatchApprovalTokenError(
                    "Token task_id/step_id scope does not match the requested step."
                )
            if token.arguments_digest != arguments_digest:
                raise ScopeMismatchApprovalTokenError(
                    "Tool arguments changed after approval was granted."
                )

            token.consumed = True
            return token
