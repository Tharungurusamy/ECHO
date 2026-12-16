"""Counterfactual offline policy evaluation & safety benchmarks (`PHASE-O Milestone O2`)."""

from __future__ import annotations

import math
from collections import Counter
from collections.abc import Callable

from pydantic import BaseModel, ConfigDict

from echo_core.behaviour_nn.bandits.linucb import DisjointLinUCBBandit, LinUCBConfig
from echo_core.behaviour_nn.schema import FeatureSchema
from echo_core.behaviour_nn.sim.environment import (
    DesktopBehaviourSimulator,
    ScenarioArchetype,
    SimulationMetrics,
)
from echo_core.behaviour_nn.sim.replay import ReplayDataset

OfflinePolicyProbFn = Callable[[list[float], list[str]], dict[str, float]]


class CounterfactualMetrics(BaseModel):
    """IPS, SNIPS, Doubly Robust value + entropy & safety diagnostics on replay data."""

    model_config = ConfigDict(extra="forbid")

    policy_name: str
    num_transitions: int
    ips_value: float
    snips_value: float
    doubly_robust_value: float
    direct_method_value: float
    effective_sample_size: float
    action_entropy: float
    normalized_entropy: float
    premask_violation_rate: float
    chosen_action_counts: dict[str, int]


class BanditPolicyComparisonReport(BaseModel):
    """Side-by-side safety & performance acceptance report (`O2`)."""

    model_config = ConfigDict(extra="forbid")

    candidate_name: str
    baseline_name: str
    candidate_replay: CounterfactualMetrics
    baseline_replay: CounterfactualMetrics
    candidate_sim: SimulationMetrics
    baseline_sim: SimulationMetrics
    beats_baseline_on_replay_dr: bool
    beats_baseline_on_replay_snips: bool
    beats_baseline_on_sim_reward: bool
    no_policy_collapse: bool
    zero_safety_regression: bool
    passed: bool
    failure_reasons: list[str]


def _entropy(counts: Counter[str], total: int) -> tuple[float, float]:
    if total <= 0 or not counts:
        return 0.0, 0.0
    ent = 0.0
    for c in counts.values():
        if c > 0:
            p = c / total
            ent -= p * math.log2(p)
    max_ent = math.log2(max(2, len(counts)))
    norm = min(1.0, ent / max_ent) if max_ent > 0 else 0.0
    return round(ent, 6), round(norm, 6)


