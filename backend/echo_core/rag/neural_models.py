"""Stage DL-2 PyTorch Neural Bi-Encoder & Cross-Encoder Reranker for ECHO Hybrid RAG."""

from __future__ import annotations

import copy
import hashlib
import json
import math
import os
import random
import re
from collections.abc import Sequence
from datetime import UTC, datetime
from pathlib import Path
from typing import Any, Protocol, runtime_checkable

import torch
import torch.nn.functional as F
from pydantic import BaseModel, ConfigDict, Field
from torch import nn
from torch.utils.data import DataLoader, TensorDataset

from echo_core.config import EchoCoreConfig
from echo_core.rag.corpus import RetrievalTriplet
from echo_core.rag.embedder import DEFAULT_EMBEDDING_DIMS, l2_normalize_tensor, resolve_torch_device

DEFAULT_VOCAB_SIZE = 16_384
DEFAULT_MAX_SEQ_LEN = 96
DEFAULT_PAIR_MAX_LEN = 132
PAD_TOKEN_ID = 0
CLS_TOKEN_ID = 1
SEP_TOKEN_ID = 2
_RESERVED_TOKENS = 4

_TOKEN_RE = re.compile(r"[A-Za-z0-9_]+")


def _hash_token(piece: str, vocab_size: int) -> int:
    digest = hashlib.blake2b(piece.encode("utf-8"), digest_size=4).digest()
    raw = int.from_bytes(digest, byteorder="little", signed=False)
    usable = max(8, vocab_size - _RESERVED_TOKENS)
    return _RESERVED_TOKENS + (raw % usable)


def tokenize_text_ids(
    text: str,
    *,
    vocab_size: int = DEFAULT_VOCAB_SIZE,
    max_len: int = DEFAULT_MAX_SEQ_LEN,
) -> list[int]:
    """Tokenize into full word IDs first, then fill remaining capacity with char 4-grams."""
    tokens = _TOKEN_RE.findall(text.lower())
    ids: list[int] = [CLS_TOKEN_ID]
    for tok in tokens:
        ids.append(_hash_token(f"w:{tok}", vocab_size))
        if len(ids) >= max_len:
            break
    if len(ids) < max_len:
        for tok in tokens:
            if len(tok) < 4:
                continue
            padded = f"<{tok}>"
            for offset in range(0, len(padded) - 3):
                ids.append(_hash_token(f"c4:{padded[offset : offset + 4]}", vocab_size))
                if len(ids) >= max_len:
                    break
            if len(ids) >= max_len:
                break
    if len(ids) == 1:
        ids.append(_hash_token("empty:0", vocab_size))
    return ids[:max_len]


def encode_texts_batch(
    texts: Sequence[str],
    *,
    vocab_size: int = DEFAULT_VOCAB_SIZE,
    max_len: int = DEFAULT_MAX_SEQ_LEN,
) -> tuple[torch.Tensor, torch.Tensor]:
    """Return padded token IDs `[B, L]` and attention mask (`True` where valid token)."""
    batch_size = len(texts)
    token_mat = torch.zeros((batch_size, max_len), dtype=torch.long)
    for row_idx, item in enumerate(texts):
        seq = tokenize_text_ids(item, vocab_size=vocab_size, max_len=max_len)
        token_mat[row_idx, : len(seq)] = torch.tensor(seq, dtype=torch.long)
    valid_mask = token_mat != PAD_TOKEN_ID
    return token_mat, valid_mask


