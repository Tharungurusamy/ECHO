"""Stage DL-1 pipeline & CLI: build 20K+ dataset corpus, train BehaviourSequenceNet + NeuralUCB."""

from __future__ import annotations

import argparse
import asyncio
import json
import time
from dataclasses import dataclass
from pathlib import Path

from pydantic import BaseModel

from echo_core.behaviour_nn.bandits.neural_ucb import NeuralUCBBandit
from echo_core.behaviour_nn.bundle import (
    export_model_bundle,
    load_verified_bundle,
    resolve_default_model_bundle_dir,
)
from echo_core.behaviour_nn.corpus import RichCorpusBundle, build_rich_behaviour_corpus
from echo_core.behaviour_nn.dataset import BehaviourSample, save_dataset_jsonl
from echo_core.behaviour_nn.distill import (
    OllamaBehaviourTeacher,
    _discover_default_telemetry_paths,
    collect_replay_teacher_samples,
    generate_teacher_scenarios,
)
from echo_core.behaviour_nn.eval import (
    EvaluationMetrics,
    GoldenEvaluationReport,
    evaluate_golden_cases,
    evaluate_model_on_samples,
)
from echo_core.behaviour_nn.schema import FeatureSchema
from echo_core.behaviour_nn.service import BehaviourNNService
from echo_core.behaviour_nn.sim.environment import (
    DesktopBehaviourSimulator,
    HeuristicBaselinePolicy,
    ScenarioArchetype,
)
from echo_core.behaviour_nn.sim.replay import ReplayDatasetBuilder
from echo_core.behaviour_nn.train import TrainingConfig, train_sequence_behaviour_model
from echo_core.config import EchoCoreConfig


class SequencePromotionReport(BaseModel):
    """Full quantitative benchmark & promotion outcome for Stage DL-1."""

    target_version: str
    promoted: bool
    rejection_reasons: list[str]
    bundle_dir: str | None
    architecture: str
    param_count: int
    temperature: float
    frame_train_count: int
    frame_val_count: int
    frame_golden_count: int
    seq_train_count: int
    seq_val_count: int
    seq_golden_count: int
    val_metrics: EvaluationMetrics
    golden_report: GoldenEvaluationReport
    baseline_version: str | None
    baseline_val_top1: float
    baseline_golden_top1: float
    baseline_safety_violations: int
    mean_single_inference_ms: float
    mean_sequence_inference_ms: float
    neural_ucb_transitions_fit: int
    neural_ucb_final_loss: float
    neural_ucb_checkpoint: str | None


@dataclass(frozen=True, slots=True)
class _EvalCompare:
    version: str | None
    val_top1: float
    golden_top1: float
    safety_violations: int


def _evaluate_existing_baseline(
    config: EchoCoreConfig,
    corpus: RichCorpusBundle,
    schema: FeatureSchema,
    *,
    baseline_version: str | None,
) -> _EvalCompare:
    bundle_dir = resolve_default_model_bundle_dir(config, model_version=baseline_version)
    if bundle_dir is None:
        return _EvalCompare(version=None, val_top1=0.0, golden_top1=0.0, safety_violations=999)
    model, scaler, _, manifest = load_verified_bundle(bundle_dir, expected_schema=schema)
    val_m = evaluate_model_on_samples(
        model,
        scaler,
        corpus.frame_bundle.val,
        schema,
        temperature=manifest.temperature,
        split_name="val",
    )
    golden_r = evaluate_golden_cases(
        model,
        scaler,
        corpus.frame_bundle.golden,
        schema,
        temperature=manifest.temperature,
    )
    return _EvalCompare(
        version=manifest.model_version,
        val_top1=val_m.top1_accuracy,
        golden_top1=golden_r.metrics.top1_accuracy,
        safety_violations=golden_r.raw_premask_safety_violation_count,
    )


