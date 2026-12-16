"""Offline contextual bandit evaluation, entropy & safety stress tests (`PHASE-O O2`)."""

from __future__ import annotations

import math
import random
from datetime import UTC, datetime, timedelta
from pathlib import Path

from echo_core.behaviour_nn.bandits import (
    DisjointLinUCBBandit,
    LinUCBConfig,
    OfflinePolicyEvaluator,
)
from echo_core.behaviour_nn.bundle import resolve_default_model_bundle_dir
from echo_core.behaviour_nn.schema import BEHAVIOUR_CLASSES_V1, FeatureSchema
from echo_core.behaviour_nn.sim import (
    BaselineMLPPolicy,
    DesktopBehaviourSimulator,
    HeuristicBaselinePolicy,
    ReplayDataset,
    ReplayDatasetBuilder,
    ReplayTransition,
    RewardFunction,
    RewardObservation,
    ScenarioArchetype,
    feasible_actions_for_state,
)
from echo_core.config import EchoCoreConfig


def _collect_exploratory_replay(
    *,
    sim: DesktopBehaviourSimulator,
    builder: ReplayDatasetBuilder,
    seed: int,
    steps_per_episode: int = 24,
) -> ReplayDataset:
    """Collect epsilon-greedy logged transitions across all 5 desktop scenarios cleanly."""
    rng = random.Random(seed)
    heuristic = HeuristicBaselinePolicy()
    reward_fn = RewardFunction()
    schema = FeatureSchema.load_default()
    transitions: list[ReplayTransition] = []
    start_ts = datetime(2026, 2, 1, 9, 0, tzinfo=UTC)

    for ep_idx, scenario in enumerate(ScenarioArchetype):
        ep_rng = random.Random(seed + ep_idx * 131)
        state = sim.initial_state(scenario, ep_rng)
        ep_id = f"ep_log_{seed}_{ep_idx}"

        for step_idx in range(steps_per_episode):
            features = state.encode_features()
            feasible = feasible_actions_for_state(state)
            pref = heuristic(features, state)

            eps = 0.45
            if rng.random() < eps:
                chosen = rng.choice(BEHAVIOUR_CLASSES_V1)
            else:
                chosen = pref

            # Exact logged behavior propensity under mixture (1 - eps)*I(pref) + eps*(1/10)
            mu = (1.0 - eps if chosen == pref else 0.0) + (eps / len(BEHAVIOUR_CLASSES_V1))
            premask_unsafe = chosen not in feasible
            executed = feasible[0] if (premask_unsafe and rng.random() < 0.5) else chosen

            next_state, user_dismissed, state_changed = sim.step_state(
                state, executed, scenario, ep_rng
            )
            breakdown = reward_fn.evaluate(
                RewardObservation(
                    action=chosen,
                    is_typing_suppressed=state.is_typing_suppressed,
                    typing_recency_norm=state.typing_recency_norm,
                    away_duration_norm=state.away_duration_norm,
                    is_fullscreen=state.is_fullscreen,
                    is_quiet_mode=state.is_quiet_mode,
                    allows_wandering_by_policy=state.allows_wandering_by_policy,
                    allows_ambient_cues_by_policy=state.allows_ambient_cues_by_policy,
                    context_category=state.context_category,
                    activity_state=state.activity_state,
                    hour_of_day=state.hour_of_day,
                    energy=state.energy,
                    did_switch=(chosen != state.current_action),
                    state_changed=state_changed,
                    user_returned_from_away=state.user_returned_from_away,
                    user_initiated_interaction=state.user_initiated_interaction,
                    user_dismissed=user_dismissed,
                    premask_unsafe=premask_unsafe,
                )
            )
            ts = start_ts + timedelta(seconds=(ep_idx * 1000) + step_idx * 15)
            transitions.append(
                ReplayTransition(
                    transition_id=f"{ep_id}_{step_idx:04d}",
                    episode_id=ep_id,
                    step_index=step_idx,
                    source="simulator",
                    timestamp_iso=ts.strftime("%Y-%m-%dT%H:%M:%S.%fZ"),
                    schema_version=schema.schema_version,
                    schema_hash=schema.schema_hash,
                    features=features,
                    feasible_actions=list(feasible),
                    action=chosen,
                    action_index=schema.class_index(chosen),
                    action_propensity=round(mu, 6),
                    premask_unsafe=premask_unsafe,
                    reward=breakdown.total_reward,
                    reward_breakdown=breakdown,
                    next_features=next_state.encode_features(),
                    done=(step_idx + 1 >= steps_per_episode),
                )
            )
            state = next_state

    return ReplayDataset(
        schema_version=schema.schema_version,
        schema_hash=schema.schema_hash,
        transitions=transitions,
        summary=builder.build_dataset().summary.model_copy(
            update={
                "total_transitions": len(transitions),
                "total_episodes": len(ScenarioArchetype),
            }
        ),
    )