def encode_pairs_batch(
    pairs: Sequence[tuple[str, str]],
    *,
    vocab_size: int = DEFAULT_VOCAB_SIZE,
    max_query_len: int = 36,
    max_passage_len: int = 92,
) -> tuple[torch.Tensor, torch.Tensor, torch.Tensor]:
    """Pack `[CLS] query [SEP] passage [SEP]` tokens + segment IDs + valid masks."""
    total_len = 1 + max_query_len + 1 + max_passage_len + 1
    batch_size = len(pairs)
    token_mat = torch.zeros((batch_size, total_len), dtype=torch.long)
    seg_mat = torch.zeros((batch_size, total_len), dtype=torch.long)

    for row_idx, (query_text, passage_text) in enumerate(pairs):
        q_ids = tokenize_text_ids(query_text, vocab_size=vocab_size, max_len=max_query_len + 1)[1:]
        p_ids = tokenize_text_ids(passage_text, vocab_size=vocab_size, max_len=max_passage_len + 1)[
            1:
        ]
        packed: list[int] = [CLS_TOKEN_ID, *q_ids[:max_query_len], SEP_TOKEN_ID]
        q_end = len(packed)
        packed.extend(p_ids[:max_passage_len])
        packed.append(SEP_TOKEN_ID)

        seq_len = min(total_len, len(packed))
        token_mat[row_idx, :seq_len] = torch.tensor(packed[:seq_len], dtype=torch.long)
        seg_mat[row_idx, q_end:seq_len] = 1

    valid_mask = token_mat != PAD_TOKEN_ID
    return token_mat, seg_mat, valid_mask


class NeuralSemanticBiEncoder(nn.Module):
    """Attention-pooled Transformer bi-encoder mapping text -> L2-normalized 384-d vectors."""

    def __init__(
        self,
        *,
        vocab_size: int = DEFAULT_VOCAB_SIZE,
        d_model: int = 128,
        output_dims: int = DEFAULT_EMBEDDING_DIMS,
        max_len: int = DEFAULT_MAX_SEQ_LEN,
        num_heads: int = 4,
        dropout: float = 0.1,
    ) -> None:
        super().__init__()
        self.vocab_size = vocab_size
        self.d_model = d_model
        self.output_dims = output_dims
        self.max_len = max_len
        self.num_heads = num_heads
        self.dropout = dropout

        self.token_emb = nn.Embedding(vocab_size, d_model, padding_idx=PAD_TOKEN_ID)
        self.pos_emb = nn.Parameter(torch.zeros(1, max_len, d_model))
        nn.init.normal_(self.token_emb.weight, mean=0.0, std=0.04)
        with torch.no_grad():
            self.token_emb.weight[PAD_TOKEN_ID].zero_()
        nn.init.normal_(self.pos_emb, mean=0.0, std=0.02)

        self.encoder = nn.TransformerEncoderLayer(
            d_model=d_model,
            nhead=num_heads,
            dim_feedforward=d_model * 2,
            dropout=dropout,
            activation="gelu",
            batch_first=True,
            norm_first=True,
        )
        self.norm = nn.LayerNorm(d_model)
        self.pool_scorer = nn.Linear(d_model, 1)
        self.proj = nn.Sequential(
            nn.Linear(d_model, d_model * 2),
            nn.GELU(),
            nn.LayerNorm(d_model * 2),
            nn.Linear(d_model * 2, output_dims),
        )
        self.logit_scale = nn.Parameter(torch.tensor(math.log(14.0), dtype=torch.float32))

    def forward(self, token_ids: torch.Tensor, valid_mask: torch.Tensor) -> torch.Tensor:
        seq_len = token_ids.shape[1]
        x = self.token_emb(token_ids) + self.pos_emb[:, :seq_len, :]
        pad_mask = ~valid_mask
        h = self.encoder(x, src_key_padding_mask=pad_mask)
        h = self.norm(h)

        # Learned attention pooling combined with masked mean residual.
        attn_logits = self.pool_scorer(h).squeeze(-1).masked_fill(pad_mask, -1e9)
        attn_weights = torch.softmax(attn_logits, dim=-1).unsqueeze(-1)
        attn_pooled = (h * attn_weights).sum(dim=1)

        mask_f = valid_mask.unsqueeze(-1).float()
        mean_pooled = (h * mask_f).sum(dim=1) / mask_f.sum(dim=1).clamp_min(1.0)
        projected = self.proj(0.5 * attn_pooled + 0.5 * mean_pooled)
        return l2_normalize_tensor(projected)


