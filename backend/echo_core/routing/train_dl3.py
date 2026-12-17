"""Stage DL-3 training, calibration & promotion CLI for Neural Intent Router."""

from __future__ import annotations

import argparse
import copy
import json
import random
import tempfile
from collections.abc import Sequence
from dataclasses import asdict
from pathlib import Path
from typing import Any

import torch
import torch.nn.functional as F
from torch.utils.data import DataLoader, TensorDataset

from echo_core.config import EchoCoreConfig
from echo_core.routing.bundle import load_verified_router_bundle, save_router_bundle
from echo_core.routing.corpus import (
    FILE_TYPE_LABELS,
    INTENT_LABELS,
    ROOT_HINT_LABELS,
    RouterUtteranceSample,
    build_intent_router_corpus,
)
from echo_core.routing.model import (
    NeuralIntentRouterNet,
    encode_context_and_utterance,
)
from echo_core.routing.service import (
    NeuralRouterService,
    evaluate_router_vs_baseline,
)

_INTENT_TO_IDX = {lbl: idx for idx, lbl in enumerate(INTENT_LABELS)}
_ROOT_TO_IDX = {lbl: idx for idx, lbl in enumerate(ROOT_HINT_LABELS)}
_FTYPE_TO_IDX = {lbl: idx for idx, lbl in enumerate(FILE_TYPE_LABELS)}


def _vectorize_samples(samples: Sequence[RouterUtteranceSample]) -> TensorDataset:
    utts = [s.utterance for s in samples]
    ctxs = [s.recent_context for s in samples]
    u_ids, c_ids, struct = encode_context_and_utterance(utts, ctxs)
    y_intent = torch.tensor([_INTENT_TO_IDX[s.intent] for s in samples], dtype=torch.long)
    y_root = torch.tensor([_ROOT_TO_IDX.get(s.root_hint, 0) for s in samples], dtype=torch.long)
    y_ftype = torch.tensor([_FTYPE_TO_IDX.get(s.file_type, 0) for s in samples], dtype=torch.long)
    y_follow = torch.tensor([1.0 if s.is_followup else 0.0 for s in samples], dtype=torch.float32)
    y_block = torch.tensor([1.0 if s.safety_blocked else 0.0 for s in samples], dtype=torch.float32)
    return TensorDataset(u_ids, c_ids, struct, y_intent, y_root, y_ftype, y_follow, y_block)


def _calibrate_temperature(
    model: NeuralIntentRouterNet,
    val_ds: TensorDataset,
) -> float:
    model.eval()
    u_ids, c_ids, struct, y_intent, _, _, _, _ = val_ds.tensors
    with torch.inference_mode():
        logits = model(u_ids, c_ids, struct)["intent_logits"]
    best_t = 1.0
    best_nll = float("inf")
    for step in range(4, 31):
        t = step * 0.1
        nll = float(F.cross_entropy(logits / t, y_intent).item())
        if nll < best_nll:
            best_nll = nll
            best_t = t
    with torch.no_grad():
        model.temperature.fill_(best_t)
    return round(best_t, 3)


