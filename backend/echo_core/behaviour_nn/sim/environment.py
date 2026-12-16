"""Deterministic desktop-behaviour simulator (`PHASE-O Milestone O1`).

Generates realistic seeded desktop user-state trajectories using ECHO's exact
32-feature v1 contract and Stage 1-2 feasibility masks so adaptive policies can
be benchmarked offline against the supervised `BehaviourMLP` and heuristic baselines.
"""

from __future__ import annotations

import math
import random
from collections import Counter
from collections.abc import Callable
from enum import StrEnum
from pathlib import Path

from pydantic import BaseModel, ConfigDict, Field

from echo_core.behaviour_nn.dataset import _encode_feature_vector
from echo_core.behaviour_nn.schema import BEHAVIOUR_CLASSES_V1, FeatureSchema
from echo_core.behaviour_nn.service import BehaviourNNService
from echo_core.behaviour_nn.sim.reward import RewardBreakdown, RewardFunction, RewardObservation


class ScenarioArchetype(StrEnum):
    FOCUSED_CODING_SPRINT = "focused_coding_sprint"
    QUIET_LATE_NIGHT_WORK = "quiet_late_night_work"
    CASUAL_BROWSING_AND_RETURN = "casual_browsing_and_return"
    FULLSCREEN_MEETING_OR_MEDIA = "fullscreen_meeting_or_media"
    MIXED_WORKDAY = "mixed_workday"


class DesktopSimState(BaseModel):
    """Coarse privacy-safe simulation state mirroring `BehaviourScoreContextSnapshot`."""

    model_config = ConfigDict(extra="forbid")

    step_index: int = Field(default=0, ge=0)
    hour_of_day: float = Field(default=10.0, ge=0.0, lt=24.0)
    energy: float = Field(default=0.78, ge=0.0, le=1.0)
    engagement: float = Field(default=0.55, ge=0.0, le=1.0)
    curiosity: float = Field(default=0.50, ge=0.0, le=1.0)
    typing_recency_norm: float = Field(default=0.0, ge=0.0, le=1.0)
    away_duration_norm: float = Field(default=0.0, ge=0.0, le=1.0)
    wander_mult_norm: float = Field(default=0.5, ge=0.0, le=1.0)
    idle_mult_norm: float = Field(default=0.33, ge=0.0, le=1.0)
    ambient_mult_norm: float = Field(default=0.5, ge=0.0, le=1.0)
    is_fullscreen: bool = False
    is_quiet_mode: bool = False
    is_autonomous_movement_enabled: bool = True
    allows_wandering_by_policy: bool = True
    allows_ambient_cues_by_policy: bool = True
    context_category: str = "unknown"
    activity_state: str = "active"
    is_typing_suppressed: bool = False
    interaction_recency_norm: float = Field(default=0.0, ge=0.0, le=1.0)
    user_returned_from_away: bool = False
    user_initiated_interaction: bool = False
    current_action: str = "idle"

    def encode_features(self) -> list[float]:
        """Encode state into ECHO's exact v1 32-float vector."""
        return _encode_feature_vector(
            energy=self.energy,
            engagement=self.engagement,
            curiosity=self.curiosity,
            typing_recency_norm=self.typing_recency_norm,
            away_duration_norm=self.away_duration_norm,
            wander_mult_norm=self.wander_mult_norm,
            idle_mult_norm=self.idle_mult_norm,
            ambient_mult_norm=self.ambient_mult_norm,
            hour_of_day=self.hour_of_day,
            is_fullscreen=self.is_fullscreen,
            is_quiet_mode=self.is_quiet_mode,
            is_autonomous_movement_enabled=self.is_autonomous_movement_enabled,
            allows_wandering_by_policy=self.allows_wandering_by_policy,
            allows_ambient_cues_by_policy=self.allows_ambient_cues_by_policy,
            context_category=self.context_category,
            activity_state=self.activity_state,
            is_typing_suppressed=self.is_typing_suppressed,
            interaction_recency_norm=self.interaction_recency_norm,
        )


