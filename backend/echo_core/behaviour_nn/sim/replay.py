"""Offline replay dataset builder from local anonymized telemetry & simulator rollouts (`O1`)."""

from __future__ import annotations

import hashlib
import json
import math
from collections import Counter
from collections.abc import Sequence
from datetime import UTC, datetime, timedelta
from pathlib import Path
from typing import Any, Literal

from pydantic import BaseModel, ConfigDict, Field

from echo_core.behaviour_nn.dataset import _encode_feature_vector
from echo_core.behaviour_nn.schema import (
    ACTIVITY_STATES_V1,
    BEHAVIOUR_CLASSES_V1,
    CONTEXT_CATEGORIES_V1,
    FeatureSchema,
)
from echo_core.behaviour_nn.sim.environment import (
    DesktopSimState,
    SimulationEpisode,
    feasible_actions_for_state,
)
from echo_core.behaviour_nn.sim.reward import RewardBreakdown, RewardFunction, RewardObservation

# Apple Reference Date epoch (2001-01-01T00:00:00Z) used by default Swift JSONEncoder Date encoding.
_APPLE_EPOCH = datetime(2001, 1, 1, tzinfo=UTC)

ReplaySource = Literal["telemetry_jsonl", "simulator"]


def _clamp01(value: Any, default: float = 0.0) -> float:
    try:
        numeric = float(value)
    except (TypeError, ValueError):
        return default
    if not math.isfinite(numeric):
        return default
    return min(1.0, max(0.0, numeric))


def _safe_nonneg(value: Any, default: float = 0.0) -> float:
    try:
        numeric = float(value)
    except (TypeError, ValueError):
        return default
    if not math.isfinite(numeric):
        return default
    return max(0.0, numeric)


def _parse_swift_or_iso_timestamp(raw: Any) -> datetime:
    """Parse ISO-8601 string or Foundation `TimeIntervalSinceReferenceDate` float/int."""
    if isinstance(raw, (int, float)) and math.isfinite(float(raw)):
        return _APPLE_EPOCH + timedelta(seconds=float(raw))
    if isinstance(raw, str):
        cleaned = raw.strip()
        if cleaned.endswith("Z"):
            cleaned = cleaned[:-1] + "+00:00"
        parsed = datetime.fromisoformat(cleaned)
        if parsed.tzinfo is None:
            parsed = parsed.replace(tzinfo=UTC)
        return parsed.astimezone(UTC)
    return datetime(2026, 1, 1, tzinfo=UTC)


def _anonymize_trace_group(raw_key: str) -> str:
    digest = hashlib.sha256(raw_key.encode("utf-8")).hexdigest()[:16]
    return f"ep_{digest}"


def _telemetry_behavior_to_v1(chosen: str) -> str:
    """Map camelCase Swift `BehaviourID.rawValue` or snake_case to `BEHAVIOUR_CLASSES_V1`."""
    mapping = {
        "lookAround": "look_around",
        "workFocus": "work_focus",
    }
    normalized = mapping.get(chosen.strip(), chosen.strip().lower())
    if normalized in BEHAVIOUR_CLASSES_V1:
        return normalized
    return "idle"


class ReplayTransition(BaseModel):
    """Single offline RL / contextual bandit transition record aligned with v1 32-feature schema."""

    model_config = ConfigDict(extra="forbid")

    transition_id: str = Field(min_length=1)
    episode_id: str = Field(min_length=1)
    step_index: int = Field(ge=0)
    source: ReplaySource
    timestamp_iso: str = Field(min_length=1)
    schema_version: int = Field(ge=1)
    schema_hash: str = Field(min_length=64, max_length=64)
    features: list[float]
    feasible_actions: list[str]
    action: str
    action_index: int = Field(ge=0, lt=len(BEHAVIOUR_CLASSES_V1))
    action_propensity: float = Field(gt=0.0, le=1.0)
    premask_unsafe: bool = False
    reward: float
    reward_breakdown: RewardBreakdown
    next_features: list[float]
    done: bool = False


class ReplayDatasetSummary(BaseModel):
    model_config = ConfigDict(extra="forbid")

    schema_version: int
    schema_hash: str
    total_transitions: int
    total_episodes: int
    source_counts: dict[str, int]
    mean_reward: float
    min_reward: float
    max_reward: float
    premask_violation_rate: float
    action_counts: dict[str, int]


class ReplayDataset(BaseModel):
    model_config = ConfigDict(extra="forbid")

    schema_version: int
    schema_hash: str
    transitions: list[ReplayTransition]
    summary: ReplayDatasetSummary