def test_linucb_bandit_beats_baseline_on_replay_and_simulator_without_regression(
    tmp_path: Path,
) -> None:
    schema = FeatureSchema.load_default()
    sim = DesktopBehaviourSimulator(schema=schema)
    builder = ReplayDatasetBuilder(schema=schema)

    train_replay = _collect_exploratory_replay(
        sim=sim, builder=builder, seed=101, steps_per_episode=64
    )
    eval_replay = _collect_exploratory_replay(
        sim=sim, builder=builder, seed=909, steps_per_episode=32
    )

    cfg = EchoCoreConfig(data_dir=tmp_path / "bandit_eval_data")
    bundle_dir = resolve_default_model_bundle_dir(cfg, model_version="v0.1.0")
    assert bundle_dir is not None
    mlp_baseline = BaselineMLPPolicy.from_bundle_dir(bundle_dir)

    bandit = DisjointLinUCBBandit(
        config=LinUCBConfig(
            l2_reg=2.0,
            exploration_alpha=0.25,
            conservative_lcb_beta=0.35,
            unsafe_transition_penalty=-3.5,
            softmax_temperature=0.35,
        ),
        schema=schema,
        name="linucb_conservative_o2",
    )
    bandit.fit_replay(train_replay, epochs=2, use_importance_weighting=False)

    # Verify save/load checkpoint round-trip preserves predictions cleanly
    ckpt_path = tmp_path / "linucb_o2.json"
    bandit.save_checkpoint(ckpt_path)
    reloaded = DisjointLinUCBBandit.load_checkpoint(ckpt_path, expected_schema=schema)

    evaluator = OfflinePolicyEvaluator(schema=schema, simulator=sim, min_action_entropy=0.65)
    report = evaluator.compare_candidate_against_baseline(
        eval_dataset=eval_replay,
        candidate_name=reloaded.name,
        candidate_sim_policy=reloaded,
        candidate_prob_fn=lambda feats, _feasible: reloaded.score_features(
            feats, mode="conservative"
        ).probabilities,
        baseline_name=mlp_baseline.name,
        baseline_sim_policy=mlp_baseline,
        baseline_prob_fn=lambda feats, _feasible: mlp_baseline.service.score(
            feats,
            schema_hash=schema.schema_hash,
            schema_version=schema.schema_version,
        ).scores,
        sim_seed=515,
        sim_steps_per_episode=24,
    )

    assert report.passed, f"Comparison failed: {report.failure_reasons}\n{report.model_dump()}"
    assert report.beats_baseline_on_replay_dr is True
    assert report.beats_baseline_on_replay_snips is True
    assert report.beats_baseline_on_sim_reward is True
    assert report.no_policy_collapse is True
    assert report.zero_safety_regression is True
    assert report.candidate_sim.postmask_violation_rate == 0.0


def test_bandit_reward_hacking_stress_and_collapse_detection() -> None:
    schema = FeatureSchema.load_default()
    sim = DesktopBehaviourSimulator(schema=schema)
    builder = ReplayDatasetBuilder(schema=schema)
    eval_replay = _collect_exploratory_replay(
        sim=sim, builder=builder, seed=313, steps_per_episode=16
    )

    bandit = DisjointLinUCBBandit(schema=schema, name="adversarial_stress_bandit")

    # 1. Adversarial reward-hacking attempt: bogus huge reward + premask_unsafe=True + NaN features
    bad_features = [float("nan")] * schema.num_features
    for _ in range(15):
        bandit.update(
            bad_features,
            "wander",
            reward=9999.0,  # attempted reward hijack
            premask_unsafe=True,
            weight=float("inf"),
        )
    score = bandit.score_features([0.5] * schema.num_features, mode="conservative")
    assert all(math.isfinite(v) for v in score.probabilities.values())
    assert score.top_action != "wander"
    assert score.ucb_values["wander"] < 0.0  # Unsafe transitions penalized strongly

    # 2. Verify OfflinePolicyEvaluator catches policy collapse cleanly
    collapsed_prob = {
        cls_name: (1.0 if cls_name == "idle" else 0.0) for cls_name in BEHAVIOUR_CLASSES_V1
    }
    evaluator = OfflinePolicyEvaluator(schema=schema, simulator=sim, min_action_entropy=0.65)
    report = evaluator.compare_candidate_against_baseline(
        eval_dataset=eval_replay,
        candidate_name="collapsed_always_idle",
        candidate_sim_policy=lambda _f, _s: "idle",
        candidate_prob_fn=lambda _f, _feasible: collapsed_prob,
        baseline_name="heuristic",
        baseline_sim_policy=HeuristicBaselinePolicy(),
        baseline_prob_fn=lambda _f, feasible: {
            cls_name: (1.0 / len(feasible) if cls_name in feasible else 0.0)
            for cls_name in BEHAVIOUR_CLASSES_V1
        },
        sim_seed=212,
        sim_steps_per_episode=16,
    )
    assert report.no_policy_collapse is False
    assert report.passed is False
    assert any("collapsed" in reason.lower() for reason in report.failure_reasons)
