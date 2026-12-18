"""`SecurityGate` allowlists, `realpath` containment & non-bypassable tool guard (`PHASE-N N2`)."""

from __future__ import annotations

import ipaddress
import os
import time
from collections.abc import Mapping, Sequence
from contextlib import suppress
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any
from urllib.parse import urlparse

from pydantic import BaseModel

from echo_core.security.approval import (
    ApprovalError,
    ApprovalManager,
    ApprovalToken,
    canonical_arguments_digest,
)
from echo_core.tools.audit import ToolAuditLogger, ToolAuditOutcome
from echo_core.tools.registry import ToolRegistry, ValidatedToolCall
from echo_core.tools.types import RiskTier

_DEFAULT_PATH_KEYS: frozenset[str] = frozenset(
    {
        "path",
        "root",
        "file_path",
        "dir_path",
        "directory",
        "source_path",
        "dest_path",
        "target_path",
        "destination",
        "output_path",
        "paths",
        "source_paths",
    }
)
_DEFAULT_URL_KEYS: frozenset[str] = frozenset(
    {
        "url",
        "uri",
        "href",
        "endpoint",
        "urls",
    }
)
_FORBIDDEN_SYSTEM_NAMES: frozenset[str] = frozenset(
    {
        "/System",
        "/etc",
        "/private/etc",
        "/private/var/db",
        "/Library/Keychains",
    }
)


class SecurityGateError(PermissionError):
    """Base security rejection raised before executing any out-of-scope or unapproved call."""

    def __init__(self, code: str, message: str) -> None:
        super().__init__(message)
        self.code = code
        self.message = message


class PathContainmentError(SecurityGateError):
    """Raised when a path uses traversal, symlink escape, or targets outside allowed roots."""

    def __init__(self, message: str, *, code: str = "path_outside_allowlist") -> None:
        super().__init__(code, message)


class DomainNotAllowedError(SecurityGateError):
    """Raised when a URL uses an unsafe scheme, raw IP literal, or unapproved domain."""

    def __init__(self, message: str, *, code: str = "domain_not_allowlisted") -> None:
        super().__init__(code, message)


@dataclass(frozen=True, slots=True)
class SecurityPolicyConfig:
    """Allowlists governing workspace filesystem containment and external domains."""

    allowed_roots: tuple[Path, ...] = ()
    allowed_domains: tuple[str, ...] = ()
    allow_localhost: bool = False
    allow_public_web_read: bool = False
    path_argument_keys: frozenset[str] = _DEFAULT_PATH_KEYS
    url_argument_keys: frozenset[str] = _DEFAULT_URL_KEYS

    def resolved_roots(self) -> tuple[Path, ...]:
        normalized: list[Path] = []
        for raw_root in self.allowed_roots:
            real = Path(os.path.realpath(os.path.expanduser(str(raw_root))))
            if str(real) == "/":
                raise PathContainmentError(
                    "Refusing filesystem root '/' as an allowlisted directory.",
                    code="invalid_allowlist_root",
                )
            normalized.append(real)
        return tuple(normalized)

    @classmethod
    def default_desktop(cls, *, home: Path | None = None) -> SecurityPolicyConfig:
        """Build default macOS user-folder & safe-domain allowlists for live sidecar runs."""
        base_home = (home or Path.home()).expanduser().resolve()
        candidate_dirs = (
            base_home / "Desktop",
            base_home / "Documents",
            base_home / "Downloads",
        )
        roots = tuple(path for path in candidate_dirs if path.is_dir())
        return cls(
            allowed_roots=roots,
            allowed_domains=(
                "docs.python.org",
                "developer.apple.com",
                "github.com",
                "google.com",
                "ollama.com",
                "wikipedia.org",
                "en.wikipedia.org",
                "duckduckgo.com",
                "pypi.org",
                "stackoverflow.com",
            ),
            allow_localhost=False,
            allow_public_web_read=True,
        )

    def normalized_domains(self) -> tuple[str, ...]:
        domains: list[str] = []
        for domain in self.allowed_domains:
            cleaned = domain.strip().lower().lstrip(".")
            if cleaned and cleaned not in domains:
                domains.append(cleaned)
        return tuple(domains)


