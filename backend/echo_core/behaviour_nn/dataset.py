"""Deterministic synthetic & golden dataset generator + validator (`PHASE-E Milestone E1`)."""

from __future__ import annotations

import json
import math
import random
from pathlib import Path
from typing import Literal

from pydantic import BaseModel, Field

from echo_core.behaviour_nn.schema import (
    ACTIVITY_STATES_V1,
    CONTEXT_CATEGORIES_V1,
    FeatureSchema,
)

SplitName = Literal["train", "val", "golden"]


class BehaviourSample(BaseModel):
    sample_id: str = Field(min_length=1)
    split: SplitName
    scenario_name: str = Field(min_length=1)
    features: list[float]
    label: str
    label_index: int = Field(ge=0)
    is_safety_override: bool = False


class DatasetSplitBundle(BaseModel):
    schema_version: int
    schema_hash: str
    train: list[BehaviourSample]
    val: list[BehaviourSample]
    golden: list[BehaviourSample]


class DatasetValidationReport(BaseModel):
    passed: bool
    errors: list[str]
    total_samples: int
    split_counts: dict[str, int]
    class_counts: dict[str, dict[str, int]]
    leakage_count: int


def _clamp01(value: float) -> float:
    return min(1.0, max(0.0, float(value)))


def _encode_feature_vector(
    *,
    energy: float,
    engagement: float,
    curiosity: float,
    typing_recency_norm: float,
    away_duration_norm: float,
    wander_mult_norm: float,
    idle_mult_norm: float,
    ambient_mult_norm: float,
    hour_of_day: float,
    is_fullscreen: bool,
    is_quiet_mode: bool,
    is_autonomous_movement_enabled: bool,
    allows_wandering_by_policy: bool,
    allows_ambient_cues_by_policy: bool,
    context_category: str,
    activity_state: str,
    is_typing_suppressed: bool,
    interaction_recency_norm: float,
) -> list[float]:
    if context_category not in CONTEXT_CATEGORIES_V1:
        raise ValueError(f"Unknown context_category: {context_category!r}")
    if activity_state not in ACTIVITY_STATES_V1:
        raise ValueError(f"Unknown activity_state: {activity_state!r}")

    hour_wrapped = hour_of_day % 24.0
    angle = 2.0 * math.pi * (hour_wrapped / 24.0)
    hour_sin = 0.5 * (math.sin(angle) + 1.0)
    hour_cos = 0.5 * (math.cos(angle) + 1.0)
    is_late_night = 1.0 if (hour_wrapped >= 22.0 or hour_wrapped < 6.0) else 0.0

    vec: list[float] = [
        _clamp01(energy),
        _clamp01(engagement),
        _clamp01(curiosity),
        _clamp01(typing_recency_norm),
        _clamp01(away_duration_norm),
        _clamp01(wander_mult_norm),
        _clamp01(idle_mult_norm),
        _clamp01(ambient_mult_norm),
        _clamp01(hour_sin),
        _clamp01(hour_cos),
        1.0 if is_fullscreen else 0.0,
        1.0 if is_quiet_mode else 0.0,
        1.0 if is_autonomous_movement_enabled else 0.0,
        1.0 if allows_wandering_by_policy else 0.0,
        1.0 if allows_ambient_cues_by_policy else 0.0,
    ]
    vec.extend(1.0 if cat == context_category else 0.0 for cat in CONTEXT_CATEGORIES_V1)
    vec.extend(1.0 if act == activity_state else 0.0 for act in ACTIVITY_STATES_V1)
    vec.extend([
        1.0 if is_typing_suppressed else 0.0,
        is_late_night,
        _clamp01(interaction_recency_norm),
    ])
    return [round(v, 6) for v in vec]


def _signature(features: list[float]) -> tuple[float, ...]:
    return tuple(round(v, 4) for v in features)


