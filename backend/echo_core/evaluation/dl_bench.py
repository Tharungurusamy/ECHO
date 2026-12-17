"""Stage DL-4 unified offline evaluation bench across DL-1, DL-2 & DL-3."""

from __future__ import annotations

import argparse
import json
import time
from datetime import UTC, datetime

import torch
from pydantic import BaseModel, ConfigDict, Field

from echo_core.behaviour_nn.bandits.neural_ucb import NeuralUCBBandit
from echo_core.behaviour_nn.bundle import (
    load_verified_bundle,
    resolve_default_model_bundle_dir,
)
from echo_core.behaviour_nn.corpus import build_rich_behaviour_corpus
from echo_core.behaviour_nn.eval import (
    evaluate_golden_cases,
    evaluate_model_on_samples,
)
from echo_core.behaviour_nn.schema import FeatureSchema
from echo_core.config import EchoCoreConfig
from echo_core.rag.corpus import build_semantic_retrieval_corpus
from echo_core.rag.embedder import LocalEmbedder, LocalSubwordProjectionBackend
from echo_core.rag.neural_models import (
    NeuralBiEncoderBackend,
    NeuralCrossEncoderRerankerService,
    load_verified_rag_bundle,
    resolve_default_rag_bundle_dir,
)
from echo_core.rag.train_dl2 import _evaluate_retriever_on_benchmark
from echo_core.routing.bundle import resolve_default_router_bundle_dir
from echo_core.routing.corpus import build_intent_router_corpus
from echo_core.routing.service import NeuralRouterService, evaluate_router_vs_baseline


class BehaviourBenchMetrics(BaseModel):
    """Evaluated status & accuracy metrics for active Stage DL-1 bundle."""

    model_config = ConfigDict(protected_namespaces=())

    bundle_version: str
    architecture: str
    param_count: int
    sha256_verified: bool
    val_top1_accuracy: float
    val_top3_accuracy: float
    val_ece: float
    golden_top1_accuracy: float
    golden_safety_violations: int
    single_inference_ms: float
    neural_ucb_present: bool
    neural_ucb_updates: int
    passed: bool


class RagBenchMetrics(BaseModel):
    """Evaluated status & retrieval quality metrics for active Stage DL-2 bundle."""

    model_config = ConfigDict(protected_namespaces=())

    bundle_version: str
    sha256_verified: bool
    bi_encoder_params: int
    cross_encoder_params: int
    baseline_recall_at_5: float
    baseline_mrr: float
    neural_recall_at_5: float
    neural_mrr: float
    benchmark_queries: int
    passed: bool


class IntentRouterBenchMetrics(BaseModel):
    """Evaluated status, accuracy & latency metrics for active Stage DL-3 bundle."""

    model_config = ConfigDict(protected_namespaces=())

    bundle_version: str
    sha256_verified: bool
    param_count: int
    baseline_intent_accuracy: float
    neural_intent_accuracy: float
    baseline_desktop_f1: float
    neural_desktop_f1: float
    neural_safety_accuracy: float
    neural_golden_accuracy: float
    neural_latency_mean_ms: float
    neural_latency_p95_ms: float
    passed: bool


class DLBenchReport(BaseModel):
    """Unified Stage DL-4 Deep Learning health, safety, latency & quality report."""

    generated_at_iso: str
    fast_mode: bool
    total_eval_seconds: float
    behaviour: BehaviourBenchMetrics
    rag: RagBenchMetrics | None = None
    intent_router: IntentRouterBenchMetrics | None = None
    all_gates_passed: bool
    failed_gates: list[str] = Field(default_factory=list)


def _eval_behaviour(config: EchoCoreConfig, *, fast: bool) -> BehaviourBenchMetrics:
    schema = FeatureSchema.load_default()
    bundle_dir = resolve_default_model_bundle_dir(config)
    if bundle_dir is None:
        raise FileNotFoundError("No verified behaviour NN bundle found.")
    model, scaler, _, manifest = load_verified_bundle(bundle_dir, expected_schema=schema)

    corpus = build_rich_behaviour_corpus(
        schema,
        seed=2026,
        num_episodes=24 if fast else 80,
        steps_per_episode=60 if fast else 120,
        extra_adversarial_count=300 if fast else 1600,
    )
    val_m = evaluate_model_on_samples(
        model,
        scaler,
        corpus.frame_bundle.val,
        schema,
        temperature=manifest.temperature,
        split_name="bench_val",
    )
    gold_r = evaluate_golden_cases(
        model,
        scaler,
        corpus.frame_bundle.golden,
        schema,
        temperature=manifest.temperature,
    )

    sample_x = scaler.transform_tensor(
        torch.tensor([corpus.frame_bundle.golden[0].features], dtype=torch.float32)
    )
    latencies: list[float] = []
    with torch.inference_mode():
        for _ in range(30):
            t0 = time.perf_counter()
            _ = model(sample_x)
            latencies.append((time.perf_counter() - t0) * 1000.0)
    mean_ms = round(sum(latencies) / max(1, len(latencies)), 4)

    ucb_path = (
        config.data_dir / "models" / "bandits" / f"neural_ucb_{manifest.model_version}.pt"
    )
    ucb_updates = 0
    if ucb_path.is_file():
        bandit = NeuralUCBBandit.load_checkpoint(ucb_path)
        ucb_updates = bandit.total_updates

    passed = (
        val_m.top1_accuracy >= 0.85
        and gold_r.raw_premask_safety_violation_count == 0
        and mean_ms < 5.0
    )
    return BehaviourBenchMetrics(
        bundle_version=manifest.model_version,
        architecture=manifest.model_kind,
        param_count=sum(p.numel() for p in model.parameters()),
        sha256_verified=True,
        val_top1_accuracy=val_m.top1_accuracy,
        val_top3_accuracy=val_m.top3_accuracy,
        val_ece=val_m.ece,
        golden_top1_accuracy=gold_r.metrics.top1_accuracy,
        golden_safety_violations=gold_r.raw_premask_safety_violation_count,
        single_inference_ms=mean_ms,
        neural_ucb_present=ucb_path.is_file(),
        neural_ucb_updates=ucb_updates,
        passed=passed,
    )