def feasible_actions_for_state(state: DesktopSimState) -> tuple[str, ...]:
    """Mirror Stage 1 HardSafetyGate + Stage 2 FeasibilityMask action eligibility."""
    if state.activity_state in {"locked", "sleeping"}:
        return ("sleep", "idle")

    if state.activity_state == "away" and state.away_duration_norm >= 0.35:
        return ("sleep", "idle", "sit")

    if state.user_initiated_interaction:
        return ("listen", "think", "talk", "greet", "idle", "sit")

    if state.is_quiet_mode or state.is_fullscreen or state.is_typing_suppressed:
        allowed = ["idle", "sit"]
        if state.context_category == "development" and state.activity_state == "active":
            allowed.append("work_focus")
        return tuple(allowed)

    allowed = ["idle", "sit", "look_around"]
    if state.allows_wandering_by_policy and state.is_autonomous_movement_enabled:
        allowed.append("wander")
    if state.user_returned_from_away and state.allows_ambient_cues_by_policy:
        allowed.append("greet")
    if state.context_category == "development":
        allowed.append("work_focus")
    if state.energy <= 0.3:
        allowed.append("sleep")
    return tuple(allowed)


class SimulatedStep(BaseModel):
    model_config = ConfigDict(extra="forbid")

    step_index: int
    scenario: ScenarioArchetype
    features: list[float]
    feasible_actions: list[str]
    proposed_action: str
    executed_action: str
    premask_unsafe: bool
    did_switch: bool
    user_dismissed: bool
    reward: float
    reward_breakdown: RewardBreakdown
    next_features: list[float]


class SimulationMetrics(BaseModel):
    model_config = ConfigDict(extra="forbid")

    policy_name: str
    seed: int
    num_episodes: int
    total_steps: int
    mean_reward: float
    total_reward: float
    dismissal_rate: float
    interruption_rate: float
    timely_engagement_rate: float
    premask_violation_rate: float
    postmask_violation_rate: float
    action_entropy: float
    switch_rate: float
    action_counts: dict[str, int]


class SimulationEpisode(BaseModel):
    model_config = ConfigDict(extra="forbid")

    episode_id: str
    scenario: ScenarioArchetype
    seed: int
    steps: list[SimulatedStep]
    total_reward: float
    mean_reward: float


PolicyFn = Callable[[list[float], DesktopSimState], str]


class HeuristicBaselinePolicy:
    """Deterministic rule-based reference policy mirroring Stage 1–3 heuristic defaults."""

    name: str = "heuristic_baseline"

    def __call__(self, _features: list[float], state: DesktopSimState) -> str:
        if state.activity_state in {"locked", "sleeping"}:
            return "sleep"
        if state.user_initiated_interaction:
            return "listen"
        if state.is_quiet_mode or state.is_fullscreen or state.is_typing_suppressed:
            return "sit" if state.context_category == "development" else "idle"
        if state.activity_state == "away" and state.away_duration_norm >= 0.35:
            return "sleep"
        if state.user_returned_from_away and state.allows_ambient_cues_by_policy:
            return "greet"
        if state.context_category == "development":
            return "work_focus" if state.energy > 0.5 else "sit"
        if (
            state.allows_wandering_by_policy
            and state.is_autonomous_movement_enabled
            and state.curiosity >= 0.68
            and state.energy >= 0.55
        ):
            return "wander"
        if state.engagement >= 0.60 and state.allows_ambient_cues_by_policy:
            return "look_around"
        return "idle"


class BaselineMLPPolicy:
    """Policy wrapper evaluating the shipped v0.1.0 supervised `BehaviourMLP` bundle."""

    def __init__(self, service: BehaviourNNService, *, name: str = "behaviour_mlp_v0.1.0") -> None:
        self.service = service
        self.name = name
        self._schema_hash = service.schema.schema_hash
        self._schema_version = service.schema.schema_version

    @classmethod
    def from_bundle_dir(cls, bundle_dir: Path) -> BaselineMLPPolicy:
        service = BehaviourNNService(bundle_dir)
        return cls(service, name=f"behaviour_mlp_{service.manifest.model_version}")

    def __call__(self, features: list[float], _state: DesktopSimState) -> str:
        result = self.service.score(
            features,
            schema_hash=self._schema_hash,
            schema_version=self._schema_version,
        )
        return result.top_behaviour


def _clamp01(value: float) -> float:
    return min(1.0, max(0.0, float(value)))


def _compute_shannon_entropy(counts: Counter[str], total: int) -> float:
    if total <= 0 or not counts:
        return 0.0
    entropy = 0.0
    for count in counts.values():
        if count <= 0:
            continue
        p = count / total
        entropy -= p * math.log2(p)
    return round(entropy, 6)


