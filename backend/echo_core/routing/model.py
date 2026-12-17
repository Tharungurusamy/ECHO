"""Fast `<5 ms` PyTorch Multi-Task Neural Intent, Tool & Slot Router (`Stage DL-3`)."""

from __future__ import annotations

import hashlib
import re
from collections.abc import Sequence

import torch
import torch.nn.functional as F
from torch import nn

from echo_core.routing.corpus import FILE_TYPE_LABELS, INTENT_LABELS, ROOT_HINT_LABELS

ROUTER_VOCAB_SIZE = 16_384
ROUTER_UTT_MAX_LEN = 40
ROUTER_CTX_MAX_LEN = 28
INTENT_STRUCTURAL_DIMS = 20

_PAD_ID = 0
_CLS_ID = 1
_RESERVED = 4
_TOKEN_RE = re.compile(r"[A-Za-z0-9_]+")
_SLASH_PREFIXES = ("/do ", "/act ", "/run ")


def _hash_feature(piece: str, vocab_size: int = ROUTER_VOCAB_SIZE) -> int:
    digest = hashlib.blake2b(piece.encode("utf-8"), digest_size=4).digest()
    raw = int.from_bytes(digest, byteorder="little", signed=False)
    usable = max(8, vocab_size - _RESERVED)
    return _RESERVED + (raw % usable)


def tokenize_router_text(
    text: str,
    *,
    vocab_size: int = ROUTER_VOCAB_SIZE,
    max_len: int = ROUTER_UTT_MAX_LEN,
) -> list[int]:
    """Encode whole words + bigrams + char-4-grams into fixed-length hashed IDs."""
    tokens = _TOKEN_RE.findall(text.lower())
    ids: list[int] = [_CLS_ID]
    for tok in tokens:
        ids.append(_hash_feature(f"w:{tok}", vocab_size))
        if len(ids) >= max_len:
            return ids[:max_len]
    for idx in range(len(tokens) - 1):
        ids.append(_hash_feature(f"b:{tokens[idx]}_{tokens[idx + 1]}", vocab_size))
        if len(ids) >= max_len:
            return ids[:max_len]
    for tok in tokens:
        if len(tok) < 4:
            continue
        padded = f"<{tok}>"
        for off in range(len(padded) - 3):
            ids.append(_hash_feature(f"c:{padded[off : off + 4]}", vocab_size))
            if len(ids) >= max_len:
                return ids[:max_len]
    return ids[:max_len]


def extract_structural_features(utterance: str, recent_context: str = "") -> list[float]:
    """Extract deterministic 20-d lexical, negation, path, and follow-up indicators."""
    lower = utterance.lower().strip()
    ctx_lower = recent_context.lower().strip()
    toks = set(_TOKEN_RE.findall(lower))

    has_slash = float(any(lower.startswith(p) for p in _SLASH_PREFIXES))
    has_question = float("?" in lower)
    has_url = float(
        "http://" in lower or "https://" in lower or ".com" in lower or ".org" in lower
    )
    has_negation = float(
        bool(toks & {"not", "dont", "don", "never", "without"})
        or "do not " in lower
        or "don't " in lower
    )
    has_explain_verb = float(
        bool(
            toks
            & {
                "explain",
                "compare",
                "why",
                "how",
                "who",
                "what",
                "difference",
                "wrote",
                "debug",
                "summarize",
            }
        )
    )
    has_open_verb = float(
        bool(
            toks
            & {
                "open",
                "launch",
                "start",
                "fire",
                "pull",
                "boot",
                "pop",
                "switch",
                "bring",
                "run",
                "kick",
            }
        )
    )
    has_search_verb = float(
        bool(toks & {"find", "search", "list", "show", "look", "scan", "check", "dig", "any"})
    )
    has_read_verb = float(
        bool(toks & {"read", "peek", "print", "inspect", "excerpt", "contents", "lines"})
    )
    has_move_verb = float(
        bool(toks & {"move", "organize", "transfer", "file", "relocate", "put", "shift", "clean"})
    )
    has_visit_verb = float(bool(toks & {"visit", "browse", "load", "navigate", "website"}))
    has_rag_cue = float(
        any(
            phrase in lower
            for phrase in (
                "docs",
                "documentation",
                "knowledge",
                "indexed",
                "ingested",
                "uploaded",
                "cite",
                "citations",
                "local documents",
            )
        )
    )
    has_root_desktop = float("desktop" in toks)
    has_root_downloads = float("downloads" in toks)
    has_root_documents = float("documents" in toks)
    has_ext = float(
        bool(re.search(r"\.(pdf|md|txt|png|py|zip|swift)\b", lower))
        or bool(toks & {"pdfs", "markdown", "screenshots", "resumes", "invoices", "archives"})
    )
    has_followup_pronoun = float(bool(toks & {"it", "that"}) and len(toks) <= 6)
    has_ctx = float(len(ctx_lower) > 0)
    has_blocked_shell = float(
        bool(toks & {"terminal", "iterm", "iterm2", "console"})
        or any(
            bad in lower
            for bad in (
                "script editor",
                "activity monitor",
                "disk utility",
                "/etc",
                "/system",
                "keychains",
                ".ssh",
            )
        )
    )
    short_len = min(1.0, len(toks) / 16.0)
    ctx_has_question = float("?" in ctx_lower)
    return [
        has_slash,
        has_question,
        has_url,
        has_negation,
        has_explain_verb,
        has_open_verb,
        has_search_verb,
        has_read_verb,
        has_move_verb,
        has_visit_verb,
        has_rag_cue,
        has_root_desktop,
        has_root_downloads,
        has_root_documents,
        has_ext,
        has_followup_pronoun,
        has_ctx,
        has_blocked_shell,
        short_len,
        ctx_has_question,
    ]


