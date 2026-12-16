"""ECHO Personality Engine: 8D traits, starter presets, prompt translation & priors (`PHASE-K`)."""

from echo_core.personality.engine import PersonalityEngine
from echo_core.personality.presets import STARTER_PRESETS, resolve_preset
from echo_core.personality.translator import (
    PersonalityPromptTranslator,
    PersonalityStyleTranslation,
)
from echo_core.personality.types import (
    PersonalityBehaviourPriors,
    PersonalityProfile,
    PersonalityTraits,
    clamp_bias,
    clamp_unit_trait,
    compute_behaviour_priors,
)

__all__ = [
    "STARTER_PRESETS",
    "PersonalityBehaviourPriors",
    "PersonalityEngine",
    "PersonalityProfile",
    "PersonalityPromptTranslator",
    "PersonalityStyleTranslation",
    "PersonalityTraits",
    "clamp_bias",
    "clamp_unit_trait",
    "compute_behaviour_priors",
    "resolve_preset",
]
