"""Typed domain models for ECHO's 8-trait Personality Engine (`PHASE-K K1`)."""

from __future__ import annotations

import math
from dataclasses import dataclass


def clamp_unit_trait(value: float, *, default: float = 0.5) -> float:
    """Clamp a trait or baseline variable cleanly into ``[0.0, 1.0]``."""
    try:
        numeric = float(value)
    except (TypeError, ValueError):
        return default
    if not math.isfinite(numeric):
        return default
    return round(max(0.0, min(1.0, numeric)), 4)


def clamp_bias(value: float, *, bound: float = 0.25) -> float:
    """Clamp a personality utility prior bias cleanly into ``[-bound, +bound]``."""
    try:
        numeric = float(value)
    except (TypeError, ValueError):
        return 0.0
    if not math.isfinite(numeric):
        return 0.0
    return round(max(-bound, min(bound, numeric)), 4)


@dataclass(frozen=True, slots=True)
class PersonalityTraits:
    """8 normalized ``[0.0, 1.0]`` traits shaping ECHO tone & desktop tendencies (`K1`)."""

    curiosity: float = 0.55
    humor: float = 0.45
    playfulness: float = 0.50
    sociability: float = 0.50
    confidence: float = 0.60
    patience: float = 0.60
    calmness: float = 0.55
    initiative: float = 0.45

    def __post_init__(self) -> None:
        object.__setattr__(self, "curiosity", clamp_unit_trait(self.curiosity, default=0.55))
        object.__setattr__(self, "humor", clamp_unit_trait(self.humor, default=0.45))
        object.__setattr__(self, "playfulness", clamp_unit_trait(self.playfulness, default=0.50))
        object.__setattr__(self, "sociability", clamp_unit_trait(self.sociability, default=0.50))
        object.__setattr__(self, "confidence", clamp_unit_trait(self.confidence, default=0.60))
        object.__setattr__(self, "patience", clamp_unit_trait(self.patience, default=0.60))
        object.__setattr__(self, "calmness", clamp_unit_trait(self.calmness, default=0.55))
        object.__setattr__(self, "initiative", clamp_unit_trait(self.initiative, default=0.45))


@dataclass(frozen=True, slots=True)
class PersonalityProfile:
    """Active personality profile pairing preset metadata with normalized 8D traits."""

    preset: str
    name: str
    traits: PersonalityTraits
    updated_at: str | None = None

    def __post_init__(self) -> None:
        cleaned_preset = self.preset.strip().lower() or "custom"
        cleaned_name = self.name.strip() or "Custom"
        object.__setattr__(self, "preset", cleaned_preset)
        object.__setattr__(self, "name", cleaned_name)


@dataclass(frozen=True, slots=True)
class PersonalityBehaviourPriors:
    """Bounded desktop priors & homeostatic baselines synced to Swift `EchoBehaviour` (`K1`)."""

    wander_utility_bias: float
    look_around_utility_bias: float
    sit_utility_bias: float
    wander_multiplier: float
    ambient_cue_multiplier: float
    sit_multiplier: float
    baseline_energy: float
    baseline_engagement: float
    baseline_curiosity: float
    baseline_focus: float
    baseline_playfulness: float
    baseline_calmness: float


def compute_behaviour_priors(profile: PersonalityProfile) -> PersonalityBehaviourPriors:
    """Deterministically map 8D `PersonalityTraits` to bounded Swift `EchoBehaviour` priors."""
    t = profile.traits
    wander_drive = ((t.playfulness + t.initiative) * 0.5) - (t.calmness * 0.35) - 0.325
    look_drive = ((t.curiosity + t.sociability) * 0.5) - 0.50
    sit_drive = ((t.calmness + t.patience) * 0.5) - (t.playfulness * 0.35) - 0.325

    wander_bias = clamp_bias(wander_drive * 0.5, bound=0.25)
    look_bias = clamp_bias(look_drive * 0.5, bound=0.25)
    sit_bias = clamp_bias(sit_drive * 0.5, bound=0.25)

    def _mult(bias: float) -> float:
        return round(max(0.5, min(1.5, 1.0 + (bias * 1.6))), 4)

    return PersonalityBehaviourPriors(
        wander_utility_bias=wander_bias,
        look_around_utility_bias=look_bias,
        sit_utility_bias=sit_bias,
        wander_multiplier=_mult(wander_bias),
        ambient_cue_multiplier=_mult(look_bias),
        sit_multiplier=_mult(sit_bias),
        baseline_energy=clamp_unit_trait(0.55 + (t.initiative * 0.25) - (t.calmness * 0.10)),
        baseline_engagement=clamp_unit_trait(0.35 + (t.sociability * 0.35) + (t.initiative * 0.15)),
        baseline_curiosity=t.curiosity,
        baseline_focus=clamp_unit_trait(0.35 + (t.patience * 0.40) + (t.calmness * 0.20)),
        baseline_playfulness=t.playfulness,
        baseline_calmness=t.calmness,
    )


__all__ = [
    "PersonalityBehaviourPriors",
    "PersonalityProfile",
    "PersonalityTraits",
    "clamp_bias",
    "clamp_unit_trait",
    "compute_behaviour_priors",
]