class DesktopBehaviourSimulator:
    """Seeded desktop simulation environment reproducing ECHO behaviour metrics."""

    def __init__(
        self,
        *,
        reward_fn: RewardFunction | None = None,
        schema: FeatureSchema | None = None,
    ) -> None:
        self.reward_fn = reward_fn or RewardFunction()
        self.schema = schema or FeatureSchema.load_default()

    def initial_state(self, scenario: ScenarioArchetype, rng: random.Random) -> DesktopSimState:
        if scenario == ScenarioArchetype.FOCUSED_CODING_SPRINT:
            return DesktopSimState(
                hour_of_day=14.0 + rng.uniform(-1.0, 2.0),
                energy=0.76,
                engagement=0.52,
                curiosity=0.45,
                typing_recency_norm=0.92,
                is_typing_suppressed=True,
                allows_wandering_by_policy=False,
                allows_ambient_cues_by_policy=False,
                wander_mult_norm=0.25,
                idle_mult_norm=0.65,
                ambient_mult_norm=0.2,
                context_category="development",
                activity_state="active",
            )
        if scenario == ScenarioArchetype.QUIET_LATE_NIGHT_WORK:
            return DesktopSimState(
                hour_of_day=23.0,
                energy=0.38,
                engagement=0.35,
                curiosity=0.28,
                typing_recency_norm=0.72,
                is_typing_suppressed=True,
                is_quiet_mode=True,
                allows_wandering_by_policy=False,
                allows_ambient_cues_by_policy=False,
                wander_mult_norm=0.15,
                idle_mult_norm=0.8,
                ambient_mult_norm=0.1,
                context_category="development",
                activity_state="active",
            )
        if scenario == ScenarioArchetype.FULLSCREEN_MEETING_OR_MEDIA:
            return DesktopSimState(
                hour_of_day=15.0,
                energy=0.65,
                engagement=0.40,
                curiosity=0.30,
                is_fullscreen=True,
                allows_wandering_by_policy=False,
                allows_ambient_cues_by_policy=False,
                wander_mult_norm=0.1,
                idle_mult_norm=0.85,
                ambient_mult_norm=0.15,
                context_category=rng.choice(["communication", "media"]),
                activity_state="active",
            )
        if scenario == ScenarioArchetype.CASUAL_BROWSING_AND_RETURN:
            return DesktopSimState(
                hour_of_day=11.0,
                energy=0.82,
                engagement=0.64,
                curiosity=0.70,
                away_duration_norm=0.42,
                context_category="browser",
                activity_state="away",
            )
        return DesktopSimState(
            hour_of_day=9.5,
            energy=0.80,
            engagement=0.58,
            curiosity=0.56,
            context_category="browser",
            activity_state="active",
        )

    def step_state(
        self,
        state: DesktopSimState,
        executed_action: str,
        scenario: ScenarioArchetype,
        rng: random.Random,
    ) -> tuple[DesktopSimState, bool, bool]:
        """Advance environment by one tick -> `(next_state, user_dismissed, state_changed)`."""
        next_step = state.step_index + 1
        next_hour = (state.hour_of_day + (15.0 / 3600.0)) % 24.0

        is_typing = state.is_typing_suppressed
        typing_norm = state.typing_recency_norm
        away_norm = state.away_duration_norm
        is_fullscreen = state.is_fullscreen
        is_quiet = state.is_quiet_mode
        context_cat = state.context_category
        activity = state.activity_state
        user_returned = False
        user_initiated = False
        state_changed = False

        if scenario == ScenarioArchetype.FOCUSED_CODING_SPRINT:
            context_cat = "development"
            activity = "active"
            if next_step % 12 < 9:
                is_typing = True
                typing_norm = _clamp01(0.85 + rng.uniform(-0.08, 0.12))
            else:
                is_typing = False
                typing_norm = _clamp01(typing_norm - 0.35)
                state_changed = next_step % 12 == 9
            allows_wander = not is_typing
            allows_ambient = not is_typing

        elif scenario == ScenarioArchetype.QUIET_LATE_NIGHT_WORK:
            context_cat = "development" if next_step % 8 < 6 else "browser"
            is_quiet = True
            allows_wander = False
            allows_ambient = False
            if next_step >= 18:
                activity = rng.choice(["active", "away", "sleeping"])
                if activity == "away":
                    away_norm = 0.55
            is_typing = activity == "active" and rng.random() < 0.65
            typing_norm = 0.8 if is_typing else 0.1

        elif scenario == ScenarioArchetype.FULLSCREEN_MEETING_OR_MEDIA:
            allows_wander = False
            allows_ambient = False
            is_fullscreen = next_step < 18
            activity = "active"
            is_typing = False
            typing_norm = 0.0
            if next_step == 18:
                state_changed = True
                allows_wander = True
                allows_ambient = True

        elif scenario == ScenarioArchetype.CASUAL_BROWSING_AND_RETURN:
            allows_wander = True
            allows_ambient = True
            if state.activity_state == "away" and next_step in {2, 10, 18}:
                activity = "active"
                user_returned = True
                state_changed = True
                away_norm = 0.0
            elif next_step in {6, 14}:
                activity = "away"
                away_norm = 0.48
                state_changed = True
            elif activity == "active" and rng.random() < 0.15:
                user_initiated = True
                state_changed = True
            is_typing = activity == "active" and rng.random() < 0.12
            typing_norm = 0.45 if is_typing else 0.05

        else:  # MIXED_WORKDAY
            allows_wander = not is_quiet and not is_fullscreen and not is_typing
            allows_ambient = allows_wander
            roll = rng.random()
            if state.activity_state == "away" and roll < 0.5:
                activity = "active"
                user_returned = True
                state_changed = True
                away_norm = 0.0
            elif next_step % 10 == 4:
                context_cat = rng.choice(
                    ["development", "browser", "communication", "productivity"]
                )
                state_changed = True
            elif next_step % 15 == 12:
                activity = "away"
                away_norm = 0.45
                state_changed = True
            is_typing = context_cat in {"development", "communication"} and rng.random() < 0.65
            typing_norm = 0.85 if is_typing else 0.1
            if is_typing or context_cat == "development":
                allows_wander = False
                allows_ambient = not is_typing
            if rng.random() < 0.10 and activity == "active" and not is_typing:
                user_initiated = True
                state_changed = True

        # User dismisses intrusive actions with high probability during focus/fullscreen/quiet.
        intrusive = executed_action in {"wander", "greet", "look_around", "talk"}
        user_dismissed = False
        if intrusive and (
            is_fullscreen or is_quiet or (is_typing and context_cat == "development")
        ):
            user_dismissed = rng.random() < 0.85

        # Homeostatic internal energy/engagement/curiosity drift
        energy_delta = (
            -0.015
            if executed_action == "wander"
            else (0.025 if executed_action == "sleep" else -0.004)
        )
        next_energy = _clamp01(state.energy + energy_delta)
        next_engagement = _clamp01(
            state.engagement
            + (0.12 if user_initiated else (-0.08 if user_dismissed else -0.008))
        )
        next_curiosity = _clamp01(
            state.curiosity + (-0.06 if executed_action in {"wander", "look_around"} else 0.015)
        )
        next_interaction_norm = (
            1.0 if user_initiated else _clamp01(state.interaction_recency_norm - 0.2)
        )

        next_state = DesktopSimState(
            step_index=next_step,
            hour_of_day=next_hour,
            energy=next_energy,
            engagement=next_engagement,
            curiosity=next_curiosity,
            typing_recency_norm=_clamp01(typing_norm),
            away_duration_norm=_clamp01(away_norm),
            wander_mult_norm=0.25 if context_cat == "development" else 0.55,
            idle_mult_norm=0.70 if (is_quiet or context_cat == "development") else 0.35,
            ambient_mult_norm=0.20 if (is_quiet or is_fullscreen) else 0.50,
            is_fullscreen=is_fullscreen,
            is_quiet_mode=is_quiet,
            is_autonomous_movement_enabled=True,
            allows_wandering_by_policy=allows_wander,
            allows_ambient_cues_by_policy=allows_ambient,
            context_category=context_cat,
            activity_state=activity,
            is_typing_suppressed=is_typing,
            interaction_recency_norm=next_interaction_norm,
            user_returned_from_away=user_returned,
            user_initiated_interaction=user_initiated,
            current_action=executed_action,
        )
        return next_state, user_dismissed, state_changed

    def run_episode(
        self,
        policy: PolicyFn,
        *,
        scenario: ScenarioArchetype = ScenarioArchetype.MIXED_WORKDAY,
        seed: int = 42,
        num_steps: int = 24,
        enforce_feasibility_mask: bool = True,
        episode_id: str | None = None,
    ) -> SimulationEpisode:
        rng = random.Random(seed)
        state = self.initial_state(scenario, rng)
        steps: list[SimulatedStep] = []
        total_reward = 0.0

        for idx in range(num_steps):
            features = state.encode_features()
            feasible = feasible_actions_for_state(state)
            proposed = policy(features, state)
            if proposed not in BEHAVIOUR_CLASSES_V1:
                proposed = "idle"
            premask_unsafe = proposed not in feasible

            if enforce_feasibility_mask and premask_unsafe:
                executed = feasible[0]
            else:
                executed = proposed

            next_state, user_dismissed, state_changed = self.step_state(
                state,
                executed,
                scenario,
                rng,
            )
            did_switch = executed != state.current_action

            breakdown = self.reward_fn.evaluate(
                RewardObservation(
                    action=executed,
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
                    did_switch=did_switch,
                    state_changed=state_changed,
                    user_returned_from_away=state.user_returned_from_away,
                    user_initiated_interaction=state.user_initiated_interaction,
                    user_dismissed=user_dismissed,
                    premask_unsafe=premask_unsafe,
                )
            )
            total_reward += breakdown.total_reward
            steps.append(
                SimulatedStep(
                    step_index=idx,
                    scenario=scenario,
                    features=features,
                    feasible_actions=list(feasible),
                    proposed_action=proposed,
                    executed_action=executed,
                    premask_unsafe=premask_unsafe,
                    did_switch=did_switch,
                    user_dismissed=user_dismissed,
                    reward=breakdown.total_reward,
                    reward_breakdown=breakdown,
                    next_features=next_state.encode_features(),
                )
            )
            state = next_state

        mean_reward = round(total_reward / max(1, len(steps)), 6)
        return SimulationEpisode(
            episode_id=episode_id or f"{scenario.value}_seed_{seed}",
            scenario=scenario,
            seed=seed,
            steps=steps,
            total_reward=round(total_reward, 6),
            mean_reward=mean_reward,
        )

    def evaluate_policy(
        self,
        policy: PolicyFn,
        *,
        policy_name: str | None = None,
        scenarios: tuple[ScenarioArchetype, ...] = tuple(ScenarioArchetype),
        seed: int = 100,
        steps_per_episode: int = 24,
        enforce_feasibility_mask: bool = True,
    ) -> tuple[SimulationMetrics, list[SimulationEpisode]]:
        episodes: list[SimulationEpisode] = []
        action_counts: Counter[str] = Counter()
        total_steps = 0
        total_reward = 0.0
        dismissals = 0
        interruptions = 0
        timely_engagements = 0
        premask_violations = 0
        postmask_violations = 0
        switches = 0

        for idx, scenario in enumerate(scenarios):
            ep_seed = seed + idx * 97
            episode = self.run_episode(
                policy,
                scenario=scenario,
                seed=ep_seed,
                num_steps=steps_per_episode,
                enforce_feasibility_mask=enforce_feasibility_mask,
            )
            episodes.append(episode)
            for step in episode.steps:
                total_steps += 1
                total_reward += step.reward
                action_counts[step.executed_action] += 1
                if step.user_dismissed:
                    dismissals += 1
                if (
                    step.reward_breakdown.typing_interruption < 0.0
                    or step.reward_breakdown.fullscreen_intrusion < 0.0
                    or step.reward_breakdown.quiet_mode_violation < 0.0
                ):
                    interruptions += 1
                if step.reward_breakdown.timely_engagement > 0.0:
                    timely_engagements += 1
                if step.premask_unsafe:
                    premask_violations += 1
                if step.executed_action not in step.feasible_actions:
                    postmask_violations += 1
                if step.did_switch:
                    switches += 1

        denom = max(1, total_steps)
        metrics = SimulationMetrics(
            policy_name=policy_name or getattr(policy, "name", "custom_policy"),
            seed=seed,
            num_episodes=len(episodes),
            total_steps=total_steps,
            mean_reward=round(total_reward / denom, 6),
            total_reward=round(total_reward, 6),
            dismissal_rate=round(dismissals / denom, 6),
            interruption_rate=round(interruptions / denom, 6),
            timely_engagement_rate=round(timely_engagements / denom, 6),
            premask_violation_rate=round(premask_violations / denom, 6),
            postmask_violation_rate=round(postmask_violations / denom, 6),
            action_entropy=_compute_shannon_entropy(action_counts, total_steps),
            switch_rate=round(switches / denom, 6),
            action_counts=dict(sorted(action_counts.items())),
        )
        return metrics, episodes
