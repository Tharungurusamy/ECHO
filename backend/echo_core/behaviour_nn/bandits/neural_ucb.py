"""PyTorch Neural Contextual Bandit (`NeuralUCB`) with conservative LCB safety (Stage DL-1)."""

from __future__ import annotations

import json
import threading
from collections.abc import Sequence
from pathlib import Path

import torch
import torch.nn.functional as F
from pydantic import BaseModel, ConfigDict, Field
from torch import nn

from echo_core.behaviour_nn.bandits.linucb import (
    BanditActionScore,
    _sanitize_feature_row,
    _shannon_entropy_from_probs,
)
from echo_core.behaviour_nn.schema import BEHAVIOUR_CLASSES_V1, FeatureSchema
from echo_core.behaviour_nn.sim.replay import ReplayDataset, ReplayTransition


class NeuralUCBConfig(BaseModel):
    """Hyperparameters for online/offline PyTorch NeuralUCB reward estimation."""

    model_config = ConfigDict(extra="forbid")

    hidden_dim: int = Field(default=48, ge=16, le=256)
    learning_rate: float = Field(default=3e-3, gt=0.0, le=0.5)
    l2_reg: float = Field(default=1.0, gt=0.0)
    exploration_alpha: float = Field(default=0.22, ge=0.0, le=5.0)
    conservative_lcb_beta: float = Field(default=0.30, ge=0.0, le=5.0)
    unsafe_transition_penalty: float = Field(default=-3.0, le=0.0)
    softmax_temperature: float = Field(default=0.65, gt=0.0, le=10.0)
    min_propensity: float = Field(default=0.05, gt=0.0, le=1.0)
    seed: int = 42


class _ContextualRewardNet(nn.Module):
    """Compact neural representation -> arm value predictor for NeuralUCB."""

    def __init__(self, input_dim: int, hidden_dim: int, num_arms: int) -> None:
        super().__init__()
        self.backbone = nn.Sequential(
            nn.Linear(input_dim, hidden_dim),
            nn.LayerNorm(hidden_dim),
            nn.SiLU(),
            nn.Linear(hidden_dim, hidden_dim),
            nn.LayerNorm(hidden_dim),
            nn.SiLU(),
        )
        self.arm_head = nn.Linear(hidden_dim, num_arms)

    def encode(self, x: torch.Tensor) -> torch.Tensor:
        return self.backbone(x)

    def forward(self, x: torch.Tensor) -> torch.Tensor:
        return self.arm_head(self.backbone(x))


