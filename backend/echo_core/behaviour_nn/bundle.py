"""Immutable versioned model bundle exporter & integrity verifier (`PHASE-E Milestone E3`)."""

from __future__ import annotations

import hashlib
import json
import os
from datetime import UTC, datetime
from pathlib import Path
from typing import Any, Literal

import torch
from pydantic import BaseModel, ConfigDict, Field

from echo_core.behaviour_nn.eval import (
    EvaluationMetrics,
    GoldenEvaluationReport,
)
from echo_core.behaviour_nn.model import (
    BehaviourMLP,
    BehaviourSequenceNet,
    FeatureStandardScaler,
)
from echo_core.behaviour_nn.schema import FeatureSchema
from echo_core.behaviour_nn.train import TrainingArtifact
from echo_core.config import EchoCoreConfig


class BehaviourModelManifest(BaseModel):
    """Immutable manifest describing a serialized ECHO behaviour model bundle."""

    model_config = ConfigDict(protected_namespaces=())

    model_version: str = Field(min_length=1)
    schema_version: int = Field(ge=1)
    schema_hash: str = Field(min_length=64, max_length=64)
    architecture: str = Field(min_length=1)
    input_dim: int = Field(ge=1)
    num_classes: int = Field(ge=2)
    hidden_dims: tuple[int, int]
    dropout: float = Field(ge=0.0, le=0.8)
    param_count: int = Field(ge=1)
    temperature: float = Field(gt=0.0)
    created_at: str
    artifact_sha256: dict[str, str]
    model_kind: Literal["mlp", "sequence"] = "mlp"
    d_model: int = Field(default=64, ge=16, le=256)
    seq_len: int = Field(default=16, ge=4, le=64)
    num_heads: int = Field(default=4, ge=1, le=8)


def _sha256_file(path: Path) -> str:
    hasher = hashlib.sha256()
    with path.open("rb") as handle:
        while chunk := handle.read(65_536):
            hasher.update(chunk)
    return hasher.hexdigest()


def resolve_shipped_models_root() -> Path:
    """Return `<repo>/backend/models` containing baseline shipped behaviour bundles."""
    return Path(__file__).resolve().parents[2] / "models"


def _parse_semver(version_name: str) -> tuple[int, int, int] | None:
    cleaned = version_name.strip().lstrip("vV")
    parts = cleaned.split(".")
    if len(parts) != 3:
        return None
    try:
        return (int(parts[0]), int(parts[1]), int(parts[2]))
    except ValueError:
        return None


def _is_valid_bundle_dir(path: Path) -> bool:
    return (
        path.is_dir()
        and (path / "manifest.json").is_file()
        and (path / "model.pt").is_file()
    )


def resolve_default_model_bundle_dir(
    config: EchoCoreConfig | None = None,
    *,
    model_version: str | None = None,
) -> Path | None:
    """Locate a valid model bundle across `config.models_dir` first, then repo defaults."""
    if model_version is not None:
        candidates: list[Path] = []
        if config is not None and config.models_dir is not None:
            candidates.append(config.models_dir / "behaviour" / model_version)
        candidates.append(resolve_shipped_models_root() / "behaviour" / model_version)
        for candidate in candidates:
            if _is_valid_bundle_dir(candidate):
                return candidate
        return None

    roots: list[Path] = []
    if config is not None and config.models_dir is not None:
        roots.append(config.models_dir / "behaviour")
    roots.append(resolve_shipped_models_root() / "behaviour")

    for root in roots:
        if not root.is_dir():
            continue
        versioned: list[tuple[tuple[int, int, int], Path]] = []
        for entry in root.iterdir():
            parsed = _parse_semver(entry.name)
            if parsed is not None and _is_valid_bundle_dir(entry):
                versioned.append((parsed, entry))
        if versioned:
            versioned.sort(key=lambda item: item[0], reverse=True)
            return versioned[0][1]
    return None


