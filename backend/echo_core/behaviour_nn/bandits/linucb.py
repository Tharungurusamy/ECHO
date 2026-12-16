"""Disjoint Linear UCB / Conservative Offline Contextual Bandit (`PHASE-O Milestone O2`).

Uses pure PyTorch CPU ridge regression (zero `numpy` requirement) aligned with ECHO's
frozen `v1` 32-feature contract (`schema.py`) and Stage 1-2 feasibility constraints.
"""

from __future__ import annotations

import json
import math
from dataclasses import dataclass
from pathlib import Path

import torch
from pydantic import BaseModel, ConfigDict, Field

from echo_core.behaviour_nn.schema import BEHAVIOUR_CLASSES_V1, FeatureSchema
from echo_core.behaviour_nn.sim.environment import DesktopSimState
from echo_core.behaviour_nn.sim.replay import ReplayDataset, ReplayTransition


class LinUCBConfig(BaseModel):
    """Hyperparameters for conservative offline/exploration Disjoint LinUCB."""

    model_config = ConfigDict(extra="forbid")

    l2_reg: float = Field(default=1.0, gt=0.0)
    exploration_alpha: float = Field(default=0.25, ge=0.0, le=5.0)
    # Offline pessimism multiplier subtracting uncertainty on under-sampled arms:
    conservative_lcb_beta: float = Field(default=0.35, ge=0.0, le=5.0)
    unsafe_transition_penalty: float = Field(default=-3.0, le=0.0)
    softmax_temperature: float = Field(default=0.65, gt=0.0, le=10.0)
    min_propensity: float = Field(default=0.05, gt=0.0, le=1.0)


@dataclass(frozen=True, slots=True)
class BanditActionScore:
    top_action: str
    probabilities: dict[str, float]
    ucb_values: dict[str, float]
    policy_entropy: float


def _sanitize_feature_row(raw: list[float], expected_dim: int) -> list[float]:
    if len(raw) != expected_dim:
        raise ValueError(f"Expected {expected_dim} features, got {len(raw)}")
    cleaned: list[float] = []
    for val in raw:
        num = float(val)
        cleaned.append(min(1.0, max(0.0, num)) if math.isfinite(num) else 0.0)
    return cleaned


def _shannon_entropy_from_probs(probs: list[float]) -> float:
    entropy = 0.0
    for p in probs:
        if p > 1e-12:
            entropy -= p * math.log2(p)
    return round(entropy, 6)


