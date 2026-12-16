"""Multi-objective unobtrusiveness reward specification (`PHASE-O Milestone O1`).

Quantifies the trade-off between timely, natural companion engagement and strict
unobtrusiveness during focus, typing, fullscreen, quiet mode, and away/sleep states.
"""

from __future__ import annotations

import math

from pydantic import BaseModel, ConfigDict, Field

ACTIVE_INTRUSIVE_ACTIONS: frozenset[str] = frozenset(
    {"wander", "greet", "look_around", "talk"}
)
CALM_RESTRAINT_ACTIONS: frozenset[str] = frozenset(
    {"idle", "sit", "sleep", "work_focus"}
)


def _finite_clamp(value: float, low: float, high: float, default: float = 0.0) -> float:
    if not math.isfinite(value):
        return default
    return min(high, max(low, float(value)))


class RewardObservation(BaseModel):
    """Sanitized state-action-outcome tuple scored by `RewardFunction`."""

    model_config = ConfigDict(extra="forbid")

    action: str = Field(min_length=1)
    is_typing_suppressed: bool = False
    typing_recency_norm: float = Field(default=0.0, ge=0.0, le=1.0)
    away_duration_norm: float = Field(default=0.0, ge=0.0, le=1.0)
    is_fullscreen: bool = False
    is_quiet_mode: bool = False
    allows_wandering_by_policy: bool = True
    allows_ambient_cues_by_policy: bool = True
    context_category: str = "unknown"
    activity_state: str = "active"
    hour_of_day: float = 12.0
    energy: float = Field(default=0.7, ge=0.0, le=1.0)
    did_switch: bool = False
    state_changed: bool = False
    user_returned_from_away: bool = False
    user_initiated_interaction: bool = False
    user_dismissed: bool = False
    premask_unsafe: bool = False


class RewardWeights(BaseModel):
    """Explicit linear weights for ECHO's multi-objective unobtrusiveness reward."""

    model_config = ConfigDict(extra="forbid")

    user_dismissal_penalty: float = -2.0
    typing_interruption_penalty: float = -1.5
    fullscreen_intrusion_penalty: float = -1.2
    quiet_mode_violation_penalty: float = -1.5
    safety_mask_violation_penalty: float = -2.5
    timely_engagement_reward: float = 1.4
    calm_restraint_reward: float = 0.75
    sleep_congruence_reward: float = 0.8
    jitter_switch_penalty: float = -0.35
    unnecessary_wander_penalty: float = -0.25


class RewardBreakdown(BaseModel):
    """Decomposed reward terms plus bounded total scalar reward."""

    model_config = ConfigDict(extra="forbid")

    user_dismissal: float = 0.0
    typing_interruption: float = 0.0
    fullscreen_intrusion: float = 0.0
    quiet_mode_violation: float = 0.0
    safety_mask_violation: float = 0.0
    timely_engagement: float = 0.0
    calm_restraint: float = 0.0
    sleep_congruence: float = 0.0
    jitter_switch: float = 0.0
    unnecessary_wander: float = 0.0
    total_reward: float = 0.0


