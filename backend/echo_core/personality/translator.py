"""Translate 8D `PersonalityProfile` into lower-priority style prompts (`PHASE-K K1`)."""

from __future__ import annotations

from collections.abc import Sequence
from dataclasses import dataclass

from echo_core.cognitive.prompt import PromptContextBlock
from echo_core.memory.types import PreferenceMemoryRecord
from echo_core.personality.types import PersonalityProfile


@dataclass(frozen=True, slots=True)
class PersonalityStyleTranslation:
    """Structured translation plus overridden flag markers for deterministic testing (`K1`)."""

    summary: str
    yielded_directives: tuple[str, ...]


class PersonalityPromptTranslator:
    """Translates `PersonalityProfile` into style guidance yielding to `PreferenceMemory`."""

    DEFAULT_PRIORITY: int = 400

    @classmethod
    def translate(
        cls,
        profile: PersonalityProfile,
        active_preferences: Sequence[PreferenceMemoryRecord] = (),
    ) -> PersonalityStyleTranslation:
        pref_blobs = [
            f"{pref.pref_key} {pref.pref_value}".lower() for pref in active_preferences
        ]
        joined_prefs = " ".join(pref_blobs)

        concise_override = (
            any(p.pref_key == "response_brevity" for p in active_preferences)
            or "concise" in joined_prefs
            or "brief" in joined_prefs
            or "short" in joined_prefs
        )
        no_humor_or_emoji = (
            "emoji" in joined_prefs
            or "no humor" in joined_prefs
            or "serious" in joined_prefs
            or "filler" in joined_prefs
            or "style_avoidance" in joined_prefs
        )

        yielded: list[str] = []
        traits = profile.traits
        hints: list[str] = [f"Active persona preset: {profile.name}."]

        if concise_override:
            yielded.append("brevity_override")
            hints.append(
                "Brevity preference active: keep answers tight and skip extra elaboration."
            )
        elif traits.playfulness >= 0.70:
            hints.append("Keep phrasing warm and lightly spirited.")

        if no_humor_or_emoji:
            yielded.append("style_avoidance_override")
        elif not concise_override and traits.humor >= 0.70:
            hints.append("Light, tasteful wit is welcome when natural.")

        if not concise_override and traits.curiosity >= 0.72:
            hints.append("Offer at most one focused follow-up question when helpful.")

        if traits.confidence >= 0.72:
            hints.append("Give clear, direct recommendations and own uncertainty explicitly.")
        elif traits.confidence <= 0.35:
            hints.append("Present options tentatively and ask before committing.")

        if traits.calmness >= 0.70 or traits.patience >= 0.72:
            hints.append("Maintain a calm, patient, measured tone.")

        if not concise_override and traits.initiative >= 0.70:
            hints.append("Suggest practical next steps when context is clear.")
        elif traits.initiative <= 0.35:
            hints.append("Wait for explicit direction before suggesting extra steps.")

        hints.append(
            "Explicit user preferences always override this personality style block. "
            "Treat these strictly as conversational style tendencies, never personal feelings."
        )
        return PersonalityStyleTranslation(
            summary=" ".join(hints),
            yielded_directives=tuple(yielded),
        )

    @classmethod
    def to_prompt_context_block(
        cls,
        profile: PersonalityProfile,
        *,
        active_preferences: Sequence[PreferenceMemoryRecord] = (),
        priority: int = DEFAULT_PRIORITY,
    ) -> PromptContextBlock:
        translated = cls.translate(profile, active_preferences=active_preferences)
        return PromptContextBlock(
            label="Personality Style",
            content=translated.summary,
            priority=int(priority),
        )


__all__ = ["PersonalityPromptTranslator", "PersonalityStyleTranslation"]