class NeuralCrossEncoderReranker(nn.Module):
    """2-layer Bidirectional Cross-Attention Transformer scoring `(query, passage)` relevance."""

    def __init__(
        self,
        *,
        vocab_size: int = DEFAULT_VOCAB_SIZE,
        d_model: int = 128,
        max_len: int = DEFAULT_PAIR_MAX_LEN,
        num_heads: int = 4,
        num_layers: int = 2,
        dropout: float = 0.1,
    ) -> None:
        super().__init__()
        self.vocab_size = vocab_size
        self.d_model = d_model
        self.max_len = max_len
        self.num_heads = num_heads
        self.num_layers = num_layers
        self.dropout = dropout

        self.token_emb = nn.Embedding(vocab_size, d_model, padding_idx=PAD_TOKEN_ID)
        self.seg_emb = nn.Embedding(2, d_model)
        self.pos_emb = nn.Parameter(torch.zeros(1, max_len, d_model))
        nn.init.normal_(self.token_emb.weight, mean=0.0, std=0.10)
        with torch.no_grad():
            self.token_emb.weight[PAD_TOKEN_ID].zero_()
        nn.init.normal_(self.seg_emb.weight, mean=0.0, std=0.02)
        nn.init.normal_(self.pos_emb, mean=0.0, std=0.02)
        self.emb_norm = nn.LayerNorm(d_model)

        layer = nn.TransformerEncoderLayer(
            d_model=d_model,
            nhead=num_heads,
            dim_feedforward=d_model * 2,
            dropout=dropout,
            activation="gelu",
            batch_first=True,
            norm_first=True,
        )
        self.encoder = nn.TransformerEncoder(
            layer,
            num_layers=num_layers,
            enable_nested_tensor=False,
        )
        self.norm = nn.LayerNorm(d_model)
        self.head = nn.Sequential(
            nn.LayerNorm(d_model * 4),
            nn.Linear(d_model * 4, d_model),
            nn.GELU(),
            nn.Dropout(p=dropout),
            nn.Linear(d_model, 1),
        )

    def forward(
        self,
        token_ids: torch.Tensor,
        seg_ids: torch.Tensor,
        valid_mask: torch.Tensor,
    ) -> torch.Tensor:
        seq_len = token_ids.shape[1]
        x = self.emb_norm(
            self.token_emb(token_ids) + self.seg_emb(seg_ids) + self.pos_emb[:, :seq_len, :]
        )
        h = self.norm(self.encoder(x, src_key_padding_mask=~valid_mask))
        cls_repr = h[:, 0, :]

        q_mask = ((seg_ids == 0) & valid_mask).unsqueeze(-1).float()
        p_mask = ((seg_ids == 1) & valid_mask).unsqueeze(-1).float()
        q_pool = (h * q_mask).sum(dim=1) / q_mask.sum(dim=1).clamp_min(1.0)
        p_pool = (h * p_mask).sum(dim=1) / p_mask.sum(dim=1).clamp_min(1.0)
        combined = torch.cat([cls_repr, q_pool, p_pool, q_pool * p_pool], dim=-1)
        return self.head(combined).squeeze(-1)


@runtime_checkable
class RerankerBackend(Protocol):
    """Protocol for semantic cross-encoder reranking inside `HybridRetriever`."""

    @property
    def model_id(self) -> str: ...

    def score_pairs(self, query: str, passages: Sequence[str]) -> list[float]:
        """Return relevance probabilities in `[0.0, 1.0]` aligned to ``passages``."""
        ...


