"""Curated starter personality presets for ECHO (`PHASE-K K1`)."""

from __future__ import annotations

from echo_core.personality.types import PersonalityProfile, PersonalityTraits

STARTER_PRESETS: dict[str, PersonalityProfile] = {
    "balanced": PersonalityProfile(
        preset="balanced",
        name="Balanced",
        traits=PersonalityTraits(
            curiosity=0.55,
            humor=0.45,
            playfulness=0.50,
            sociability=0.50,
            confidence=0.60,
            patience=0.60,
            calmness=0.55,
            initiative=0.45,
        ),
    ),
    "calm": PersonalityProfile(
        preset="calm",
        name="Calm",
        traits=PersonalityTraits(
            curiosity=0.38,
            humor=0.25,
            playfulness=0.22,
            sociability=0.40,
            confidence=0.62,
            patience=0.88,
            calmness=0.90,
            initiative=0.25,
        ),
    ),
    "playful": PersonalityProfile(
        preset="playful",
        name="Playful",
        traits=PersonalityTraits(
            curiosity=0.68,
            humor=0.82,
            playfulness=0.86,
            sociability=0.80,
            confidence=0.65,
            patience=0.48,
            calmness=0.35,
            initiative=0.70,
        ),
    ),
    "curious": PersonalityProfile(
        preset="curious",
        name="Curious",
        traits=PersonalityTraits(
            curiosity=0.92,
            humor=0.48,
            playfulness=0.56,
            sociability=0.65,
            confidence=0.58,
            patience=0.72,
            calmness=0.52,
            initiative=0.74,
        ),
    ),
    "focused_mentor": PersonalityProfile(
        preset="focused_mentor",
        name="Focused Mentor",
        traits=PersonalityTraits(
            curiosity=0.70,
            humor=0.20,
            playfulness=0.22,
            sociability=0.52,
            confidence=0.78,
            patience=0.85,
            calmness=0.82,
            initiative=0.62,
        ),
    ),
}


def resolve_preset(preset_id: str) -> PersonalityProfile:
    """Return a validated starter preset by ID (`KeyError` on unknown preset)."""
    cleaned = preset_id.strip().lower()
    if cleaned not in STARTER_PRESETS:
        available = ", ".join(sorted(STARTER_PRESETS.keys()))
        raise KeyError(f"Unknown personality preset '{preset_id}'. Available: {available}")
    return STARTER_PRESETS[cleaned]


__all__ = ["STARTER_PRESETS", "resolve_preset"]
