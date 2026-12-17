"""SHA-256 verified bundle persistence & resolution for Stage DL-3 Neural Router."""

from __future__ import annotations

import hashlib
import json
import os
from datetime import UTC, datetime
from pathlib import Path
from typing import Any

import torch
from pydantic import BaseModel, ConfigDict, Field

from echo_core.config import EchoCoreConfig
from echo_core.routing.corpus import FILE_TYPE_LABELS, INTENT_LABELS, ROOT_HINT_LABELS
from echo_core.routing.model import (
    INTENT_STRUCTURAL_DIMS,
    ROUTER_CTX_MAX_LEN,
    ROUTER_UTT_MAX_LEN,
    ROUTER_VOCAB_SIZE,
    NeuralIntentRouterNet,
)


def _sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        while chunk := handle.read(65536):
            digest.update(chunk)
    return digest.hexdigest()


def _parse_semver_tuple(name: str) -> tuple[int, int, int]:
    stripped = name.lstrip("vV")
    parts = stripped.split(".")
    if len(parts) != 3 or not all(p.isdigit() for p in parts):
        return (0, 0, 0)
    return (int(parts[0]), int(parts[1]), int(parts[2]))


class RouterBundleManifest(BaseModel):
    """Manifest verifying Stage DL-3 neural router weights & metrics."""

    model_config = ConfigDict(extra="forbid", protected_namespaces=())

    bundle_version: str = Field(min_length=1, max_length=64)
    created_at_iso: str
    vocab_size: int = ROUTER_VOCAB_SIZE
    utt_max_len: int = ROUTER_UTT_MAX_LEN
    ctx_max_len: int = ROUTER_CTX_MAX_LEN
    emb_dim: int = 96
    hidden_dim: int = 128
    trunk_dim: int = 192
    structural_dims: int = INTENT_STRUCTURAL_DIMS
    intent_labels: list[str] = Field(default_factory=lambda: list(INTENT_LABELS))
    root_hint_labels: list[str] = Field(default_factory=lambda: list(ROOT_HINT_LABELS))
    file_type_labels: list[str] = Field(default_factory=lambda: list(FILE_TYPE_LABELS))
    param_count: int = Field(ge=1)
    model_sha256: str = Field(min_length=64, max_length=64)
    metrics_sha256: str = Field(min_length=64, max_length=64)
    metrics: dict[str, Any] = Field(default_factory=dict)


def save_router_bundle(
    output_dir: Path,
    *,
    version: str,
    model: NeuralIntentRouterNet,
    metrics: dict[str, Any],
) -> RouterBundleManifest:
    """Persist Stage DL-3 router weights, metrics, and SHA-256 manifest atomically."""
    output_dir.mkdir(parents=True, exist_ok=True)
    os.chmod(output_dir, 0o700)

    model_path = output_dir / "router_model.pt"
    metrics_path = output_dir / "metrics.json"
    manifest_path = output_dir / "manifest.json"

    torch.save(model.state_dict(), model_path)
    metrics_path.write_text(json.dumps(metrics, indent=2, sort_keys=True) + "\n", encoding="utf-8")

    manifest = RouterBundleManifest(
        bundle_version=version,
        created_at_iso=datetime.now(UTC).isoformat(),
        vocab_size=model.vocab_size,
        utt_max_len=ROUTER_UTT_MAX_LEN,
        ctx_max_len=ROUTER_CTX_MAX_LEN,
        emb_dim=model.emb_dim,
        hidden_dim=model.hidden_dim,
        trunk_dim=model.trunk_dim,
        structural_dims=model.structural_dims,
        param_count=model.count_parameters(),
        model_sha256=_sha256_file(model_path),
        metrics_sha256=_sha256_file(metrics_path),
        metrics=metrics,
    )
    manifest_path.write_text(manifest.model_dump_json(indent=2) + "\n", encoding="utf-8")
    for p in (model_path, metrics_path, manifest_path):
        os.chmod(p, 0o600)
    return manifest


def load_verified_router_bundle(
    bundle_dir: Path,
) -> tuple[NeuralIntentRouterNet, RouterBundleManifest]:
    """Load `NeuralIntentRouterNet` from disk after strict SHA-256 verification."""
    manifest_path = bundle_dir / "manifest.json"
    if not manifest_path.is_file():
        raise FileNotFoundError(f"Router manifest not found at {manifest_path}")
    manifest = RouterBundleManifest.model_validate_json(manifest_path.read_text(encoding="utf-8"))

    model_path = bundle_dir / "router_model.pt"
    metrics_path = bundle_dir / "metrics.json"
    if not model_path.is_file() or not metrics_path.is_file():
        raise FileNotFoundError("Missing router_model.pt or metrics.json in bundle directory")

    if _sha256_file(model_path) != manifest.model_sha256:
        raise ValueError("SHA-256 mismatch on router_model.pt")
    if _sha256_file(metrics_path) != manifest.metrics_sha256:
        raise ValueError("SHA-256 mismatch on metrics.json")

    model = NeuralIntentRouterNet(
        vocab_size=manifest.vocab_size,
        emb_dim=manifest.emb_dim,
        hidden_dim=manifest.hidden_dim,
        trunk_dim=manifest.trunk_dim,
        structural_dims=manifest.structural_dims,
        num_intents=len(manifest.intent_labels),
        num_roots=len(manifest.root_hint_labels),
        num_file_types=len(manifest.file_type_labels),
    )
    state = torch.load(model_path, map_location="cpu", weights_only=True)
    model.load_state_dict(state, strict=True)
    model.eval()
    return model, manifest


def resolve_default_router_bundle_dir(config: EchoCoreConfig) -> Path | None:
    """Locate highest SemVer valid router bundle across data_dir & bundled repo models."""
    candidates: list[tuple[tuple[int, int, int], Path]] = []
    search_roots = [
        config.data_dir / "models" / "router",
        Path(__file__).resolve().parents[2] / "models" / "router",
    ]
    for root in search_roots:
        if not root.is_dir():
            continue
        for child in root.iterdir():
            if child.is_dir() and (child / "manifest.json").is_file():
                candidates.append((_parse_semver_tuple(child.name), child))
    if not candidates:
        return None
    candidates.sort(key=lambda item: item[0], reverse=True)
    return candidates[0][1]
