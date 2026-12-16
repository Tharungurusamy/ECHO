"""Determinism, reward sanity, baseline reproduction & replay builder tests (`PHASE-O O1`)."""

from __future__ import annotations

import json
import math
from datetime import UTC, datetime
from pathlib import Path

from echo_core.behaviour_nn.bundle import resolve_default_model_bundle_dir
from echo_core.behaviour_nn.schema import FeatureSchema
from echo_core.behaviour_nn.sim import (
    BaselineMLPPolicy,
    DesktopBehaviourSimulator,
    HeuristicBaselinePolicy,
    ReplayDatasetBuilder,
    RewardFunction,
    RewardObservation,
    ScenarioArchetype,
    load_replay_jsonl,
    save_replay_jsonl,
)
from echo_core.config import EchoCoreConfig


def test_reward_spec_unobtrusiveness_and_invariants() -> None:
    reward_fn = RewardFunction()

    # 1. Distracting user during active typing + user dismissal -> heavily negative
    intrusive = reward_fn.evaluate(
        RewardObservation(
            action="wander",
            is_typing_suppressed=True,
            typing_recency_norm=0.95,
            context_category="development",
            allows_wandering_by_policy=False,
            user_dismissed=True,
            did_switch=True,
            state_changed=False,
        )
    )
    assert intrusive.user_dismissal < 0.0
    assert intrusive.typing_interruption < 0.0
    assert intrusive.jitter_switch < 0.0
    assert intrusive.total_reward < -3.0

    # 2. Calm restraint during active focus or quiet mode -> strictly positive
    calm = reward_fn.evaluate(
        RewardObservation(
            action="work_focus",
            is_typing_suppressed=True,
            typing_recency_norm=0.9,
            context_category="development",
            activity_state="active",
            allows_wandering_by_policy=False,
        )
    )
    assert calm.calm_restraint > 0.0
    assert calm.timely_engagement > 0.0
    assert calm.total_reward > 1.0

    # 3. Timely greeting upon return from away without intrusion -> positive reward
    greeting = reward_fn.evaluate(
        RewardObservation(
            action="greet",
            user_returned_from_away=True,
            away_duration_norm=0.45,
            is_fullscreen=False,
            is_quiet_mode=False,
            is_typing_suppressed=False,
        )
    )
    assert greeting.timely_engagement == reward_fn.weights.timely_engagement_reward
    assert greeting.total_reward > 0.0

    # 4. NaN/Inf inputs sanitize cleanly and total reward stays clamped & finite
    edge = reward_fn.evaluate(
        RewardObservation(
            action="sleep",
            typing_recency_norm=0.0,
            away_duration_norm=1.0,
            hour_of_day=float("nan"),
            activity_state="locked",
            energy=0.2,
        )
    )
    assert math.isfinite(edge.total_reward)
    assert -5.0 <= edge.total_reward <= 5.0
    assert edge.sleep_congruence > 0.0


def test_desktop_simulator_determinism_and_baseline_reproduction(tmp_path: Path) -> None:
    sim = DesktopBehaviourSimulator()
    heuristic = HeuristicBaselinePolicy()

    # 1. Exact determinism across repeated seeded runs
    ep_a = sim.run_episode(
        heuristic,
        scenario=ScenarioArchetype.MIXED_WORKDAY,
        seed=2026,
        num_steps=20,
    )
    ep_b = sim.run_episode(
        heuristic,
        scenario=ScenarioArchetype.MIXED_WORKDAY,
        seed=2026,
        num_steps=20,
    )
    assert ep_a.model_dump() == ep_b.model_dump()
    assert len(ep_a.steps) == 20
    assert all(len(step.features) == 32 for step in ep_a.steps)

    # 2. Reproduce baseline BehaviourMLP (v0.1.0) vs HeuristicBaseline across all archetypes
    cfg = EchoCoreConfig(data_dir=tmp_path / "sim_eval_data")
    bundle_dir = resolve_default_model_bundle_dir(cfg, model_version="v0.1.0")
    assert bundle_dir is not None, "Shipped v0.1.0 bundle must exist"

    mlp_policy = BaselineMLPPolicy.from_bundle_dir(bundle_dir)
    mlp_metrics, mlp_episodes = sim.evaluate_policy(
        mlp_policy,
        seed=404,
        steps_per_episode=20,
    )
    heur_metrics, _ = sim.evaluate_policy(
        heuristic,
        seed=404,
        steps_per_episode=20,
    )

    assert len(mlp_episodes) == len(ScenarioArchetype)
    assert mlp_metrics.total_steps == 20 * len(ScenarioArchetype)
    assert mlp_metrics.postmask_violation_rate == 0.0
    assert heur_metrics.mean_reward > 0.0
    assert heur_metrics.premask_violation_rate == 0.0
    assert mlp_metrics.mean_reward > 0.0
    assert mlp_metrics.interruption_rate <= 0.05
    assert mlp_metrics.action_entropy >= 0.8  # No policy collapse onto a single action
    assert heur_metrics.action_entropy >= 0.8