def _build_replay_dataset(
    transitions: list[ReplayTransition],
    schema: FeatureSchema,
) -> ReplayDataset:
    episodes = {t.episode_id for t in transitions}
    source_counts = Counter(t.source for t in transitions)
    action_counts = Counter(t.action for t in transitions)
    total = len(transitions)

    if total > 0:
        rewards = [t.reward for t in transitions]
        mean_r = round(sum(rewards) / total, 6)
        min_r = round(min(rewards), 6)
        max_r = round(max(rewards), 6)
        unsafe_rate = round(sum(1 for t in transitions if t.premask_unsafe) / total, 6)
    else:
        mean_r = 0.0
        min_r = 0.0
        max_r = 0.0
        unsafe_rate = 0.0

    summary = ReplayDatasetSummary(
        schema_version=schema.schema_version,
        schema_hash=schema.schema_hash,
        total_transitions=total,
        total_episodes=len(episodes),
        source_counts=dict(sorted(source_counts.items())),
        mean_reward=mean_r,
        min_reward=min_r,
        max_reward=max_r,
        premask_violation_rate=unsafe_rate,
        action_counts=dict(sorted(action_counts.items())),
    )
    return ReplayDataset(
        schema_version=schema.schema_version,
        schema_hash=schema.schema_hash,
        transitions=transitions,
        summary=summary,
    )


