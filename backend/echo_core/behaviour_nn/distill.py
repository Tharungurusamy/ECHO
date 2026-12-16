"""Local Ollama teacher distillation & telemetry retraining pipeline (`BehaviourMLP v0.2.0`)."""

from __future__ import annotations

import argparse
import asyncio
import json
import random
from collections.abc import Sequence
from pathlib import Path

from pydantic import BaseModel, ConfigDict, Field

from echo_core.behaviour_nn.bundle import (
    export_model_bundle,
    load_verified_bundle,
    resolve_default_model_bundle_dir,
)
from echo_core.behaviour_nn.dataset import (
    BehaviourSample,
    DatasetSplitBundle,
    _signature,
    build_bootstrap_dataset,
    validate_dataset,
)
from echo_core.behaviour_nn.eval import (
    EvaluationMetrics,
    GoldenEvaluationReport,
    evaluate_golden_cases,
    evaluate_model_on_samples,
)
from echo_core.behaviour_nn.schema import (
    ACTIVITY_STATES_V1,
    BEHAVIOUR_CLASSES_V1,
    CONTEXT_CATEGORIES_V1,
    FeatureSchema,
)
from echo_core.behaviour_nn.sim.environment import DesktopSimState, feasible_actions_for_state
from echo_core.behaviour_nn.sim.replay import ReplayDatasetBuilder
from echo_core.behaviour_nn.train import TrainingConfig, train_behaviour_model
from echo_core.cognitive.provider import LLMProvider
from echo_core.cognitive.providers.openai_compatible import OpenAICompatibleProvider
from echo_core.cognitive.types import (
    ChatMessage,
    ChatRole,
    LLMRequestConfig,
    ModelTier,
    ProviderKind,
)
from echo_core.config import EchoCoreConfig


class TeacherBehaviourDecision(BaseModel):
    """Structured JSON decision returned by local Ollama teacher for a desktop state."""

    model_config = ConfigDict(extra="ignore")

    behaviour_id: str = Field(min_length=1, max_length=64)
    confidence: float = Field(default=0.85, ge=0.0, le=1.0)
    rationale: str = Field(default="", max_length=240)


class DistillationBatchReport(BaseModel):
    """Summary of Ollama teacher labeling + telemetry replay ingestion."""

    scenarios_requested: int
    accepted_teacher_samples: int
    rejected_unsafe_or_invalid: int
    skipped_split_leakage: int
    accepted_replay_samples: int
    model_used: str


class RetrainPromotionReport(BaseModel):
    """Audit metrics and promotion outcome for candidate BehaviourMLP retraining."""

    target_version: str
    promoted: bool
    rejection_reasons: list[str]
    bundle_dir: str | None
    param_count: int
    temperature: float
    train_samples: int
    val_samples: int
    golden_samples: int
    val_metrics: EvaluationMetrics
    golden_report: GoldenEvaluationReport
    baseline_val_top1: float
    baseline_golden_top1: float
    baseline_safety_violations: int
    distillation: DistillationBatchReport


def generate_teacher_scenarios(
    *,
    seed: int = 42,
    count: int = 36,
) -> list[DesktopSimState]:
    """Generate diverse, non-sensitive desktop states bounded by v1 feature definitions."""
    rng = random.Random(seed)
    scenarios: list[DesktopSimState] = []
    for idx in range(max(1, count)):
        context_cat = rng.choice(CONTEXT_CATEGORIES_V1)
        activity = rng.choice(ACTIVITY_STATES_V1)
        is_typing = activity == "active" and rng.random() < 0.25
        is_fullscreen = activity == "active" and rng.random() < 0.12
        is_quiet = rng.random() < 0.15
        away_norm = rng.uniform(0.38, 0.95) if activity == "away" else 0.0
        user_interact = activity == "active" and not is_typing and rng.random() < 0.14
        scenarios.append(
            DesktopSimState(
                step_index=idx,
                hour_of_day=round(rng.uniform(0.0, 23.75), 2),
                energy=round(rng.uniform(0.15, 0.98), 3),
                engagement=round(rng.uniform(0.15, 0.95), 3),
                curiosity=round(rng.uniform(0.20, 0.95), 3),
                typing_recency_norm=1.0 if is_typing else round(rng.uniform(0.0, 0.45), 3),
                away_duration_norm=round(away_norm, 3),
                wander_mult_norm=round(rng.uniform(0.2, 0.95), 3),
                idle_mult_norm=round(rng.uniform(0.2, 0.85), 3),
                ambient_mult_norm=round(rng.uniform(0.2, 0.9), 3),
                is_fullscreen=is_fullscreen,
                is_quiet_mode=is_quiet,
                is_autonomous_movement_enabled=True,
                allows_wandering_by_policy=(not is_quiet and not is_fullscreen and not is_typing),
                allows_ambient_cues_by_policy=(not is_quiet and not is_fullscreen),
                context_category=context_cat,
                activity_state=activity,
                is_typing_suppressed=is_typing,
                interaction_recency_norm=1.0 if user_interact else round(rng.uniform(0.0, 0.5), 3),
                user_returned_from_away=(activity == "active" and rng.random() < 0.12),
                user_initiated_interaction=user_interact,
            )
        )
    return scenarios


