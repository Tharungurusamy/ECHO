"""Isolated sidecar Emotional Intelligence (`GoEmotions`) runtime (`PHASE-EQ EQ3`)."""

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
    "EchoEmotionService",
    "EmotionClassification",
    "GOEMOTIONS_CATEGORIES",
    "NEUTRAL_LABEL",
    "NUM_GOEMOTIONS",
    "resolve_default_eq_model_dir",
]
