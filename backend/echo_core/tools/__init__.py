"""Risk-tiered Pydantic tool contracts, registry, built-ins, and audit logging (`PHASE-N`)."""

from __future__ import annotations

from echo_core.tools.audit import ToolAuditLogger, ToolAuditOutcome, ToolAuditRecord
from echo_core.tools.builtin import (
    DEFAULT_ALLOWED_APPS,
    AppLauncher,
    AppOpenInput,
    AppOpenOutput,
    BrowserOpenUrlInput,
    BrowserOpenUrlOutput,
    FsOrganizeInput,
    FsOrganizeOutput,
    FsReadExcerptInput,
    FsReadExcerptOutput,
    FsSearchInput,
    FsSearchOutput,
    RagQueryHit,
    RagQueryInput,
    RagQueryOutput,
    UrlLauncher,
    register_builtin_tools,
)
from echo_core.tools.registry import (
    ToolAlreadyRegisteredError,
    ToolOutputValidationError,
    ToolRegistry,
    ToolRegistryError,
    ToolSpec,
    ToolValidationError,
    UnregisteredToolError,
    ValidatedToolCall,
)
from echo_core.tools.types import RiskTier

__all__ = [
    "AppLauncher",
    "AppOpenInput",
    "AppOpenOutput",
    "BrowserOpenUrlInput",
    "BrowserOpenUrlOutput",
    "DEFAULT_ALLOWED_APPS",
    "FsOrganizeInput",
    "FsOrganizeOutput",
    "FsReadExcerptInput",
    "FsReadExcerptOutput",
    "FsSearchInput",
    "FsSearchOutput",
    "RagQueryHit",
    "RagQueryInput",
    "RagQueryOutput",
    "RiskTier",
    "ToolAlreadyRegisteredError",
    "ToolAuditLogger",
    "ToolAuditOutcome",
    "ToolAuditRecord",
    "ToolOutputValidationError",
    "ToolRegistry",
    "ToolRegistryError",
    "ToolSpec",
    "ToolValidationError",
    "UnregisteredToolError",
    "UrlLauncher",
    "ValidatedToolCall",
    "register_builtin_tools",
]