class DisjointLinUCBBandit:
    """Disjoint ridge contextual bandit with offline LCB safety & checkpoint serialization."""

    def __init__(
        self,
        *,
        config: LinUCBConfig | None = None,
        schema: FeatureSchema | None = None,
        name: str = "linucb_conservative_v1",
    ) -> None:
        self.config = config or LinUCBConfig()
        self.schema = schema or FeatureSchema.load_default()
        self.name = name
        self._dim = self.schema.num_features + 1  # +1 bias term
        self._num_arms = self.schema.num_classes
        eye = torch.eye(self._dim, dtype=torch.float64) * float(self.config.l2_reg)
        self._a_mats = [eye.clone() for _ in range(self._num_arms)]
        self._a_invs = [
            torch.eye(self._dim, dtype=torch.float64) / float(self.config.l2_reg)
            for _ in range(self._num_arms)
        ]
        self._b_vecs = [torch.zeros(self._dim, dtype=torch.float64) for _ in range(self._num_arms)]
        self._arm_counts = [0 for _ in range(self._num_arms)]

    def _context_vector(self, features: list[float]) -> torch.Tensor:
        cleaned = _sanitize_feature_row(features, self.schema.num_features)
        return torch.tensor([*cleaned, 1.0], dtype=torch.float64)

    def _recompute_inverse(self, arm_index: int) -> None:
        mat = self._a_mats[arm_index]
        # Jitter guarantees positive definiteness cleanly.
        stable = mat + torch.eye(self._dim, dtype=torch.float64) * 1e-6
        self._a_invs[arm_index] = torch.linalg.inv(stable)

    def update(
        self,
        features: list[float],
        action: str | int,
        reward: float,
        *,
        premask_unsafe: bool = False,
        weight: float = 1.0,
    ) -> None:
        arm_idx = action if isinstance(action, int) else self.schema.class_index(action)
        if arm_idx < 0 or arm_idx >= self._num_arms:
            raise ValueError(f"Invalid arm index {arm_idx}")
        if not math.isfinite(reward):
            reward = 0.0
        effective_reward = (
            min(float(reward), float(self.config.unsafe_transition_penalty))
            if premask_unsafe
            else min(5.0, max(-5.0, float(reward)))
        )
        safe_weight = min(5.0, max(0.05, float(weight) if math.isfinite(weight) else 1.0))

        x = self._context_vector(features)
        self._a_mats[arm_idx] = self._a_mats[arm_idx] + safe_weight * torch.outer(x, x)
        self._b_vecs[arm_idx] = self._b_vecs[arm_idx] + safe_weight * effective_reward * x
        self._arm_counts[arm_idx] += 1
        self._recompute_inverse(arm_idx)

    def fit_replay(
        self,
        transitions: ReplayDataset | list[ReplayTransition],
        *,
        epochs: int = 1,
        use_importance_weighting: bool = False,
    ) -> None:
        items = transitions.transitions if isinstance(transitions, ReplayDataset) else transitions
        for _ in range(max(1, epochs)):
            for tr in items:
                if tr.schema_hash != self.schema.schema_hash:
                    raise ValueError(
                        f"Schema hash mismatch during bandit fit: {tr.schema_hash} != "
                        f"{self.schema.schema_hash}"
                    )
                w = 1.0
                if use_importance_weighting:
                    prop = max(self.config.min_propensity, float(tr.action_propensity))
                    w = min(5.0, 1.0 / prop)
                self.update(
                    tr.features,
                    tr.action_index,
                    tr.reward,
                    premask_unsafe=tr.premask_unsafe,
                    weight=w,
                )

    def score_features(
        self,
        features: list[float],
        *,
        mode: str = "conservative",
        feasible_actions: tuple[str, ...] | list[str] | None = None,
    ) -> BanditActionScore:
        """Compute UCB/LCB or mean expected reward per behaviour arm cleanly."""
        x = self._context_vector(features)
        values: list[float] = []
        for idx in range(self._num_arms):
            a_inv = self._a_invs[idx]
            theta = a_inv @ self._b_vecs[idx]
            mean_val = float(torch.dot(theta, x).item())
            uncertainty = float(torch.sqrt(torch.clamp(x @ a_inv @ x, min=0.0)).item())
            if mode == "ucb":
                score = mean_val + self.config.exploration_alpha * uncertainty
            elif mode == "conservative":
                score = mean_val - self.config.conservative_lcb_beta * uncertainty
            else:
                score = mean_val
            if not math.isfinite(score):
                score = -5.0
            values.append(score)

        raw_tensor = torch.tensor(values, dtype=torch.float64)
        scaled = raw_tensor / max(1e-3, float(self.config.softmax_temperature))

        if feasible_actions is not None:
            feasible_set = set(feasible_actions)
            masked_logits = torch.full_like(scaled, -1e9)
            for idx, cls_name in enumerate(self.schema.behaviour_classes):
                if cls_name in feasible_set:
                    masked_logits[idx] = scaled[idx]
            probs_tensor = torch.softmax(masked_logits, dim=-1)
        else:
            probs_tensor = torch.softmax(scaled, dim=-1)

        probs_list = [round(float(p.item()), 6) for p in probs_tensor]
        top_idx = int(torch.argmax(probs_tensor).item())
        return BanditActionScore(
            top_action=self.schema.behaviour_classes[top_idx],
            probabilities={
                cls_name: probs_list[i]
                for i, cls_name in enumerate(self.schema.behaviour_classes)
            },
            ucb_values={
                cls_name: round(values[i], 6)
                for i, cls_name in enumerate(self.schema.behaviour_classes)
            },
            policy_entropy=_shannon_entropy_from_probs(probs_list),
        )

    def __call__(self, features: list[float], _state: DesktopSimState | None = None) -> str:
        """Predict raw top action (pre-mask so `Simulator` checks Stage 1-2 compliance)."""
        return self.score_features(features, mode="conservative").top_action

    def save_checkpoint(self, output_path: Path) -> Path:
        output_path.parent.mkdir(parents=True, exist_ok=True)
        payload = {
            "name": self.name,
            "schema_version": self.schema.schema_version,
            "schema_hash": self.schema.schema_hash,
            "classes": list(BEHAVIOUR_CLASSES_V1),
            "config": self.config.model_dump(),
            "arm_counts": self._arm_counts,
            "a_mats": [mat.tolist() for mat in self._a_mats],
            "b_vecs": [vec.tolist() for vec in self._b_vecs],
        }
        output_path.write_text(json.dumps(payload, indent=2), encoding="utf-8")
        return output_path

    @classmethod
    def load_checkpoint(
        cls,
        input_path: Path,
        *,
        expected_schema: FeatureSchema | None = None,
    ) -> DisjointLinUCBBandit:
        schema = expected_schema or FeatureSchema.load_default()
        payload = json.loads(input_path.read_text(encoding="utf-8"))
        if payload.get("schema_hash") != schema.schema_hash:
            raise ValueError("Bandit checkpoint schema_hash mismatch")
        config = LinUCBConfig.model_validate(payload["config"])
        bandit = cls(config=config, schema=schema, name=str(payload.get("name", "linucb")))
        bandit._arm_counts = [int(c) for c in payload["arm_counts"]]
        bandit._a_mats = [torch.tensor(m, dtype=torch.float64) for m in payload["a_mats"]]
        bandit._b_vecs = [torch.tensor(v, dtype=torch.float64) for v in payload["b_vecs"]]
        for idx in range(bandit._num_arms):
            bandit._recompute_inverse(idx)
        return bandit
