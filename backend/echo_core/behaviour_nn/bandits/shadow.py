"""Controlled shadow-mode logging & opt-in policy router (`PHASE-O Milestone O3`).

Evaluates `DisjointLinUCBBandit` alongside `BehaviourMLP` without altering
user-visible behavior in shadow mode, and supports zero-restart opt-in & instant
revert between `"mlp"` and `"bandit"` policies.
"""

from __future__ import annotations

import json
import logging
from collections import deque
from datetime import UTC, datetime
from pathlib import Path
from typing import Literal

from pydantic import BaseModel, ConfigDict, Field

from echo_core.behaviour_nn.bandits.linucb import DisjointLinUCBBandit, LinUCBConfig
from echo_core.behaviour_nn.schema import FeatureSchema
from echo_core.behaviour_nn.service import (
    BehaviourNNService,
    BehaviourScoreResult,
    RankedPrediction,
)
from echo_core.behaviour_nn.sim.environment import (
    DesktopBehaviourSimulator,
    HeuristicBaselinePolicy,
    ScenarioArchetype,
)
from echo_core.behaviour_nn.sim.replay import ReplayDatasetBuilder

logger = logging.getLogger(__name__)

PolicyMode = Literal["mlp", "bandit"]


class ShadowComparisonRecord(BaseModel):
    """Non-sensitive shadow log record comparing live MLP vs candidate bandit predictions."""

    model_config = ConfigDict(extra="forbid")

    timestamp_iso: str
    schema_version: int
    schema_hash: str
    active_policy: PolicyMode
    shadow_mode_enabled: bool
    mlp_top_behaviour: str
    mlp_confidence: float
    bandit_top_behaviour: str
    bandit_confidence: float
    agreed: bool


class ShadowComparisonSummary(BaseModel):
    model_config = ConfigDict(extra="forbid")

    bandit_available: bool
    bandit_name: str | None = None
    total_comparisons: int = 0
    agreement_rate: float = 0.0
    recent: list[ShadowComparisonRecord] = Field(default_factory=list)


class PolicyRoutedScoreResult(BaseModel):
    """Score result carrying both primary policy output and optional shadow metadata."""

    model_config = ConfigDict(extra="forbid", protected_namespaces=())

    model_version: str
    schema_version: int
    schema_hash: str
    top_behaviour: str
    confidence: float
    scores: dict[str, float]
    ranked: list[tuple[str, float]]
    inference_ms: float
    policy_used: PolicyMode = "mlp"
    shadow_policy: str | None = None
    shadow_top_behaviour: str | None = None
    shadow_agreed: bool | None = None


def build_default_audited_bandit(schema: FeatureSchema | None = None) -> DisjointLinUCBBandit:
    """Fast deterministic bootstrap fit (<3 ms) for sidecar shadow-mode readiness."""
    resolved = schema or FeatureSchema.load_default()
    sim = DesktopBehaviourSimulator(schema=resolved)
    _, episodes = sim.evaluate_policy(
        HeuristicBaselinePolicy(),
        scenarios=tuple(ScenarioArchetype),
        seed=707,
        steps_per_episode=12,
    )
    replay = ReplayDatasetBuilder(schema=resolved).from_simulation_episodes(episodes)
    bandit = DisjointLinUCBBandit(
        config=LinUCBConfig(
            l2_reg=2.0,
            exploration_alpha=0.25,
            conservative_lcb_beta=0.35,
            unsafe_transition_penalty=-3.5,
            softmax_temperature=0.35,
        ),
        schema=resolved,
        name="linucb_conservative_o3",
    )
    bandit.fit_replay(replay, epochs=1)
    return bandit


