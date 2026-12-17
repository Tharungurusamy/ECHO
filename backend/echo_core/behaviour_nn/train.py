"""Reproducible offline trainer with early stopping and temperature scaling (`E2`)."""

from __future__ import annotations

import copy
import random
from dataclasses import dataclass
from pathlib import Path
from typing import TYPE_CHECKING, Literal

import torch
import torch.nn.functional as F
from pydantic import BaseModel, Field
from torch import nn
from torch.utils.data import DataLoader, TensorDataset

from echo_core.behaviour_nn.dataset import BehaviourSample, DatasetSplitBundle, validate_dataset
from echo_core.behaviour_nn.model import (
    BehaviourMLP,
    BehaviourSequenceNet,
    FeatureStandardScaler,
    count_parameters,
)
from echo_core.behaviour_nn.schema import FeatureSchema

if TYPE_CHECKING:
    from echo_core.behaviour_nn.corpus import RichCorpusBundle, SequenceSample


class TrainingConfig(BaseModel):
    seed: int = 42
    epochs: int = Field(default=80, ge=1, le=500)
    batch_size: int = Field(default=32, ge=1, le=512)
    learning_rate: float = Field(default=3e-3, gt=0.0, le=1.0)
    weight_decay: float = Field(default=1e-3, ge=0.0, le=0.5)
    hidden_dims: tuple[int, int] = (96, 64)
    dropout: float = Field(default=0.15, ge=0.0, le=0.8)
    early_stopping_patience: int = Field(default=12, ge=1, le=100)
    calibrate_temperature: bool = True
    model_kind: Literal["mlp", "sequence"] = "mlp"
    d_model: int = Field(default=64, ge=16, le=256)
    seq_len: int = Field(default=16, ge=4, le=64)
    num_heads: int = Field(default=4, ge=1, le=8)
    value_loss_weight: float = Field(default=0.15, ge=0.0, le=2.0)


class EpochMetrics(BaseModel):
    epoch: int
    train_loss: float
    val_loss: float
    train_accuracy: float
    val_accuracy: float


@dataclass
class TrainingArtifact:
    model: nn.Module
    scaler: FeatureStandardScaler
    temperature: float
    schema_version: int
    schema_hash: str
    hidden_dims: tuple[int, int]
    dropout: float
    param_count: int
    best_epoch: int
    best_val_loss: float
    history: list[EpochMetrics]
    config: TrainingConfig
    model_kind: Literal["mlp", "sequence"] = "mlp"
    d_model: int = 64
    seq_len: int = 16
    num_heads: int = 4


def set_deterministic_seed(seed: int) -> None:
    random.seed(seed)
    torch.manual_seed(seed)


def _samples_to_tensors(
    samples: list[BehaviourSample],
    scaler: FeatureStandardScaler,
) -> tuple[torch.Tensor, torch.Tensor]:
    raw_x = torch.tensor([s.features for s in samples], dtype=torch.float32)
    x = scaler.transform_tensor(raw_x)
    y = torch.tensor([s.label_index for s in samples], dtype=torch.long)
    return x, y


def calibrate_temperature(logits: torch.Tensor, labels: torch.Tensor) -> float:
    """Fits scalar temperature T > 0 on validation logits minimizing NLL."""
    if logits.numel() == 0:
        return 1.0
    fixed_logits = logits.detach().clone()
    fixed_labels = labels.detach().clone()
    log_temp = torch.nn.Parameter(torch.zeros(1, dtype=torch.float32))
    optimizer = torch.optim.LBFGS([log_temp], lr=0.1, max_iter=50)

    def _closure() -> torch.Tensor:
        optimizer.zero_grad()
        temp = torch.exp(log_temp).clamp(min=0.25, max=5.0)
        loss = F.cross_entropy(fixed_logits / temp, fixed_labels)
        loss.backward()
        return loss

    optimizer.step(_closure)
    fitted = float(torch.exp(log_temp).detach().clamp(min=0.25, max=5.0).item())
    return round(fitted, 6)