def _build_teacher_messages(
    state: DesktopSimState,
    feasible: Sequence[str],
) -> list[ChatMessage]:
    system_prompt = (
        "You label unobtrusive desktop companion behaviour for ECHO. "
        "Choose the single best `behaviour_id` ONLY from `feasible_actions`. "
        "Prefer `sleep`/`idle` at late night or away/low energy, `work_focus` during active "
        "development/writing without interrupting typing, `greet` on return from away, and "
        "`wander`/`look_around` only when relaxed idle & curious. Return JSON strictly matching "
        '{"behaviour_id": "<choice>", "confidence": 0.9, "rationale": "<short reason>"}.'
    )
    payload = {
        "context_category": state.context_category,
        "activity_state": state.activity_state,
        "hour_of_day": state.hour_of_day,
        "energy": state.energy,
        "engagement": state.engagement,
        "curiosity": state.curiosity,
        "is_typing_suppressed": state.is_typing_suppressed,
        "is_fullscreen": state.is_fullscreen,
        "is_quiet_mode": state.is_quiet_mode,
        "user_returned_from_away": state.user_returned_from_away,
        "user_initiated_interaction": state.user_initiated_interaction,
        "feasible_actions": list(feasible),
    }
    return [
        ChatMessage(role=ChatRole.SYSTEM, content=system_prompt),
        ChatMessage(
            role=ChatRole.USER,
            content=f"Pick the optimal behaviour for this state:\n{json.dumps(payload)}",
        ),
    ]


class OllamaBehaviourTeacher:
    """Distills structured unobtrusive decisions from a local Ollama `LLMProvider`."""

    def __init__(
        self,
        *,
        provider: LLMProvider | None = None,
        model: str = "qwen2.5:7b",
        base_url: str = "http://127.0.0.1:11434/v1",
        min_confidence: float = 0.55,
    ) -> None:
        self.provider: LLMProvider = provider or OpenAICompatibleProvider(
            provider=ProviderKind.OLLAMA_LOCAL,
            base_url=base_url,
        )
        self.model = model.strip() or "qwen2.5:7b"
        self.min_confidence = max(0.0, min(1.0, float(min_confidence)))

    async def label_scenarios(
        self,
        scenarios: Sequence[DesktopSimState],
        *,
        schema: FeatureSchema | None = None,
        blocked_signatures: set[tuple[float, ...]] | None = None,
        timeout_per_call_seconds: float = 20.0,
    ) -> tuple[list[BehaviourSample], int, int]:
        """Query local Ollama cleanly, rejecting unsafe/out-of-mask or leaky predictions."""
        resolved_schema = schema or FeatureSchema.load_default()
        blocked = set(blocked_signatures or set())
        accepted: list[BehaviourSample] = []
        rejected_unsafe = 0
        skipped_leakage = 0

        for idx, state in enumerate(scenarios):
            feasible = feasible_actions_for_state(state)
            if not feasible:
                rejected_unsafe += 1
                continue
            features = state.encode_features()
            sig = _signature(features)
            if sig in blocked:
                skipped_leakage += 1
                continue

            try:
                decision = await self.provider.generate_structured(
                    _build_teacher_messages(state, feasible),
                    TeacherBehaviourDecision,
                    model=self.model,
                    config=LLMRequestConfig(
                        tier=ModelTier.FAST,
                        temperature=0.0,
                        max_tokens=160,
                        timeout_seconds=timeout_per_call_seconds,
                    ),
                )
            except Exception:
                rejected_unsafe += 1
                continue

            choice = decision.behaviour_id.strip().lower()
            if (
                choice not in BEHAVIOUR_CLASSES_V1
                or choice not in feasible
                or decision.confidence < self.min_confidence
            ):
                rejected_unsafe += 1
                continue

            label_idx = resolved_schema.class_index(choice)
            blocked.add(sig)
            accepted.append(
                BehaviourSample(
                    sample_id=f"ollama_teacher_{idx:04d}_{choice}",
                    split="train",
                    scenario_name=f"ollama_{state.context_category}_{state.activity_state}",
                    features=features,
                    label=choice,
                    label_index=label_idx,
                    is_safety_override=(
                        state.is_typing_suppressed
                        or state.is_quiet_mode
                        or state.is_fullscreen
                        or state.activity_state in {"locked", "sleeping"}
                    ),
                )
            )

        return accepted, rejected_unsafe, skipped_leakage