class NeuralBiEncoderBackend:
    """Thread-safe `EmbeddingBackend` backed by a trained `NeuralSemanticBiEncoder`."""

    def __init__(
        self,
        model: NeuralSemanticBiEncoder,
        *,
        model_id: str = "echo-neural-biencoder-v1",
        device: str = "cpu",
    ) -> None:
        self._torch_device = resolve_torch_device(device)
        self._model = model.to(device=self._torch_device)
        self._model.eval()
        self._model_id = model_id
        self._dims = int(model.output_dims)

        with torch.inference_mode():
            toks, mask = encode_texts_batch(
                ["warmup"], vocab_size=model.vocab_size, max_len=model.max_len
            )
            _ = self._model(toks.to(self._torch_device), mask.to(self._torch_device))

    @property
    def model_id(self) -> str:
        return self._model_id

    @property
    def dims(self) -> int:
        return self._dims

    @property
    def device(self) -> str:
        return self._torch_device.type

    def encode_batch(self, texts: Sequence[str]) -> torch.Tensor:
        if not texts:
            return torch.empty((0, self._dims), dtype=torch.float32)
        toks, mask = encode_texts_batch(
            texts,
            vocab_size=self._model.vocab_size,
            max_len=self._model.max_len,
        )
        with torch.inference_mode():
            vecs = self._model(toks.to(self._torch_device), mask.to(self._torch_device))
            return vecs if vecs.device.type == "cpu" else vecs.to(device="cpu")


class NeuralCrossEncoderRerankerService:
    """Inference wrapper scoring `(query, passage)` pairs via `NeuralCrossEncoderReranker`."""

    def __init__(
        self,
        model: NeuralCrossEncoderReranker,
        *,
        model_id: str = "echo-neural-cross-encoder-v1",
        device: str = "cpu",
    ) -> None:
        self._torch_device = resolve_torch_device(device)
        self._model = model.to(device=self._torch_device)
        self._model.eval()
        self._model_id = model_id

        with torch.inference_mode():
            toks, segs, mask = encode_pairs_batch(
                [("warmup", "passage")], vocab_size=model.vocab_size
            )
            _ = self._model(
                toks.to(self._torch_device),
                segs.to(self._torch_device),
                mask.to(self._torch_device),
            )

    @property
    def model_id(self) -> str:
        return self._model_id

    def score_pairs(self, query: str, passages: Sequence[str]) -> list[float]:
        if not passages:
            return []
        toks, segs, mask = encode_pairs_batch(
            [(query, p) for p in passages],
            vocab_size=self._model.vocab_size,
        )
        with torch.inference_mode():
            logits = self._model(
                toks.to(self._torch_device),
                segs.to(self._torch_device),
                mask.to(self._torch_device),
            )
            probs = torch.sigmoid(logits).to(device="cpu").tolist()
        return [round(float(p), 6) for p in probs]


class RagNeuralManifest(BaseModel):
    """Immutable SHA-256 verified manifest for Stage DL-2 RAG neural models."""

    model_config = ConfigDict(protected_namespaces=())

    bundle_version: str = Field(min_length=1)
    bi_encoder_model_id: str = Field(min_length=1)
    cross_encoder_model_id: str = Field(min_length=1)
    vocab_size: int = Field(ge=64)
    embedding_dims: int = Field(ge=32)
    bi_encoder_params: int = Field(ge=1)
    cross_encoder_params: int = Field(ge=1)
    created_at: str
    artifact_sha256: dict[str, str]


class BiEncoderTrainConfig(BaseModel):
    seed: int = 2026
    epochs: int = Field(default=14, ge=1, le=200)
    batch_size: int = Field(default=64, ge=4, le=512)
    learning_rate: float = Field(default=3.0e-3, gt=0.0, le=0.5)
    weight_decay: float = Field(default=1e-4, ge=0.0, le=0.5)
    d_model: int = Field(default=96, ge=32, le=512)
    output_dims: int = Field(default=DEFAULT_EMBEDDING_DIMS, ge=64, le=1024)
    vocab_size: int = Field(default=DEFAULT_VOCAB_SIZE, ge=256)
    max_len: int = Field(default=DEFAULT_MAX_SEQ_LEN, ge=16, le=256)
    device: str = "cpu"