def train_behaviour_model(
    bundle: DatasetSplitBundle,
    schema: FeatureSchema | None = None,
    config: TrainingConfig | None = None,
    *,
    skip_validation: bool = False,
) -> TrainingArtifact:
    resolved_schema = schema or FeatureSchema.load_default()
    resolved_config = config or TrainingConfig()
    if not skip_validation:
        report = validate_dataset(bundle, resolved_schema)
        if not report.passed:
            raise ValueError(f"Dataset validation failed before training: {report.errors}")

    set_deterministic_seed(resolved_config.seed)
    scaler = FeatureStandardScaler.fit([item.features for item in bundle.train])

    train_x, train_y = _samples_to_tensors(bundle.train, scaler)
    val_x, val_y = _samples_to_tensors(bundle.val, scaler)

    generator = torch.Generator().manual_seed(resolved_config.seed)
    train_loader = DataLoader(
        TensorDataset(train_x, train_y),
        batch_size=min(resolved_config.batch_size, len(bundle.train)),
        shuffle=True,
        generator=generator,
    )

    model = BehaviourMLP(
        input_dim=resolved_schema.num_features,
        num_classes=resolved_schema.num_classes,
        hidden_dims=resolved_config.hidden_dims,
        dropout=resolved_config.dropout,
    )
    param_count = count_parameters(model)
    if param_count >= 15_000:
        raise ValueError(f"BehaviourMLP param budget exceeded: {param_count} >= 15000")

    optimizer = torch.optim.AdamW(
        model.parameters(),
        lr=resolved_config.learning_rate,
        weight_decay=resolved_config.weight_decay,
    )
    scheduler = torch.optim.lr_scheduler.CosineAnnealingLR(
        optimizer, T_max=max(1, resolved_config.epochs)
    )

    best_val_loss = float("inf")
    best_epoch = 0
    best_state = copy.deepcopy(model.state_dict())
    epochs_without_improvement = 0
    history: list[EpochMetrics] = []

    for epoch in range(1, resolved_config.epochs + 1):
        model.train()
        running_loss = 0.0
        correct = 0
        total = 0

        for batch_x, batch_y in train_loader:
            optimizer.zero_grad()
            logits = model(batch_x)
            loss = F.cross_entropy(logits, batch_y)
            loss.backward()
            optimizer.step()

            batch_len = batch_y.shape[0]
            running_loss += float(loss.item()) * batch_len
            correct += int((logits.argmax(dim=-1) == batch_y).sum().item())
            total += batch_len

        scheduler.step()
        train_loss = running_loss / max(1, total)
        train_acc = correct / max(1, total)

        model.eval()
        with torch.inference_mode():
            val_logits = model(val_x)
            val_loss = float(F.cross_entropy(val_logits, val_y).item())
            val_acc = float((val_logits.argmax(dim=-1) == val_y).float().mean().item())

        history.append(
            EpochMetrics(
                epoch=epoch,
                train_loss=round(train_loss, 6),
                val_loss=round(val_loss, 6),
                train_accuracy=round(train_acc, 6),
                val_accuracy=round(val_acc, 6),
            )
        )

        if val_loss < (best_val_loss - 1e-5):
            best_val_loss = val_loss
            best_epoch = epoch
            best_state = copy.deepcopy(model.state_dict())
            epochs_without_improvement = 0
        else:
            epochs_without_improvement += 1
            if epochs_without_improvement >= resolved_config.early_stopping_patience:
                break

    model.load_state_dict(best_state)
    model.eval()

    temperature = 1.0
    if resolved_config.calibrate_temperature:
        with torch.no_grad():
            best_val_logits = model(val_x).detach().clone()
        temperature = calibrate_temperature(best_val_logits, val_y)

    return TrainingArtifact(
        model=model,
        scaler=scaler,
        temperature=temperature,
        schema_version=resolved_schema.schema_version,
        schema_hash=resolved_schema.schema_hash,
        hidden_dims=resolved_config.hidden_dims,
        dropout=resolved_config.dropout,
        param_count=param_count,
        best_epoch=best_epoch,
        best_val_loss=round(best_val_loss, 6),
        history=history,
        config=resolved_config,
        model_kind="mlp",
    )


def _sequences_to_tensors(
    seq_samples: list[SequenceSample],
    scaler: FeatureStandardScaler,
) -> tuple[torch.Tensor, torch.Tensor, torch.Tensor]:
    raw_seq = torch.tensor([item.sequence for item in seq_samples], dtype=torch.float32)
    scaled_seq = scaler.transform_tensor(raw_seq)
    targets = torch.tensor([item.target_index for item in seq_samples], dtype=torch.long)
    rewards = torch.tensor([item.target_reward for item in seq_samples], dtype=torch.float32)
    return scaled_seq, targets, rewards