def collect_replay_teacher_samples(
    telemetry_paths: Sequence[Path],
    *,
    schema: FeatureSchema | None = None,
    blocked_signatures: set[tuple[float, ...]] | None = None,
) -> tuple[list[BehaviourSample], int]:
    """Extract safe, positive-reward training samples from real `telemetry.jsonl` logs."""
    resolved_schema = schema or FeatureSchema.load_default()
    existing = [Path(p) for p in telemetry_paths if Path(p).is_file()]
    if not existing:
        return [], 0

    builder = ReplayDatasetBuilder(schema=resolved_schema)
    transitions = []
    for path in existing:
        transitions.extend(builder.parse_telemetry_jsonl(path))
    blocked = set(blocked_signatures or set())
    samples: list[BehaviourSample] = []
    skipped = 0

    for idx, tr in enumerate(transitions):
        if tr.premask_unsafe or tr.reward < 0.0:
            continue
        if tr.action not in BEHAVIOUR_CLASSES_V1:
            continue
        sig = _signature(tr.features)
        if sig in blocked:
            skipped += 1
            continue
        blocked.add(sig)
        samples.append(
            BehaviourSample(
                sample_id=f"replay_tel_{idx:05d}_{tr.action}",
                split="train",
                scenario_name="real_telemetry_replay",
                features=tr.features,
                label=tr.action,
                label_index=tr.action_index,
                is_safety_override=False,
            )
        )
    return samples, skipped


async def build_distilled_dataset_bundle(
    *,
    teacher: OllamaBehaviourTeacher | None = None,
    telemetry_paths: Sequence[Path] = (),
    seed: int = 42,
    num_teacher_scenarios: int = 36,
    schema: FeatureSchema | None = None,
) -> tuple[DatasetSplitBundle, DistillationBatchReport]:
    """Merge frozen `v1` val/golden + bootstrap train + Ollama teacher + telemetry samples."""
    resolved_schema = schema or FeatureSchema.load_default()
    base = build_bootstrap_dataset(seed=seed, schema=resolved_schema)
    blocked = {
        *(_signature(s.features) for s in base.train),
        *(_signature(s.features) for s in base.val),
        *(_signature(s.features) for s in base.golden),
    }

    active_teacher = teacher or OllamaBehaviourTeacher()
    scenarios = generate_teacher_scenarios(seed=seed + 7, count=num_teacher_scenarios)
    teacher_samples, rejected_cnt, teacher_leaks = await active_teacher.label_scenarios(
        scenarios,
        schema=resolved_schema,
        blocked_signatures=blocked,
    )
    for item in teacher_samples:
        blocked.add(_signature(item.features))

    replay_samples, replay_leaks = collect_replay_teacher_samples(
        telemetry_paths,
        schema=resolved_schema,
        blocked_signatures=blocked,
    )

    merged = DatasetSplitBundle(
        schema_version=resolved_schema.schema_version,
        schema_hash=resolved_schema.schema_hash,
        train=[*base.train, *teacher_samples, *replay_samples],
        val=base.val,
        golden=base.golden,
    )
    report = DistillationBatchReport(
        scenarios_requested=len(scenarios),
        accepted_teacher_samples=len(teacher_samples),
        rejected_unsafe_or_invalid=rejected_cnt,
        skipped_split_leakage=teacher_leaks + replay_leaks,
        accepted_replay_samples=len(replay_samples),
        model_used=active_teacher.model,
    )
    return merged, report