class CrossEncoderTrainConfig(BaseModel):
    seed: int = 2026
    epochs: int = Field(default=8, ge=1, le=100)
    batch_size: int = Field(default=64, ge=4, le=512)
    learning_rate: float = Field(default=3.5e-3, gt=0.0, le=0.5)
    weight_decay: float = Field(default=1e-4, ge=0.0, le=0.5)
    d_model: int = Field(default=96, ge=32, le=512)
    num_layers: int = Field(default=2, ge=1, le=6)
    vocab_size: int = Field(default=DEFAULT_VOCAB_SIZE, ge=256)
    device: str = "cpu"


def _count_params(module: nn.Module) -> int:
    return sum(p.numel() for p in module.parameters() if p.requires_grad)


def _sha256_file(path: Path) -> str:
    hasher = hashlib.sha256()
    with path.open("rb") as handle:
        while chunk := handle.read(65_536):
            hasher.update(chunk)
    return hasher.hexdigest()


def train_bi_encoder(
    train_triplets: Sequence[RetrievalTriplet],
    val_triplets: Sequence[RetrievalTriplet],
    *,
    config: BiEncoderTrainConfig | None = None,
) -> tuple[NeuralSemanticBiEncoder, dict[str, float]]:
    """Train `NeuralSemanticBiEncoder` via symmetric InfoNCE contrastive loss + hard negatives."""
    cfg = config or BiEncoderTrainConfig()
    random.seed(cfg.seed)
    torch.manual_seed(cfg.seed)
    dev = resolve_torch_device(cfg.device)

    model = NeuralSemanticBiEncoder(
        vocab_size=cfg.vocab_size,
        d_model=cfg.d_model,
        output_dims=cfg.output_dims,
        max_len=cfg.max_len,
    ).to(dev)

    q_tr, qm_tr = encode_texts_batch(
        [t.query for t in train_triplets], vocab_size=cfg.vocab_size, max_len=cfg.max_len
    )
    p_tr, pm_tr = encode_texts_batch(
        [t.positive for t in train_triplets], vocab_size=cfg.vocab_size, max_len=cfg.max_len
    )
    n_tr, nm_tr = encode_texts_batch(
        [t.hard_negative for t in train_triplets], vocab_size=cfg.vocab_size, max_len=cfg.max_len
    )

    q_va, qm_va = encode_texts_batch(
        [t.query for t in val_triplets], vocab_size=cfg.vocab_size, max_len=cfg.max_len
    )
    p_va, pm_va = encode_texts_batch(
        [t.positive for t in val_triplets], vocab_size=cfg.vocab_size, max_len=cfg.max_len
    )
    n_va, nm_va = encode_texts_batch(
        [t.hard_negative for t in val_triplets], vocab_size=cfg.vocab_size, max_len=cfg.max_len
    )

    gen = torch.Generator().manual_seed(cfg.seed)
    loader = DataLoader(
        TensorDataset(q_tr, qm_tr, p_tr, pm_tr, n_tr, nm_tr),
        batch_size=min(cfg.batch_size, len(train_triplets)),
        shuffle=True,
        generator=gen,
    )
    optimizer = torch.optim.AdamW(
        model.parameters(), lr=cfg.learning_rate, weight_decay=cfg.weight_decay
    )
    scheduler = torch.optim.lr_scheduler.CosineAnnealingLR(optimizer, T_max=max(1, cfg.epochs))

    best_val_loss = float("inf")
    best_val_acc = 0.0
    best_state = copy.deepcopy(model.state_dict())

    for _epoch in range(cfg.epochs):
        model.train()
        for bq, bqm, bp, bpm, bn, bnm in loader:
            bq, bqm = bq.to(dev), bqm.to(dev)
            bp, bpm = bp.to(dev), bpm.to(dev)
            bn, bnm = bn.to(dev), bnm.to(dev)

            optimizer.zero_grad()
            q_vec = model(bq, bqm)
            p_vec = model(bp, bpm)
            n_vec = model(bn, bnm)

            scale = model.logit_scale.exp().clamp(max=60.0)
            # Contrastive InfoNCE over in-batch positives + explicit hard negatives
            candidates = torch.cat([p_vec, n_vec], dim=0)  # [2B, D]
            logits = (q_vec @ candidates.T) * scale  # [B, 2B]
            targets = torch.arange(q_vec.shape[0], device=dev, dtype=torch.long)
            loss = F.cross_entropy(logits, targets)
            loss.backward()
            torch.nn.utils.clip_grad_norm_(model.parameters(), max_norm=1.0)
            optimizer.step()

        scheduler.step()

        model.eval()
        with torch.inference_mode():
            vq = model(q_va.to(dev), qm_va.to(dev))
            vp = model(p_va.to(dev), pm_va.to(dev))
            vn = model(n_va.to(dev), nm_va.to(dev))
            pos_sim = (vq * vp).sum(dim=-1)
            neg_sim = (vq * vn).sum(dim=-1)
            pair_acc = float((pos_sim > neg_sim).float().mean().item())
            margin_loss = float(F.softplus((neg_sim - pos_sim + 0.15) * 8.0).mean().item())
        if margin_loss < best_val_loss:
            best_val_loss = margin_loss
            best_val_acc = pair_acc
            best_state = copy.deepcopy(model.state_dict())

    model.load_state_dict(best_state)
    model = model.to("cpu")
    model.eval()
    return model, {
        "val_pair_accuracy": round(best_val_acc, 6),
        "best_val_loss": round(best_val_loss, 6),
        "param_count": float(_count_params(model)),
    }


