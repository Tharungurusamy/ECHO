"""Isolated sidecar Emotional Intelligence (`GoEmotions`) runtime (`PHASE-EQ EQ3`–`EQ5`)."""

from echo_core.eq.mood import (
    EMOTION_VALENCE_MAP,
    MOOD_TREND_GUIDANCE,
    SessionMoodSnapshot,
    SessionMoodTracker,
    SessionMoodTrend,
    compute_turn_valence,
)
from echo_core.eq.service import (
    DEFAULT_EQ_MODEL_ID,
    DEFAULT_EQ_THRESHOLD,
    DetectedEmotion,
    EchoEmotionService,
    EmotionClassification,
    resolve_default_eq_model_dir,
)
from echo_core.eq.taxonomy import (
    EMOTION_TONE_GUIDANCE,
    GOEMOTIONS_CATEGORIES,
    NEUTRAL_LABEL,
    NUM_GOEMOTIONS,
)

__all__ = [
    "DEFAULT_EQ_MODEL_ID",
    "DEFAULT_EQ_THRESHOLD",
    "DetectedEmotion",
    "EMOTION_TONE_GUIDANCE",
    "EMOTION_VALENCE_MAP",
    "EchoEmotionService",
    "EmotionClassification",
    "GOEMOTIONS_CATEGORIES",
    "MOOD_TREND_GUIDANCE",
    "NEUTRAL_LABEL",
    "NUM_GOEMOTIONS",
    "SessionMoodSnapshot",
    "SessionMoodTracker",
    "SessionMoodTrend",
    "compute_turn_valence",
    "resolve_default_eq_model_dir",
]
