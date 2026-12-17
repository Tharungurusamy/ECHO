"""PyTorch BehaviourMLP model and input standardization scaler (`PHASE-E Milestone E2`)."""

from __future__ import annotations

import torch
from pydantic import BaseModel, Field
from torch import nn


class FeatureStandardScaler(BaseModel):
    """Train-only standardization scaler with safe zero-variance handling."""

    num_features: int = Field(ge=1)
    means: list[float]
    stds: list[float]

    @classmethod
    def fit(cls, features: list[list[float]], *, eps: float = 1e-6) -> FeatureStandardScaler:
        if not features:
            raise ValueError("Cannot fit FeatureStandardScaler on empty dataset")
        dim = len(features[0])
        tensor = torch.tensor(features, dtype=torch.float32)
        if tensor.ndim != 2 or tensor.shape[1] != dim:
            raise ValueError("Expected rectangular 2D feature matrix")
        if not torch.isfinite(tensor).all():
            raise ValueError("Non-finite feature value encountered while fitting scaler")

        mean_t = tensor.mean(dim=0)
        std_t = tensor.std(dim=0, unbiased=False)
        safe_std_t = torch.where(std_t < eps, torch.ones_like(std_t), std_t)
        return cls(
            num_features=dim,
            means=[round(float(v), 8) for v in mean_t.tolist()],
            stds=[round(float(v), 8) for v in safe_std_t.tolist()],
        )

    def transform_tensor(self, inputs: torch.Tensor) -> torch.Tensor:
        if inputs.shape[-1] != self.num_features:
            raise ValueError(
                f"Expected trailing dimension {self.num_features}, got {inputs.shape[-1]}"
            )
        if not torch.isfinite(inputs).all():
            raise ValueError("Non-finite input encountered during scaler transform")
        mean_t = torch.tensor(self.means, dtype=inputs.dtype, device=inputs.device)
        std_t = torch.tensor(self.stds, dtype=inputs.dtype, device=inputs.device)
        return (inputs - mean_t) / std_t


class BehaviourMLP(nn.Module):
    """Compact CPU-friendly tabular MLP (<15K params) scoring ECHO's 10 behaviours."""

    def __init__(
        self,
        input_dim: int = 32,
        num_classes: int = 10,
        hidden_dims: tuple[int, int] = (96, 64),
        dropout: float = 0.15,
    ) -> None:
        super().__init__()
        self.input_dim = input_dim
        self.num_classes = num_classes
        self.hidden_dims = hidden_dims
        self.dropout = dropout

        h1, h2 = hidden_dims
        self.net = nn.Sequential(
            nn.Linear(input_dim, h1),
            nn.LayerNorm(h1),
            nn.SiLU(),
            nn.Dropout(p=dropout),
            nn.Linear(h1, h2),
            nn.LayerNorm(h2),
            nn.SiLU(),
            nn.Dropout(p=max(0.0, dropout * 0.67)),
            nn.Linear(h2, num_classes),
        )

    def forward(self, x: torch.Tensor) -> torch.Tensor:
        return self.net(x)

    def predict_probabilities(
        self,
        x: torch.Tensor,
        *,
        temperature: float = 1.0,
    ) -> torch.Tensor:
        logits = self.forward(x)
        safe_temp = max(1e-3, float(temperature))
        return torch.softmax(logits / safe_temp, dim=-1)


class BehaviourSequenceNet(nn.Module):
    """Causal GRU + Multi-Head Self-Attention temporal behaviour & value network (Stage DL-1)."""

    def __init__(
        self,
        input_dim: int = 32,
        num_classes: int = 10,
        d_model: int = 64,
        seq_len: int = 16,
        num_heads: int = 4,
        dropout: float = 0.15,
    ) -> None:
        super().__init__()
        self.input_dim = input_dim
        self.num_classes = num_classes
        self.d_model = d_model
        self.seq_len = seq_len
        self.num_heads = num_heads
        self.dropout = dropout

        self.stem = nn.Sequential(
            nn.Linear(input_dim, d_model),
            nn.LayerNorm(d_model),
            nn.SiLU(),
        )
        self.gru = nn.GRU(
            input_size=d_model,
            hidden_size=d_model,
            num_layers=1,
            batch_first=True,
        )
        self.pos_emb = nn.Parameter(torch.zeros(1, seq_len, d_model))
        nn.init.normal_(self.pos_emb, mean=0.0, std=0.02)

        self.attn_norm = nn.LayerNorm(d_model)
        self.attn = nn.MultiheadAttention(
            embed_dim=d_model,
            num_heads=num_heads,
            dropout=dropout,
            batch_first=True,
        )
        self.ffn_norm = nn.LayerNorm(d_model)
        self.ffn = nn.Sequential(
            nn.Linear(d_model, d_model * 2),
            nn.SiLU(),
            nn.Dropout(p=dropout),
            nn.Linear(d_model * 2, d_model),
            nn.Dropout(p=max(0.0, dropout * 0.67)),
        )
        self.head_norm = nn.LayerNorm(d_model)
        self.classifier = nn.Linear(d_model, num_classes)
        self.value_head = nn.Linear(d_model, 1)

    def _encode(self, x: torch.Tensor) -> torch.Tensor:
        if x.ndim == 2:
            seq = x.unsqueeze(1)
        elif x.ndim == 3:
            seq = x[:, -self.seq_len :, :]
        else:
            raise ValueError(
                f"Expected 2D [B, F] or 3D [B, T, F] tensor, got shape {tuple(x.shape)}"
            )

        t_steps = seq.shape[1]
        h = self.stem(seq)
        gru_out, _ = self.gru(h)
        h = h + gru_out + self.pos_emb[:, self.seq_len - t_steps :, :]

        attn_mask: torch.Tensor | None = None
        if t_steps > 1:
            attn_mask = torch.triu(
                torch.ones((t_steps, t_steps), device=seq.device, dtype=torch.bool),
                diagonal=1,
            )
        normed = self.attn_norm(h)
        attn_out, _ = self.attn(
            normed,
            normed,
            normed,
            attn_mask=attn_mask,
            need_weights=False,
        )
        h = h + attn_out
        h = h + self.ffn(self.ffn_norm(h))
        return self.head_norm(h[:, -1, :])

    def forward(self, x: torch.Tensor) -> torch.Tensor:
        return self.classifier(self._encode(x))

    def forward_with_value(self, x: torch.Tensor) -> tuple[torch.Tensor, torch.Tensor]:
        encoded = self._encode(x)
        return self.classifier(encoded), self.value_head(encoded).squeeze(-1)

    def predict_probabilities(
        self,
        x: torch.Tensor,
        *,
        temperature: float = 1.0,
    ) -> torch.Tensor:
        logits = self.forward(x)
        safe_temp = max(1e-3, float(temperature))
        return torch.softmax(logits / safe_temp, dim=-1)


def count_parameters(model: nn.Module) -> int:
    return sum(param.numel() for param in model.parameters() if param.requires_grad)
