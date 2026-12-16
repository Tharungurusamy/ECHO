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


def count_parameters(model: nn.Module) -> int:
    return sum(param.numel() for param in model.parameters() if param.requires_grad)
