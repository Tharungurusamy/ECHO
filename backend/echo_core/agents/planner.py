"""Structured LLM/explicit agent `Planner` and `ToolSelector` (`PHASE-N N3`)."""

from __future__ import annotations

import json
import re
from collections.abc import Mapping, Sequence
from dataclasses import dataclass, field
from typing import Any

from echo_core.cognitive.router import ModelTierRouter
from echo_core.cognitive.types import ChatMessage, ChatRole, LLMRequestConfig, ModelTier
from echo_core.memory.procedural import ProceduralMemory
from echo_core.routing.service import NeuralRouterService
from echo_core.security.gate import SecurityGate, SecurityGateError
from echo_core.tools.builtin import DEFAULT_ALLOWED_APPS, resolve_allowed_app_name
from echo_core.tools.registry import ToolRegistry, ToolRegistryError, ToolSpec
from echo_core.tools.types import RiskTier

_JSON_FENCE_RE = re.compile(r"^\s*```(?:json)?\s*|\s*```\s*$", re.IGNORECASE)
_DIRECT_OPEN_APP_RE = re.compile(
    r"^(?:please\s+|can you\s+)?(?:open|launch|start)\s+(?:the\s+)?(.+?)(?:\s+please)?[.!]?$",
    re.IGNORECASE,
)
_DIRECT_EDIT_FILE_RE = re.compile(
    r"^(?:edit|update|modify)\s+(?:file\s+)?(/[^\s:]+)\s*:\s*(.+)$",
    re.IGNORECASE | re.DOTALL,
)
_DIRECT_WORKSPACE_EDIT_RE = re.compile(
    r"^(?:workspace\s+edit|project\s+edit|refactor\s+workspace)\s+(/[^\n:]+?)\s*:\s*(.+)$",
    re.IGNORECASE | re.DOTALL,
)


class PlannerError(RuntimeError):
    """Raised when planning fails, LLM returns invalid JSON, or tools/args fail validation."""

    def __init__(self, code: str, message: str) -> None:
        super().__init__(message)
        self.code = code
        self.message = message


@dataclass(frozen=True, slots=True)
class PlannedStep:
    """Validated step inside a `TaskPlan` ready for `TaskStore` queueing."""

    title: str
    tool_name: str
    tool_args: dict[str, Any] = field(default_factory=dict)
    risk_tier: RiskTier = RiskTier.READ_ONLY
    expected_output_keys: tuple[str, ...] = ()


@dataclass(frozen=True, slots=True)
class TaskPlan:
    """Validated multi-step plan produced by `Planner`."""

    goal: str
    steps: tuple[PlannedStep, ...]
    rationale: str = ""
    used_llm: bool = False
    matched_procedure_id: int | None = None


class ToolSelector:
    """Selects relevant registered tools and exports compact schemas for planning."""

    def __init__(self, registry: ToolRegistry) -> None:
        self.registry = registry

    def select_candidates(
        self,
        goal: str,
        *,
        max_risk_tier: RiskTier | None = None,
        limit: int = 8,
    ) -> list[ToolSpec]:
        specs = self.registry.list_specs(max_risk_tier=max_risk_tier)
        if not specs:
            return []
        goal_tokens = {
            tok for tok in re.findall(r"[a-z0-9]+", goal.lower()) if len(tok) >= 2
        }

        def _score(spec: ToolSpec) -> tuple[int, int, str]:
            haystack = f"{spec.name.replace('.', ' ')} {spec.description}".lower()
            overlap = sum(1 for tok in goal_tokens if tok in haystack)
            return (-overlap, int(spec.risk_tier), spec.name)

        ranked = sorted(specs, key=_score)
        return ranked[: max(1, min(limit, len(ranked)))]


