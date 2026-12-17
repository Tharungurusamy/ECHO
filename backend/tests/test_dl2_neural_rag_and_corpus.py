"""Tests for Stage DL-2: 10K+ triplets, Neural Bi-Encoder, Cross-Encoder & Hybrid RAG."""

from __future__ import annotations

from pathlib import Path

import pytest
import torch

from echo_core.config import EchoCoreConfig
from echo_core.rag import (
    NeuralBiEncoderBackend,
    NeuralCrossEncoderReranker,
    NeuralCrossEncoderRerankerService,
    NeuralSemanticBiEncoder,
    build_semantic_retrieval_corpus,
    load_verified_rag_bundle,
    save_rag_neural_bundle,
)
from echo_core.rag.neural_models import (
    encode_pairs_batch,
    encode_texts_batch,
    tokenize_text_ids,
)
from echo_core.rag.train_dl2 import train_and_promote_rag_models


def test_semantic_retrieval_corpus_is_large_and_split_isolated() -> None:
    bundle = build_semantic_retrieval_corpus(
        target_train_triplets=10_000,
        target_val_triplets=1_200,
    )
    assert len(bundle.train_triplets) == 10_000
    assert len(bundle.val_triplets) == 1_200
    assert len(bundle.benchmark_docs) >= 10
    assert len(bundle.benchmark_queries) >= 10

    train_queries = {t.query.lower() for t in bundle.train_triplets}
    val_queries = {t.query.lower() for t in bundle.val_triplets}
    assert train_queries.isdisjoint(val_queries)


def test_neural_bi_encoder_and_cross_encoder_forward_contracts() -> None:
    toks, mask = encode_texts_batch(["local unix socket", "empty text"])
    assert toks.shape[0] == 2
    assert mask.dtype == torch.bool

    bi = NeuralSemanticBiEncoder(output_dims=384)
    vecs = bi(toks, mask)
    assert vecs.shape == (2, 384)
    norms = vecs.norm(p=2, dim=-1)
    assert torch.allclose(norms, torch.ones(2), atol=1e-4)

    backend = NeuralBiEncoderBackend(bi)
    encoded = backend.encode_batch(["hello swift", "world python"])
    assert encoded.shape == (2, 384)
    assert backend.dims == 384

    ptoks, psegs, pmask = encode_pairs_batch([("query a", "passage a"), ("query b", "passage b")])
    cross = NeuralCrossEncoderReranker()
    logits = cross(ptoks, psegs, pmask)
    assert logits.shape == (2,)
    assert len(tokenize_text_ids("hello")) >= 2


def test_rag_neural_bundle_round_trip_and_tamper_rejection(tmp_path: Path) -> None:
    bi = NeuralSemanticBiEncoder(d_model=64, output_dims=128)
    cross = NeuralCrossEncoderReranker(d_model=64, num_layers=1)

    bundle_dir = save_rag_neural_bundle(
        bi_encoder=bi,
        cross_encoder=cross,
        metrics={"test": True},
        models_root=tmp_path / "models",
        bundle_version="v1.0.0",
    )
    loaded_bi, loaded_cross, manifest = load_verified_rag_bundle(bundle_dir)
    assert manifest.bundle_version == "v1.0.0"
    assert isinstance(loaded_bi, NeuralSemanticBiEncoder)
    assert isinstance(loaded_cross, NeuralCrossEncoderReranker)

    svc = NeuralCrossEncoderRerankerService(loaded_cross)
    probs = svc.score_pairs(
        "unix pipe permissions",
        ["af_unix 0600 permissions", "banana smoothie"],
    )
    assert len(probs) == 2
    assert all(0.0 <= p <= 1.0 for p in probs)

    # Tampering bi_encoder.pt breaks SHA-256 verification cleanly.
    (bundle_dir / "bi_encoder.pt").write_bytes(b"corrupted")
    with pytest.raises(ValueError, match="SHA-256"):
        load_verified_rag_bundle(bundle_dir)


def test_train_dl2_outperforms_or_matches_hashing_baseline(tmp_path: Path) -> None:
    cfg = EchoCoreConfig(data_dir=tmp_path / "echo_dl2")
    report = train_and_promote_rag_models(
        cfg,
        bundle_version="v1.0.0",
        target_train_triplets=1_200,
        target_val_triplets=240,
        bi_epochs=4,
        cross_epochs=8,
    )
    assert report.bi_encoder_val_pair_acc >= 0.85
    assert report.cross_encoder_val_pair_acc >= 0.85
    assert report.neural_mrr >= report.baseline_mrr
    assert report.neural_recall_at_5 >= report.baseline_recall_at_5
    assert report.promoted is True
    assert Path(report.bundle_dir or "").is_dir()