async def train_and_promote_sequence_bundle(
    config: EchoCoreConfig,
    *,
    target_version: str = "v0.3.0",
    baseline_version: str = "v0.2.0",
    use_ollama_teacher: bool = True,
    teacher_scenarios: int = 48,
    num_episodes: int = 160,
    steps_per_episode: int = 120,
    extra_adversarial_count: int = 4000,
    epochs: int = 40,
    overwrite: bool = True,
    save_corpus_cache: bool = True,
) -> SequencePromotionReport:
    """Build 20K+ multi-dataset corpus, train BehaviourSequenceNet + NeuralUCB, and promote."""
    schema = FeatureSchema.load_default()
    telemetry_paths = _discover_default_telemetry_paths(config)
    replay_samples: list[BehaviourSample]
    replay_samples, _ = collect_replay_teacher_samples(telemetry_paths, schema=schema)
    if use_ollama_teacher:
        teacher = OllamaBehaviourTeacher(model="qwen2.5:7b")
        scenarios = generate_teacher_scenarios(seed=2027, count=teacher_scenarios)
        try:
            teacher_samples, _, _ = await teacher.label_scenarios(
                scenarios,
                schema=schema,
            )
            replay_samples.extend(teacher_samples)
        except Exception:
            # Skip live Ollama distillation gracefully when offline/unconfigured in tests.
            pass

    corpus = build_rich_behaviour_corpus(
        schema,
        bootstrap_seeds=(42, 108, 256, 512, 999, 1337, 2024, 3141),
        num_episodes=num_episodes,
        steps_per_episode=steps_per_episode,
        extra_adversarial_count=extra_adversarial_count,
        replay_samples=replay_samples,
    )

    if save_corpus_cache:
        cache_dir = config.data_dir / "datasets" / f"behaviour_{target_version}"
        save_dataset_jsonl(corpus.frame_bundle, cache_dir)

    baseline = _evaluate_existing_baseline(
        config,
        corpus,
        schema,
        baseline_version=baseline_version,
    )

    train_cfg = TrainingConfig(
        seed=2026,
        epochs=epochs,
        batch_size=64,
        learning_rate=3e-3,
        weight_decay=2e-4,
        dropout=0.08,
        early_stopping_patience=12,
        calibrate_temperature=True,
        model_kind="sequence",
        d_model=64,
        seq_len=16,
        num_heads=4,
        value_loss_weight=0.15,
    )
    artifact = train_sequence_behaviour_model(corpus, schema, train_cfg)

    val_metrics = evaluate_model_on_samples(
        artifact.model,
        artifact.scaler,
        corpus.frame_bundle.val,
        schema,
        temperature=artifact.temperature,
        split_name="val",
    )
    golden_report = evaluate_golden_cases(
        artifact.model,
        artifact.scaler,
        corpus.frame_bundle.golden,
        schema,
        temperature=artifact.temperature,
    )

    # Safety & accuracy gates against previous baseline
    rejections: list[str] = []
    if golden_report.raw_premask_safety_violation_count > 0:
        rejections.append(
            f"Safety gate failed: {golden_report.raw_premask_safety_violation_count} violations"
        )
    if val_metrics.top1_accuracy < max(0.75, baseline.val_top1 - 0.03):
        rejections.append(
            f"Validation top-1 {val_metrics.top1_accuracy:.4f} below baseline "
            f"{baseline.val_top1:.4f}"
        )
    if golden_report.metrics.top1_accuracy < max(0.75, baseline.golden_top1 - 0.03):
        rejections.append(
            f"Golden top-1 {golden_report.metrics.top1_accuracy:.4f} below baseline "
            f"{baseline.golden_top1:.4f}"
        )

    bundle_dir_str: str | None = None
    mean_single_ms = 0.0
    mean_seq_ms = 0.0
    models_root = config.models_dir or (config.data_dir / "models")

    if not rejections:
        exported_dir = export_model_bundle(
            artifact=artifact,
            schema=schema,
            val_metrics=val_metrics,
            golden_report=golden_report,
            models_root=models_root,
            model_version=target_version,
            overwrite=overwrite,
        )
        bundle_dir_str = str(exported_dir)
        service = BehaviourNNService(exported_dir, expected_schema=schema)

        sample_vec = corpus.frame_bundle.val[0].features
        t0 = time.perf_counter_ns()
        for _ in range(50):
            service.score(sample_vec, schema_hash=schema.schema_hash)
        mean_single_ms = round(((time.perf_counter_ns() - t0) / 1_000_000.0) / 50.0, 4)

        sample_seq = corpus.val_sequences[0].sequence
        t1 = time.perf_counter_ns()
        for _ in range(50):
            service.score_sequence(sample_seq, schema_hash=schema.schema_hash)
        mean_seq_ms = round(((time.perf_counter_ns() - t1) / 1_000_000.0) / 50.0, 4)

    # Fit PyTorch NeuralUCB contextual bandit on simulator replay transitions
    sim = DesktopBehaviourSimulator(schema=schema)
    _, episodes = sim.evaluate_policy(
        HeuristicBaselinePolicy(),
        scenarios=tuple(ScenarioArchetype),
        seed=2026,
        steps_per_episode=60,
    )
    replay_ds = ReplayDatasetBuilder().build_dataset(simulation_episodes=episodes)
    neural_bandit = NeuralUCBBandit(schema=schema, name=f"neural_ucb_{target_version}")
    fit_stats = neural_bandit.fit_from_replay(replay_ds, epochs=5)

    bandit_ckpt_path = models_root / "bandits" / f"neural_ucb_{target_version}.pt"
    neural_bandit.save_checkpoint(bandit_ckpt_path)

    return SequencePromotionReport(
        target_version=target_version,
        promoted=not rejections,
        rejection_reasons=rejections,
        bundle_dir=bundle_dir_str,
        architecture=(
            f"BehaviourSequenceNet({schema.num_features}->GRU+Attn"
            f"({artifact.d_model}x{artifact.num_heads},T={artifact.seq_len})->{schema.num_classes})"
        ),
        param_count=artifact.param_count,
        temperature=artifact.temperature,
        frame_train_count=len(corpus.frame_bundle.train),
        frame_val_count=len(corpus.frame_bundle.val),
        frame_golden_count=len(corpus.frame_bundle.golden),
        seq_train_count=len(corpus.train_sequences),
        seq_val_count=len(corpus.val_sequences),
        seq_golden_count=len(corpus.golden_sequences),
        val_metrics=val_metrics,
        golden_report=golden_report,
        baseline_version=baseline.version,
        baseline_val_top1=baseline.val_top1,
        baseline_golden_top1=baseline.golden_top1,
        baseline_safety_violations=baseline.safety_violations,
        mean_single_inference_ms=mean_single_ms,
        mean_sequence_inference_ms=mean_seq_ms,
        neural_ucb_transitions_fit=int(fit_stats["transitions_fit"]),
        neural_ucb_final_loss=float(fit_stats["final_loss"]),
        neural_ucb_checkpoint=str(bandit_ckpt_path),
    )


def main() -> None:
    parser = argparse.ArgumentParser(description="Train ECHO Stage DL-1 BehaviourSequenceNet.")
    parser.add_argument("--data-dir", type=Path, default=None)
    parser.add_argument("--version", type=str, default="v0.3.0")
    parser.add_argument("--epochs", type=int, default=40)
    parser.add_argument("--no-ollama", action="store_true")
    args = parser.parse_args()

    cfg = EchoCoreConfig(data_dir=args.data_dir) if args.data_dir else EchoCoreConfig()
    report = asyncio.run(
        train_and_promote_sequence_bundle(
            cfg,
            target_version=args.version,
            epochs=args.epochs,
            use_ollama_teacher=not args.no_ollama,
        )
    )
    print(json.dumps(report.model_dump(mode="json"), indent=2))


if __name__ == "__main__":
    main()