class Planner:
    """Turns a user goal (and registered tools) into a schema-verified `TaskPlan`."""

    def __init__(
        self,
        *,
        registry: ToolRegistry,
        security_gate: SecurityGate,
        router: ModelTierRouter | None = None,
        neural_router: NeuralRouterService | None = None,
        procedural_memory: ProceduralMemory | None = None,
        max_steps: int = 8,
    ) -> None:
        self.registry = registry
        self.security_gate = security_gate
        self.router = router
        self.neural_router = neural_router
        self.procedural_memory = procedural_memory
        self.selector = ToolSelector(registry)
        self.max_steps = max(1, min(int(max_steps), 20))

    async def build_plan(
        self,
        goal: str,
        *,
        explicit_steps: Sequence[PlannedStep | Mapping[str, Any]] | None = None,
        tier: ModelTier | None = None,
        max_risk_tier: RiskTier | None = None,
    ) -> TaskPlan:
        cleaned_goal = goal.strip()
        if not cleaned_goal:
            raise PlannerError("empty_goal", "Task goal must not be empty.")

        if explicit_steps is not None:
            raw_steps = [self._coerce_step(item) for item in explicit_steps]
            validated = self._validate_steps(raw_steps)
            return TaskPlan(
                goal=cleaned_goal,
                steps=validated,
                rationale="Explicit step plan validated against ToolRegistry & SecurityGate.",
                used_llm=False,
            )

        if self.registry.contains("app.open") and (
            max_risk_tier is None or RiskTier.DESTRUCTIVE_EXTERNAL <= max_risk_tier
        ):
            direct_app = self._match_direct_allowed_app(cleaned_goal)
            if direct_app is not None:
                direct_steps = self._validate_steps(
                    [
                        PlannedStep(
                            title=f"Open {direct_app}",
                            tool_name="app.open",
                            tool_args={"app_name": direct_app},
                        )
                    ]
                )
                return TaskPlan(
                    goal=cleaned_goal,
                    steps=direct_steps,
                    rationale=f"Direct allowlisted app launch: {direct_app}.",
                    used_llm=False,
                )

        if not any(sep in cleaned_goal.lower() for sep in (" and ", " then ", ", ")):
            direct_web = self._match_direct_web_research(cleaned_goal)
            if direct_web is not None and self.registry.contains(direct_web.tool_name):
                spec = self.registry.get(direct_web.tool_name)
                if max_risk_tier is None or spec.risk_tier <= max_risk_tier:
                    try:
                        web_steps = self._validate_steps([direct_web])
                        return TaskPlan(
                            goal=cleaned_goal,
                            steps=web_steps,
                            rationale=f"Direct web research step: {direct_web.tool_name}.",
                            used_llm=False,
                        )
                    except PlannerError:
                        pass

        workspace_plan = await self._try_build_workspace_edit_plan(
            cleaned_goal,
            tier=tier,
            max_risk_tier=max_risk_tier,
        )
        if workspace_plan is not None:
            return workspace_plan

        edit_plan = await self._try_build_file_edit_plan(
            cleaned_goal,
            tier=tier,
            max_risk_tier=max_risk_tier,
        )
        if edit_plan is not None:
            return edit_plan

        project_plan = await self._try_build_project_plan(
            cleaned_goal,
            tier=tier,
            max_risk_tier=max_risk_tier,
        )
        if project_plan is not None:
            return project_plan

        if self.neural_router is not None and not any(
            sep in cleaned_goal.lower() for sep in (" and ", " then ", ", ")
        ):
            decision = self.neural_router.classify(
                cleaned_goal,
                security_gate=self.security_gate,
            )
            if decision.safety_blocked and decision.blocked_reason is not None:
                raise PlannerError(
                    decision.blocked_reason,
                    f"Blocked desktop goal by Stage DL-3 safety gate ({decision.blocked_reason}).",
                )
            if (
                decision.is_desktop_action
                and decision.tool_name is not None
                and self.registry.contains(decision.tool_name)
            ):
                try:
                    spec = self.registry.get(decision.tool_name)
                    if max_risk_tier is None or spec.risk_tier <= max_risk_tier:
                        neural_steps = self._validate_steps(
                            [
                                PlannedStep(
                                    title=decision.step_title or f"Run {decision.tool_name}",
                                    tool_name=decision.tool_name,
                                    tool_args=decision.tool_args,
                                )
                            ]
                        )
                        return TaskPlan(
                            goal=cleaned_goal,
                            steps=neural_steps,
                            rationale=(
                                f"Neural intent router ({decision.bundle_version}, "
                                f"p={decision.confidence:.2f}, "
                                f"{decision.latency_ms:.2f}ms): {decision.intent}."
                            ),
                            used_llm=False,
                        )
                except PlannerError:
                    pass

        if self.procedural_memory is not None:
            skill_match = self.procedural_memory.find_reusable_skill(cleaned_goal)
            if skill_match is not None:
                proc, score = skill_match
                raw_saved = proc.metadata.get("planned_steps") if proc.metadata else None
                if isinstance(raw_saved, list) and raw_saved:
                    try:
                        coerced = [self._coerce_step(item) for item in raw_saved]
                        if max_risk_tier is None or all(
                            self.registry.contains(step.tool_name)
                            and self.registry.get(step.tool_name).risk_tier <= max_risk_tier
                            for step in coerced
                        ):
                            validated_skill = self._validate_steps(coerced)
                            return TaskPlan(
                                goal=cleaned_goal,
                                steps=validated_skill,
                                rationale=(
                                    f"Replaying learned skill '{proc.title}' "
                                    f"(score={score:.2f}, ok={proc.success_count}, "
                                    f"fail={proc.failure_count})."
                                ),
                                used_llm=False,
                                matched_procedure_id=proc.id,
                            )
                    except PlannerError:
                        pass

        if self.router is None:
            raise PlannerError(
                "planner_unconfigured",
                "Cognitive router is unavailable to plan automatic steps.",
            )

        candidates = self.selector.select_candidates(
            cleaned_goal,
            max_risk_tier=max_risk_tier,
        )
        if not candidates:
            raise PlannerError(
                "no_tools_available",
                "No registered tools are available inside the requested risk tier.",
            )

        raw_text = await self._request_llm_plan(
            goal=cleaned_goal,
            candidates=candidates,
            tier=tier or self.router.config.default_tier,
        )
        parsed_steps, rationale = self._parse_llm_plan(raw_text)
        validated = self._validate_steps(parsed_steps)
        return TaskPlan(
            goal=cleaned_goal,
            steps=validated,
            rationale=rationale,
            used_llm=True,
        )

    async def _request_llm_plan(
        self,
        *,
        goal: str,
        candidates: Sequence[ToolSpec],
        tier: ModelTier,
    ) -> str:
        assert self.router is not None
        tool_catalog = [spec.to_descriptor() for spec in candidates]
        roots_text = ", ".join(str(p) for p in self.security_gate.policy.resolved_roots()) or "none"
        domains_text = (
            ", ".join(self.security_gate.policy.normalized_domains()) or "none"
        )
        apps_text = ", ".join(sorted(DEFAULT_ALLOWED_APPS))
        system_directive = (
            "You are ECHO's deterministic task planner. Return STRICT JSON ONLY matching:\n"
            '{"rationale": "<short string>", "steps": [{"title": "<short imperative>", '
            '"tool_name": "<exact registered tool name>", "tool_args": {<exact schema args>}, '
            '"expected_output_keys": []}]}\n'
            f"Do not exceed {self.max_steps} steps.\n"
            f"Runtime allowlists:\n"
            f"- Allowed file roots (always pass exact paths): {roots_text}\n"
            f"- Allowed apps for `app.open`: {apps_text}\n"
            f"- Allowed HTTPS domains for `browser.open_url`: {domains_text}\n"
            "- Free read-only web research tools: `web.wikipedia`, `web.search`, `web.fetch_page`\n"
            "- Workspace file tools: `fs.list_tree`, `fs.read_excerpt`, "
            "`fs.write_file` (overwrite=True edits existing files)\n"
            "- Project creation & sandboxed run (requires approval): "
            "`project.create`, `code.run`\n"
            f"Only call tools from this catalog:\n"
            f"{json.dumps(tool_catalog, ensure_ascii=False)}"
        )
        config = LLMRequestConfig(
            tier=tier,
            temperature=0.0,
            max_tokens=900,
            system_prompt=system_directive,
        )
        chunks: list[str] = []
        async for chunk in self.router.stream_chat(
            [ChatMessage(role=ChatRole.USER, content=f"Goal: {goal}")],
            config=config,
        ):
            if chunk.delta_text:
                chunks.append(chunk.delta_text)
        return "".join(chunks).strip()

    @staticmethod
    def _match_direct_allowed_app(goal: str) -> str | None:
        match = _DIRECT_OPEN_APP_RE.match(goal.strip())
        if match is None:
            return None
        candidate = match.group(1).strip()
        if not candidate or any(
            sep in candidate.lower() for sep in (" and ", ",", " then ", " with ")
        ):
            return None
        normalized_apps = {name.lower(): name for name in DEFAULT_ALLOWED_APPS}
        return resolve_allowed_app_name(candidate, normalized_apps)

    @staticmethod
    def _match_direct_web_research(goal: str) -> PlannedStep | None:
        from echo_core.tools.web_research import decide_chat_web_research

        decision = decide_chat_web_research(goal, mode="auto")
        if not decision.should_research or decision.strategy is None:
            return None
        if decision.strategy == "fetch":
            return PlannedStep(
                title="Fetch public web page",
                tool_name="web.fetch_page",
                tool_args={"url": decision.query_or_url},
            )
        if decision.strategy == "wikipedia":
            return PlannedStep(
                title="Search Wikipedia",
                tool_name="web.wikipedia",
                tool_args={"query": decision.query_or_url},
            )
        return PlannedStep(
            title="Search the web",
            tool_name="web.search",
            tool_args={"query": decision.query_or_url},
        )

    async def _try_build_project_plan(
        self,
        goal: str,
        *,
        tier: ModelTier | None,
        max_risk_tier: RiskTier | None,
    ) -> TaskPlan | None:
        if not self.registry.contains("project.create"):
            return None
        spec = self.registry.get("project.create")
        if max_risk_tier is not None and spec.risk_tier > max_risk_tier:
            return None

        from echo_core.tools.project_builder import (
            detect_project_build_goal,
            generate_project_bundle,
        )

        match = detect_project_build_goal(goal)
        if match is None:
            return None

        roots = self.security_gate.policy.resolved_roots()
        if not roots:
            return None

        target_root = roots[0]
        if match.root_hint:
            for candidate in roots:
                if candidate.name.lower() == match.root_hint.lower():
                    target_root = candidate
                    break

        target_dir = target_root / "EchoProjects" / match.slug
        if target_dir.exists():
            suffix_idx = 2
            while (target_root / "EchoProjects" / f"{match.slug}-{suffix_idx}").exists():
                suffix_idx += 1
            target_dir = target_root / "EchoProjects" / f"{match.slug}-{suffix_idx}"

        bundle = await generate_project_bundle(
            goal,
            title=match.title,
            router=self.router,
            tier=tier,
        )
        step = PlannedStep(
            title=f"Create project: {bundle.title}",
            tool_name="project.create",
            tool_args={
                "directory": str(target_dir),
                "title": bundle.title,
                "files": [
                    {"relative_path": f.relative_path, "content": f.content}
                    for f in bundle.files
                ],
                "entry_file": bundle.entry_file,
                "overwrite": False,
                "launch_entry": True,
            },
        )
        try:
            validated = self._validate_steps([step])
        except PlannerError:
            return None
        return TaskPlan(
            goal=goal,
            steps=validated,
            rationale=(
                f"Generated runnable project bundle '{bundle.title}' ({len(bundle.files)} files)."
            ),
            used_llm=bundle.used_llm,
        )

    async def _try_build_file_edit_plan(
        self,
        goal: str,
        *,
        tier: ModelTier | None,
        max_risk_tier: RiskTier | None,
    ) -> TaskPlan | None:
        match = _DIRECT_EDIT_FILE_RE.match(goal.strip())
        if match is None:
            return None
        if not self.registry.contains("fs.write_file"):
            return None
        spec = self.registry.get("fs.write_file")
        if max_risk_tier is not None and spec.risk_tier > max_risk_tier:
            raise PlannerError(
                "risk_tier_exceeded",
                "fs.write_file exceeds the requested maximum risk tier.",
            )

        raw_path, instruction = match.group(1).strip(), match.group(2).strip()
        if not instruction:
            raise PlannerError("empty_edit_instruction", "Edit instruction must not be empty.")
        try:
            target = self.security_gate.validate_path(raw_path)
        except SecurityGateError as exc:
            raise PlannerError(exc.code, exc.message) from exc

        from echo_core.tools.project_builder import (
            propose_file_edit,
            validate_write_target_extension,
        )

        try:
            validate_write_target_extension(target)
        except ValueError as exc:
            raise PlannerError("forbidden_file_type", str(exc)) from exc
        if not target.is_file():
            raise PlannerError(
                "target_not_found",
                f"Target file '{target}' does not exist.",
            )
        if self.router is None:
            raise PlannerError(
                "planner_unconfigured",
                "Cognitive router is unavailable to edit workspace files.",
            )

        try:
            existing = target.read_text(encoding="utf-8")
        except (OSError, UnicodeDecodeError) as exc:
            raise PlannerError(
                "unreadable_target",
                f"Could not read '{target.name}': {exc}",
            ) from exc

        try:
            updated = await propose_file_edit(
                target_name=target.name,
                existing_content=existing,
                instruction=instruction,
                router=self.router,
                tier=tier,
            )
        except ValueError as exc:
            raise PlannerError("invalid_ai_edit", str(exc)) from exc

        step = PlannedStep(
            title=f"Update {target.name}",
            tool_name="fs.write_file",
            tool_args={
                "path": str(target),
                "content": updated,
                "create_parents": False,
                "overwrite": True,
                "open_after_write": False,
            },
        )
        validated = self._validate_steps([step])
        return TaskPlan(
            goal=goal,
            steps=validated,
            rationale=f"AI-proposed update for '{target.name}' pending ApprovalSheet confirmation.",
            used_llm=True,
        )

    async def _try_build_workspace_edit_plan(
        self,
        goal: str,
        *,
        tier: ModelTier | None,
        max_risk_tier: RiskTier | None,
    ) -> TaskPlan | None:
        match = _DIRECT_WORKSPACE_EDIT_RE.match(goal.strip())
        if match is None or not self.registry.contains("fs.write_file"):
            return None
        write_spec = self.registry.get("fs.write_file")
        if max_risk_tier is not None and write_spec.risk_tier > max_risk_tier:
            raise PlannerError(
                "risk_tier_exceeded",
                "fs.write_file exceeds the requested maximum risk tier.",
            )

        raw_folder, instruction = match.group(1).strip(), match.group(2).strip()
        if not instruction:
            raise PlannerError(
                "empty_edit_instruction",
                "Workspace edit instruction must not be empty.",
            )
        try:
            folder = self.security_gate.validate_path(raw_folder)
        except SecurityGateError as exc:
            raise PlannerError(exc.code, exc.message) from exc
        if not folder.is_dir():
            raise PlannerError(
                "target_not_found",
                f"Workspace folder '{folder}' does not exist.",
            )
        if self.router is None:
            raise PlannerError(
                "planner_unconfigured",
                "Cognitive router is unavailable to edit workspace files.",
            )

        from echo_core.tools.project_builder import (
            gather_workspace_context_excerpts,
            propose_workspace_edits,
        )

        excerpts = gather_workspace_context_excerpts(
            folder, instruction, security_gate=self.security_gate
        )
        if not excerpts:
            raise PlannerError(
                "empty_workspace",
                f"No editable text files found inside '{folder.name}'.",
            )
        try:
            proposed, verify_script = await propose_workspace_edits(
                folder=folder,
                file_excerpts=excerpts,
                instruction=instruction,
                security_gate=self.security_gate,
                router=self.router,
                tier=tier,
            )
        except ValueError as exc:
            raise PlannerError("invalid_workspace_edit", str(exc)) from exc

        steps: list[PlannedStep] = [
            PlannedStep(
                title=f"Update {path_obj.name}",
                tool_name="fs.write_file",
                tool_args={
                    "path": str(path_obj),
                    "content": updated_text,
                    "create_parents": False,
                    "overwrite": True,
                    "open_after_write": False,
                },
            )
            for path_obj, updated_text, _diff in proposed
        ]
        if verify_script is not None and self.registry.contains("code.run"):
            run_spec = self.registry.get("code.run")
            if max_risk_tier is None or run_spec.risk_tier <= max_risk_tier:
                steps.append(
                    PlannedStep(
                        title=f"Verify {verify_script.name}",
                        tool_name="code.run",
                        tool_args={"path": str(verify_script)},
                    )
                )

        validated = self._validate_steps(steps[: self.max_steps])
        return TaskPlan(
            goal=goal,
            steps=validated,
            rationale=(
                f"Workspace multi-file update across {len(proposed)} file(s) "
                "pending ApprovalSheet confirmation."
            ),
            used_llm=True,
        )

    @staticmethod
    def _extract_json_object(raw_text: str) -> str:
        cleaned = _JSON_FENCE_RE.sub("", raw_text.strip()).strip()
        if cleaned.startswith("{") and cleaned.endswith("}"):
            return cleaned
        start = cleaned.find("{")
        if start == -1:
            return cleaned
        depth = 0
        in_string = False
        escaped = False
        for idx in range(start, len(cleaned)):
            ch = cleaned[idx]
            if escaped:
                escaped = False
                continue
            if ch == "\\" and in_string:
                escaped = True
                continue
            if ch == '"':
                in_string = not in_string
                continue
            if not in_string:
                if ch == "{":
                    depth += 1
                elif ch == "}":
                    depth -= 1
                    if depth == 0:
                        return cleaned[start : idx + 1]
        return cleaned

    def _parse_llm_plan(self, raw_text: str) -> tuple[list[PlannedStep], str]:
        cleaned = self._extract_json_object(raw_text)
        try:
            payload = json.loads(cleaned)
        except json.JSONDecodeError as exc:
            raise PlannerError(
                "invalid_plan_json",
                f"Planner returned non-JSON output: {exc}",
            ) from exc
        if not isinstance(payload, Mapping) or not isinstance(payload.get("steps"), list):
            raise PlannerError(
                "invalid_plan_structure",
                "Planner JSON must contain a 'steps' array.",
            )
        steps_raw = payload["steps"]
        if not steps_raw:
            raise PlannerError("empty_plan", "Planner returned zero steps.")
        if len(steps_raw) > self.max_steps:
            raise PlannerError(
                "plan_too_long",
                f"Planner proposed {len(steps_raw)} steps (max {self.max_steps}).",
            )
        rationale = str(payload.get("rationale") or "").strip()[:320]
        return [self._coerce_step(item) for item in steps_raw], rationale

    @staticmethod
    def _coerce_step(raw: PlannedStep | Mapping[str, Any]) -> PlannedStep:
        if isinstance(raw, PlannedStep):
            return raw
        if not isinstance(raw, Mapping):
            raise PlannerError("invalid_step_item", "Each planned step must be a JSON object.")
        title = str(raw.get("title") or "").strip()
        tool_name = str(raw.get("tool_name") or "").strip()
        raw_args = raw.get("tool_args") or {}
        if not isinstance(raw_args, Mapping):
            raise PlannerError("invalid_step_args", "Step 'tool_args' must be a JSON object.")
        expected = raw.get("expected_output_keys") or ()
        if not isinstance(expected, Sequence) or isinstance(expected, (str, bytes)):
            expected_tuple: tuple[str, ...] = ()
        else:
            expected_tuple = tuple(str(k) for k in expected if str(k).strip())
        if not title or not tool_name:
            raise PlannerError(
                "invalid_step_item",
                "Every step requires non-empty 'title' and 'tool_name'.",
            )
        return PlannedStep(
            title=title[:240],
            tool_name=tool_name,
            tool_args=dict(raw_args),
            expected_output_keys=expected_tuple,
        )

    def _validate_steps(self, steps: Sequence[PlannedStep]) -> tuple[PlannedStep, ...]:
        if not steps:
            raise PlannerError("empty_plan", "Task plan must include at least one step.")
        if len(steps) > self.max_steps:
            raise PlannerError(
                "plan_too_long",
                f"Task plan exceeds maximum step limit ({self.max_steps}).",
            )
        verified: list[PlannedStep] = []
        for idx, step in enumerate(steps):
            try:
                validated = self.registry.validate_call(
                    step.tool_name,
                    step.tool_args,
                    record_audit=False,
                )
                self.security_gate.inspect_and_check_containment(
                    validated,
                    record_blocked_audit=False,
                )
            except (ToolRegistryError, SecurityGateError) as exc:
                raise PlannerError(
                    getattr(exc, "code", "invalid_planned_step"),
                    f"Planned step {idx} ('{step.tool_name}') rejected: {exc}",
                ) from exc

            verified.append(
                PlannedStep(
                    title=step.title,
                    tool_name=validated.spec.name,
                    tool_args=validated.validated_input.model_dump(),
                    risk_tier=validated.spec.risk_tier,
                    expected_output_keys=step.expected_output_keys,
                )
            )
        return tuple(verified)