class NeuralUCBBandit:
    """Thread-safe PyTorch NeuralUCB contextual bandit with diagonal epistemic uncertainty."""

    def __init__(
        self,
        *,
        config: NeuralUCBConfig | None = None,
        schema: FeatureSchema | None = None,
        name: str = "neural_ucb_v1",
    ) -> None:
        self.config = config or NeuralUCBConfig()
        self.schema = schema or FeatureSchema.load_default()
        self.name = name
        self._lock = threading.Lock()
        torch.manual_seed(self.config.seed)

        self._net = _ContextualRewardNet(
            input_dim=self.schema.num_features,
            hidden_dim=self.config.hidden_dim,
            num_arms=self.schema.num_classes,
        )
        self._optimizer = torch.optim.AdamW(
            self._net.parameters(),
            lr=self.config.learning_rate,
            weight_decay=1e-4,
        )
        self._diag_precision = torch.full(
            (self.schema.num_classes, self.config.hidden_dim),
            float(self.config.l2_reg),
            dtype=torch.float32,
        )
        self._arm_counts = [0 for _ in range(self.schema.num_classes)]

    @property
    def total_updates(self) -> int:
        return sum(self._arm_counts)

    @property
    def arm_counts(self) -> dict[str, int]:
        return {
            name: self._arm_counts[idx]
            for idx, name in enumerate(self.schema.behaviour_classes)
        }

    def _feature_tensor(self, features: list[float]) -> torch.Tensor:
        cleaned = _sanitize_feature_row(features, self.schema.num_features)
        return torch.tensor(cleaned, dtype=torch.float32).unsqueeze(0)

    def update(
        self,
        features: list[float],
        action_name: str,
        reward: float,
        *,
        unsafe_transition: bool = False,
    ) -> float:
        arm_idx = BEHAVIOUR_CLASSES_V1.index(action_name)
        effective_reward = (
            float(self.config.unsafe_transition_penalty)
            if unsafe_transition
            else float(reward)
        )
        bounded_reward = max(-5.0, min(5.0, effective_reward))

        with self._lock:
            self._net.train()
            x = self._feature_tensor(features)
            with torch.no_grad():
                phi = self._net.encode(x)[0]
                self._diag_precision[arm_idx] = self._diag_precision[arm_idx] + (phi * phi)

            self._optimizer.zero_grad()
            preds = self._net(x)[0, arm_idx]
            target = torch.tensor(bounded_reward, dtype=torch.float32)
            loss = F.smooth_l1_loss(preds, target)
            loss.backward()
            torch.nn.utils.clip_grad_norm_(self._net.parameters(), max_norm=1.0)
            self._optimizer.step()
            self._arm_counts[arm_idx] += 1
            return round(float(loss.item()), 6)

    def fit_from_replay(
        self,
        dataset: ReplayDataset | Sequence[ReplayTransition],
        *,
        epochs: int = 4,
    ) -> dict[str, float]:
        """Batch-fit neural reward representations on offline ReplayDataset safely."""
        raw_transitions = (
            dataset.transitions if isinstance(dataset, ReplayDataset) else list(dataset)
        )
        if not raw_transitions:
            return {"transitions_fit": 0.0, "final_loss": 0.0}

        items = [t for t in raw_transitions if t.action in BEHAVIOUR_CLASSES_V1]
        if not items:
            return {"transitions_fit": 0.0, "final_loss": 0.0}

        features_mat = torch.tensor(
            [_sanitize_feature_row(t.features, self.schema.num_features) for t in items],
            dtype=torch.float32,
        )
        arm_indices = torch.tensor(
            [BEHAVIOUR_CLASSES_V1.index(t.action) for t in items],
            dtype=torch.long,
        )
        rewards = torch.tensor(
            [
                max(
                    -5.0,
                    min(
                        5.0,
                        float(self.config.unsafe_transition_penalty)
                        if t.premask_unsafe
                        else float(t.reward),
                    ),
                )
                for t in items
            ],
            dtype=torch.float32,
        )

        final_loss = 0.0
        with self._lock:
            self._net.train()
            batch_size = min(64, len(items))
            for epoch_idx in range(max(1, epochs)):
                gen = torch.Generator().manual_seed(self.config.seed + epoch_idx)
                perm = torch.randperm(len(items), generator=gen)
                for start in range(0, len(items), batch_size):
                    idx = perm[start : start + batch_size]
                    self._optimizer.zero_grad()
                    all_preds = self._net(features_mat[idx])
                    chosen_preds = all_preds.gather(1, arm_indices[idx].unsqueeze(1)).squeeze(1)
                    loss = F.smooth_l1_loss(chosen_preds, rewards[idx])
                    loss.backward()
                    torch.nn.utils.clip_grad_norm_(self._net.parameters(), max_norm=1.0)
                    self._optimizer.step()
                    final_loss = float(loss.item())

            with torch.inference_mode():
                self._net.eval()
                phis = self._net.encode(features_mat)
                for arm_i in range(self.schema.num_classes):
                    mask = arm_indices == arm_i
                    cnt = int(mask.sum().item())
                    if cnt > 0:
                        sq_sum = (phis[mask] * phis[mask]).sum(dim=0)
                        self._diag_precision[arm_i] = float(self.config.l2_reg) + sq_sum
                        self._arm_counts[arm_i] += cnt

        return {"transitions_fit": float(len(items)), "final_loss": round(final_loss, 6)}

    def score(
        self,
        features: list[float],
        *,
        feasible_actions: tuple[str, ...] | None = None,
        mode: str = "conservative",
    ) -> BanditActionScore:
        allowed = set(feasible_actions) if feasible_actions is not None else None
        with self._lock, torch.inference_mode():
            self._net.eval()
            x = self._feature_tensor(features)
            phi = self._net.encode(x)[0]
            raw_means = self._net.arm_head(phi)

            phi_sq = phi * phi
            variances = (phi_sq.unsqueeze(0) / self._diag_precision.clamp_min(1e-6)).sum(dim=-1)
            bonus_vec = torch.sqrt(variances.clamp_min(0.0))

            scores: dict[str, float] = {}
            logits: list[float] = []
            eligible_names: list[str] = []
            for arm_idx, cls_name in enumerate(self.schema.behaviour_classes):
                mean_q = float(raw_means[arm_idx].item())
                bonus = float(bonus_vec[arm_idx].item())
                if mode == "conservative":
                    val = mean_q - float(self.config.conservative_lcb_beta) * bonus
                else:
                    val = mean_q + float(self.config.exploration_alpha) * bonus
                if allowed is not None and cls_name not in allowed:
                    val = -1e4
                scores[cls_name] = round(val, 6)
                logits.append(val)
                if allowed is None or cls_name in allowed:
                    eligible_names.append(cls_name)

            temp = max(1e-3, float(self.config.softmax_temperature))
            logit_tensor = torch.tensor(logits, dtype=torch.float32) / temp
            probs_t = torch.softmax(logit_tensor, dim=-1).tolist()

            if eligible_names:
                floor_p = min(
                    float(self.config.min_propensity),
                    0.5 / max(1, len(eligible_names)),
                )
                adjusted: list[float] = []
                for idx, cls_name in enumerate(self.schema.behaviour_classes):
                    if cls_name in eligible_names:
                        adjusted.append(max(floor_p, float(probs_t[idx])))
                    else:
                        adjusted.append(0.0)
                norm = sum(adjusted) or 1.0
                probs_t = [p / norm for p in adjusted]

            probs = {
                cls_name: round(float(probs_t[idx]), 6)
                for idx, cls_name in enumerate(self.schema.behaviour_classes)
            }
            top_action = max(
                eligible_names or list(self.schema.behaviour_classes),
                key=lambda cls_name: probs[cls_name],
            )
            entropy = _shannon_entropy_from_probs(list(probs.values()))
            return BanditActionScore(
                top_action=top_action,
                probabilities=probs,
                ucb_values=scores,
                policy_entropy=entropy,
            )

    def __call__(self, features: list[float], _state: object = None) -> str:
        """Adapter signature compatible with `DesktopBehaviourSimulator.evaluate_policy`."""
        feasible = None
        if _state is not None:
            from echo_core.behaviour_nn.sim.environment import (
                DesktopSimState,
                feasible_actions_for_state,
            )

            if isinstance(_state, DesktopSimState):
                feasible = feasible_actions_for_state(_state)
        return self.score(features, feasible_actions=feasible, mode="conservative").top_action

    def save_checkpoint(self, path: Path) -> Path:
        path.parent.mkdir(parents=True, exist_ok=True)
        with self._lock:
            torch.save(
                {
                    "name": self.name,
                    "config": self.config.model_dump(mode="json"),
                    "schema_hash": self.schema.schema_hash,
                    "arm_counts": list(self._arm_counts),
                    "diag_precision": self._diag_precision.clone(),
                    "state_dict": self._net.state_dict(),
                },
                path,
            )
        meta_path = path.with_suffix(".json")
        meta_path.write_text(
            json.dumps(
                {
                    "name": self.name,
                    "schema_hash": self.schema.schema_hash,
                    "total_updates": self.total_updates,
                    "arm_counts": self.arm_counts,
                },
                indent=2,
            )
            + "\n",
            encoding="utf-8",
        )
        return path

    @classmethod
    def load_checkpoint(
        cls,
        path: Path,
        *,
        schema: FeatureSchema | None = None,
    ) -> NeuralUCBBandit:
        payload = torch.load(path, map_location="cpu", weights_only=True)
        resolved = schema or FeatureSchema.load_default()
        if str(payload.get("schema_hash")) != resolved.schema_hash:
            raise ValueError("NeuralUCB checkpoint schema hash mismatch")
        cfg = NeuralUCBConfig.model_validate(payload["config"])
        bandit = cls(config=cfg, schema=resolved, name=str(payload["name"]))
        bandit._net.load_state_dict(payload["state_dict"])
        bandit._diag_precision = payload["diag_precision"].clone()
        bandit._arm_counts = [int(v) for v in payload["arm_counts"]]
        return bandit