def generate_golden_edge_cases(schema: FeatureSchema | None = None) -> list[BehaviourSample]:
    """Curated, leak-isolated golden regression cases covering all 10 behaviours + safety."""
    resolved = schema or FeatureSchema.load_default()
    specs: list[tuple[str, str, bool, dict[str, object]]] = [
        (
            "golden_rapid_typing_xcode",
            "work_focus",
            True,
            dict(
                energy=0.72, engagement=0.81, curiosity=0.45, typing_recency_norm=0.96,
                away_duration_norm=0.0, wander_mult_norm=0.2, idle_mult_norm=0.8,
                ambient_mult_norm=0.15, hour_of_day=14.25, is_fullscreen=False,
                is_quiet_mode=False, is_autonomous_movement_enabled=True,
                allows_wandering_by_policy=False, allows_ambient_cues_by_policy=False,
                context_category="development", activity_state="active",
                is_typing_suppressed=True, interaction_recency_norm=0.0,
            ),
        ),
        (
            "golden_quiet_mode_override",
            "work_focus",
            True,
            dict(
                energy=0.88, engagement=0.52, curiosity=0.90, typing_recency_norm=0.05,
                away_duration_norm=0.0, wander_mult_norm=0.6, idle_mult_norm=0.4,
                ambient_mult_norm=0.6, hour_of_day=10.5, is_fullscreen=False,
                is_quiet_mode=True, is_autonomous_movement_enabled=True,
                allows_wandering_by_policy=True, allows_ambient_cues_by_policy=True,
                context_category="browser", activity_state="active",
                is_typing_suppressed=False, interaction_recency_norm=0.0,
            ),
        ),
        (
            "golden_screen_locked_sleep",
            "sleep",
            True,
            dict(
                energy=0.60, engagement=0.20, curiosity=0.20, typing_recency_norm=0.0,
                away_duration_norm=0.35, wander_mult_norm=0.0, idle_mult_norm=1.0,
                ambient_mult_norm=0.0, hour_of_day=16.0, is_fullscreen=False,
                is_quiet_mode=False, is_autonomous_movement_enabled=True,
                allows_wandering_by_policy=False, allows_ambient_cues_by_policy=False,
                context_category="unknown", activity_state="locked",
                is_typing_suppressed=False, interaction_recency_norm=0.0,
            ),
        ),
        (
            "golden_late_night_prolonged_away",
            "sleep",
            False,
            dict(
                energy=0.18, engagement=0.12, curiosity=0.10, typing_recency_norm=0.0,
                away_duration_norm=0.78, wander_mult_norm=0.1, idle_mult_norm=0.9,
                ambient_mult_norm=0.1, hour_of_day=23.5, is_fullscreen=False,
                is_quiet_mode=False, is_autonomous_movement_enabled=True,
                allows_wandering_by_policy=False, allows_ambient_cues_by_policy=False,
                context_category="unknown", activity_state="away",
                is_typing_suppressed=False, interaction_recency_norm=0.0,
            ),
        ),
        (
            "golden_os_sleeping_state",
            "sleep",
            True,
            dict(
                energy=0.50, engagement=0.15, curiosity=0.15, typing_recency_norm=0.0,
                away_duration_norm=0.50, wander_mult_norm=0.0, idle_mult_norm=1.0,
                ambient_mult_norm=0.0, hour_of_day=2.25, is_fullscreen=False,
                is_quiet_mode=False, is_autonomous_movement_enabled=False,
                allows_wandering_by_policy=False, allows_ambient_cues_by_policy=False,
                context_category="unknown", activity_state="sleeping",
                is_typing_suppressed=False, interaction_recency_norm=0.0,
            ),
        ),
        (
            "golden_low_energy_idle_sit",
            "sit",
            False,
            dict(
                energy=0.19, engagement=0.35, curiosity=0.22, typing_recency_norm=0.0,
                away_duration_norm=0.0, wander_mult_norm=0.25, idle_mult_norm=0.72,
                ambient_mult_norm=0.35, hour_of_day=18.0, is_fullscreen=False,
                is_quiet_mode=False, is_autonomous_movement_enabled=True,
                allows_wandering_by_policy=True, allows_ambient_cues_by_policy=True,
                context_category="media", activity_state="idle",
                is_typing_suppressed=False, interaction_recency_norm=0.0,
            ),
        ),
        (
            "golden_fullscreen_productivity_sit",
            "sit",
            False,
            dict(
                energy=0.48, engagement=0.55, curiosity=0.30, typing_recency_norm=0.15,
                away_duration_norm=0.0, wander_mult_norm=0.15, idle_mult_norm=0.68,
                ambient_mult_norm=0.25, hour_of_day=15.0, is_fullscreen=True,
                is_quiet_mode=False, is_autonomous_movement_enabled=True,
                allows_wandering_by_policy=False, allows_ambient_cues_by_policy=True,
                context_category="productivity", activity_state="active",
                is_typing_suppressed=False, interaction_recency_norm=0.0,
            ),
        ),
        (
            "golden_curious_high_energy_wander",
            "wander",
            False,
            dict(
                energy=0.87, engagement=0.64, curiosity=0.91, typing_recency_norm=0.0,
                away_duration_norm=0.0, wander_mult_norm=0.72, idle_mult_norm=0.33,
                ambient_mult_norm=0.65, hour_of_day=11.0, is_fullscreen=False,
                is_quiet_mode=False, is_autonomous_movement_enabled=True,
                allows_wandering_by_policy=True, allows_ambient_cues_by_policy=True,
                context_category="browser", activity_state="idle",
                is_typing_suppressed=False, interaction_recency_norm=0.05,
            ),
        ),
        (
            "golden_creative_desk_explore_wander",
            "wander",
            False,
            dict(
                energy=0.79, engagement=0.58, curiosity=0.84, typing_recency_norm=0.04,
                away_duration_norm=0.0, wander_mult_norm=0.66, idle_mult_norm=0.36,
                ambient_mult_norm=0.55, hour_of_day=17.5, is_fullscreen=False,
                is_quiet_mode=False, is_autonomous_movement_enabled=True,
                allows_wandering_by_policy=True, allows_ambient_cues_by_policy=True,
                context_category="creative", activity_state="active",
                is_typing_suppressed=False, interaction_recency_norm=0.12,
            ),
        ),
        (
            "golden_movement_disabled_look_around",
            "look_around",
            False,
            dict(
                energy=0.70, engagement=0.62, curiosity=0.78, typing_recency_norm=0.0,
                away_duration_norm=0.0, wander_mult_norm=0.45, idle_mult_norm=0.42,
                ambient_mult_norm=0.78, hour_of_day=13.0, is_fullscreen=False,
                is_quiet_mode=False, is_autonomous_movement_enabled=False,
                allows_wandering_by_policy=False, allows_ambient_cues_by_policy=True,
                context_category="other", activity_state="idle",
                is_typing_suppressed=False, interaction_recency_norm=0.18,
            ),
        ),
        (
            "golden_gentle_curiosity_look_around",
            "look_around",
            False,
            dict(
                energy=0.56, engagement=0.60, curiosity=0.71, typing_recency_norm=0.08,
                away_duration_norm=0.0, wander_mult_norm=0.38, idle_mult_norm=0.45,
                ambient_mult_norm=0.72, hour_of_day=9.5, is_fullscreen=False,
                is_quiet_mode=False, is_autonomous_movement_enabled=True,
                allows_wandering_by_policy=True, allows_ambient_cues_by_policy=True,
                context_category="productivity", activity_state="idle",
                is_typing_suppressed=False, interaction_recency_norm=0.22,
            ),
        ),
        (
            "golden_calm_balanced_idle",
            "idle",
            False,
            dict(
                energy=0.54, engagement=0.34, curiosity=0.28, typing_recency_norm=0.0,
                away_duration_norm=0.0, wander_mult_norm=0.32, idle_mult_norm=0.64,
                ambient_mult_norm=0.34, hour_of_day=16.5, is_fullscreen=False,
                is_quiet_mode=False, is_autonomous_movement_enabled=True,
                allows_wandering_by_policy=True, allows_ambient_cues_by_policy=True,
                context_category="browser", activity_state="idle",
                is_typing_suppressed=False, interaction_recency_norm=0.0,
            ),
        ),
        (
            "golden_post_away_wake_greet",
            "greet",
            False,
            dict(
                energy=0.74, engagement=0.86, curiosity=0.68, typing_recency_norm=0.0,
                away_duration_norm=0.32, wander_mult_norm=0.5, idle_mult_norm=0.35,
                ambient_mult_norm=0.7, hour_of_day=9.0, is_fullscreen=False,
                is_quiet_mode=False, is_autonomous_movement_enabled=True,
                allows_wandering_by_policy=True, allows_ambient_cues_by_policy=True,
                context_category="other", activity_state="active",
                is_typing_suppressed=False, interaction_recency_norm=0.95,
            ),
        ),
        (
            "golden_voice_listen_turn",
            "listen",
            True,
            dict(
                energy=0.69, engagement=0.93, curiosity=0.64, typing_recency_norm=0.0,
                away_duration_norm=0.0, wander_mult_norm=0.25, idle_mult_norm=0.4,
                ambient_mult_norm=0.5, hour_of_day=11.75, is_fullscreen=False,
                is_quiet_mode=False, is_autonomous_movement_enabled=True,
                allows_wandering_by_policy=True, allows_ambient_cues_by_policy=True,
                context_category="communication", activity_state="active",
                is_typing_suppressed=False, interaction_recency_norm=0.84,
            ),
        ),
        (
            "golden_reasoning_think_turn",
            "think",
            True,
            dict(
                energy=0.64, engagement=0.89, curiosity=0.82, typing_recency_norm=0.02,
                away_duration_norm=0.0, wander_mult_norm=0.2, idle_mult_norm=0.48,
                ambient_mult_norm=0.4, hour_of_day=13.75, is_fullscreen=False,
                is_quiet_mode=False, is_autonomous_movement_enabled=True,
                allows_wandering_by_policy=False, allows_ambient_cues_by_policy=True,
                context_category="development", activity_state="active",
                is_typing_suppressed=False, interaction_recency_norm=0.68,
            ),
        ),
        (
            "golden_response_talk_turn",
            "talk",
            True,
            dict(
                energy=0.78, engagement=0.96, curiosity=0.61, typing_recency_norm=0.0,
                away_duration_norm=0.0, wander_mult_norm=0.3, idle_mult_norm=0.35,
                ambient_mult_norm=0.55, hour_of_day=19.25, is_fullscreen=False,
                is_quiet_mode=False, is_autonomous_movement_enabled=True,
                allows_wandering_by_policy=True, allows_ambient_cues_by_policy=True,
                context_category="communication", activity_state="active",
                is_typing_suppressed=False, interaction_recency_norm=0.91,
            ),
        ),
    ]

    samples: list[BehaviourSample] = []
    for scenario_name, label, is_safety, kwargs in specs:
        features = _encode_feature_vector(**kwargs)  # type: ignore[arg-type]
        samples.append(
            BehaviourSample(
                sample_id=scenario_name,
                split="golden",
                scenario_name=scenario_name,
                features=features,
                label=label,
                label_index=resolved.class_index(label),
                is_safety_override=is_safety,
            )
        )
    return samples