def encode_context_and_utterance(
    utterances: Sequence[str],
    contexts: Sequence[str] | None = None,
    *,
    vocab_size: int = ROUTER_VOCAB_SIZE,
    utt_max_len: int = ROUTER_UTT_MAX_LEN,
    ctx_max_len: int = ROUTER_CTX_MAX_LEN,
) -> tuple[torch.Tensor, torch.Tensor, torch.Tensor]:
    """Encode a batch of `(utterance, context)` pairs into tensors in `<0.5 ms`."""
    batch = len(utterances)
    resolved_contexts = contexts if contexts is not None else [""] * batch
    utt_mat = torch.zeros((batch, utt_max_len), dtype=torch.long)
    ctx_mat = torch.zeros((batch, ctx_max_len), dtype=torch.long)
    struct_rows: list[list[float]] = []

    for row_idx, (utt, ctx) in enumerate(zip(utterances, resolved_contexts, strict=True)):
        u_ids = tokenize_router_text(utt, vocab_size=vocab_size, max_len=utt_max_len)
        utt_mat[row_idx, : len(u_ids)] = torch.tensor(u_ids, dtype=torch.long)
        if ctx.strip():
            c_ids = tokenize_router_text(ctx, vocab_size=vocab_size, max_len=ctx_max_len)
            ctx_mat[row_idx, : len(c_ids)] = torch.tensor(c_ids, dtype=torch.long)
        else:
            ctx_mat[row_idx, 0] = _CLS_ID
        struct_rows.append(extract_structural_features(utt, ctx))

    struct_tensor = torch.tensor(struct_rows, dtype=torch.float32)
    return utt_mat, ctx_mat, struct_tensor


