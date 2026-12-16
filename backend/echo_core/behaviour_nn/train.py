"""Reproducible offline trainer with early stopping and temperature scaling (`E2`)."""

from __future__ import annotations

import copy
import random
from dataclasses import dataclass
from pathlib import Path

import torch
import torch.nn.functional as F
from pydantic import BaseModel, Field
from torch.utils.data import DataLoader, TensorDataset

from echo_core.behaviour_nn.dataset import BehaviourSample, DatasetSplitBundle, validate_dataset
from echo_core.behaviour_nn.model import (
    BehaviourMLP,
    FeatureStandardScaler,
    count_parameters,
)
from echo_core.behaviour_nn.schema import FeatureSchema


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


class EpochMetrics(BaseModel):
    epoch: int
    train_loss: float
    val_loss: float
    train_accuracy: float
    val_accuracy: float


@dataclass
class TrainingArtifact:
    model: BehaviourMLP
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