def train_cross_encoder(
    train_triplets: Sequence[RetrievalTriplet],
    val_triplets: Sequence[RetrievalTriplet],
    *,
    config: CrossEncoderTrainConfig | None = None,
) -> tuple[NeuralCrossEncoderReranker, dict[str, float]]:
    """Train `NeuralCrossEncoderReranker` on positive vs hard-negative pairs."""
    cfg = config or CrossEncoderTrainConfig()
    random.seed(cfg.seed)
    torch.manual_seed(cfg.seed)
    dev = resolve_torch_device(cfg.device)

    model = NeuralCrossEncoderReranker(
        vocab_size=cfg.vocab_size,
        d_model=cfg.d_model,
        num_heads=4,
        num_layers=cfg.num_layers,
    ).to(dev)

    pos_toks, pos_segs, pos_mask = encode_pairs_batch(
        [(t.query, t.positive) for t in train_triplets],
        vocab_size=cfg.vocab_size,
    )
    neg_toks, neg_segs, neg_mask = encode_pairs_batch(
        [(t.query, t.hard_negative) for t in train_triplets],
        vocab_size=cfg.vocab_size,
    )

    vp_toks, vp_segs, vp_mask = encode_pairs_batch(
        [(t.query, t.positive) for t in val_triplets],
        vocab_size=cfg.vocab_size,
    )
    vn_toks, vn_segs, vn_mask = encode_pairs_batch(
        [(t.query, t.hard_negative) for t in val_triplets],
        vocab_size=cfg.vocab_size,
    )

    gen = torch.Generator().manual_seed(cfg.seed)
    loader = DataLoader(
        TensorDataset(pos_toks, pos_segs, pos_mask, neg_toks, neg_segs, neg_mask),
        batch_size=min(cfg.batch_size, len(train_triplets)),
        shuffle=True,
        generator=gen,
    )
    optimizer = torch.optim.AdamW(
        model.parameters(), lr=cfg.learning_rate, weight_decay=cfg.weight_decay
    )
    scheduler = torch.optim.lr_scheduler.CosineAnnealingLR(optimizer, T_max=max(1, cfg.epochs))

    best_val_loss = float("inf")
    best_val_acc = 0.0
    best_state = copy.deepcopy(model.state_dict())

    for _epoch in range(cfg.epochs):
        model.train()
        for bpt, bps, bpm, bnt, bns, bnm in loader:
            bpt, bps, bpm = bpt.to(dev), bps.to(dev), bpm.to(dev)
            bnt, bns, bnm = bnt.to(dev), bns.to(dev), bnm.to(dev)
            optimizer.zero_grad()
            pos_logits = model(bpt, bps, bpm)
            neg_logits = model(bnt, bns, bnm)
            pair_loss = F.softplus(neg_logits - pos_logits).mean()
            bce_loss = 0.5 * (
                F.binary_cross_entropy_with_logits(pos_logits, torch.ones_like(pos_logits))
                + F.binary_cross_entropy_with_logits(neg_logits, torch.zeros_like(neg_logits))
            )
            loss = pair_loss + 0.35 * bce_loss
            loss.backward()
            torch.nn.utils.clip_grad_norm_(model.parameters(), max_norm=1.0)
            optimizer.step()

        scheduler.step()

        model.eval()
        with torch.inference_mode():
            p_logits = model(vp_toks.to(dev), vp_segs.to(dev), vp_mask.to(dev))
            n_logits = model(vn_toks.to(dev), vn_segs.to(dev), vn_mask.to(dev))
            pair_acc = float((p_logits > n_logits).float().mean().item())
            val_loss = float(
                0.5 * F.binary_cross_entropy_with_logits(p_logits, torch.ones_like(p_logits))
                + 0.5 * F.binary_cross_entropy_with_logits(n_logits, torch.zeros_like(n_logits))
            )
        if val_loss < best_val_loss:
            best_val_loss = val_loss
            best_val_acc = pair_acc
            best_state = copy.deepcopy(model.state_dict())

    model.load_state_dict(best_state)
    model = model.to("cpu")
    model.eval()
    return model, {
        "val_pair_accuracy": round(best_val_acc, 6),
        "best_val_loss": round(best_val_loss, 6),
        "param_count": float(_count_params(model)),
    }


