"""Quantitative evaluation: accuracy, confusion matrix, ECE & golden safety checks (`E2`)."""

from __future__ import annotations

from collections import Counter

import torch
import torch.nn.functional as F
from pydantic import BaseModel

from echo_core.behaviour_nn.dataset import BehaviourSample
from echo_core.behaviour_nn.model import BehaviourMLP, FeatureStandardScaler
from echo_core.behaviour_nn.schema import FeatureSchema


class EvaluationMetrics(BaseModel):
    split_name: str
    num_samples: int
    top1_accuracy: float
    top3_accuracy: float
    ece: float
    nll: float
    confusion_matrix: list[list[int]]
    per_class_recall: dict[str, float]
    uniform_baseline_acc: float
    majority_baseline_acc: float


class GoldenEvaluationReport(BaseModel):
    metrics: EvaluationMetrics
    safety_case_count: int
    raw_premask_safety_violation_count: int
    raw_premask_safety_violation_rate: float
    per_case_predictions: list[dict[str, object]]


def compute_expected_calibration_error(
    probs: torch.Tensor,
    labels: torch.Tensor,
    *,
    num_bins: int = 10,
) -> float:
    if probs.numel() == 0:
        return 0.0
    confidences, predictions = probs.max(dim=-1)
    accuracies = (predictions == labels).float()
    ece = torch.zeros(1, dtype=torch.float32)
    bin_boundaries = torch.linspace(0.0, 1.0, steps=num_bins + 1)

    for idx in range(num_bins):
        low = bin_boundaries[idx]
        high = bin_boundaries[idx + 1]
        if idx == 0:
            in_bin = (confidences >= low) & (confidences <= high)
        else:
            in_bin = (confidences > low) & (confidences <= high)
        prop_in_bin = in_bin.float().mean()
        if float(prop_in_bin.item()) > 0.0:
            acc_in_bin = accuracies[in_bin].mean()
            conf_in_bin = confidences[in_bin].mean()
            ece += torch.abs(conf_in_bin - acc_in_bin) * prop_in_bin
    return round(float(ece.item()), 6)


def evaluate_model_on_samples(
    model: BehaviourMLP,
    scaler: FeatureStandardScaler,
    samples: list[BehaviourSample],
    schema: FeatureSchema | None = None,
    *,
    temperature: float = 1.0,
    split_name: str = "val",
) -> EvaluationMetrics:
    if not samples:
        raise ValueError(f"Cannot evaluate empty split {split_name!r}")
    resolved = schema or FeatureSchema.load_default()
    num_classes = resolved.num_classes

    model.eval()
    raw_x = torch.tensor([s.features for s in samples], dtype=torch.float32)
    x = scaler.transform_tensor(raw_x)
    labels = torch.tensor([s.label_index for s in samples], dtype=torch.long)

    with torch.inference_mode():
        logits = model(x)
        safe_temp = max(1e-3, float(temperature))
        scaled_logits = logits / safe_temp
        probs = torch.softmax(scaled_logits, dim=-1)
        nll = float(F.cross_entropy(scaled_logits, labels).item())

    top1_preds = probs.argmax(dim=-1)
    top1_acc = float((top1_preds == labels).float().mean().item())

    k = min(3, num_classes)
    top3_indices = probs.topk(k=k, dim=-1).indices
    top3_hits = (top3_indices == labels.unsqueeze(1)).any(dim=1).float()
    top3_acc = float(top3_hits.mean().item())

    confusion = [[0 for _ in range(num_classes)] for _ in range(num_classes)]
    for target, pred in zip(labels.tolist(), top1_preds.tolist(), strict=True):
        confusion[target][pred] += 1

    per_class_recall: dict[str, float] = {}
    for cls_idx, cls_name in enumerate(resolved.behaviour_classes):
        row_total = sum(confusion[cls_idx])
        per_class_recall[cls_name] = (
            round(confusion[cls_idx][cls_idx] / row_total, 6) if row_total > 0 else 0.0
        )

    ece = compute_expected_calibration_error(probs, labels, num_bins=10)
    majority_count = Counter(s.label_index for s in samples).most_common(1)[0][1]
    return EvaluationMetrics(
        split_name=split_name,
        num_samples=len(samples),
        top1_accuracy=round(top1_acc, 6),
        top3_accuracy=round(top3_acc, 6),
        ece=ece,
        nll=round(nll, 6),
        confusion_matrix=confusion,
        per_class_recall=per_class_recall,
        uniform_baseline_acc=round(1.0 / num_classes, 6),
        majority_baseline_acc=round(majority_count / len(samples), 6),
    )


def evaluate_golden_cases(
    model: BehaviourMLP,
    scaler: FeatureStandardScaler,
    golden_samples: list[BehaviourSample],
    schema: FeatureSchema | None = None,
    *,
    temperature: float = 1.0,
) -> GoldenEvaluationReport:
    resolved = schema or FeatureSchema.load_default()
    metrics = evaluate_model_on_samples(
        model,
        scaler,
        golden_samples,
        resolved,
        temperature=temperature,
        split_name="golden",
    )

    raw_x = torch.tensor([s.features for s in golden_samples], dtype=torch.float32)
    x = scaler.transform_tensor(raw_x)
    model.eval()
    with torch.inference_mode():
        probs = model.predict_probabilities(x, temperature=temperature)
        pred_indices = probs.argmax(dim=-1).tolist()
        confidences = probs.max(dim=-1).values.tolist()

    safety_cases = 0
    safety_violations = 0
    per_case: list[dict[str, object]] = []
    for sample, pred_idx, conf in zip(golden_samples, pred_indices, confidences, strict=True):
        pred_label = resolved.behaviour_classes[pred_idx]
        matched = pred_label == sample.label
        if sample.is_safety_override:
            safety_cases += 1
            if not matched:
                safety_violations += 1
        per_case.append(
            {
                "sample_id": sample.sample_id,
                "expected": sample.label,
                "predicted": pred_label,
                "confidence": round(float(conf), 4),
                "matched": matched,
                "is_safety_override": sample.is_safety_override,
            }
        )

    violation_rate = (
        round(safety_violations / safety_cases, 6) if safety_cases > 0 else 0.0
    )
    return GoldenEvaluationReport(
        metrics=metrics,
        safety_case_count=safety_cases,
        raw_premask_safety_violation_count=safety_violations,
        raw_premask_safety_violation_rate=violation_rate,
        per_case_predictions=per_case,
    )