def train_sequence_behaviour_model(
    corpus: RichCorpusBundle,
    schema: FeatureSchema | None = None,
    config: TrainingConfig | None = None,
) -> TrainingArtifact:
    """Train Causal GRU + Multi-Head Self-Attention `BehaviourSequenceNet` on RichCorpusBundle."""
    resolved_schema = schema or FeatureSchema.load_default()
    resolved_config = (config or TrainingConfig(model_kind="sequence")).model_copy(
        update={"model_kind": "sequence"}
    )
    report = validate_dataset(corpus.frame_bundle, resolved_schema)
    if not report.passed:
        raise ValueError(f"Corpus frame validation failed before training: {report.errors}")
    if not corpus.train_sequences or not corpus.val_sequences:
        raise ValueError(
            "train_sequences and val_sequences must be non-empty for sequence training"
        )

    set_deterministic_seed(resolved_config.seed)
    scaler = FeatureStandardScaler.fit([item.features for item in corpus.frame_bundle.train])

    seq_train_x, seq_train_y, seq_train_v = _sequences_to_tensors(corpus.train_sequences, scaler)
    seq_val_x, seq_val_y, seq_val_v = _sequences_to_tensors(corpus.val_sequences, scaler)
    frame_train_x, frame_train_y = _samples_to_tensors(corpus.frame_bundle.train, scaler)
    frame_train_safety = torch.tensor(
        [1.0 if s.is_safety_override else 0.0 for s in corpus.frame_bundle.train],
        dtype=torch.float32,
    )
    frame_val_x, frame_val_y = _samples_to_tensors(corpus.frame_bundle.val, scaler)

    generator = torch.Generator().manual_seed(resolved_config.seed)
    seq_loader = DataLoader(
        TensorDataset(seq_train_x, seq_train_y, seq_train_v),
        batch_size=min(resolved_config.batch_size, len(corpus.train_sequences)),
        shuffle=True,
        generator=generator,
    )
    frame_loader = DataLoader(
        TensorDataset(frame_train_x, frame_train_y, frame_train_safety),
        batch_size=min(resolved_config.batch_size, len(corpus.frame_bundle.train)),
        shuffle=True,
        generator=generator,
    )

    model = BehaviourSequenceNet(
        input_dim=resolved_schema.num_features,
        num_classes=resolved_schema.num_classes,
        d_model=resolved_config.d_model,
        seq_len=resolved_config.seq_len,
        num_heads=resolved_config.num_heads,
        dropout=resolved_config.dropout,
    )
    param_count = count_parameters(model)

    optimizer = torch.optim.AdamW(
        model.parameters(),
        lr=resolved_config.learning_rate,
        weight_decay=resolved_config.weight_decay,
    )
    scheduler = torch.optim.lr_scheduler.CosineAnnealingLR(
        optimizer, T_max=max(1, resolved_config.epochs)
    )

    best_val_loss = float("inf")
    best_epoch = 0
    best_state = copy.deepcopy(model.state_dict())
    epochs_without_improvement = 0
    history: list[EpochMetrics] = []
    value_weight = float(resolved_config.value_loss_weight)

    for epoch in range(1, resolved_config.epochs + 1):
        model.train()
        running_loss = 0.0
        correct = 0
        total = 0

        # Train jointly on temporal T-step windows + standalone single frames each epoch.
        for batch_seq, batch_sy, batch_sv in seq_loader:
            optimizer.zero_grad()
            logits, pred_val = model.forward_with_value(batch_seq)
            ce_loss = F.cross_entropy(logits, batch_sy)
            val_loss_term = F.smooth_l1_loss(pred_val, batch_sv)
            loss = ce_loss + value_weight * val_loss_term
            loss.backward()
            torch.nn.utils.clip_grad_norm_(model.parameters(), max_norm=1.0)
            optimizer.step()

            bs = batch_sy.shape[0]
            running_loss += float(loss.item()) * bs
            correct += int((logits.argmax(dim=-1) == batch_sy).sum().item())
            total += bs

        for batch_fx, batch_fy, batch_fsafety in frame_loader:
            optimizer.zero_grad()
            f_logits = model(batch_fx)
            per_sample_ce = F.cross_entropy(f_logits, batch_fy, reduction="none")
            weights = 1.0 + 1.5 * batch_fsafety
            f_loss = (per_sample_ce * weights).mean()
            f_loss.backward()
            torch.nn.utils.clip_grad_norm_(model.parameters(), max_norm=1.0)
            optimizer.step()

            bs = batch_fy.shape[0]
            running_loss += float(f_loss.item()) * bs
            correct += int((f_logits.argmax(dim=-1) == batch_fy).sum().item())
            total += bs

        scheduler.step()
        train_loss = running_loss / max(1, total)
        train_acc = correct / max(1, total)

        model.eval()
        with torch.inference_mode():
            vs_logits, vs_val = model.forward_with_value(seq_val_x)
            vf_logits = model(frame_val_x)
            vs_loss = F.cross_entropy(vs_logits, seq_val_y) + value_weight * F.smooth_l1_loss(
                vs_val, seq_val_v
            )
            vf_loss = F.cross_entropy(vf_logits, frame_val_y)
            val_loss = float((0.5 * vs_loss + 0.5 * vf_loss).item())

            seq_acc = float((vs_logits.argmax(dim=-1) == seq_val_y).float().mean().item())
            frame_acc = float((vf_logits.argmax(dim=-1) == frame_val_y).float().mean().item())
            val_acc = 0.5 * seq_acc + 0.5 * frame_acc

        history.append(
            EpochMetrics(
                epoch=epoch,
                train_loss=round(train_loss, 6),
                val_loss=round(val_loss, 6),
                train_accuracy=round(train_acc, 6),
                val_accuracy=round(val_acc, 6),
            )
        )

        if val_loss < (best_val_loss - 1e-5):
            best_val_loss = val_loss
            best_epoch = epoch
            best_state = copy.deepcopy(model.state_dict())
            epochs_without_improvement = 0
        else:
            epochs_without_improvement += 1
            if epochs_without_improvement >= resolved_config.early_stopping_patience:
                break

    model.load_state_dict(best_state)
    model.eval()

    temperature = 1.0
    if resolved_config.calibrate_temperature:
        with torch.no_grad():
            combined_logits = torch.cat([model(frame_val_x), model(seq_val_x)], dim=0).detach()
            combined_labels = torch.cat([frame_val_y, seq_val_y], dim=0).detach()
        temperature = calibrate_temperature(combined_logits, combined_labels)

    return TrainingArtifact(
        model=model,
        scaler=scaler,
        temperature=temperature,
        schema_version=resolved_schema.schema_version,
        schema_hash=resolved_schema.schema_hash,
        hidden_dims=resolved_config.hidden_dims,
        dropout=resolved_config.dropout,
        param_count=param_count,
        best_epoch=best_epoch,
        best_val_loss=round(best_val_loss, 6),
        history=history,
        config=resolved_config,
        model_kind="sequence",
        d_model=resolved_config.d_model,
        seq_len=resolved_config.seq_len,
        num_heads=resolved_config.num_heads,
    )