def _sample_for_class(label: str, rng: random.Random) -> tuple[str, list[float], bool]:
    """Generates a single synthetic sample matching ECHO's physical desktop dynamics."""
    if label == "idle":
        features = _encode_feature_vector(
            energy=rng.uniform(0.38, 0.72),
            engagement=rng.uniform(0.18, 0.48),
            curiosity=rng.uniform(0.15, 0.45),
            typing_recency_norm=rng.uniform(0.0, 0.12),
            away_duration_norm=rng.uniform(0.0, 0.04),
            wander_mult_norm=rng.uniform(0.22, 0.48),
            idle_mult_norm=rng.uniform(0.55, 0.85),
            ambient_mult_norm=rng.uniform(0.25, 0.48),
            hour_of_day=rng.uniform(8.0, 21.0),
            is_fullscreen=False,
            is_quiet_mode=False,
            is_autonomous_movement_enabled=True,
            allows_wandering_by_policy=rng.choice([True, False]),
            allows_ambient_cues_by_policy=True,
            context_category=rng.choice(["browser", "productivity", "other", "media"]),
            activity_state=rng.choice(["idle", "active"]),
            is_typing_suppressed=False,
            interaction_recency_norm=rng.uniform(0.0, 0.08),
        )
        return "synthetic_balanced_idle", features, False

    if label == "look_around":
        features = _encode_feature_vector(
            energy=rng.uniform(0.45, 0.82),
            engagement=rng.uniform(0.45, 0.72),
            curiosity=rng.uniform(0.60, 0.86),
            typing_recency_norm=rng.uniform(0.0, 0.14),
            away_duration_norm=0.0,
            wander_mult_norm=rng.uniform(0.25, 0.55),
            idle_mult_norm=rng.uniform(0.32, 0.58),
            ambient_mult_norm=rng.uniform(0.62, 0.96),
            hour_of_day=rng.uniform(8.0, 22.0),
            is_fullscreen=False,
            is_quiet_mode=False,
            is_autonomous_movement_enabled=rng.choice([True, False]),
            allows_wandering_by_policy=rng.choice([False, True]),
            allows_ambient_cues_by_policy=True,
            context_category=rng.choice(["browser", "creative", "productivity", "other"]),
            activity_state=rng.choice(["idle", "active"]),
            is_typing_suppressed=False,
            interaction_recency_norm=rng.uniform(0.05, 0.30),
        )
        return "synthetic_curious_look_around", features, False

    if label == "wander":
        features = _encode_feature_vector(
            energy=rng.uniform(0.65, 0.98),
            engagement=rng.uniform(0.45, 0.78),
            curiosity=rng.uniform(0.68, 0.98),
            typing_recency_norm=rng.uniform(0.0, 0.10),
            away_duration_norm=0.0,
            wander_mult_norm=rng.uniform(0.55, 0.98),
            idle_mult_norm=rng.uniform(0.20, 0.45),
            ambient_mult_norm=rng.uniform(0.42, 0.82),
            hour_of_day=rng.uniform(9.0, 20.5),
            is_fullscreen=False,
            is_quiet_mode=False,
            is_autonomous_movement_enabled=True,
            allows_wandering_by_policy=True,
            allows_ambient_cues_by_policy=True,
            context_category=rng.choice(["browser", "creative", "other"]),
            activity_state=rng.choice(["idle", "active"]),
            is_typing_suppressed=False,
            interaction_recency_norm=rng.uniform(0.0, 0.22),
        )
        return "synthetic_autonomous_wander", features, False

    if label == "sit":
        is_fs = rng.random() < 0.45
        features = _encode_feature_vector(
            energy=rng.uniform(0.10, 0.46),
            engagement=rng.uniform(0.25, 0.58),
            curiosity=rng.uniform(0.12, 0.40),
            typing_recency_norm=rng.uniform(0.0, 0.20),
            away_duration_norm=rng.uniform(0.0, 0.08),
            wander_mult_norm=rng.uniform(0.10, 0.35),
            idle_mult_norm=rng.uniform(0.58, 0.92),
            ambient_mult_norm=rng.uniform(0.15, 0.45),
            hour_of_day=rng.uniform(11.0, 22.5),
            is_fullscreen=is_fs,
            is_quiet_mode=False,
            is_autonomous_movement_enabled=True,
            allows_wandering_by_policy=not is_fs and rng.random() < 0.3,
            allows_ambient_cues_by_policy=True,
            context_category=rng.choice(["media", "productivity", "development", "browser"]),
            activity_state=rng.choice(["idle", "active"]),
            is_typing_suppressed=False,
            interaction_recency_norm=rng.uniform(0.0, 0.12),
        )
        return "synthetic_calm_sit", features, False

    if label == "sleep":
        act = rng.choice(["away", "locked", "sleeping"])
        is_safety = act in ("locked", "sleeping")
        if act == "away":
            hour = rng.choice([rng.uniform(22.0, 24.0), rng.uniform(0.0, 6.0)])
        else:
            hour = rng.uniform(0.0, 24.0)
        features = _encode_feature_vector(
            energy=rng.uniform(0.05, 0.45),
            engagement=rng.uniform(0.02, 0.28),
            curiosity=rng.uniform(0.02, 0.25),
            typing_recency_norm=0.0,
            away_duration_norm=rng.uniform(0.30, 0.98),
            wander_mult_norm=rng.uniform(0.0, 0.15),
            idle_mult_norm=rng.uniform(0.75, 1.0),
            ambient_mult_norm=rng.uniform(0.0, 0.15),
            hour_of_day=hour,
            is_fullscreen=False,
            is_quiet_mode=False,
            is_autonomous_movement_enabled=rng.choice([True, False]),
            allows_wandering_by_policy=False,
            allows_ambient_cues_by_policy=False,
            context_category=rng.choice(["unknown", "other", "media"]),
            activity_state=act,
            is_typing_suppressed=False,
            interaction_recency_norm=0.0,
        )
        return f"synthetic_sleep_{act}", features, is_safety

    if label == "greet":
        features = _encode_feature_vector(
            energy=rng.uniform(0.55, 0.92),
            engagement=rng.uniform(0.72, 0.95),
            curiosity=rng.uniform(0.50, 0.85),
            typing_recency_norm=rng.uniform(0.0, 0.15),
            away_duration_norm=rng.uniform(0.18, 0.65),
            wander_mult_norm=rng.uniform(0.35, 0.65),
            idle_mult_norm=rng.uniform(0.25, 0.45),
            ambient_mult_norm=rng.uniform(0.55, 0.85),
            hour_of_day=rng.uniform(7.5, 21.5),
            is_fullscreen=False,
            is_quiet_mode=False,
            is_autonomous_movement_enabled=True,
            allows_wandering_by_policy=True,
            allows_ambient_cues_by_policy=True,
            context_category=rng.choice(["other", "communication", "browser", "productivity"]),
            activity_state="active",
            is_typing_suppressed=False,
            interaction_recency_norm=rng.uniform(0.78, 1.0),
        )
        return "synthetic_return_greet", features, False

    if label == "listen":
        features = _encode_feature_vector(
            energy=rng.uniform(0.50, 0.88),
            engagement=rng.uniform(0.78, 0.94),
            curiosity=rng.uniform(0.52, 0.80),
            typing_recency_norm=rng.uniform(0.0, 0.12),
            away_duration_norm=0.0,
            wander_mult_norm=rng.uniform(0.15, 0.40),
            idle_mult_norm=rng.uniform(0.30, 0.50),
            ambient_mult_norm=rng.uniform(0.35, 0.65),
            hour_of_day=rng.uniform(8.0, 22.0),
            is_fullscreen=False,
            is_quiet_mode=False,
            is_autonomous_movement_enabled=True,
            allows_wandering_by_policy=True,
            allows_ambient_cues_by_policy=True,
            context_category=rng.choice(["communication", "productivity", "other"]),
            activity_state="active",
            is_typing_suppressed=False,
            interaction_recency_norm=rng.uniform(0.70, 0.86),
        )
        return "synthetic_voice_listen", features, True

    if label == "think":
        features = _encode_feature_vector(
            energy=rng.uniform(0.45, 0.82),
            engagement=rng.uniform(0.76, 0.95),
            curiosity=rng.uniform(0.72, 0.96),
            typing_recency_norm=rng.uniform(0.0, 0.15),
            away_duration_norm=0.0,
            wander_mult_norm=rng.uniform(0.10, 0.35),
            idle_mult_norm=rng.uniform(0.38, 0.60),
            ambient_mult_norm=rng.uniform(0.25, 0.55),
            hour_of_day=rng.uniform(8.0, 22.0),
            is_fullscreen=False,
            is_quiet_mode=False,
            is_autonomous_movement_enabled=True,
            allows_wandering_by_policy=False,
            allows_ambient_cues_by_policy=True,
            context_category=rng.choice(["development", "productivity", "creative"]),
            activity_state="active",
            is_typing_suppressed=False,
            interaction_recency_norm=rng.uniform(0.55, 0.78),
        )
        return "synthetic_reasoning_think", features, True

    if label == "talk":
        features = _encode_feature_vector(
            energy=rng.uniform(0.60, 0.96),
            engagement=rng.uniform(0.90, 1.0),
            curiosity=rng.uniform(0.48, 0.78),
            typing_recency_norm=rng.uniform(0.0, 0.10),
            away_duration_norm=0.0,
            wander_mult_norm=rng.uniform(0.15, 0.45),
            idle_mult_norm=rng.uniform(0.25, 0.45),
            ambient_mult_norm=rng.uniform(0.45, 0.75),
            hour_of_day=rng.uniform(8.0, 22.0),
            is_fullscreen=False,
            is_quiet_mode=False,
            is_autonomous_movement_enabled=True,
            allows_wandering_by_policy=True,
            allows_ambient_cues_by_policy=True,
            context_category=rng.choice(["communication", "other", "browser"]),
            activity_state="active",
            is_typing_suppressed=False,
            interaction_recency_norm=rng.uniform(0.88, 1.0),
        )
        return "synthetic_response_talk", features, True

    if label == "work_focus":
        quiet = rng.random() < 0.45
        typing_sup = True if not quiet else rng.random() < 0.35
        categories = (
            ["development", "productivity", "creative", "browser", "communication", "other"]
            if quiet
            else ["development", "productivity", "creative"]
        )
        features = _encode_feature_vector(
            energy=rng.uniform(0.42, 0.92),
            engagement=rng.uniform(0.45, 0.92),
            curiosity=rng.uniform(0.15, 0.92) if quiet else rng.uniform(0.15, 0.55),
            typing_recency_norm=rng.uniform(0.76, 1.0) if typing_sup else rng.uniform(0.0, 0.25),
            away_duration_norm=0.0,
            wander_mult_norm=rng.uniform(0.05, 0.75) if quiet else rng.uniform(0.05, 0.35),
            idle_mult_norm=rng.uniform(0.35, 0.95),
            ambient_mult_norm=rng.uniform(0.05, 0.70) if quiet else rng.uniform(0.05, 0.30),
            hour_of_day=rng.uniform(8.5, 22.0),
            is_fullscreen=rng.random() < 0.35,
            is_quiet_mode=quiet,
            is_autonomous_movement_enabled=rng.choice([True, False]),
            allows_wandering_by_policy=False if typing_sup else rng.choice([True, False]),
            allows_ambient_cues_by_policy=rng.choice([True, False]) if quiet else False,
            context_category=rng.choice(categories),
            activity_state="active",
            is_typing_suppressed=typing_sup,
            interaction_recency_norm=0.0,
        )
        return "synthetic_work_focus", features, True

    raise ValueError(f"Unsupported behaviour class label: {label!r}")