async def retrain_and_promote_bundle(
    *,
    models_root: Path,
    teacher: OllamaBehaviourTeacher | None = None,
    telemetry_paths: Sequence[Path] = (),
    target_version: str = "v0.2.0",
    seed: int = 42,
    num_teacher_scenarios: int = 36,
    training_config: TrainingConfig | None = None,
    overwrite: bool = False,
) -> RetrainPromotionReport:
    """Retrain BehaviourMLP on Ollama + telemetry data and promote only if safety gates pass."""
    schema = FeatureSchema.load_default()
    bundle, distill_report = await build_distilled_dataset_bundle(
        teacher=teacher,
        telemetry_paths=telemetry_paths,
        seed=seed,
        num_teacher_scenarios=num_teacher_scenarios,
        schema=schema,
    )
    val_report = validate_dataset(bundle, schema)
    if not val_report.passed:
        raise ValueError(f"Merged dataset failed validation: {val_report.errors}")

    artifact = train_behaviour_model(
        bundle,
        schema=schema,
        config=training_config or TrainingConfig(seed=seed),
        skip_validation=False,
    )
    val_metrics = evaluate_model_on_samples(
        artifact.model,
        artifact.scaler,
        bundle.val,
        schema,
        temperature=artifact.temperature,
        split_name="val",
    )
    golden_report = evaluate_golden_cases(
        artifact.model,
        artifact.scaler,
        bundle.golden,
        schema,
        temperature=artifact.temperature,
    )

    baseline_dir = resolve_default_model_bundle_dir(model_version="v0.1.0")
    if baseline_dir is not None:
        base_model, base_scaler, _, base_manifest = load_verified_bundle(
            baseline_dir, expected_schema=schema
        )
        base_val = evaluate_model_on_samples(
            base_model,
            base_scaler,
            bundle.val,
            schema,
            temperature=base_manifest.temperature,
            split_name="val",
        )
        base_golden = evaluate_golden_cases(
            base_model,
            base_scaler,
            bundle.golden,
            schema,
            temperature=base_manifest.temperature,
        )
        baseline_val_top1 = base_val.top1_accuracy
        baseline_golden_top1 = base_golden.metrics.top1_accuracy
        baseline_violations = base_golden.raw_premask_safety_violation_count
    else:
        baseline_val_top1 = 0.85
        baseline_golden_top1 = 0.85
        baseline_violations = golden_report.raw_premask_safety_violation_count

    rejection_reasons: list[str] = []
    if val_metrics.top1_accuracy < 0.90:
        rejection_reasons.append(f"val top1 {val_metrics.top1_accuracy:.3f} < 0.900")
    if golden_report.raw_premask_safety_violation_count > baseline_violations:
        rejection_reasons.append(
            f"safety violations {golden_report.raw_premask_safety_violation_count} "
            f"> baseline {baseline_violations}"
        )
    if golden_report.metrics.top1_accuracy < baseline_golden_top1 - 0.05:
        rejection_reasons.append(
            f"golden top1 {golden_report.metrics.top1_accuracy:.3f} regressed vs "
            f"{baseline_golden_top1:.3f}"
        )

    promoted = len(rejection_reasons) == 0
    exported_dir: str | None = None
    if promoted:
        out = export_model_bundle(
            artifact,
            schema,
            val_metrics,
            golden_report,
            models_root,
            model_version=target_version,
            overwrite=overwrite,
        )
        exported_dir = str(out)

    return RetrainPromotionReport(
        target_version=target_version,
        promoted=promoted,
        rejection_reasons=rejection_reasons,
        bundle_dir=exported_dir,
        param_count=artifact.param_count,
        temperature=artifact.temperature,
        train_samples=len(bundle.train),
        val_samples=len(bundle.val),
        golden_samples=len(bundle.golden),
        val_metrics=val_metrics,
        golden_report=golden_report,
        baseline_val_top1=baseline_val_top1,
        baseline_golden_top1=baseline_golden_top1,
        baseline_safety_violations=baseline_violations,
        distillation=distill_report,
    )


def _discover_default_telemetry_paths(config: EchoCoreConfig) -> list[Path]:
    candidates = [
        config.data_dir / "telemetry" / "behaviour_decisions.jsonl",
        config.data_dir / "logs" / "behaviour_decisions.jsonl",
    ]
    return [path for path in candidates if path.is_file()]


def main(argv: Sequence[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Retrain ECHO BehaviourMLP via local Ollama teacher & telemetry replay.",
    )
    parser.add_argument("--data-dir", type=Path, default=None)
    parser.add_argument("--model", default="qwen2.5:7b")
    parser.add_argument("--base-url", default="http://127.0.0.1:11434/v1")
    parser.add_argument("--scenarios", type=int, default=36)
    parser.add_argument("--version", default="v0.2.0")
    parser.add_argument("--seed", type=int, default=42)
    parser.add_argument("--overwrite", action="store_true")
    args = parser.parse_args(list(argv) if argv is not None else None)

    cfg = EchoCoreConfig(data_dir=args.data_dir) if args.data_dir else EchoCoreConfig()
    telemetry_paths = _discover_default_telemetry_paths(cfg)
    teacher = OllamaBehaviourTeacher(model=args.model, base_url=args.base_url)

    report = asyncio.run(
        retrain_and_promote_bundle(
            models_root=cfg.models_dir,
            teacher=teacher,
            telemetry_paths=telemetry_paths,
            target_version=args.version,
            seed=args.seed,
            num_teacher_scenarios=args.scenarios,
            overwrite=args.overwrite,
        )
    )
    print(report.model_dump_json(indent=2))
    return 0 if report.promoted else 1


if __name__ == "__main__":
    raise SystemExit(main())