def train_and_promote_intent_router(
    *,
    config: EchoCoreConfig | None = None,
    version: str = "v1.0.0",
    train_size: int = 15_600,
    val_size: int = 1_800,
    epochs: int = 12,
    batch_size: int = 128,
    lr: float = 2.5e-3,
    seed: int = 42,
    promote_dir: Path | None = None,
    min_intent_accuracy: float = 0.94,
) -> dict[str, Any]:
    """Train `NeuralIntentRouterNet` on 15K+ corpus, benchmark vs baseline, and promote."""
    random.seed(seed)
    torch.manual_seed(seed)

    resolved_config = config or EchoCoreConfig()
    resolved_config.ensure_directories()
    corpus = build_intent_router_corpus(train_size=train_size, val_size=val_size, seed=seed)

    train_ds = _vectorize_samples(corpus.train_samples)
    val_ds = _vectorize_samples(corpus.val_samples)
    train_loader = DataLoader(train_ds, batch_size=batch_size, shuffle=True)

    model = NeuralIntentRouterNet()
    optimizer = torch.optim.AdamW(model.parameters(), lr=lr, weight_decay=2e-4)
    scheduler = torch.optim.lr_scheduler.CosineAnnealingLR(optimizer, T_max=max(1, epochs))

    best_state = copy.deepcopy(model.state_dict())
    best_val_acc = -1.0
    best_val_loss = float("inf")
    best_epoch = 0

    for epoch in range(1, epochs + 1):
        model.train()
        for u_b, c_b, s_b, yi_b, yr_b, yf_b, yfl_b, ybl_b in train_loader:
            optimizer.zero_grad()
            out = model(u_b, c_b, s_b)
            loss = (
                F.cross_entropy(out["intent_logits"], yi_b, label_smoothing=0.02)
                + 0.35 * F.cross_entropy(out["root_logits"], yr_b)
                + 0.35 * F.cross_entropy(out["file_type_logits"], yf_b)
                + 0.45 * F.binary_cross_entropy_with_logits(out["followup_logit"], yfl_b)
                + 0.65 * F.binary_cross_entropy_with_logits(out["blocked_logit"], ybl_b)
            )
            loss.backward()
            torch.nn.utils.clip_grad_norm_(model.parameters(), max_norm=2.0)
            optimizer.step()
        scheduler.step()

        model.eval()
        u_v, c_v, s_v, yi_v, yr_v, yf_v, yfl_v, ybl_v = val_ds.tensors
        with torch.inference_mode():
            v_out = model(u_v, c_v, s_v)
            v_loss = float(
                (
                    F.cross_entropy(v_out["intent_logits"], yi_v)
                    + 0.35 * F.cross_entropy(v_out["root_logits"], yr_v)
                    + 0.35 * F.cross_entropy(v_out["file_type_logits"], yf_v)
                    + 0.45 * F.binary_cross_entropy_with_logits(v_out["followup_logit"], yfl_v)
                    + 0.65 * F.binary_cross_entropy_with_logits(v_out["blocked_logit"], ybl_v)
                ).item()
            )
            v_acc = float(
                (torch.argmax(v_out["intent_logits"], dim=-1) == yi_v).float().mean().item()
            )
        if (v_acc > best_val_acc) or (
            abs(v_acc - best_val_acc) < 1e-6 and v_loss < best_val_loss
        ):
            best_val_acc = v_acc
            best_val_loss = v_loss
            best_epoch = epoch
            best_state = copy.deepcopy(model.state_dict())

    model.load_state_dict(best_state)
    temperature = _calibrate_temperature(model, val_ds)

    target_dir = promote_dir or (resolved_config.data_dir / "models" / "router" / version)
    with tempfile.TemporaryDirectory() as tmp:
        stage_dir = Path(tmp) / version
        save_router_bundle(
            stage_dir,
            version=version,
            model=model,
            metrics={"preliminary_val_acc": round(best_val_acc, 4)},
        )
        loaded_model, loaded_manifest = load_verified_router_bundle(stage_dir)
        service = NeuralRouterService(loaded_model, manifest=loaded_manifest)
        bench = evaluate_router_vs_baseline(service, corpus.val_samples, corpus.golden_samples)

    metrics = {
        **asdict(bench),
        "train_utterances": len(corpus.train_samples),
        "val_utterances": len(corpus.val_samples),
        "golden_utterances": len(corpus.golden_samples),
        "best_epoch": best_epoch,
        "best_val_loss": round(best_val_loss, 5),
        "temperature": temperature,
        "param_count": model.count_parameters(),
    }

    promoted = (
        bench.neural_intent_accuracy >= min_intent_accuracy
        and bench.neural_intent_accuracy > bench.baseline_intent_accuracy
        and bench.neural_golden_accuracy >= 0.90
        and bench.neural_latency_p95_ms < 5.0
    )
    if promoted:
        save_router_bundle(target_dir, version=version, model=model, metrics=metrics)

    return {
        "bundle_version": version,
        "promoted": promoted,
        "bundle_dir": str(target_dir),
        **metrics,
    }


def _main() -> None:
    parser = argparse.ArgumentParser(
        description="Train and promote Stage DL-3 Neural Intent Router"
    )
    parser.add_argument("--version", default="v1.0.0")
    parser.add_argument("--train-size", type=int, default=15600)
    parser.add_argument("--val-size", type=int, default=1800)
    parser.add_argument("--epochs", type=int, default=12)
    args = parser.parse_args()
    summary = train_and_promote_intent_router(
        version=args.version,
        train_size=args.train_size,
        val_size=args.val_size,
        epochs=args.epochs,
    )
    print(json.dumps(summary, indent=2, sort_keys=True))


if __name__ == "__main__":
    _main()