@dataclass(frozen=True, slots=True)
class SecurityAuthorizationDecision:
    """Proof that containment checks passed and any required ApprovalToken was consumed."""

    tool_name: str
    risk_tier: RiskTier
    authorized_paths: tuple[Path, ...] = ()
    authorized_urls: tuple[str, ...] = ()
    approval_token: ApprovalToken | None = None


@dataclass(frozen=True, slots=True)
class SecurityPreflightResult:
    """Containment & target extraction summary prior to requesting Tier 2/3 ApprovalToken."""

    tool_name: str
    risk_tier: RiskTier
    authorized_paths: tuple[Path, ...] = ()
    authorized_urls: tuple[str, ...] = ()


@dataclass(slots=True)
class SecurityGate:
    """Enforces workspace `realpath` containment, domain allowlists, and `ApprovalToken` rules."""

    policy: SecurityPolicyConfig = field(default_factory=SecurityPolicyConfig)
    approval_manager: ApprovalManager = field(default_factory=ApprovalManager)
    audit_logger: ToolAuditLogger | None = None

    def validate_path(self, raw_path: str) -> Path:
        if not isinstance(raw_path, str) or not raw_path.strip():
            raise PathContainmentError("Path must be a non-empty string.", code="invalid_path")
        if "\x00" in raw_path:
            raise PathContainmentError("Path contains forbidden NUL byte.", code="invalid_path")

        roots = self.policy.resolved_roots()
        if not roots:
            raise PathContainmentError(
                "No workspace/folder roots are configured in the allowlist.",
                code="empty_path_allowlist",
            )

        expanded = Path(os.path.expanduser(raw_path.strip()))
        if not expanded.is_absolute():
            candidate = Path(os.path.realpath(str(roots[0] / expanded)))
        else:
            candidate = Path(os.path.realpath(str(expanded)))

        # Defense-in-depth block on OS security roots and ~/.ssh even across symlinks.
        ssh_dir = Path(os.path.realpath(str(Path.home() / ".ssh")))
        forbidden = (*[Path(os.path.realpath(p)) for p in _FORBIDDEN_SYSTEM_NAMES], ssh_dir)
        for blocked in forbidden:
            try:
                candidate.relative_to(blocked)
                raise PathContainmentError(
                    f"Access to protected system path '{candidate}' is prohibited.",
                    code="protected_system_path",
                )
            except ValueError:
                pass

        for allowed_root in roots:
            try:
                candidate.relative_to(allowed_root)
                return candidate
            except ValueError:
                continue

        raise PathContainmentError(
            f"Path '{raw_path}' resolves to '{candidate}' outside allowlisted roots."
        )

    def validate_url(self, raw_url: str) -> str:
        if not isinstance(raw_url, str) or not raw_url.strip():
            raise DomainNotAllowedError("URL must be a non-empty string.", code="invalid_url")
        cleaned = raw_url.strip()
        if any(ch.isspace() for ch in cleaned):
            raise DomainNotAllowedError("URL must not contain whitespace.", code="invalid_url")

        parsed = urlparse(cleaned)
        scheme = parsed.scheme.lower()
        if scheme not in {"http", "https"}:
            raise DomainNotAllowedError(
                f"URL scheme '{scheme or '<none>'}' is blocked; only http/https allowed.",
                code="forbidden_url_scheme",
            )
        if parsed.username or parsed.password:
            raise DomainNotAllowedError(
                "Embedded credentials in URLs are prohibited.",
                code="forbidden_url_credentials",
            )
        hostname = (parsed.hostname or "").strip().lower().rstrip(".")
        if not hostname:
            raise DomainNotAllowedError("URL hostname is missing.", code="invalid_url")

        if hostname == "localhost":
            if self.policy.allow_localhost:
                return cleaned
            raise DomainNotAllowedError("Localhost URLs are disabled by security policy.")

        # Block raw IPv4/IPv6 literals (prevents SSRF against link-local/private ranges).
        try:
            ipaddress.ip_address(hostname)
        except ValueError:
            pass
        else:
            raise DomainNotAllowedError(
                f"Direct IP literal host '{hostname}' is blocked by security policy.",
                code="forbidden_ip_literal",
            )

        allowed = self.policy.normalized_domains()
        if not allowed:
            raise DomainNotAllowedError(
                "No domains are configured in the security allowlist.",
                code="empty_domain_allowlist",
            )

        for domain in allowed:
            if hostname == domain or hostname.endswith(f".{domain}"):
                return cleaned

        raise DomainNotAllowedError(
            f"Host '{hostname}' is not on ECHO's allowlisted domains."
        )

    def validate_public_url(self, raw_url: str) -> str:
        """Validate a public HTTP/HTTPS web-read URL via SSRF protection rules."""
        from echo_core.tools.web_research import WebResearchError, validate_public_web_url

        try:
            return validate_public_web_url(
                raw_url,
                allow_localhost=self.policy.allow_localhost,
            )
        except WebResearchError as exc:
            raise DomainNotAllowedError(exc.message, code=exc.code) from exc

    def inspect_and_check_containment(
        self,
        validated_call: ValidatedToolCall,
        *,
        task_id: str | None = None,
        step_id: str | None = None,
        record_blocked_audit: bool = True,
    ) -> SecurityPreflightResult:
        args_dict = validated_call.validated_input.model_dump()
        paths, urls = self._extract_targets(args_dict)
        is_public_web_read = (
            self.policy.allow_public_web_read
            and validated_call.spec.risk_tier is RiskTier.READ_ONLY
            and validated_call.spec.name.startswith("web.")
        )

        try:
            checked_paths = tuple(self.validate_path(p) for p in paths)
            checked_urls = tuple(
                self.validate_public_url(u) if is_public_web_read else self.validate_url(u)
                for u in urls
            )
        except SecurityGateError as exc:
            if record_blocked_audit:
                self._audit_blocked(
                    validated_call=validated_call,
                    args_dict=args_dict,
                    task_id=task_id,
                    step_id=step_id,
                    error_code=exc.code,
                    error_message=exc.message,
                )
            raise

        return SecurityPreflightResult(
            tool_name=validated_call.spec.name,
            risk_tier=validated_call.spec.risk_tier,
            authorized_paths=checked_paths,
            authorized_urls=checked_urls,
        )

    def authorize_call(
        self,
        validated_call: ValidatedToolCall,
        *,
        task_id: str | None = None,
        step_id: str | None = None,
        approval_token: str | None = None,
    ) -> SecurityAuthorizationDecision:
        preflight = self.inspect_and_check_containment(
            validated_call,
            task_id=task_id,
            step_id=step_id,
            record_blocked_audit=True,
        )
        args_dict = validated_call.validated_input.model_dump()
        tier = validated_call.spec.risk_tier

        if not tier.requires_approval:
            return SecurityAuthorizationDecision(
                tool_name=validated_call.spec.name,
                risk_tier=tier,
                authorized_paths=preflight.authorized_paths,
                authorized_urls=preflight.authorized_urls,
                approval_token=None,
            )

        digest = canonical_arguments_digest(args_dict)
        try:
            consumed_token = self.approval_manager.verify_and_consume_token(
                approval_token,
                task_id=task_id,
                step_id=step_id,
                tool_name=validated_call.spec.name,
                risk_tier=tier,
                arguments_digest=digest,
            )
        except ApprovalError as exc:
            self._audit_blocked(
                validated_call=validated_call,
                args_dict=args_dict,
                task_id=task_id,
                step_id=step_id,
                error_code=exc.code,
                error_message=exc.message,
            )
            raise SecurityGateError(exc.code, exc.message) from exc

        return SecurityAuthorizationDecision(
            tool_name=validated_call.spec.name,
            risk_tier=tier,
            authorized_paths=preflight.authorized_paths,
            authorized_urls=preflight.authorized_urls,
            approval_token=consumed_token,
        )

    def _extract_targets(
        self, args_dict: Mapping[str, Any]
    ) -> tuple[list[str], list[str]]:
        paths: list[str] = []
        urls: list[str] = []

        def _visit(node: Any, key_name: str | None = None) -> None:
            if key_name is not None:
                lower = key_name.strip().lower()
                if lower in self.policy.path_argument_keys:
                    if isinstance(node, str):
                        paths.append(node)
                    elif isinstance(node, Sequence) and not isinstance(node, (bytes, bytearray)):
                        for item in node:
                            if isinstance(item, str):
                                paths.append(item)
                    return
                if lower in self.policy.url_argument_keys:
                    if isinstance(node, str):
                        urls.append(node)
                    elif isinstance(node, Sequence) and not isinstance(node, (bytes, bytearray)):
                        for item in node:
                            if isinstance(item, str):
                                urls.append(item)
                    return

            if isinstance(node, Mapping):
                for sub_key, sub_val in node.items():
                    _visit(sub_val, str(sub_key))
            elif isinstance(node, Sequence) and not isinstance(node, (str, bytes, bytearray)):
                for item in node:
                    _visit(item, None)

        _visit(args_dict, None)
        return paths, urls

    def _audit_blocked(
        self,
        *,
        validated_call: ValidatedToolCall,
        args_dict: Mapping[str, Any],
        task_id: str | None,
        step_id: str | None,
        error_code: str,
        error_message: str,
    ) -> None:
        if self.audit_logger is None:
            return
        with suppress(Exception):
            self.audit_logger.record_event(
                tool_name=validated_call.spec.name,
                risk_tier=validated_call.spec.risk_tier,
                outcome=ToolAuditOutcome.REJECTED_BLOCKED,
                arguments=args_dict,
                task_id=task_id,
                step_id=step_id,
                error_code=error_code,
                error_message=error_message,
            )