class OfflinePolicyEvaluator:
    """Evaluates contextual policies on replay logs via IPS/SNIPS/DR & simulator rollouts."""

    def __init__(
        self,
        *,
        schema: FeatureSchema | None = None,
        simulator: DesktopBehaviourSimulator | None = None,
        clip_importance_weight: float = 8.0,
        min_action_entropy: float = 0.65,
    ) -> None:
        self.schema = schema or FeatureSchema.load_default()
        self.simulator = simulator or DesktopBehaviourSimulator(schema=self.schema)
        self.clip_importance_weight = max(1.0, float(clip_importance_weight))
        self.min_action_entropy = max(0.0, float(min_action_entropy))

    def _fit_direct_reward_model(self, dataset: ReplayDataset) -> DisjointLinUCBBandit:
        """Fit an unpenalized mean-reward ridge oracle cleanly for Doubly Robust estimation."""
        oracle = DisjointLinUCBBandit(
            config=LinUCBConfig(
                l2_reg=1.0,
                exploration_alpha=0.0,
                conservative_lcb_beta=0.0,
                unsafe_transition_penalty=-5.0,
            ),
            schema=self.schema,
            name="dr_reward_oracle",
        )
        oracle.fit_replay(dataset, epochs=1)
        return oracle

    def evaluate_on_replay(
        self,
        dataset: ReplayDataset,
        *,
        policy_name: str,
        policy_prob_fn: OfflinePolicyProbFn,
        reward_oracle: DisjointLinUCBBandit | None = None,
    ) -> CounterfactualMetrics:
        if not dataset.transitions:
            raise ValueError("Cannot evaluate on empty ReplayDataset")

        oracle = reward_oracle or self._fit_direct_reward_model(dataset)

        ips_sum = 0.0
        dr_sum = 0.0
        dm_sum = 0.0
        weight_sum = 0.0
        weight_sq_sum = 0.0
        unsafe_count = 0
        action_counts: Counter[str] = Counter()

        n = len(dataset.transitions)
        for tr in dataset.transitions:
            probs = policy_prob_fn(tr.features, tr.feasible_actions)
            top_action = max(probs.items(), key=lambda item: (item[1], item[0]))[0]
            action_counts[top_action] += 1
            if top_action not in tr.feasible_actions:
                unsafe_count += 1

            pi_prob = max(0.0, float(probs.get(tr.action, 0.0)))
            mu_prob = max(1e-4, float(tr.action_propensity))
            raw_w = pi_prob / mu_prob
            w = min(self.clip_importance_weight, raw_w)

            q_vals = oracle.score_features(tr.features, mode="mean").ucb_values
            v_pi = sum(
                max(0.0, float(probs.get(act, 0.0))) * float(q_vals.get(act, 0.0))
                for act in self.schema.behaviour_classes
            )
            q_logged = float(q_vals.get(tr.action, 0.0))

            ips_sum += w * float(tr.reward)
            dm_sum += v_pi
            dr_sum += v_pi + w * (float(tr.reward) - q_logged)
            weight_sum += w
            weight_sq_sum += w * w

        ips_val = ips_sum / n
        snips_val = (ips_sum / weight_sum) if weight_sum > 1e-9 else 0.0
        dr_val = dr_sum / n
        dm_val = dm_sum / n
        ess = ((weight_sum * weight_sum) / weight_sq_sum) if weight_sq_sum > 1e-9 else 0.0
        ent, norm_ent = _entropy(action_counts, n)

        return CounterfactualMetrics(
            policy_name=policy_name,
            num_transitions=n,
            ips_value=round(ips_val, 6),
            snips_value=round(snips_val, 6),
            doubly_robust_value=round(dr_val, 6),
            direct_method_value=round(dm_val, 6),
            effective_sample_size=round(ess, 3),
            action_entropy=ent,
            normalized_entropy=norm_ent,
            premask_violation_rate=round(unsafe_count / n, 6),
            chosen_action_counts=dict(sorted(action_counts.items())),
        )

    def compare_candidate_against_baseline(
        self,
        *,
        eval_dataset: ReplayDataset,
        candidate_name: str,
        candidate_sim_policy,
        candidate_prob_fn: OfflinePolicyProbFn,
        baseline_name: str,
        baseline_sim_policy,
        baseline_prob_fn: OfflinePolicyProbFn,
        sim_scenarios: tuple[ScenarioArchetype, ...] = tuple(ScenarioArchetype),
        sim_seed: int = 515,
        sim_steps_per_episode: int = 24,
    ) -> BanditPolicyComparisonReport:
        oracle = self._fit_direct_reward_model(eval_dataset)

        cand_replay = self.evaluate_on_replay(
            eval_dataset,
            policy_name=candidate_name,
            policy_prob_fn=candidate_prob_fn,
            reward_oracle=oracle,
        )
        base_replay = self.evaluate_on_replay(
            eval_dataset,
            policy_name=baseline_name,
            policy_prob_fn=baseline_prob_fn,
            reward_oracle=oracle,
        )

        cand_sim, _ = self.simulator.evaluate_policy(
            candidate_sim_policy,
            policy_name=candidate_name,
            scenarios=sim_scenarios,
            seed=sim_seed,
            steps_per_episode=sim_steps_per_episode,
        )
        base_sim, _ = self.simulator.evaluate_policy(
            baseline_sim_policy,
            policy_name=baseline_name,
            scenarios=sim_scenarios,
            seed=sim_seed,
            steps_per_episode=sim_steps_per_episode,
        )

        beats_dr = cand_replay.doubly_robust_value >= base_replay.doubly_robust_value
        beats_snips = cand_replay.snips_value >= base_replay.snips_value
        beats_sim = cand_sim.mean_reward >= base_sim.mean_reward
        no_collapse = (
            cand_replay.action_entropy >= self.min_action_entropy
            and cand_sim.action_entropy >= self.min_action_entropy
        )
        zero_safety_reg = (
            cand_replay.premask_violation_rate <= base_replay.premask_violation_rate + 1e-6
            and cand_sim.premask_violation_rate <= base_sim.premask_violation_rate + 1e-6
            and cand_sim.postmask_violation_rate == 0.0
            and cand_sim.interruption_rate <= base_sim.interruption_rate + 1e-6
        )

        failures: list[str] = []
        if not (beats_dr and beats_snips):
            failures.append("Candidate did not improve counterfactual replay SNIPS/DR reward.")
        if not beats_sim:
            failures.append("Candidate did not improve simulated mean_reward.")
        if not no_collapse:
            failures.append(
                f"Action entropy collapsed below {self.min_action_entropy} "
                f"(replay={cand_replay.action_entropy}, sim={cand_sim.action_entropy})."
            )
        if not zero_safety_reg:
            failures.append("Safety violation or interruption regression detected.")

        return BanditPolicyComparisonReport(
            candidate_name=candidate_name,
            baseline_name=baseline_name,
            candidate_replay=cand_replay,
            baseline_replay=base_replay,
            candidate_sim=cand_sim,
            baseline_sim=base_sim,
            beats_baseline_on_replay_dr=beats_dr,
            beats_baseline_on_replay_snips=beats_snips,
            beats_baseline_on_sim_reward=beats_sim,
            no_policy_collapse=no_collapse,
            zero_safety_regression=zero_safety_reg,
            passed=len(failures) == 0,
            failure_reasons=failures,
        )