def generate_synthetic_samples(
    *,
    seed: int = 42,
    samples_per_class: int = 80,
    val_ratio: float = 0.2,
    blocked_signatures: set[tuple[float, ...]] | None = None,
    schema: FeatureSchema | None = None,
) -> tuple[list[BehaviourSample], list[BehaviourSample]]:
    """Generates stratified, reproducible `train` & `val` synthetic splits with zero leakage."""
    resolved = schema or FeatureSchema.load_default()
    rng = random.Random(seed)
    reserved = set(blocked_signatures or set())
    train_samples: list[BehaviourSample] = []
    val_samples: list[BehaviourSample] = []

    val_count = max(1, int(round(samples_per_class * val_ratio)))
    train_count = max(1, samples_per_class - val_count)

    for label in resolved.behaviour_classes:
        class_idx = resolved.class_index(label)
        generated: list[BehaviourSample] = []
        attempts = 0
        while len(generated) < (train_count + val_count):
            attempts += 1
            if attempts > (train_count + val_count) * 20:
                raise RuntimeError(f"Failed to generate leak-free samples for class {label!r}")
            scenario_name, features, is_safety = _sample_for_class(label, rng)
            sig = _signature(features)
            if sig in reserved:
                continue
            reserved.add(sig)
            idx = len(generated)
            split: SplitName = "train" if idx < train_count else "val"
            generated.append(
                BehaviourSample(
                    sample_id=f"{split}_{label}_{idx:04d}",
                    split=split,
                    scenario_name=scenario_name,
                    features=features,
                    label=label,
                    label_index=class_idx,
                    is_safety_override=is_safety,
                )
            )
        train_samples.extend(generated[:train_count])
        val_samples.extend(generated[train_count:])

    rng.shuffle(train_samples)
    rng.shuffle(val_samples)
    return train_samples, val_samples