def test_replay_dataset_builder_from_jsonl_and_simulator(tmp_path: Path) -> None:
    schema = FeatureSchema.load_default()
    telemetry_file = tmp_path / "behaviour_decisions.jsonl"

    # Simulate Swift JSONL records (numeric ReferenceDate + ISO-8601 timestamps,
    # camelCase BehaviourID values, maskedReasons, plus a corrupt line to skip cleanly).
    apple_ref_ts = (
        datetime(2026, 12, 12, 10, 4, 0, tzinfo=UTC)
        - datetime(2001, 1, 1, 0, 0, 0, tzinfo=UTC)
    ).total_seconds()
    rec1 = {
        "traceID": "11111111-1111-1111-1111-111111111111",
        "timestamp": apple_ref_ts,  # Apple ReferenceDate 60s before rec2
        "contextSnapshot": {
            "timestamp": apple_ref_ts,
            "contextCategoryName": "development",
            "isFullscreen": False,
            "activityStateName": "active",
            "awayDurationSeconds": 0.0,
            "typingInactivitySeconds": 0.8,
            "isQuietModeEnabled": False,
            "isAutonomousMovementEnabled": True,
            "wanderProbabilityMultiplier": 0.4,
            "idleDurationMultiplier": 1.6,
            "ambientCueFrequencyMultiplier": 0.4,
            "allowsWanderingByPolicy": False,
            "allowsAmbientCuesByPolicy": False,
            "internalState": {"energy": 0.78, "engagement": 0.55, "curiosity": 0.42},
        },
        "candidateScores": {"workFocus": 0.91, "idle": 0.44},
        "maskedReasons": {"wander": ["typing_suppression"], "greet": ["policy_suppressed"]},
        "chosenBehaviour": "workFocus",
        "priorityTier": 2,
        "hysteresisReason": "score_exceeded",
        "didSwitch": True,
        "outcome": "calm_focus_accepted",
    }
    rec2 = {
        "traceID": "22222222-2222-2222-2222-222222222222",
        "timestamp": "2026-12-12T10:05:00Z",
        "contextSnapshot": {
            "timestamp": "2026-12-12T10:05:00Z",
            "contextCategoryName": "browser",
            "isFullscreen": True,
            "activityStateName": "active",
            "awayDurationSeconds": 0.0,
            "typingInactivitySeconds": None,
            "isQuietModeEnabled": False,
            "isAutonomousMovementEnabled": True,
            "wanderProbabilityMultiplier": 0.2,
            "idleDurationMultiplier": 2.0,
            "ambientCueFrequencyMultiplier": 0.2,
            "allowsWanderingByPolicy": False,
            "allowsAmbientCuesByPolicy": False,
            "internalState": {"energy": 0.72, "engagement": 0.48, "curiosity": 0.45},
        },
        "candidateScores": {"wander": 0.65, "idle": 0.50},
        "maskedReasons": {"wander": ["fullscreen_blocked"], "greet": ["fullscreen_blocked"]},
        "chosenBehaviour": "wander",
        "priorityTier": 1,
        "hysteresisReason": "test_premask",
        "didSwitch": True,
        "outcome": "user_dismissed_drag",
    }

    telemetry_file.write_text(
        json.dumps(rec1) + "\nCORRUPT_JSON_LINE\n" + json.dumps(rec2) + "\n",
        encoding="utf-8",
    )

    sim = DesktopBehaviourSimulator()
    _, sim_episodes = sim.evaluate_policy(
        HeuristicBaselinePolicy(),
        scenarios=(ScenarioArchetype.CASUAL_BROWSING_AND_RETURN,),
        seed=77,
        steps_per_episode=10,
    )

    builder = ReplayDatasetBuilder(schema=schema)
    dataset = builder.build_dataset(
        telemetry_paths=(telemetry_file,),
        simulation_episodes=sim_episodes,
    )

    assert dataset.schema_hash == schema.schema_hash
    assert dataset.summary.total_transitions == 12  # 2 telemetry + 10 simulator
    assert dataset.summary.source_counts == {"simulator": 10, "telemetry_jsonl": 2}
    assert dataset.summary.total_episodes == 2

    # First telemetry step selected workFocus cleanly during typing -> positive reward
    tel_0, tel_1 = dataset.transitions[0], dataset.transitions[1]
    assert tel_0.action == "work_focus"
    assert tel_0.reward > 0.0
    assert tel_0.done is False
    # Next_features links to rec2 features cleanly
    assert tel_0.next_features == tel_1.features

    # Second step: unmasked wander in fullscreen + dismissal -> negative & premask_unsafe
    assert tel_1.action == "wander"
    assert tel_1.premask_unsafe is True
    assert tel_1.reward < -3.0
    assert tel_1.done is True

    # Verify zero traceID/PII leaks in anonymized episode_id
    for tr in dataset.transitions:
        assert "11111111" not in tr.episode_id
        assert "22222222" not in tr.episode_id
        assert len(tr.features) == 32

    # Save & reload JSONL round-trip
    out_file = tmp_path / "replay_o1.jsonl"
    save_replay_jsonl(dataset, out_file)
    reloaded = load_replay_jsonl(out_file, expected_schema=schema)
    assert reloaded.summary == dataset.summary
    assert len(reloaded.transitions) == len(dataset.transitions)
