"""Typed, risk-tiered Pydantic `ToolRegistry` enforcing strict validation (`PHASE-N N1`)."""

from __future__ import annotations

import re
from collections.abc import Awaitable, Callable, Mapping
from contextlib import suppress
from dataclasses import dataclass
from typing import Any

from pydantic import BaseModel, ValidationError

from echo_core.tools.audit import ToolAuditLogger, ToolAuditOutcome
from echo_core.tools.types import RiskTier

_TOOL_NAME_PATTERN = re.compile(r"^[a-z][a-z0-9_]*(\.[a-z0-9_]+)+$")


class ToolRegistryError(Exception):
    """Base error raised by `ToolRegistry` validation or lookup operations."""

    def __init__(self, code: str, message: str) -> None:
        super().__init__(message)
        self.code = code
        self.message = message


class ToolAlreadyRegisteredError(ToolRegistryError):
    """Raised when registering a duplicate tool name without `replace=True`."""

    def __init__(self, tool_name: str) -> None:
        super().__init__(
            "tool_already_registered",
            f"Tool '{tool_name}' is already registered.",
        )


class UnregisteredToolError(ToolRegistryError):
    """Raised whenever an unregistered tool name is queried or invoked."""

    def __init__(self, tool_name: str) -> None:
        super().__init__(
            "unregistered_tool",
            f"Tool '{tool_name}' is not registered in ToolRegistry.",
        )


class ToolValidationError(ToolRegistryError):
    """Raised when tool arguments violate the registered Pydantic input schema."""

    def __init__(self, tool_name: str, message: str, *, errors: list[Any] | None = None) -> None:
        super().__init__("invalid_tool_arguments", f"Tool '{tool_name}': {message}")
        self.errors = errors or []


class ToolOutputValidationError(ToolRegistryError):
    """Raised when tool execution returns output violating `output_model`."""

    def __init__(self, tool_name: str, message: str, *, errors: list[Any] | None = None) -> None:
        super().__init__("invalid_tool_output", f"Tool '{tool_name}': {message}")
        self.errors = errors or []


ToolHandler = Callable[[BaseModel], Awaitable[BaseModel] | BaseModel]


@dataclass(frozen=True, slots=True)
class ToolSpec:
    """Declarative specification for a typed ECHO agent tool."""

    name: str
    description: str
    risk_tier: RiskTier
    input_model: type[BaseModel]
    output_model: type[BaseModel]
    timeout_seconds: float = 15.0
    handler: ToolHandler | None = None

    def __post_init__(self) -> None:
        normalized_name = self.name.strip()
        if not _TOOL_NAME_PATTERN.match(normalized_name):
            raise ValueError(
                f"Invalid tool name {self.name!r}: expected lowercase dotted identifier "
                "(e.g. 'fs.read_excerpt')."
            )
        if not isinstance(self.risk_tier, RiskTier):
            raise TypeError(
                f"Tool '{normalized_name}' must declare an explicit RiskTier enum member."
            )
        if not (isinstance(self.input_model, type) and issubclass(self.input_model, BaseModel)):
            raise TypeError(
                f"Tool '{normalized_name}' input_model must subclass pydantic.BaseModel."
            )
        if not (isinstance(self.output_model, type) and issubclass(self.output_model, BaseModel)):
            raise TypeError(
                f"Tool '{normalized_name}' output_model must subclass pydantic.BaseModel."
            )
        if self.timeout_seconds <= 0 or self.timeout_seconds > 300:
            raise ValueError(
                f"Tool '{normalized_name}' timeout_seconds must be in (0, 300]."
            )

    @property
    def requires_approval(self) -> bool:
        return self.risk_tier.requires_approval

    def to_descriptor(self) -> dict[str, Any]:
        return {
            "name": self.name,
            "description": self.description,
            "risk_tier": int(self.risk_tier),
            "risk_label": self.risk_tier.label,
            "requires_approval": self.requires_approval,
            "timeout_seconds": self.timeout_seconds,
            "input_schema": self.input_model.model_json_schema(),
            "output_schema": self.output_model.model_json_schema(),
        }


@dataclass(frozen=True, slots=True)
class ValidatedToolCall:
    """Output of `ToolRegistry.validate_call`, guaranteed safe against unregistered/bad args."""

    spec: ToolSpec
    validated_input: BaseModel


