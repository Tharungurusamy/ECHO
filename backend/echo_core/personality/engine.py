"""ACID SQLite persistence & runtime facade for `PersonalityEngine` (`PHASE-K K1`)."""

from __future__ import annotations

from collections.abc import Mapping, Sequence
from datetime import UTC, datetime

from echo_core.cognitive.prompt import PromptContextBlock
from echo_core.memory.preferences import PreferenceMemory
from echo_core.personality.presets import STARTER_PRESETS, resolve_preset
from echo_core.personality.translator import PersonalityPromptTranslator
from echo_core.personality.types import (
    PersonalityBehaviourPriors,
    PersonalityProfile,
    PersonalityTraits,
    compute_behaviour_priors,
)
from echo_core.storage.sqlite import SQLiteDatabase


def _utc_now_iso() -> str:
    return datetime.now(tz=UTC).strftime("%Y-%m-%dT%H:%M:%S.%fZ")


class PersonalityEngine:
    """Manages active 8D personality profile, priors, and prompt style translation (`K1`)."""

    def __init__(
        self,
        database: SQLiteDatabase,
        *,
        preference_memory: PreferenceMemory | None = None,
    ) -> None:
        self.database = database
        self.preference_memory = preference_memory

    def get_profile(self) -> PersonalityProfile:
        """Load persisted singleton `personality_state` row or seed `balanced` on first read."""
        with self.database.connect() as conn:
            row = conn.execute("SELECT * FROM personality_state WHERE id = 1;").fetchone()
            if row is not None:
                return PersonalityProfile(
                    preset=str(row["preset"]),
                    name=str(row["name"]),
                    traits=PersonalityTraits(
                        curiosity=float(row["curiosity"]),
                        humor=float(row["humor"]),
                        playfulness=float(row["playfulness"]),
                        sociability=float(row["sociability"]),
                        confidence=float(row["confidence"]),
                        patience=float(row["patience"]),
                        calmness=float(row["calmness"]),
                        initiative=float(row["initiative"]),
                    ),
                    updated_at=str(row["updated_at"]),
                )
        default_profile = STARTER_PRESETS["balanced"]
        return self._persist_profile(default_profile)

    def set_preset(self, preset_id: str) -> PersonalityProfile:
        """Activate a starter preset by ID and persist to SQLite."""
        resolved = resolve_preset(preset_id)
        return self._persist_profile(resolved)

    def update_profile(
        self,
        *,
        preset: str | None = None,
        name: str | None = None,
        traits: PersonalityTraits | Mapping[str, float] | None = None,
    ) -> PersonalityProfile:
        """Update preset and/or individual `[0.0, 1.0]` traits atomically."""
        current = self.get_profile()
        if preset is not None and traits is None and name is None:
            return self.set_preset(preset)

        base = resolve_preset(preset) if preset is not None else current
        if isinstance(traits, PersonalityTraits):
            resolved_traits = traits
            resolved_preset = preset.strip().lower() if preset else "custom"
            resolved_name = name or (base.name if preset else "Custom")
        elif isinstance(traits, Mapping):
            t = base.traits
            resolved_traits = PersonalityTraits(
                curiosity=float(traits.get("curiosity", t.curiosity)),
                humor=float(traits.get("humor", t.humor)),
                playfulness=float(traits.get("playfulness", t.playfulness)),
                sociability=float(traits.get("sociability", t.sociability)),
                confidence=float(traits.get("confidence", t.confidence)),
                patience=float(traits.get("patience", t.patience)),
                calmness=float(traits.get("calmness", t.calmness)),
                initiative=float(traits.get("initiative", t.initiative)),
            )
            resolved_preset = preset.strip().lower() if preset else "custom"
            resolved_name = name or ("Custom" if preset is None else base.name)
        else:
            resolved_traits = base.traits
            resolved_preset = base.preset
            resolved_name = name or base.name

        return self._persist_profile(
            PersonalityProfile(
                preset=resolved_preset,
                name=resolved_name,
                traits=resolved_traits,
            )
        )

    def get_priors(self) -> PersonalityBehaviourPriors:
        return compute_behaviour_priors(self.get_profile())

    def build_prompt_context_block(
        self,
        *,
        scopes: Sequence[str] | None = None,
        priority: int = PersonalityPromptTranslator.DEFAULT_PRIORITY,
    ) -> PromptContextBlock:
        profile = self.get_profile()
        active_prefs = ()
        if self.preference_memory is not None:
            active_prefs = tuple(
                self.preference_memory.resolve_effective(scopes=scopes)
            )
        return PersonalityPromptTranslator.to_prompt_context_block(
            profile,
            active_preferences=active_prefs,
            priority=priority,
        )

    def _persist_profile(self, profile: PersonalityProfile) -> PersonalityProfile:
        ts = _utc_now_iso()
        t = profile.traits
        with self.database.connect() as conn:
            conn.execute("BEGIN IMMEDIATE;")
            try:
                conn.execute(
                    """
                    INSERT INTO personality_state (
                        id, preset, name, curiosity, humor, playfulness, sociability,
                        confidence, patience, calmness, initiative, updated_at
                    ) VALUES (1, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    ON CONFLICT(id) DO UPDATE SET
                        preset = excluded.preset,
                        name = excluded.name,
                        curiosity = excluded.curiosity,
                        humor = excluded.humor,
                        playfulness = excluded.playfulness,
                        sociability = excluded.sociability,
                        confidence = excluded.confidence,
                        patience = excluded.patience,
                        calmness = excluded.calmness,
                        initiative = excluded.initiative,
                        updated_at = excluded.updated_at;
                    """,
                    (
                        profile.preset,
                        profile.name,
                        t.curiosity,
                        t.humor,
                        t.playfulness,
                        t.sociability,
                        t.confidence,
                        t.patience,
                        t.calmness,
                        t.initiative,
                        ts,
                    ),
                )
                conn.execute("COMMIT;")
            except Exception:
                conn.execute("ROLLBACK;")
                raise
        return PersonalityProfile(
            preset=profile.preset,
            name=profile.name,
            traits=profile.traits,
            updated_at=ts,
        )


__all__ = ["PersonalityEngine"]