def save_rag_neural_bundle(
    *,
    bi_encoder: NeuralSemanticBiEncoder,
    cross_encoder: NeuralCrossEncoderReranker,
    metrics: dict[str, Any],
    models_root: Path,
    bundle_version: str = "v1.0.0",
    bi_encoder_model_id: str = "echo-neural-biencoder-v1",
    cross_encoder_model_id: str = "echo-neural-cross-encoder-v1",
    overwrite: bool = True,
) -> Path:
    bundle_dir = models_root / "rag" / bundle_version
    if bundle_dir.exists() and not overwrite:
        raise FileExistsError(f"RAG bundle {bundle_dir} already exists")
    bundle_dir.mkdir(parents=True, exist_ok=True)
    os.chmod(bundle_dir, 0o700)

    bi_path = bundle_dir / "bi_encoder.pt"
    torch.save(
        {
            "state_dict": bi_encoder.state_dict(),
            "vocab_size": bi_encoder.vocab_size,
            "d_model": bi_encoder.d_model,
            "output_dims": bi_encoder.output_dims,
            "max_len": bi_encoder.max_len,
            "num_heads": bi_encoder.num_heads,
            "dropout": bi_encoder.dropout,
        },
        bi_path,
    )

    cross_path = bundle_dir / "cross_encoder.pt"
    torch.save(
        {
            "state_dict": cross_encoder.state_dict(),
            "vocab_size": cross_encoder.vocab_size,
            "d_model": cross_encoder.d_model,
            "max_len": cross_encoder.max_len,
            "num_heads": cross_encoder.num_heads,
            "num_layers": cross_encoder.num_layers,
            "dropout": cross_encoder.dropout,
        },
        cross_path,
    )

    metrics_path = bundle_dir / "metrics.json"
    metrics_path.write_text(json.dumps(metrics, indent=2) + "\n", encoding="utf-8")

    hashes = {
        "bi_encoder.pt": _sha256_file(bi_path),
        "cross_encoder.pt": _sha256_file(cross_path),
        "metrics.json": _sha256_file(metrics_path),
    }
    manifest = RagNeuralManifest(
        bundle_version=bundle_version,
        bi_encoder_model_id=bi_encoder_model_id,
        cross_encoder_model_id=cross_encoder_model_id,
        vocab_size=bi_encoder.vocab_size,
        embedding_dims=bi_encoder.output_dims,
        bi_encoder_params=_count_params(bi_encoder),
        cross_encoder_params=_count_params(cross_encoder),
        created_at=datetime.now(UTC).isoformat(),
        artifact_sha256=hashes,
    )
    manifest_path = bundle_dir / "manifest.json"
    manifest_path.write_text(
        json.dumps(manifest.model_dump(mode="json"), indent=2) + "\n",
        encoding="utf-8",
    )

    for artifact in (bi_path, cross_path, metrics_path, manifest_path):
        os.chmod(artifact, 0o600)
    return bundle_dir