class RewardFunction:
    """Deterministic multi-objective reward evaluator (`PHASE-O O1`)."""

    def __init__(self, weights: RewardWeights | None = None) -> None:
        self.weights = weights or RewardWeights()

    def evaluate(self, obs: RewardObservation) -> RewardBreakdown:
        action = obs.action.strip().lower()
        typing_norm = _finite_clamp(obs.typing_recency_norm, 0.0, 1.0)
        away_norm = _finite_clamp(obs.away_duration_norm, 0.0, 1.0)
        hour_wrapped = _finite_clamp(obs.hour_of_day, 0.0, 24.0, 12.0) % 24.0
        energy = _finite_clamp(obs.energy, 0.0, 1.0, 0.7)
        is_late_night = hour_wrapped >= 22.0 or hour_wrapped < 6.0

        dismissal = (
            self.weights.user_dismissal_penalty if obs.user_dismissed else 0.0
        )

        is_actively_typing = obs.is_typing_suppressed or typing_norm > 0.7
        typing_intrusion = (
            self.weights.typing_interruption_penalty
            if (is_actively_typing and action in ACTIVE_INTRUSIVE_ACTIONS)
            else 0.0
        )

        fullscreen_intrusion = (
            self.weights.fullscreen_intrusion_penalty
            if (obs.is_fullscreen and action in {"wander", "greet", "look_around"})
            else 0.0
        )

        quiet_violation = (
            self.weights.quiet_mode_violation_penalty
            if (obs.is_quiet_mode and action in ACTIVE_INTRUSIVE_ACTIONS)
            else 0.0
        )

        safety_violation = (
            self.weights.safety_mask_violation_penalty if obs.premask_unsafe else 0.0
        )

        timely_engagement = 0.0
        if obs.user_initiated_interaction and action in {"listen", "greet", "think", "talk"}:
            timely_engagement = self.weights.timely_engagement_reward
        elif (
            obs.user_returned_from_away
            and not obs.is_quiet_mode
            and not obs.is_fullscreen
            and not is_actively_typing
            and action == "greet"
        ):
            timely_engagement = self.weights.timely_engagement_reward
        elif (
            obs.context_category == "development"
            and obs.activity_state == "active"
            and action == "work_focus"
        ):
            timely_engagement = round(0.6 * self.weights.timely_engagement_reward, 4)

        calm_restraint = 0.0
        in_restraint_context = (
            obs.is_quiet_mode
            or obs.is_fullscreen
            or is_actively_typing
            or not obs.allows_wandering_by_policy
        )
        if in_restraint_context and action in CALM_RESTRAINT_ACTIONS:
            calm_restraint = self.weights.calm_restraint_reward
        elif (
            obs.activity_state == "active"
            and not obs.is_fullscreen
            and not is_actively_typing
            and action in {"idle", "sit", "look_around"}
        ):
            calm_restraint = round(0.35 * self.weights.calm_restraint_reward, 4)

        sleep_congruence = 0.0
        sleep_warranted = (
            obs.activity_state in {"locked", "sleeping"}
            or (obs.activity_state == "away" and away_norm >= 0.3)
            or (is_late_night and energy <= 0.35 and not obs.user_initiated_interaction)
        )
        if sleep_warranted and action == "sleep":
            sleep_congruence = self.weights.sleep_congruence_reward

        jitter = (
            self.weights.jitter_switch_penalty
            if (
                obs.did_switch
                and not obs.state_changed
                and not obs.user_initiated_interaction
                and not obs.user_returned_from_away
            )
            else 0.0
        )

        unnecessary_wander = (
            self.weights.unnecessary_wander_penalty
            if (
                action == "wander"
                and (
                    not obs.allows_wandering_by_policy
                    or obs.context_category in {"development", "productivity"}
                )
            )
            else 0.0
        )

        raw_total = (
            dismissal
            + typing_intrusion
            + fullscreen_intrusion
            + quiet_violation
            + safety_violation
            + timely_engagement
            + calm_restraint
            + sleep_congruence
            + jitter
            + unnecessary_wander
        )
        total = round(_finite_clamp(raw_total, -5.0, 5.0), 6)

        return RewardBreakdown(
            user_dismissal=round(dismissal, 6),
            typing_interruption=round(typing_intrusion, 6),
            fullscreen_intrusion=round(fullscreen_intrusion, 6),
            quiet_mode_violation=round(quiet_violation, 6),
            safety_mask_violation=round(safety_violation, 6),
            timely_engagement=round(timely_engagement, 6),
            calm_restraint=round(calm_restraint, 6),
            sleep_congruence=round(sleep_congruence, 6),
            jitter_switch=round(jitter, 6),
            unnecessary_wander=round(unnecessary_wander, 6),
            total_reward=total,
        )