def _eval_rag(config: EchoCoreConfig, *, fast: bool) -> RagBenchMetrics | None:
    rag_dir = resolve_default_rag_bundle_dir(config)
    if rag_dir is None:
        return None
    bi_model, cross_model, manifest = load_verified_rag_bundle(rag_dir)
    corpus = build_semantic_retrieval_corpus(
        target_train_triplets=400 if fast else 1200,
        target_val_triplets=100 if fast else 300,
        seed=42,
    )
    bi_backend = NeuralBiEncoderBackend(bi_model, model_id=manifest.bi_encoder_model_id)
    cross_service = NeuralCrossEncoderRerankerService(
        cross_model,
        model_id=manifest.cross_encoder_model_id,
    )
    base_rec5, base_mrr = _evaluate_retriever_on_benchmark(
        corpus.benchmark_docs,
        corpus.benchmark_queries,
        LocalEmbedder(backend=LocalSubwordProjectionBackend()),
        reranker=None,
    )
    neur_rec5, neur_mrr = _evaluate_retriever_on_benchmark(
        corpus.benchmark_docs,
        corpus.benchmark_queries,
        LocalEmbedder(backend=bi_backend),
        reranker=cross_service,
    )
    passed = neur_rec5 >= base_rec5 and neur_mrr > base_mrr
    return RagBenchMetrics(
        bundle_version=manifest.bundle_version,
        sha256_verified=True,
        bi_encoder_params=manifest.bi_encoder_params,
        cross_encoder_params=manifest.cross_encoder_params,
        baseline_recall_at_5=float(base_rec5),
        baseline_mrr=float(base_mrr),
        neural_recall_at_5=float(neur_rec5),
        neural_mrr=float(neur_mrr),
        benchmark_queries=len(corpus.benchmark_queries),
        passed=passed,
    )


def _eval_intent_router(config: EchoCoreConfig, *, fast: bool) -> IntentRouterBenchMetrics | None:
    router_dir = resolve_default_router_bundle_dir(config)
    if router_dir is None:
        return None
    service = NeuralRouterService.from_bundle_dir(router_dir)
    corpus = build_intent_router_corpus(
        train_size=1400,
        val_size=350 if fast else 1400,
        seed=42,
    )
    bench = evaluate_router_vs_baseline(service, corpus.val_samples, corpus.golden_samples)
    passed = (
        bench.neural_intent_accuracy >= 0.90
        and bench.neural_intent_accuracy > bench.baseline_intent_accuracy
        and bench.neural_safety_accuracy >= 0.99
        and bench.neural_golden_accuracy >= 0.90
        and bench.neural_latency_p95_ms < 5.0
    )
    return IntentRouterBenchMetrics(
        bundle_version=service.version,
        sha256_verified=True,
        param_count=service.manifest.param_count,
        baseline_intent_accuracy=bench.baseline_intent_accuracy,
        neural_intent_accuracy=bench.neural_intent_accuracy,
        baseline_desktop_f1=bench.baseline_desktop_f1,
        neural_desktop_f1=bench.neural_desktop_f1,
        neural_safety_accuracy=bench.neural_safety_accuracy,
        neural_golden_accuracy=bench.neural_golden_accuracy,
        neural_latency_mean_ms=bench.neural_latency_mean_ms,
        neural_latency_p95_ms=bench.neural_latency_p95_ms,
        passed=passed,
    )


def run_deep_learning_bench(
    config: EchoCoreConfig | None = None,
    *,
    fast: bool = False,
) -> DLBenchReport:
    """Execute end-to-end offline safety, accuracy, SHA-256 & latency bench across DL-1..3."""
    t0 = time.perf_counter()
    resolved_config = config or EchoCoreConfig()

    failed: list[str] = []
    beh = _eval_behaviour(resolved_config, fast=fast)
    if not beh.passed:
        failed.append("behaviour_nn")

    rag = _eval_rag(resolved_config, fast=fast)
    if rag is None:
        failed.append("rag_missing")
    elif not rag.passed:
        failed.append("rag_neural")

    router = _eval_intent_router(resolved_config, fast=fast)
    if router is None:
        failed.append("intent_router_missing")
    elif not router.passed:
        failed.append("intent_router")

    elapsed = round(time.perf_counter() - t0, 3)
    return DLBenchReport(
        generated_at_iso=datetime.now(UTC).isoformat(),
        fast_mode=fast,
        total_eval_seconds=elapsed,
        behaviour=beh,
        rag=rag,
        intent_router=router,
        all_gates_passed=len(failed) == 0,
        failed_gates=failed,
    )


def _main() -> None:
    parser = argparse.ArgumentParser(description="Run unified Stage DL-4 Deep Learning Bench")
    parser.add_argument("--fast", action="store_true", help="Run compact fast benchmark slice")
    args = parser.parse_args()
    report = run_deep_learning_bench(fast=args.fast)
    print(json.dumps(report.model_dump(), indent=2, sort_keys=True))


if __name__ == "__main__":
    _main()
