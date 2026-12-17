"""Tests for Stage DL-1: multi-dataset corpus, BehaviourSequenceNet, NeuralUCB & bundle IPC."""

from __future__ import annotations

import asyncio
from pathlib import Path

import torch

from echo_core.behaviour_nn import (
    BEHAVIOUR_CLASSES_V1,
    BehaviourNNService,
    BehaviourSequenceNet,
    FeatureSchema,
    NeuralUCBBandit,
    TrainingConfig,
    build_rich_behaviour_corpus,
    count_parameters,
    export_model_bundle,
    load_verified_bundle,
    train_sequence_behaviour_model,
)
from echo_core.behaviour_nn.sim.environment import (
    DesktopBehaviourSimulator,
    HeuristicBaselinePolicy,
    ScenarioArchetype,
)
from echo_core.behaviour_nn.sim.replay import ReplayDatasetBuilder
from echo_core.behaviour_nn.train_dl1 import train_and_promote_sequence_bundle
from echo_core.config import EchoCoreConfig


def test_behaviour_sequence_net_supports_2d_and_3d_causal_inference() -> None:
    net = BehaviourSequenceNet(input_dim=32, num_classes=10, d_model=64, seq_len=16, num_heads=4)
    assert count_parameters(net) > 40_000

    single_x = torch.randn(4, 32)
    seq_x = torch.randn(4, 16, 32)

    single_probs = net.predict_probabilities(single_x, temperature=0.8)
    seq_logits, seq_val = net.forward_with_value(seq_x)

    assert single_probs.shape == (4, 10)
    assert torch.allclose(single_probs.sum(dim=-1), torch.ones(4), atol=1e-4)
    assert seq_logits.shape == (4, 10)
    assert seq_val.shape == (4,)


def test_rich_corpus_and_sequence_bundle_round_trip(tmp_path: Path) -> None:
    schema = FeatureSchema.load_default()
    corpus = build_rich_behaviour_corpus(
        schema,
        bootstrap_seeds=(42, 108),
        num_episodes=16,
        steps_per_episode=24,
        extra_adversarial_count=120,
    )
    assert len(corpus.frame_bundle.train) > 1000
    assert len(corpus.train_sequences) > 40

    # Verify every sequence frame adheres strictly to schema feature ranges.
    for seq_sample in corpus.train_sequences[:10]:
        assert len(seq_sample.sequence) == 16
        for frame in seq_sample.sequence:
            for spec, val in zip(schema.features, frame, strict=True):
                assert spec.min_value <= val <= spec.max_value

    cfg = TrainingConfig(
        seed=99,
        epochs=4,
        batch_size=32,
        early_stopping_patience=4,
        model_kind="sequence",
        d_model=64,
        seq_len=16,
        num_heads=4,
    )
    artifact = train_sequence_behaviour_model(corpus, schema, cfg)
    assert artifact.model_kind == "sequence"

    from echo_core.behaviour_nn.eval import evaluate_golden_cases, evaluate_model_on_samples

    val_m = evaluate_model_on_samples(
        artifact.model,
        artifact.scaler,
        corpus.frame_bundle.val,
        schema,
        temperature=artifact.temperature,
        split_name="val",
    )
    golden_r = evaluate_golden_cases(
        artifact.model,
        artifact.scaler,
        corpus.frame_bundle.golden,
        schema,
        temperature=artifact.temperature,
    )
    exported = export_model_bundle(
        artifact=artifact,
        schema=schema,
        val_metrics=val_m,
        golden_report=golden_r,
        models_root=tmp_path / "models",
        model_version="v0.3.0-test",
    )
    loaded_model, _, _, manifest = load_verified_bundle(exported, expected_schema=schema)
    assert manifest.model_kind == "sequence"
    assert isinstance(loaded_model, BehaviourSequenceNet)

    service = BehaviourNNService(exported, expected_schema=schema)
    single_res = service.score(
        corpus.frame_bundle.golden[0].features,
        schema_hash=schema.schema_hash,
    )
    assert single_res.top_behaviour in BEHAVIOUR_CLASSES_V1

    seq_res = service.score_sequence(
        corpus.val_sequences[0].sequence,
        schema_hash=schema.schema_hash,
    )
    assert seq_res.top_behaviour in BEHAVIOUR_CLASSES_V1

    # Context append mode builds rolling window across live ticks smoothly.
    tick_res = service.score(
        corpus.frame_bundle.val[0].features,
        schema_hash=schema.schema_hash,
        append_context=True,
    )
    assert tick_res.model_version == "v0.3.0-test"


def test_neural_ucb_bandit_fit_update_and_checkpoint(tmp_path: Path) -> None:
    schema = FeatureSchema.load_default()
    sim = DesktopBehaviourSimulator(schema=schema)
    _, episodes = sim.evaluate_policy(
        HeuristicBaselinePolicy(),
        scenarios=(ScenarioArchetype.FOCUSED_CODING_SPRINT, ScenarioArchetype.MIXED_WORKDAY),
        seed=77,
        steps_per_episode=30,
    )
    replay_ds = ReplayDatasetBuilder().build_dataset(simulation_episodes=episodes)
    bandit = NeuralUCBBandit(schema=schema, name="neural_ucb_test")
    stats = bandit.fit_from_replay(replay_ds, epochs=2)
    assert stats["transitions_fit"] > 0

    sample = episodes[0].steps[0].features
    scored = bandit.score(sample, feasible_actions=("idle", "sit", "work_focus"))
    assert scored.top_action in ("idle", "sit", "work_focus")
    assert scored.probabilities["talk"] == 0.0

    loss_val = bandit.update(sample, "work_focus", reward=0.85)
    assert loss_val >= 0.0

    ckpt = bandit.save_checkpoint(tmp_path / "bandits" / "neural.pt")
    restored = NeuralUCBBandit.load_checkpoint(ckpt, schema=schema)
    assert restored.total_updates == bandit.total_updates


def test_train_dl1_offline_promotion_pipeline(tmp_path: Path) -> None:
    cfg = EchoCoreConfig(data_dir=tmp_path / "echo_dl1")
    report = asyncio.run(
        train_and_promote_sequence_bundle(
            cfg,
            target_version="v0.3.0",
            use_ollama_teacher=False,
            num_episodes=16,
            steps_per_episode=24,
            extra_adversarial_count=120,
            epochs=28,
            save_corpus_cache=False,
        )
    )
    assert report.promoted is True
    assert report.golden_report.raw_premask_safety_violation_count == 0
    assert report.seq_train_count > 0
    assert report.neural_ucb_transitions_fit > 0
    assert Path(report.bundle_dir or "").is_dir()