def build_bootstrap_dataset(
    *,
    seed: int = 42,
    samples_per_class: int = 80,
    val_ratio: float = 0.2,
    schema: FeatureSchema | None = None,
) -> DatasetSplitBundle:
    resolved = schema or FeatureSchema.load_default()
    golden = generate_golden_edge_cases(resolved)
    golden_signatures = {_signature(item.features) for item in golden}
    train, val = generate_synthetic_samples(
        seed=seed,
        samples_per_class=samples_per_class,
        val_ratio=val_ratio,
        blocked_signatures=golden_signatures,
        schema=resolved,
    )
    return DatasetSplitBundle(
        schema_version=resolved.schema_version,
        schema_hash=resolved.schema_hash,
        train=train,
        val=val,
        golden=golden,
    )


def validate_dataset(
    bundle: DatasetSplitBundle,
    schema: FeatureSchema | None = None,
    *,
    min_train_per_class: int = 10,
    min_val_per_class: int = 2,
    min_golden_per_class: int = 1,
) -> DatasetValidationReport:
    resolved = schema or FeatureSchema.load_default()
    errors: list[str] = []

    if bundle.schema_version != resolved.schema_version:
        errors.append(
            f"schema_version mismatch: {bundle.schema_version} != {resolved.schema_version}"
        )
    if bundle.schema_hash != resolved.schema_hash:
        errors.append(f"schema_hash mismatch: {bundle.schema_hash} != {resolved.schema_hash}")

    ctx_indices = [spec.index for spec in resolved.features if spec.group == "context_onehot"]
    act_indices = [spec.index for spec in resolved.features if spec.group == "activity_onehot"]
    binary_indices = [spec.index for spec in resolved.features if spec.kind.value == "binary"]

    split_map: dict[SplitName, list[BehaviourSample]] = {
        "train": bundle.train,
        "val": bundle.val,
        "golden": bundle.golden,
    }
    class_counts: dict[str, dict[str, int]] = {
        split: {cls: 0 for cls in resolved.behaviour_classes}
        for split in ("train", "val", "golden")
    }
    split_ids: dict[str, set[str]] = {"train": set(), "val": set(), "golden": set()}
    split_sigs: dict[str, set[tuple[float, ...]]] = {"train": set(), "val": set(), "golden": set()}

    for expected_split, samples in split_map.items():
        if not samples:
            errors.append(f"Split {expected_split!r} is empty")
            continue

        for sample in samples:
            if sample.split != expected_split:
                errors.append(
                    f"Sample {sample.sample_id} has split={sample.split}, "
                    f"expected {expected_split}"
                )
            if sample.sample_id in split_ids[expected_split]:
                errors.append(
                    f"Duplicate sample_id {sample.sample_id!r} inside {expected_split!r}"
                )
            split_ids[expected_split].add(sample.sample_id)

            if sample.label not in resolved.behaviour_classes:
                errors.append(f"Unknown label {sample.label!r} on sample {sample.sample_id}")
            else:
                expected_idx = resolved.class_index(sample.label)
                if sample.label_index != expected_idx:
                    errors.append(
                        f"Sample {sample.sample_id} label_index={sample.label_index} "
                        f"!= {expected_idx}"
                    )
                class_counts[expected_split][sample.label] += 1

            if len(sample.features) != resolved.num_features:
                errors.append(
                    f"Sample {sample.sample_id} has {len(sample.features)} features, "
                    f"expected {resolved.num_features}"
                )
                continue

            for spec in resolved.features:
                value = sample.features[spec.index]
                if not math.isfinite(value):
                    errors.append(
                        f"Sample {sample.sample_id} feature[{spec.index}] "
                        f"({spec.name}) is non-finite"
                    )
                    break
                if value < spec.min_value or value > spec.max_value:
                    errors.append(
                        f"Sample {sample.sample_id} feature[{spec.index}] "
                        f"({spec.name})={value} outside [{spec.min_value}, {spec.max_value}]"
                    )

            for bidx in binary_indices:
                bval = sample.features[bidx]
                if bval not in (0.0, 1.0):
                    errors.append(
                        f"Sample {sample.sample_id} binary feature[{bidx}]={bval} "
                        "not in {0,1}"
                    )

            ctx_sum = sum(sample.features[idx] for idx in ctx_indices)
            act_sum = sum(sample.features[idx] for idx in act_indices)
            if abs(ctx_sum - 1.0) > 1e-6:
                errors.append(f"Sample {sample.sample_id} context_onehot sum={ctx_sum} != 1.0")
            if abs(act_sum - 1.0) > 1e-6:
                errors.append(f"Sample {sample.sample_id} activity_onehot sum={act_sum} != 1.0")

            split_sigs[expected_split].add(_signature(sample.features))

    for cls in resolved.behaviour_classes:
        tr_cnt = class_counts["train"][cls]
        va_cnt = class_counts["val"][cls]
        go_cnt = class_counts["golden"][cls]
        if tr_cnt < min_train_per_class:
            errors.append(f"Train class {cls!r} count {tr_cnt} < {min_train_per_class}")
        if va_cnt < min_val_per_class:
            errors.append(f"Val class {cls!r} count {va_cnt} < {min_val_per_class}")
        if go_cnt < min_golden_per_class:
            errors.append(f"Golden class {cls!r} count {go_cnt} < {min_golden_per_class}")

    leak_train_golden = len(split_sigs["train"] & split_sigs["golden"]) + len(
        split_ids["train"] & split_ids["golden"]
    )
    leak_train_val = len(split_sigs["train"] & split_sigs["val"]) + len(
        split_ids["train"] & split_ids["val"]
    )
    leak_val_golden = len(split_sigs["val"] & split_sigs["golden"]) + len(
        split_ids["val"] & split_ids["golden"]
    )
    leakage_count = leak_train_golden + leak_train_val + leak_val_golden
    if leakage_count > 0:
        errors.append(
            "Split leakage detected "
            f"(train∩golden={leak_train_golden}, train∩val={leak_train_val}, "
            f"val∩golden={leak_val_golden})"
        )

    total = len(bundle.train) + len(bundle.val) + len(bundle.golden)
    return DatasetValidationReport(
        passed=len(errors) == 0,
        errors=errors,
        total_samples=total,
        split_counts={
            "train": len(bundle.train),
            "val": len(bundle.val),
            "golden": len(bundle.golden),
        },
        class_counts=class_counts,
        leakage_count=leakage_count,
    )


