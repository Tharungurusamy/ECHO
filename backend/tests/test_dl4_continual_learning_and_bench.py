"""Stage DL-4 tests: unified DL-1..DL-3 bench & gated continual replay learning."""

from __future__ import annotations

import asyncio
from dataclasses import asdict
from pathlib import Path

import httpx

from echo_core.agents.store import TaskStore
from echo_core.agents.types import TaskStatus, TaskStepDraft, TaskStepStatus
from echo_core.behaviour_nn.bandits.neural_ucb import NeuralUCBBandit
from echo_core.behaviour_nn.bundle import export_model_bundle
from echo_core.behaviour_nn.corpus import build_rich_behaviour_corpus
from echo_core.behaviour_nn.eval import evaluate_golden_cases, evaluate_model_on_samples
from echo_core.behaviour_nn.schema import FeatureSchema
from echo_core.behaviour_nn.train import TrainingConfig, train_behaviour_model
from echo_core.config import EchoCoreConfig
from echo_core.evaluation import run_deep_learning_bench
from echo_core.learning import ContinualLearningCoordinator, FeedbackEvent, LearningAuditStore
from echo_core.rag.train_dl2 import train_and_promote_rag_models
from echo_core.routing.train_dl3 import train_and_promote_intent_router
from echo_core.server.app import create_app
from echo_core.storage.sqlite import SQLiteDatabase


def _seed_all_dl_bundles(cfg: EchoCoreConfig) -> None:
    schema = FeatureSchema.load_default()
    corpus = build_rich_behaviour_corpus(
        schema,
        seed=42,
        num_episodes=10,
        steps_per_episode=40,
        extra_adversarial_count=120,
    )
    artifact = train_behaviour_model(
        corpus.frame_bundle,
        schema=schema,
        config=TrainingConfig(epochs=12, batch_size=64, patience=6, seed=42),
    )
    val_m = evaluate_model_on_samples(
        artifact.model,
        artifact.scaler,
        corpus.frame_bundle.val,
        schema,
        temperature=artifact.temperature,
        split_name="val",
    )
    gold_r = evaluate_golden_cases(
        artifact.model,
        artifact.scaler,
        corpus.frame_bundle.golden,
        schema,
        temperature=artifact.temperature,
    )
    export_model_bundle(
        artifact,
        schema,
        val_m,
        gold_r,
        cfg.data_dir / "models" / "behaviour",
        model_version="v0.1.0",
    )
    bandit = NeuralUCBBandit(schema=schema, name="neural_ucb_v0.1.0")
    bandit.save_checkpoint(cfg.data_dir / "models" / "bandits" / "neural_ucb_v0.1.0.pt")

    train_and_promote_rag_models(
        config=cfg,
        bundle_version="v1.0.0",
        target_train_triplets=140,
        target_val_triplets=40,
        bi_epochs=2,
        cross_epochs=2,
    )
    train_and_promote_intent_router(
        config=cfg,
        version="v1.0.0",
        train_size=2_800,
        val_size=350,
        epochs=6,
        min_intent_accuracy=0.88,
    )


def test_dl4_continual_learning_bandit_rehearsal_and_http_bench(tmp_path: Path) -> None:
    cfg = EchoCoreConfig(data_dir=tmp_path / "echo_dl4")
    _seed_all_dl_bundles(cfg)

    db = SQLiteDatabase.from_config(cfg)
    db.run_migrations()
    learning_store = LearningAuditStore(db)
    task_store = TaskStore(db)

    learning_store.record_event(
        FeedbackEvent(
            feedback_type="explicit_preference",
            target_domain="behaviour",
            source="chat_turn",
            signal_summary="stop wandering while coding",
            extracted_key="wander_frequency",
            extracted_value="low",
            polarity=-0.8,
            confidence=0.92,
            classifier_method="deterministic_rule",
            applied=True,
        ),
    )
    task = task_store.create_task(
        goal="pop open slack",
        steps=[
            TaskStepDraft(
                title="Open Slack",
                tool_name="app.open",
                tool_args={"app_name": "Slack"},
            )
        ],
    )
    task_store.transition_step(task.steps[0].id, TaskStepStatus.RUNNING)
    task_store.transition_step(task.steps[0].id, TaskStepStatus.COMPLETED)
    task_store.transition_task(task.id, TaskStatus.RUNNING)
    task_store.transition_task(task.id, TaskStatus.VERIFYING)
    task_store.transition_task(task.id, TaskStatus.COMPLETED)

    bench = run_deep_learning_bench(cfg, fast=True)
    assert bench.behaviour.sha256_verified is True
    assert bench.behaviour.neural_ucb_present is True
    assert bench.intent_router is not None and bench.intent_router.passed is True

    coordinator = ContinualLearningCoordinator(
        config=cfg,
        database=db,
        learning_store=learning_store,
        task_store=task_store,
    )
    cycle = coordinator.run_cycle(fine_tune_router=True, epochs=2)
    assert cycle.bandit_updates_applied == 1
    assert cycle.router_replay_samples == 1
    assert cycle.previous_router_version == "v1.0.0"
    assert cycle.after_metrics["neural_safety_accuracy"] >= 0.995
    if cycle.router_promoted:
        assert cycle.new_router_version == "v1.0.1"
        assert (cfg.data_dir / "models" / "router" / "v1.0.1" / "manifest.json").is_file()
        # Original bundle stays intact for rollback
        assert (cfg.data_dir / "models" / "router" / "v1.0.0" / "manifest.json").is_file()

    # Non-regression safety rejection when replay contains corrupt/safety-unsafe gate fail
    import echo_core.learning.continual as continual_mod

    orig_eval = continual_mod.evaluate_router_vs_baseline

    from echo_core.routing.service import BaselineRouterBenchmark

    def _unsafe_eval(service, val_samples, golden_samples):
        res = orig_eval(service, val_samples, golden_samples)
        return BaselineRouterBenchmark(**{**asdict(res), "neural_safety_accuracy": 0.9})

    continual_mod.evaluate_router_vs_baseline = _unsafe_eval  # type: ignore[assignment]
    try:
        rejected = coordinator.run_cycle(fine_tune_router=True, epochs=1)
        assert rejected.router_promoted is False
        assert "safety_accuracy_below_gate" in rejected.rejected_reasons
    finally:
        continual_mod.evaluate_router_vs_baseline = orig_eval  # type: ignore[assignment]

    # Verify HTTP endpoints over ASGI
    app = create_app(cfg, database=db)

    async def _check_endpoints() -> None:
        transport = httpx.ASGITransport(app=app)
        async with httpx.AsyncClient(transport=transport, base_url="http://echo.local") as client:
            b_resp = await client.get("/v1/dl/bench?fast=true")
            assert b_resp.status_code == 200
            b_json = b_resp.json()
            assert "behaviour" in b_json
            assert "intent_router" in b_json

            c_resp = await client.post(
                "/v1/dl/continual/run",
                json={"fine_tune_router": False, "epochs": 1},
            )
            assert c_resp.status_code == 200
            c_json = c_resp.json()
            assert c_json["bandit_updates_applied"] == 1
            assert c_json["router_promoted"] is False

    asyncio.run(_check_endpoints())
    telemetry_rows = db.list_recent_telemetry(limit=10)
    assert any(row["category"] == "dl.continual_cycle" for row in telemetry_rows)