class _AttentiveTextEncoder(nn.Module):
    """Sub-millisecond multi-scale Conv1d + Gated Attention Pooling encoder."""

    def __init__(
        self,
        *,
        emb_layer: nn.Embedding,
        hidden_dim: int,
        dropout: float,
    ) -> None:
        super().__init__()
        self.emb = emb_layer
        emb_dim = emb_layer.embedding_dim
        self.conv2 = nn.Conv1d(emb_dim, hidden_dim // 2, kernel_size=2, padding=1)
        self.conv3 = nn.Conv1d(emb_dim, hidden_dim // 2, kernel_size=3, padding=1)
        self.attn_proj = nn.Linear(hidden_dim, 1)
        self.norm = nn.LayerNorm(hidden_dim)
        self.dropout = nn.Dropout(dropout)

    def forward(self, token_ids: torch.Tensor) -> torch.Tensor:
        valid_mask = token_ids != _PAD_ID
        x = self.dropout(self.emb(token_ids))  # [B, L, E]
        x_t = x.transpose(1, 2)  # [B, E, L]
        c2 = F.gelu(self.conv2(x_t)[:, :, : token_ids.size(1)])
        c3 = F.gelu(self.conv3(x_t))
        feats = torch.cat([c2, c3], dim=1).transpose(1, 2)  # [B, L, H]

        logits = self.attn_proj(feats).squeeze(-1)
        logits = logits.masked_fill(~valid_mask, -1e9)
        weights = torch.softmax(logits, dim=-1).unsqueeze(-1)
        pooled = torch.sum(feats * weights, dim=1)
        return self.norm(pooled)


class NeuralIntentRouterNet(nn.Module):
    """Fast CPU multi-task PyTorch network for intent, slot hints, follow-up & safety gating."""

    def __init__(
        self,
        *,
        vocab_size: int = ROUTER_VOCAB_SIZE,
        emb_dim: int = 96,
        hidden_dim: int = 128,
        trunk_dim: int = 192,
        dropout: float = 0.12,
        num_intents: int = len(INTENT_LABELS),
        num_roots: int = len(ROOT_HINT_LABELS),
        num_file_types: int = len(FILE_TYPE_LABELS),
        structural_dims: int = INTENT_STRUCTURAL_DIMS,
    ) -> None:
        super().__init__()
        self.vocab_size = int(vocab_size)
        self.emb_dim = int(emb_dim)
        self.hidden_dim = int(hidden_dim)
        self.trunk_dim = int(trunk_dim)
        self.dropout_rate = float(dropout)
        self.num_intents = int(num_intents)
        self.num_roots = int(num_roots)
        self.num_file_types = int(num_file_types)
        self.structural_dims = int(structural_dims)

        self.shared_emb = nn.Embedding(self.vocab_size, self.emb_dim, padding_idx=_PAD_ID)
        nn.init.normal_(self.shared_emb.weight, mean=0.0, std=0.05)
        with torch.no_grad():
            self.shared_emb.weight[_PAD_ID].zero_()

        self.utt_encoder = _AttentiveTextEncoder(
            emb_layer=self.shared_emb,
            hidden_dim=self.hidden_dim,
            dropout=self.dropout_rate,
        )
        self.ctx_encoder = _AttentiveTextEncoder(
            emb_layer=self.shared_emb,
            hidden_dim=self.hidden_dim,
            dropout=self.dropout_rate,
        )
        self.struct_proj = nn.Sequential(
            nn.Linear(self.structural_dims, 48),
            nn.GELU(),
        )
        fused_in = (self.hidden_dim * 2) + 48
        self.trunk = nn.Sequential(
            nn.Linear(fused_in, self.trunk_dim),
            nn.LayerNorm(self.trunk_dim),
            nn.GELU(),
            nn.Dropout(self.dropout_rate),
            nn.Linear(self.trunk_dim, self.trunk_dim),
            nn.LayerNorm(self.trunk_dim),
            nn.GELU(),
        )
        self.intent_head = nn.Linear(self.trunk_dim, self.num_intents)
        self.root_head = nn.Linear(self.trunk_dim, self.num_roots)
        self.file_type_head = nn.Linear(self.trunk_dim, self.num_file_types)
        self.followup_head = nn.Linear(self.trunk_dim, 1)
        self.blocked_head = nn.Linear(self.trunk_dim, 1)
        self.register_buffer("temperature", torch.tensor([1.0], dtype=torch.float32))

    def forward(
        self,
        utt_ids: torch.Tensor,
        ctx_ids: torch.Tensor,
        struct_feats: torch.Tensor,
    ) -> dict[str, torch.Tensor]:
        u_vec = self.utt_encoder(utt_ids)
        c_vec = self.ctx_encoder(ctx_ids)
        s_vec = self.struct_proj(struct_feats)
        trunk_vec = self.trunk(torch.cat([u_vec, c_vec, s_vec], dim=-1))
        return {
            "intent_logits": self.intent_head(trunk_vec),
            "root_logits": self.root_head(trunk_vec),
            "file_type_logits": self.file_type_head(trunk_vec),
            "followup_logit": self.followup_head(trunk_vec).squeeze(-1),
            "blocked_logit": self.blocked_head(trunk_vec).squeeze(-1),
        }

    def calibrated_intent_probs(
        self,
        utt_ids: torch.Tensor,
        ctx_ids: torch.Tensor,
        struct_feats: torch.Tensor,
    ) -> tuple[torch.Tensor, dict[str, torch.Tensor]]:
        out = self.forward(utt_ids, ctx_ids, struct_feats)
        temp = torch.clamp(self.temperature, min=0.2, max=5.0)
        probs = torch.softmax(out["intent_logits"] / temp, dim=-1)
        return probs, out

    def count_parameters(self) -> int:
        return sum(p.numel() for p in self.parameters())