class ShadowPolicyScorer:
    """Routes live scoring between supervised MLP (default) and opt-in bandit with shadow logs."""

    def __init__(
        self,
        *,
        mlp_service: BehaviourNNService,
        bandit_policy: DisjointLinUCBBandit | None = None,
        shadow_log_path: Path | None = None,
        max_history: int = 256,
    ) -> None:
        self.mlp_service = mlp_service
        self.bandit_policy = bandit_policy or build_default_audited_bandit(mlp_service.schema)
        self.shadow_log_path = shadow_log_path
        self._history: deque[ShadowComparisonRecord] = deque(maxlen=max(16, max_history))
        self._total_comparisons = 0
        self._total_agreements = 0

    def score(
        self,
        features: list[float],
        *,
        schema_hash: str,
        schema_version: int = 1,
        policy_mode: PolicyMode = "mlp",
        shadow_mode: bool = False,
    ) -> PolicyRoutedScoreResult:
        # Validate schema & run baseline MLP first so validation errors & latency are canonical.
        mlp_result: BehaviourScoreResult = self.mlp_service.score(
            features,
            schema_hash=schema_hash,
            schema_version=schema_version,
        )

        need_bandit = shadow_mode or (policy_mode == "bandit")
        if not need_bandit or self.bandit_policy is None:
            return PolicyRoutedScoreResult(
                model_version=mlp_result.model_version,
                schema_version=mlp_result.schema_version,
                schema_hash=mlp_result.schema_hash,
                top_behaviour=mlp_result.top_behaviour,
                confidence=mlp_result.confidence,
                scores=mlp_result.scores,
                ranked=[(r.behaviour_id, r.probability) for r in mlp_result.ranked],
                inference_ms=mlp_result.inference_ms,
                policy_used="mlp",
            )

        bandit_score = self.bandit_policy.score_features(features, mode="conservative")
        bandit_top = bandit_score.top_action
        bandit_conf = round(float(bandit_score.probabilities.get(bandit_top, 0.0)), 6)
        agreed = mlp_result.top_behaviour == bandit_top

        if shadow_mode:
            record = ShadowComparisonRecord(
                timestamp_iso=datetime.now(tz=UTC).strftime("%Y-%m-%dT%H:%M:%S.%fZ"),
                schema_version=mlp_result.schema_version,
                schema_hash=mlp_result.schema_hash,
                active_policy=policy_mode,
                shadow_mode_enabled=True,
                mlp_top_behaviour=mlp_result.top_behaviour,
                mlp_confidence=mlp_result.confidence,
                bandit_top_behaviour=bandit_top,
                bandit_confidence=bandit_conf,
                agreed=agreed,
            )
            self._record_comparison(record)

        if policy_mode == "bandit":
            bandit_ranked: list[RankedPrediction] = sorted(
                [
                    RankedPrediction(behaviour_id=k, probability=round(float(v), 6))
                    for k, v in bandit_score.probabilities.items()
                ],
                key=lambda item: item.probability,
                reverse=True,
            )
            return PolicyRoutedScoreResult(
                model_version=self.bandit_policy.name,
                schema_version=mlp_result.schema_version,
                schema_hash=mlp_result.schema_hash,
                top_behaviour=bandit_top,
                confidence=bandit_conf,
                scores={k: round(float(v), 6) for k, v in bandit_score.probabilities.items()},
                ranked=[(r.behaviour_id, r.probability) for r in bandit_ranked],
                inference_ms=mlp_result.inference_ms,
                policy_used="bandit",
                shadow_policy=mlp_result.model_version if shadow_mode else None,
                shadow_top_behaviour=mlp_result.top_behaviour if shadow_mode else None,
                shadow_agreed=agreed if shadow_mode else None,
            )

        # Default shadow-mode (`policy_mode == "mlp"`): preserve MLP user-visible scores 100%!
        return PolicyRoutedScoreResult(
            model_version=mlp_result.model_version,
            schema_version=mlp_result.schema_version,
            schema_hash=mlp_result.schema_hash,
            top_behaviour=mlp_result.top_behaviour,
            confidence=mlp_result.confidence,
            scores=mlp_result.scores,
            ranked=[(r.behaviour_id, r.probability) for r in mlp_result.ranked],
            inference_ms=mlp_result.inference_ms,
            policy_used="mlp",
            shadow_policy=self.bandit_policy.name,
            shadow_top_behaviour=bandit_top,
            shadow_agreed=agreed,
        )

    def _record_comparison(self, record: ShadowComparisonRecord) -> None:
        self._total_comparisons += 1
        if record.agreed:
            self._total_agreements += 1
        self._history.append(record)
        logger.debug(
            "shadow.behaviour_comparison active=%s mlp=%s bandit=%s agreed=%s",
            record.active_policy,
            record.mlp_top_behaviour,
            record.bandit_top_behaviour,
            record.agreed,
        )
        if self.shadow_log_path is not None:
            self.shadow_log_path.parent.mkdir(parents=True, exist_ok=True)
            with self.shadow_log_path.open("a", encoding="utf-8") as handle:
                handle.write(json.dumps(record.model_dump(), sort_keys=True) + "\n")

    def summary(self, *, limit: int = 20) -> ShadowComparisonSummary:
        clamped = min(max(1, int(limit)), 256)
        rate = (
            round(self._total_agreements / self._total_comparisons, 6)
            if self._total_comparisons > 0
            else 0.0
        )
        return ShadowComparisonSummary(
            bandit_available=self.bandit_policy is not None,
            bandit_name=self.bandit_policy.name if self.bandit_policy is not None else None,
            total_comparisons=self._total_comparisons,
            agreement_rate=rate,
            recent=list(self._history)[-clamped:],
        )