def resolve_default_rag_bundle_dir(config: EchoCoreConfig | None = None) -> Path | None:
    if config is None or config.models_dir is None:
        return None
    rag_root = config.models_dir / "rag"
    if not rag_root.is_dir():
        return None
    candidates: list[tuple[tuple[int, int, int], Path]] = []
    for entry in rag_root.iterdir():
        if not entry.is_dir():
            continue
        if not (
            (entry / "manifest.json").is_file()
            and (entry / "bi_encoder.pt").is_file()
            and (entry / "cross_encoder.pt").is_file()
        ):
            continue
        parts = entry.name.lstrip("vV").split(".")
        if len(parts) != 3:
            continue
        try:
            ver = (int(parts[0]), int(parts[1]), int(parts[2]))
        except ValueError:
            continue
        candidates.append((ver, entry))
    if not candidates:
        return None
    candidates.sort(key=lambda item: item[0], reverse=True)
    return candidates[0][1]


def load_verified_rag_bundle(
    bundle_dir: Path,
) -> tuple[NeuralSemanticBiEncoder, NeuralCrossEncoderReranker, RagNeuralManifest]:
    manifest_path = bundle_dir / "manifest.json"
    if not manifest_path.is_file():
        raise FileNotFoundError(f"Missing manifest.json in RAG bundle: {bundle_dir}")
    manifest = RagNeuralManifest.model_validate_json(manifest_path.read_text(encoding="utf-8"))

    for filename in ("bi_encoder.pt", "cross_encoder.pt", "metrics.json"):
        file_path = bundle_dir / filename
        if not file_path.is_file():
            raise FileNotFoundError(f"Missing RAG artifact {file_path}")
        if _sha256_file(file_path) != manifest.artifact_sha256.get(filename):
            raise ValueError(f"SHA-256 verification failed for RAG artifact {filename}")

    bi_ckpt = torch.load(bundle_dir / "bi_encoder.pt", map_location="cpu", weights_only=True)
    bi_encoder = NeuralSemanticBiEncoder(
        vocab_size=int(bi_ckpt["vocab_size"]),
        d_model=int(bi_ckpt["d_model"]),
        output_dims=int(bi_ckpt["output_dims"]),
        max_len=int(bi_ckpt["max_len"]),
        num_heads=int(bi_ckpt["num_heads"]),
        dropout=float(bi_ckpt["dropout"]),
    )
    bi_encoder.load_state_dict(bi_ckpt["state_dict"])
    bi_encoder.eval()

    cross_ckpt = torch.load(bundle_dir / "cross_encoder.pt", map_location="cpu", weights_only=True)
    cross_encoder = NeuralCrossEncoderReranker(
        vocab_size=int(cross_ckpt["vocab_size"]),
        d_model=int(cross_ckpt["d_model"]),
        max_len=int(cross_ckpt["max_len"]),
        num_heads=int(cross_ckpt["num_heads"]),
        num_layers=int(cross_ckpt["num_layers"]),
        dropout=float(cross_ckpt["dropout"]),
    )
    cross_encoder.load_state_dict(cross_ckpt["state_dict"])
    cross_encoder.eval()
    return bi_encoder, cross_encoder, manifest