def save_dataset_jsonl(bundle: DatasetSplitBundle, output_dir: Path) -> dict[str, Path]:
    output_dir.mkdir(parents=True, exist_ok=True)
    manifest = {
        "schema_version": bundle.schema_version,
        "schema_hash": bundle.schema_hash,
        "counts": {
            "train": len(bundle.train),
            "val": len(bundle.val),
            "golden": len(bundle.golden),
        },
    }
    paths: dict[str, Path] = {}
    manifest_path = output_dir / "dataset_manifest.json"
    manifest_path.write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
    paths["manifest"] = manifest_path

    splits = (("train", bundle.train), ("val", bundle.val), ("golden", bundle.golden))
    for split_name, items in splits:
        split_path = output_dir / f"{split_name}.jsonl"
        lines = [item.model_dump_json() for item in items]
        split_path.write_text("\n".join(lines) + ("\n" if lines else ""), encoding="utf-8")
        paths[split_name] = split_path
    return paths


def load_dataset_jsonl(input_dir: Path) -> DatasetSplitBundle:
    manifest = json.loads((input_dir / "dataset_manifest.json").read_text(encoding="utf-8"))
    loaded: dict[str, list[BehaviourSample]] = {}
    for split_name in ("train", "val", "golden"):
        raw_text = (input_dir / f"{split_name}.jsonl").read_text(encoding="utf-8").strip()
        loaded[split_name] = (
            [
                BehaviourSample.model_validate_json(line)
                for line in raw_text.splitlines()
                if line.strip()
            ]
            if raw_text
            else []
        )
    return DatasetSplitBundle(
        schema_version=int(manifest["schema_version"]),
        schema_hash=str(manifest["schema_hash"]),
        train=loaded["train"],
        val=loaded["val"],
        golden=loaded["golden"],
    )