class ToolRegistry:
    """Central catalog enforcing Pydantic schemas, mandatory `RiskTier`, and audit logging."""

    def __init__(self, *, audit_logger: ToolAuditLogger | None = None) -> None:
        self._specs: dict[str, ToolSpec] = {}
        self._audit_logger = audit_logger

    def attach_audit_logger(self, audit_logger: ToolAuditLogger | None) -> None:
        self._audit_logger = audit_logger

    def register(self, spec: ToolSpec, *, replace: bool = False) -> ToolSpec:
        if not isinstance(spec, ToolSpec):
            raise TypeError("Expected ToolSpec instance.")
        if spec.name in self._specs and not replace:
            raise ToolAlreadyRegisteredError(spec.name)
        self._specs[spec.name] = spec
        return spec

    def unregister(self, name: str) -> None:
        if name not in self._specs:
            raise UnregisteredToolError(name)
        del self._specs[name]

    def get(self, name: str) -> ToolSpec:
        spec = self._specs.get(name)
        if spec is None:
            raise UnregisteredToolError(name)
        return spec

    def contains(self, name: str) -> bool:
        return name in self._specs

    def list_specs(self, *, max_risk_tier: RiskTier | None = None) -> list[ToolSpec]:
        specs = [
            spec
            for spec in self._specs.values()
            if max_risk_tier is None or spec.risk_tier <= max_risk_tier
        ]
        return sorted(specs, key=lambda item: (int(item.risk_tier), item.name))

    def describe_tools(self, *, max_risk_tier: RiskTier | None = None) -> list[dict[str, Any]]:
        return [spec.to_descriptor() for spec in self.list_specs(max_risk_tier=max_risk_tier)]

    def validate_call(
        self,
        tool_name: str,
        raw_args: Mapping[str, Any] | BaseModel | None = None,
        *,
        task_id: str | None = None,
        step_id: str | None = None,
        record_audit: bool = True,
    ) -> ValidatedToolCall:
        normalized_name = tool_name.strip() if isinstance(tool_name, str) else ""
        spec = self._specs.get(normalized_name)
        raw_mapping: Mapping[str, Any]
        if isinstance(raw_args, BaseModel):
            raw_mapping = raw_args.model_dump()
        elif isinstance(raw_args, Mapping):
            raw_mapping = raw_args
        elif raw_args is None:
            raw_mapping = {}
        else:
            if spec is not None and record_audit and self._audit_logger is not None:
                with suppress(Exception):
                    self._audit_logger.record_event(
                        tool_name=spec.name,
                        risk_tier=spec.risk_tier,
                        outcome=ToolAuditOutcome.REJECTED_INVALID_ARGS,
                        arguments={"raw_type": type(raw_args).__name__},
                        task_id=task_id,
                        step_id=step_id,
                        error_code="invalid_tool_arguments",
                        error_message="Tool arguments must be a JSON object/mapping.",
                    )
            raise ToolValidationError(
                normalized_name or "<empty>",
                "Tool arguments must be a JSON object/mapping.",
            )

        if spec is None:
            if record_audit and self._audit_logger is not None:
                with suppress(Exception):
                    self._audit_logger.record_event(
                        tool_name=normalized_name or "<empty>",
                        risk_tier=RiskTier.GUI_AUTOMATION,
                        outcome=ToolAuditOutcome.REJECTED_UNREGISTERED,
                        arguments=raw_mapping,
                        task_id=task_id,
                        step_id=step_id,
                        error_code="unregistered_tool",
                        error_message=f"Tool '{normalized_name}' is not registered.",
                    )
            raise UnregisteredToolError(normalized_name or "<empty>")

        try:
            if isinstance(raw_args, spec.input_model):
                validated_input = raw_args
            else:
                validated_input = spec.input_model.model_validate(dict(raw_mapping))
        except ValidationError as exc:
            if record_audit and self._audit_logger is not None:
                with suppress(Exception):
                    self._audit_logger.record_event(
                        tool_name=spec.name,
                        risk_tier=spec.risk_tier,
                        outcome=ToolAuditOutcome.REJECTED_INVALID_ARGS,
                        arguments=raw_mapping,
                        task_id=task_id,
                        step_id=step_id,
                        error_code="invalid_tool_arguments",
                        error_message=str(exc),
                    )
            raise ToolValidationError(
                spec.name,
                str(exc),
                errors=list(exc.errors()),
            ) from exc

        if record_audit and self._audit_logger is not None:
            with suppress(Exception):
                self._audit_logger.record_event(
                    tool_name=spec.name,
                    risk_tier=spec.risk_tier,
                    outcome=ToolAuditOutcome.VALIDATED,
                    arguments=validated_input.model_dump(),
                    task_id=task_id,
                    step_id=step_id,
                )

        return ValidatedToolCall(spec=spec, validated_input=validated_input)

    def validate_output(
        self,
        tool_name: str,
        raw_output: Mapping[str, Any] | BaseModel,
    ) -> BaseModel:
        spec = self.get(tool_name)
        try:
            if isinstance(raw_output, spec.output_model):
                return raw_output
            if isinstance(raw_output, BaseModel):
                return spec.output_model.model_validate(raw_output.model_dump())
            if isinstance(raw_output, Mapping):
                return spec.output_model.model_validate(dict(raw_output))
        except ValidationError as exc:
            raise ToolOutputValidationError(
                spec.name,
                str(exc),
                errors=list(exc.errors()),
            ) from exc
        raise ToolOutputValidationError(
            spec.name,
            f"Expected BaseModel or mapping output, got {type(raw_output).__name__}.",
        )