def save_training_checkpoint(artifact: TrainingArtifact, path: Path) -> Path:
    path.parent.mkdir(parents=True, exist_ok=True)
    payload = {
        "schema_version": artifact.schema_version,
        "schema_hash": artifact.schema_hash,
        "hidden_dims": list(artifact.hidden_dims),
        "dropout": artifact.dropout,
        "param_count": artifact.param_count,
        "temperature": artifact.temperature,
        "best_epoch": artifact.best_epoch,
        "best_val_loss": artifact.best_val_loss,
        "scaler": artifact.scaler.model_dump(mode="json"),
        "config": artifact.config.model_dump(mode="json"),
        "state_dict": artifact.model.state_dict(),
    }
    torch.save(payload, path)
    return path


def load_training_checkpoint(path: Path) -> TrainingArtifact:
    payload = torch.load(path, map_location="cpu", weights_only=True)
    hidden_raw = payload["hidden_dims"]
    hidden_dims = (int(hidden_raw[0]), int(hidden_raw[1]))
    dropout = float(payload["dropout"])
    scaler = FeatureStandardScaler.model_validate(payload["scaler"])
    config = TrainingConfig.model_validate(payload["config"])

    model = BehaviourMLP(
        input_dim=scaler.num_features,
        num_classes=len(payload["state_dict"]["net.8.bias"]),
        hidden_dims=hidden_dims,
        dropout=dropout,
    )
    model.load_state_dict(payload["state_dict"])
    model.eval()
    return TrainingArtifact(
        model=model,
        scaler=scaler,
        temperature=float(payload["temperature"]),
        schema_version=int(payload["schema_version"]),
        schema_hash=str(payload["schema_hash"]),
        hidden_dims=hidden_dims,
        dropout=dropout,
        param_count=int(payload["param_count"]),
        best_epoch=int(payload["best_epoch"]),
        best_val_loss=float(payload["best_val_loss"]),
        history=[],
        config=config,
    )
