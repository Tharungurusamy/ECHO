"""Deterministic post-condition verification for completed agent steps (`PHASE-N N3`)."""

from __future__ import annotations

from collections.abc import Callable, Mapping, Sequence
from dataclasses import dataclass
from typing import Any

from pydantic import BaseModel

PostConditionPredicate = Callable[[BaseModel, Mapping[str, Any]], bool | tuple[bool, str]]


@dataclass(frozen=True, slots=True)
class VerificationResult:
    """Outcome of post-condition verification on a single executed tool step."""

    passed: bool
    summary: str
    error_code: str | None = None
    error_message: str | None = None


class Verifier:
    """Validates post-conditions after each tool execution before marking step completed."""

    def __init__(self) -> None:
        self._post_conditions: dict[str, PostConditionPredicate] = {}

    def register_post_condition(
        self,
        tool_name: str,
        predicate: PostConditionPredicate,
    ) -> None:
        self._post_conditions[tool_name.strip()] = predicate

    def verify_step_output(
        self,
        *,
        tool_name: str,
        output: BaseModel,
        step_args: Mapping[str, Any] = (),  # type: ignore[assignment]
        expected_output_keys: Sequence[str] = (),
    ) -> VerificationResult:
        if not isinstance(output, BaseModel):
            return VerificationResult(
                passed=False,
                summary=f"Tool '{tool_name}' did not return a typed BaseModel.",
                error_code="invalid_output_type",
                error_message="Output is not a validated BaseModel instance.",
            )

        payload = output.model_dump()
        for flag_key in ("ok", "success"):
            if flag_key in payload and payload[flag_key] is False:
                return VerificationResult(
                    passed=False,
                    summary=f"Tool '{tool_name}' reported '{flag_key}=False'.",
                    error_code="post_condition_failed",
                    error_message=f"Tool '{tool_name}' indicated failure via '{flag_key}=False'.",
                )

        for key in expected_output_keys:
            if key not in payload or payload[key] is None:
                return VerificationResult(
                    passed=False,
                    summary=f"Tool '{tool_name}' output missing expected field '{key}'.",
                    error_code="missing_expected_output",
                    error_message=f"Expected non-null output field '{key}' was absent.",
                )

        predicate = self._post_conditions.get(tool_name)
        if predicate is not None:
            args_map = dict(step_args) if isinstance(step_args, Mapping) else {}
            outcome = predicate(output, args_map)
            if isinstance(outcome, tuple):
                passed, reason = outcome
            else:
                passed = bool(outcome)
                reason = (
                    "Custom post-condition passed."
                    if passed
                    else f"Custom post-condition rejected output for '{tool_name}'."
                )
            if not passed:
                return VerificationResult(
                    passed=False,
                    summary=reason,
                    error_code="post_condition_failed",
                    error_message=reason,
                )

        return VerificationResult(
            passed=True,
            summary=f"Verified output for '{tool_name}'.",
        )