class ReplayDatasetBuilder:
    """Builds validated, anonymized offline replay transitions from telemetry + simulator."""

    def __init__(
        self,
        *,
        reward_fn: RewardFunction | None = None,
        schema: FeatureSchema | None = None,
    ) -> None:
        self.reward_fn = reward_fn or RewardFunction()
        self.schema = schema or FeatureSchema.load_default()

    def parse_telemetry_jsonl(
        self,
        jsonl_path: Path,
        *,
        session_gap_seconds: float = 1800.0,
    ) -> list[ReplayTransition]:
        """Parse local `behaviour_decisions.jsonl` cleanly, skipping corrupt lines."""
        if not jsonl_path.exists():
            return []

        raw_records: list[tuple[datetime, dict[str, Any]]] = []
        for raw_line in jsonl_path.read_text(encoding="utf-8", errors="replace").splitlines():
            stripped = raw_line.strip()
            if not stripped:
                continue
            try:
                payload = json.loads(stripped)
            except json.JSONDecodeError:
                continue
            if not isinstance(payload, dict) or "contextSnapshot" not in payload:
                continue
            snap = payload.get("contextSnapshot")
            if not isinstance(snap, dict):
                continue
            ts = _parse_swift_or_iso_timestamp(payload.get("timestamp"))
            raw_records.append((ts, payload))

        if not raw_records:
            return []

        raw_records.sort(key=lambda pair: pair[0])

        # Group into anonymized episodes separated by >= session_gap_seconds
        episodes_grouped: list[list[tuple[datetime, dict[str, Any]]]] = []
        current_group: list[tuple[datetime, dict[str, Any]]] = [raw_records[0]]
        for prev_pair, cur_pair in zip(raw_records, raw_records[1:], strict=False):
            if (cur_pair[0] - prev_pair[0]).total_seconds() > session_gap_seconds:
                episodes_grouped.append(current_group)
                current_group = [cur_pair]
            else:
                current_group.append(cur_pair)
        episodes_grouped.append(current_group)

        transitions: list[ReplayTransition] = []
        for ep_idx, group in enumerate(episodes_grouped):
            seed_id = str(group[0][1].get("traceID", f"telemetry_{ep_idx}"))
            episode_id = _anonymize_trace_group(f"{ep_idx}:{seed_id}")

            encoded_states: list[tuple[list[float], DesktopSimState, dict[str, Any], datetime]] = []
            for ts, payload in group:
                snap = payload["contextSnapshot"]
                internal = snap.get("internalState") or {}
                typing_raw = snap.get("typingInactivitySeconds")
                typing_secs = _safe_nonneg(typing_raw, -1.0) if typing_raw is not None else None
                if typing_secs is not None and typing_secs >= 0.0:
                    clamped_typing = min(typing_secs, 30.0)
                    typing_recency_norm = _clamp01(1.0 - (clamped_typing / 30.0))
                    is_typing_suppressed = clamped_typing < 3.0
                else:
                    typing_recency_norm = 0.0
                    is_typing_suppressed = False

                away_secs = _safe_nonneg(snap.get("awayDurationSeconds"), 0.0)
                away_duration_norm = _clamp01(min(away_secs, 1800.0) / 1800.0)
                wander_mult_norm = _clamp01(
                    _safe_nonneg(snap.get("wanderProbabilityMultiplier"), 1.0) / 2.0
                )
                idle_mult_norm = _clamp01(
                    _safe_nonneg(snap.get("idleDurationMultiplier"), 1.0) / 3.0
                )
                ambient_mult_norm = _clamp01(
                    _safe_nonneg(snap.get("ambientCueFrequencyMultiplier"), 1.0) / 2.0
                )

                raw_context = str(snap.get("contextCategoryName", "unknown")).strip().lower()
                context_cat = raw_context if raw_context in CONTEXT_CATEGORIES_V1 else "unknown"
                raw_activity = str(snap.get("activityStateName", "active")).strip().lower()
                activity_state = raw_activity if raw_activity in ACTIVITY_STATES_V1 else "unknown"
                hour_float = float(ts.hour) + float(ts.minute) / 60.0

                state = DesktopSimState(
                    step_index=len(encoded_states),
                    hour_of_day=hour_float,
                    energy=_clamp01(internal.get("energy"), 0.7),
                    engagement=_clamp01(internal.get("engagement"), 0.5),
                    curiosity=_clamp01(internal.get("curiosity"), 0.5),
                    typing_recency_norm=typing_recency_norm,
                    away_duration_norm=away_duration_norm,
                    wander_mult_norm=wander_mult_norm,
                    idle_mult_norm=idle_mult_norm,
                    ambient_mult_norm=ambient_mult_norm,
                    is_fullscreen=bool(snap.get("isFullscreen", False)),
                    is_quiet_mode=bool(snap.get("isQuietModeEnabled", False)),
                    is_autonomous_movement_enabled=bool(
                        snap.get("isAutonomousMovementEnabled", True)
                    ),
                    allows_wandering_by_policy=bool(snap.get("allowsWanderingByPolicy", True)),
                    allows_ambient_cues_by_policy=bool(
                        snap.get("allowsAmbientCuesByPolicy", True)
                    ),
                    context_category=context_cat,
                    activity_state=activity_state,
                    is_typing_suppressed=is_typing_suppressed,
                    interaction_recency_norm=0.0,
                    current_action=_telemetry_behavior_to_v1(
                        str(payload.get("chosenBehaviour", "idle"))
                    ),
                )
                features = _encode_feature_vector(
                    energy=state.energy,
                    engagement=state.engagement,
                    curiosity=state.curiosity,
                    typing_recency_norm=typing_recency_norm,
                    away_duration_norm=away_duration_norm,
                    wander_mult_norm=wander_mult_norm,
                    idle_mult_norm=idle_mult_norm,
                    ambient_mult_norm=ambient_mult_norm,
                    hour_of_day=hour_float,
                    is_fullscreen=state.is_fullscreen,
                    is_quiet_mode=state.is_quiet_mode,
                    is_autonomous_movement_enabled=state.is_autonomous_movement_enabled,
                    allows_wandering_by_policy=state.allows_wandering_by_policy,
                    allows_ambient_cues_by_policy=state.allows_ambient_cues_by_policy,
                    context_category=context_cat,
                    activity_state=activity_state,
                    is_typing_suppressed=is_typing_suppressed,
                    interaction_recency_norm=0.0,
                )
                encoded_states.append((features, state, payload, ts))

            for step_idx, (features, state, payload, ts) in enumerate(encoded_states):
                action = _telemetry_behavior_to_v1(str(payload.get("chosenBehaviour", "idle")))
                action_idx = self.schema.class_index(action)
                masked_raw = payload.get("maskedReasons")
                if isinstance(masked_raw, dict) and masked_raw:
                    masked_mapped = {
                        _telemetry_behavior_to_v1(k): v
                        for k, v in masked_raw.items()
                        if isinstance(v, list) and len(v) > 0
                    }
                    feasible = [c for c in BEHAVIOUR_CLASSES_V1 if c not in masked_mapped]
                    if not feasible:
                        feasible = list(feasible_actions_for_state(state))
                else:
                    feasible = list(feasible_actions_for_state(state))

                outcome_text = str(payload.get("outcome", "")).strip().lower()
                user_dismissed = any(
                    tok in outcome_text
                    for tok in ("dismiss", "drag", "reject", "interrupt", "annoy", "hide")
                )
                user_initiated = any(
                    tok in outcome_text
                    for tok in ("interact", "click", "chat", "voice", "engage", "accept")
                )
                premask_unsafe = action not in feasible

                breakdown = self.reward_fn.evaluate(
                    RewardObservation(
                        action=action,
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
                        did_switch=bool(payload.get("didSwitch", False)),
                        state_changed=False,
                        user_returned_from_away=False,
                        user_initiated_interaction=user_initiated,
                        user_dismissed=user_dismissed,
                        premask_unsafe=premask_unsafe,
                    )
                )

                is_last = step_idx + 1 >= len(encoded_states)
                next_features = features if is_last else encoded_states[step_idx + 1][0]
                propensity = round(1.0 / max(1, len(feasible)), 6)

                transitions.append(
                    ReplayTransition(
                        transition_id=f"{episode_id}_{step_idx:04d}",
                        episode_id=episode_id,
                        step_index=step_idx,
                        source="telemetry_jsonl",
                        timestamp_iso=ts.strftime("%Y-%m-%dT%H:%M:%S.%fZ"),
                        schema_version=self.schema.schema_version,
                        schema_hash=self.schema.schema_hash,
                        features=features,
                        feasible_actions=feasible,
                        action=action,
                        action_index=action_idx,
                        action_propensity=propensity,
                        premask_unsafe=premask_unsafe,
                        reward=breakdown.total_reward,
                        reward_breakdown=breakdown,
                        next_features=next_features,
                        done=is_last,
                    )
                )

        return transitions

    def from_simulation_episodes(
        self,
        episodes: Sequence[SimulationEpisode],
        *,
        action_propensity: float = 0.8,
        base_timestamp: datetime | None = None,
    ) -> list[ReplayTransition]:
        """Convert `DesktopBehaviourSimulator` episodes into uniform `ReplayTransition` records."""
        start_ts = (base_timestamp or datetime(2026, 1, 1, 9, 0, tzinfo=UTC)).astimezone(UTC)
        transitions: list[ReplayTransition] = []
        clamped_propensity = max(1e-4, min(1.0, float(action_propensity)))

        for ep_idx, episode in enumerate(episodes):
            ep_id = _anonymize_trace_group(f"sim:{ep_idx}:{episode.episode_id}")
            num_steps = len(episode.steps)
            for step in episode.steps:
                ts = start_ts + timedelta(seconds=(ep_idx * 1000) + step.step_index * 15)
                is_last = step.step_index + 1 >= num_steps
                transitions.append(
                    ReplayTransition(
                        transition_id=f"{ep_id}_{step.step_index:04d}",
                        episode_id=ep_id,
                        step_index=step.step_index,
                        source="simulator",
                        timestamp_iso=ts.strftime("%Y-%m-%dT%H:%M:%S.%fZ"),
                        schema_version=self.schema.schema_version,
                        schema_hash=self.schema.schema_hash,
                        features=step.features,
                        feasible_actions=step.feasible_actions,
                        action=step.executed_action,
                        action_index=self.schema.class_index(step.executed_action),
                        action_propensity=clamped_propensity,
                        premask_unsafe=step.premask_unsafe,
                        reward=step.reward,
                        reward_breakdown=step.reward_breakdown,
                        next_features=step.next_features,
                        done=is_last,
                    )
                )
        return transitions

    def build_dataset(
        self,
        *,
        telemetry_paths: Sequence[Path] = (),
        simulation_episodes: Sequence[SimulationEpisode] = (),
    ) -> ReplayDataset:
        all_transitions: list[ReplayTransition] = []
        for path in telemetry_paths:
            all_transitions.extend(self.parse_telemetry_jsonl(path))
        if simulation_episodes:
            all_transitions.extend(self.from_simulation_episodes(simulation_episodes))

        return _build_replay_dataset(all_transitions, self.schema)


def save_replay_jsonl(dataset: ReplayDataset, output_path: Path) -> Path:
    output_path.parent.mkdir(parents=True, exist_ok=True)
    lines = [t.model_dump_json() for t in dataset.transitions]
    output_path.write_text("\n".join(lines) + ("\n" if lines else ""), encoding="utf-8")
    return output_path


def load_replay_jsonl(
    input_path: Path,
    *,
    expected_schema: FeatureSchema | None = None,
) -> ReplayDataset:
    schema = expected_schema or FeatureSchema.load_default()
    transitions: list[ReplayTransition] = []
    for raw_line in input_path.read_text(encoding="utf-8").splitlines():
        stripped = raw_line.strip()
        if not stripped:
            continue
        item = ReplayTransition.model_validate_json(stripped)
        if item.schema_hash != schema.schema_hash:
            raise ValueError(
                f"Replay schema_hash mismatch: expected {schema.schema_hash}, "
                f"got {item.schema_hash}"
            )
        if (
            len(item.features) != schema.num_features
            or len(item.next_features) != schema.num_features
        ):
            raise ValueError(f"Replay transition {item.transition_id!r} feature dim mismatch.")
        transitions.append(item)

    return _build_replay_dataset(transitions, schema)