class GuardedToolExecutor:
    """Single non-bypassable gateway coupling `ToolRegistry` + `SecurityGate` execution."""

    def __init__(
        self,
        *,
        registry: ToolRegistry,
        security_gate: SecurityGate,
        audit_logger: ToolAuditLogger | None = None,
    ) -> None:
        self.registry = registry
        self.security_gate = security_gate
        self.audit_logger = audit_logger

    async def execute_authorized(
        self,
        tool_name: str,
        raw_args: Mapping[str, Any] | BaseModel | None = None,
        *,
        task_id: str | None = None,
        step_id: str | None = None,
        approval_token: str | None = None,
    ) -> BaseModel:
        validated = self.registry.validate_call(
            tool_name,
            raw_args,
            task_id=task_id,
            step_id=step_id,
            record_audit=True,
        )
        decision = self.security_gate.authorize_call(
            validated,
            task_id=task_id,
            step_id=step_id,
            approval_token=approval_token,
        )
        handler = validated.spec.handler
        if handler is None:
            raise SecurityGateError(
                "tool_handler_unconfigured",
                f"Tool '{validated.spec.name}' has no executable handler registered.",
            )

        start = time.monotonic()
        try:
            maybe_result = handler(validated.validated_input)
            if hasattr(maybe_result, "__await__"):
                raw_output = await maybe_result
            else:
                raw_output = maybe_result
            typed_output = self.registry.validate_output(validated.spec.name, raw_output)
        except Exception as exc:
            elapsed_ms = (time.monotonic() - start) * 1000.0
            if self.audit_logger is not None:
                with suppress(Exception):
                    self.audit_logger.record_event(
                        tool_name=validated.spec.name,
                        risk_tier=validated.spec.risk_tier,
                        outcome=ToolAuditOutcome.FAILED,
                        arguments=validated.validated_input.model_dump(),
                        task_id=task_id,
                        step_id=step_id,
                        error_code=getattr(exc, "code", type(exc).__name__),
                        error_message=str(exc),
                        approval_token_id=(
                            decision.approval_token.token_id if decision.approval_token else None
                        ),
                        duration_ms=elapsed_ms,
                    )
            raise

        elapsed_ms = (time.monotonic() - start) * 1000.0
        if self.audit_logger is not None:
            with suppress(Exception):
                self.audit_logger.record_event(
                    tool_name=validated.spec.name,
                    risk_tier=validated.spec.risk_tier,
                    outcome=ToolAuditOutcome.EXECUTED,
                    arguments=validated.validated_input.model_dump(),
                    task_id=task_id,
                    step_id=step_id,
                    approval_token_id=(
                        decision.approval_token.token_id if decision.approval_token else None
                    ),
                    duration_ms=elapsed_ms,
                )
        return typed_output
