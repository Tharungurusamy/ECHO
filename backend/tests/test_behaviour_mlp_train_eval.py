"""Tests for PHASE-E Milestone E2: PyTorch BehaviourMLP, training, calibration & evaluation."""

from __future__ import annotations

from pathlib import Path

import pytest
import torch

from echo_core.behaviour_nn import (
    BehaviourMLP,
    FeatureSchema,
    FeatureStandardScaler,
    TrainingConfig,
    build_bootstrap_dataset,
    count_parameters,
    evaluate_golden_cases,
    evaluate_model_on_samples,
    load_training_checkpoint,
    save_training_checkpoint,
    train_behaviour_model,
)


def test_mlp_forward_shapes_param_budget_and_scaler_constant_column_safety() -> None:
    model = BehaviourMLP(input_dim=32, num_classes=10, hidden_dims=(96, 64), dropout=0.15)
    params = count_parameters(model)
    assert params < 15_000
    assert params == 10_346

    x = torch.randn(4, 32, dtype=torch.float32)
    logits = model(x)
    probs = model.predict_probabilities(x, temperature=1.2)
    assert logits.shape == (4, 10)
    assert probs.shape == (4, 10)
    assert torch.allclose(probs.sum(dim=-1), torch.ones(4), atol=1e-5)

    # Constant columns must receive std=1.0 rather than dividing by zero.
    constant_rows = [[0.5] + [0.0] * 31, [0.5] + [1.0] * 31]
    scaler = FeatureStandardScaler.fit(constant_rows)
    assert scaler.stds[0] == 1.0
    transformed = scaler.transform_tensor(torch.tensor(constant_rows, dtype=torch.float32))
    assert torch.isfinite(transformed).all()
    assert torch.allclose(transformed[:, 0], torch.zeros(2))

    with pytest.raises(ValueError, match="Non-finite"):
        FeatureStandardScaler.fit([[float("nan")] * 32])


def test_micro_batch_overfit_sanity() -> None:
    schema = FeatureSchema.load_default()
    bundle = build_bootstrap_dataset(seed=11, samples_per_class=20, val_ratio=0.2, schema=schema)
    micro_train = bundle.train[:10]
    micro_bundle = bundle.model_copy(update={"train": micro_train, "val": micro_train})

    config = TrainingConfig(
        seed=11,
        epochs=90,
        batch_size=10,
        learning_rate=8e-3,
        dropout=0.0,
        early_stopping_patience=90,
        calibrate_temperature=False,
    )
    artifact = train_behaviour_model(
        micro_bundle, schema, config, skip_validation=True
    )
    metrics = evaluate_model_on_samples(
        artifact.model,
        artifact.scaler,
        micro_train,
        schema,
        temperature=artifact.temperature,
        split_name="micro",
    )
    assert metrics.top1_accuracy >= 0.90


def test_reproducible_training_calibration_golden_eval_and_checkpoint_reload(
    tmp_path: Path,
) -> None:
    schema = FeatureSchema.load_default()
    bundle = build_bootstrap_dataset(seed=42, samples_per_class=80, val_ratio=0.2, schema=schema)
    config = TrainingConfig(seed=42, epochs=80, batch_size=32, learning_rate=3e-3)

    artifact_a = train_behaviour_model(bundle, schema, config)
    artifact_b = train_behaviour_model(bundle, schema, config)

    assert len(artifact_a.history) >= 10
    assert artifact_a.history[-1].train_loss < artifact_a.history[0].train_loss
    assert artifact_a.best_epoch >= 1
    assert 0.25 <= artifact_a.temperature <= 5.0
    assert artifact_a.schema_hash == schema.schema_hash

    val_metrics_a = evaluate_model_on_samples(
        artifact_a.model,
        artifact_a.scaler,
        bundle.val,
        schema,
        temperature=artifact_a.temperature,
        split_name="val",
    )
    val_metrics_b = evaluate_model_on_samples(
        artifact_b.model,
        artifact_b.scaler,
        bundle.val,
        schema,
        temperature=artifact_b.temperature,
        split_name="val",
    )

    assert val_metrics_a == val_metrics_b
    assert val_metrics_a.top1_accuracy > val_metrics_a.uniform_baseline_acc * 8
    assert val_metrics_a.top1_accuracy > val_metrics_a.majority_baseline_acc * 8
    assert val_metrics_a.top1_accuracy >= 0.90
    assert val_metrics_a.top3_accuracy >= 0.98
    assert val_metrics_a.ece <= 0.12

    golden_report = evaluate_golden_cases(
        artifact_a.model,
        artifact_a.scaler,
        bundle.golden,
        schema,
        temperature=artifact_a.temperature,
    )
    assert golden_report.metrics.top1_accuracy >= 0.85
    assert golden_report.safety_case_count == 7
    assert golden_report.raw_premask_safety_violation_rate <= 0.15

    ckpt_path = tmp_path / "behaviour_e2.pt"
    save_training_checkpoint(artifact_a, ckpt_path)
    reloaded = load_training_checkpoint(ckpt_path)
    assert reloaded.schema_hash == artifact_a.schema_hash
    assert reloaded.temperature == artifact_a.temperature
    assert reloaded.scaler == artifact_a.scaler

    x = artifact_a.scaler.transform_tensor(
        torch.tensor([item.features for item in bundle.val], dtype=torch.float32)
    )
    with torch.inference_mode():
        probs_orig = artifact_a.model.predict_probabilities(x, temperature=artifact_a.temperature)
        probs_reloaded = reloaded.model.predict_probabilities(x, temperature=reloaded.temperature)
    assert torch.allclose(probs_orig, probs_reloaded, atol=1e-6)