def export_model_bundle(
    artifact: TrainingArtifact,
    schema: FeatureSchema,
    val_metrics: EvaluationMetrics,
    golden_report: GoldenEvaluationReport,
    models_root: Path,
    *,
    model_version: str = "v0.1.0",
    overwrite: bool = False,
) -> Path:
    """Export immutable `behaviour/<version>/` artifacts with manifest SHA-256 verification."""
    if artifact.schema_hash != schema.schema_hash:
        raise ValueError(
            f"Artifact schema_hash {artifact.schema_hash} != schema {schema.schema_hash}"
        )

    bundle_dir = models_root / "behaviour" / model_version
    if bundle_dir.exists() and not overwrite:
        raise FileExistsError(
            f"Model bundle {bundle_dir} already exists (immutable unless overwrite=True)"
        )

    bundle_dir.mkdir(parents=True, exist_ok=True)
    os.chmod(bundle_dir, 0o700)

    model_path = bundle_dir / "model.pt"
    torch.save(
        {
            "state_dict": artifact.model.state_dict(),
            "model_kind": artifact.model_kind,
            "input_dim": schema.num_features,
            "num_classes": schema.num_classes,
            "hidden_dims": list(artifact.hidden_dims),
            "d_model": artifact.d_model,
            "seq_len": artifact.seq_len,
            "num_heads": artifact.num_heads,
            "dropout": artifact.dropout,
            "temperature": artifact.temperature,
            "schema_version": schema.schema_version,
            "schema_hash": schema.schema_hash,
        },
        model_path,
    )

    scaler_path = bundle_dir / "scaler.json"
    scaler_path.write_text(
        json.dumps(artifact.scaler.model_dump(mode="json"), indent=2) + "\n",
        encoding="utf-8",
    )

    schema_path = bundle_dir / "feature_schema.json"
    schema_path.write_text(
        json.dumps(schema.model_dump(mode="json"), indent=2) + "\n",
        encoding="utf-8",
    )

    metrics_payload: dict[str, Any] = {
        "model_version": model_version,
        "schema_version": schema.schema_version,
        "schema_hash": schema.schema_hash,
        "best_epoch": artifact.best_epoch,
        "best_val_loss": artifact.best_val_loss,
        "temperature": artifact.temperature,
        "param_count": artifact.param_count,
        "training_config": artifact.config.model_dump(mode="json"),
        "val_metrics": val_metrics.model_dump(mode="json"),
        "golden_report": golden_report.model_dump(mode="json"),
    }
    metrics_path = bundle_dir / "metrics.json"
    metrics_path.write_text(json.dumps(metrics_payload, indent=2) + "\n", encoding="utf-8")

    artifact_hashes = {
        "model.pt": _sha256_file(model_path),
        "scaler.json": _sha256_file(scaler_path),
        "feature_schema.json": _sha256_file(schema_path),
        "metrics.json": _sha256_file(metrics_path),
    }

    h1, h2 = artifact.hidden_dims
    if artifact.model_kind == "sequence":
        arch_desc = (
            f"BehaviourSequenceNet({schema.num_features}->"
            f"GRU+Attn({artifact.d_model}x{artifact.num_heads},T={artifact.seq_len})->"
            f"{schema.num_classes})"
        )
    else:
        arch_desc = f"BehaviourMLP({schema.num_features}->{h1}->{h2}->{schema.num_classes})"
    manifest = BehaviourModelManifest(
        model_version=model_version,
        schema_version=schema.schema_version,
        schema_hash=schema.schema_hash,
        architecture=arch_desc,
        input_dim=schema.num_features,
        num_classes=schema.num_classes,
        hidden_dims=artifact.hidden_dims,
        dropout=artifact.dropout,
        param_count=artifact.param_count,
        temperature=artifact.temperature,
        created_at=datetime.now(UTC).isoformat(),
        artifact_sha256=artifact_hashes,
        model_kind=artifact.model_kind,
        d_model=artifact.d_model,
        seq_len=artifact.seq_len,
        num_heads=artifact.num_heads,
    )
    manifest_path = bundle_dir / "manifest.json"
    manifest_path.write_text(
        json.dumps(manifest.model_dump(mode="json"), indent=2) + "\n",
        encoding="utf-8",
    )

    for artifact_path in (model_path, scaler_path, schema_path, metrics_path, manifest_path):
        os.chmod(artifact_path, 0o600)

    return bundle_dir


def load_verified_bundle(
    bundle_dir: Path,
    *,
    expected_schema: FeatureSchema | None = None,
) -> tuple[torch.nn.Module, FeatureStandardScaler, FeatureSchema, BehaviourModelManifest]:
    """Load and cryptographically verify an exported immutable model bundle."""
    expected = expected_schema or FeatureSchema.load_default()
    manifest_path = bundle_dir / "manifest.json"
    if not manifest_path.is_file():
        raise FileNotFoundError(f"Missing manifest.json in bundle directory: {bundle_dir}")

    manifest = BehaviourModelManifest.model_validate_json(
        manifest_path.read_text(encoding="utf-8")
    )

    required_files = ("model.pt", "scaler.json", "feature_schema.json", "metrics.json")
    for filename in required_files:
        file_path = bundle_dir / filename
        if not file_path.is_file():
            raise FileNotFoundError(f"Missing required bundle artifact: {file_path}")
        recorded_digest = manifest.artifact_sha256.get(filename)
        actual_digest = _sha256_file(file_path)
        if recorded_digest != actual_digest:
            raise ValueError(
                f"Artifact integrity check failed for {filename}: "
                f"expected={recorded_digest} actual={actual_digest}"
            )

    bundle_schema = FeatureSchema.load_from_file(bundle_dir / "feature_schema.json")
    if bundle_schema.schema_hash != expected.schema_hash:
        raise ValueError(
            f"Bundle schema hash mismatch: bundle={bundle_schema.schema_hash} "
            f"!= runtime={expected.schema_hash}"
        )
    if manifest.schema_hash != expected.schema_hash:
        raise ValueError(
            f"Manifest schema hash mismatch: manifest={manifest.schema_hash} "
            f"!= runtime={expected.schema_hash}"
        )

    scaler = FeatureStandardScaler.model_validate_json(
        (bundle_dir / "scaler.json").read_text(encoding="utf-8")
    )
    if scaler.num_features != bundle_schema.num_features:
        raise ValueError(
            f"Scaler feature dimension mismatch: {scaler.num_features} "
            f"!= {bundle_schema.num_features}"
        )

    checkpoint = torch.load(bundle_dir / "model.pt", map_location="cpu", weights_only=True)
    if checkpoint.get("schema_hash") != expected.schema_hash:
        raise ValueError(
            f"Model checkpoint schema hash mismatch: {checkpoint.get('schema_hash')} "
            f"!= {expected.schema_hash}"
        )

    if manifest.model_kind == "sequence":
        model: torch.nn.Module = BehaviourSequenceNet(
            input_dim=bundle_schema.num_features,
            num_classes=bundle_schema.num_classes,
            d_model=manifest.d_model,
            seq_len=manifest.seq_len,
            num_heads=manifest.num_heads,
            dropout=manifest.dropout,
        )
    else:
        model = BehaviourMLP(
            input_dim=bundle_schema.num_features,
            num_classes=bundle_schema.num_classes,
            hidden_dims=manifest.hidden_dims,
            dropout=manifest.dropout,
        )
    model.load_state_dict(checkpoint["state_dict"])
    model.eval()
    return model, scaler, bundle_schema, manifest
