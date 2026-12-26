"""Lazy, local-only GoEmotions DistilBERT sidecar service (`PHASE-EQ EQ3.1`)."""

from __future__ import annotations

import json
import logging
import math
import os
import threading
import time
from collections.abc import Callable, Sequence
from pathlib import Path
from typing import Any, Literal

import torch
from pydantic import BaseModel, Field

from echo_core.cognitive.prompt import PromptContextBlock
from echo_core.config import EchoCoreConfig
from echo_core.eq.mood import MOOD_TREND_GUIDANCE, SessionMoodSnapshot
from echo_core.eq.taxonomy import (
    EMOTION_TONE_GUIDANCE,
    GOEMOTIONS_CATEGORIES,
    NEUTRAL_LABEL,
    NUM_GOEMOTIONS,
)

logger = logging.getLogger(__name__)

DEFAULT_EQ_MODEL_ID = "distilbert-goemotions-v1"
DEFAULT_EQ_THRESHOLD = 0.5
DEFAULT_MAX_SEQUENCE_LENGTH = 128


def _clamp_unit(value: float, *, low: float = 0.0, high: float = 1.0) -> float:
    if not math.isfinite(value):
        return low
    return min(max(value, low), high)


class DetectedEmotion(BaseModel):
    """Single predicted emotion probability paired with its calibrated decision threshold."""

    emotion: str = Field(min_length=1)
    probability: float = Field(ge=0.0, le=1.0)
    threshold: float = Field(ge=0.0, le=1.0)


class EmotionClassification(BaseModel):
    """Bounded EQ inference outcome returned by `EchoEmotionService.classify`."""

    status: Literal["ready", "unavailable", "skipped", "error"]
    detected_emotions: list[DetectedEmotion] = Field(default_factory=list)
    top_probabilities: list[DetectedEmotion] = Field(default_factory=list)
    primary_emotion: str = NEUTRAL_LABEL
    latency_ms: float = Field(default=0.0, ge=0.0)
    device: str = "cpu"
    model_id: str = DEFAULT_EQ_MODEL_ID
    detail: str | None = None


def _is_valid_eq_model_dir(candidate: Path) -> bool:
    if not candidate.is_dir():
        return False
    required = ("config.json", "thresholds.json")
    if not all((candidate / name).is_file() for name in required):
        return False
    return (candidate / "model.safetensors").is_file() or (
        candidate / "pytorch_model.bin"
    ).is_file()


def resolve_default_eq_model_dir(config: EchoCoreConfig | None = None) -> Path | None:
    """Resolve an isolated local GoEmotions artifact directory without network calls."""
    if os.environ.get("ECHO_EQ_DISABLED", "").strip() == "1":
        return None

    candidates: list[Path] = []
    if env_dir := os.environ.get("ECHO_EQ_MODEL_DIR", "").strip():
        candidates.append(Path(env_dir).expanduser())

    if config is not None:
        models_root = config.models_dir or (config.data_dir / "models")
        candidates.append(models_root / "eq" / DEFAULT_EQ_MODEL_ID)
        candidates.append(models_root / DEFAULT_EQ_MODEL_ID)

    # Repo-local dev fallback: backend/echo_core/eq/service.py -> <repo>/ECHO-Research/...
    repo_root = Path(__file__).resolve().parents[3]
    research_models = repo_root / "ECHO-Research" / "GoEmotions" / "models"
    comparison_path = (
        repo_root / "ECHO-Research" / "GoEmotions" / "reports" / "eq5_v1_vs_v2_comparison.json"
    )
    if comparison_path.is_file():
        try:
            comp = json.loads(comparison_path.read_text(encoding="utf-8"))
            if bool(comp.get("promoted")):
                candidates.append(research_models / "distilbert-goemotions-v2")
        except (OSError, ValueError):
            pass
    if config is not None:
        models_root = config.models_dir or (config.data_dir / "models")
        candidates.insert(0, models_root / "eq" / "distilbert-goemotions-v2")
    candidates.append(research_models / DEFAULT_EQ_MODEL_ID)

    for candidate in candidates:
        try:
            resolved = candidate.resolve()
        except OSError:
            continue
        if _is_valid_eq_model_dir(resolved):
            return resolved
    return None


def _load_thresholds(model_dir: Path) -> list[float]:
    raw = json.loads((model_dir / "thresholds.json").read_text(encoding="utf-8"))
    thresholds_list = raw.get("thresholds_list")
    if isinstance(thresholds_list, list) and len(thresholds_list) == NUM_GOEMOTIONS:
        return [_clamp_unit(float(x), low=0.01, high=0.99) for x in thresholds_list]
    by_emotion = raw.get("thresholds_by_emotion")
    if isinstance(by_emotion, dict):
        return [
            _clamp_unit(
                float(by_emotion.get(name, DEFAULT_EQ_THRESHOLD)),
                low=0.01,
                high=0.99,
            )
            for name in GOEMOTIONS_CATEGORIES
        ]
    return [DEFAULT_EQ_THRESHOLD] * NUM_GOEMOTIONS


def _default_select_device(requested: str | None = None) -> str:
    if requested:
        normalized = requested.strip().lower()
        if normalized in {"cpu", "mps", "cuda"}:
            return normalized
    if hasattr(torch.backends, "mps") and torch.backends.mps.is_available():
        return "mps"
    return "cpu"


class EchoEmotionService:
    """Lazy-loading GoEmotions classifier feeding tone context to interactive chat (`EQ3`)."""

    DEFAULT_PROMPT_PRIORITY: int = 350

    def __init__(
        self,
        *,
        config: EchoCoreConfig | None = None,
        model_dir: Path | None = None,
        device: str | None = None,
        max_length: int = DEFAULT_MAX_SEQUENCE_LENGTH,
        predict_fn: Callable[[str], Sequence[float]] | None = None,
        thresholds: Sequence[float] | None = None,
    ) -> None:
        self._config = config
        self._explicit_model_dir = model_dir
        self._requested_device = device
        self._max_length = max(16, min(int(max_length), 512))
        self._predict_fn = predict_fn
        self._lock = threading.Lock()

        self._loaded = predict_fn is not None
        self._load_error: str | None = None
        self._model_dir: Path | None = model_dir
        self._device_name = "custom" if predict_fn is not None else "cpu"
        self._tokenizer: Any = None
        self._model: Any = None
        if thresholds is not None and len(thresholds) == NUM_GOEMOTIONS:
            self._thresholds = [_clamp_unit(float(x), low=0.01, high=0.99) for x in thresholds]
        else:
            self._thresholds = [DEFAULT_EQ_THRESHOLD] * NUM_GOEMOTIONS

    @property
    def is_loaded(self) -> bool:
        return self._loaded

    @property
    def load_error(self) -> str | None:
        return self._load_error

    def health_summary(self) -> tuple[Literal["ready", "degraded", "disabled"], str]:
        """Report lightweight subsystem health without triggering weight loads."""
        if self._load_error is not None:
            return ("degraded", "load_failed")
        if self._loaded:
            return ("ready", f"loaded,device={self._device_name}")
        model_dir = self._resolve_model_dir()
        if model_dir is not None:
            return ("disabled", "available_lazy")
        return ("disabled", "no_model")

    def _resolve_model_dir(self) -> Path | None:
        if os.environ.get("ECHO_EQ_DISABLED", "").strip() == "1" and self._predict_fn is None:
            return None
        if self._explicit_model_dir is not None:
            if _is_valid_eq_model_dir(self._explicit_model_dir):
                return self._explicit_model_dir
            return None
        return resolve_default_eq_model_dir(self._config)

    def _ensure_loaded(self) -> bool:
        if self._loaded:
            return True
        if self._load_error is not None:
            return False
        with self._lock:
            if self._loaded:
                return True
            if self._load_error is not None:
                return False

            model_dir = self._resolve_model_dir()
            if model_dir is None:
                return False

            try:
                from transformers import AutoModelForSequenceClassification, AutoTokenizer

                thresholds = _load_thresholds(model_dir)
                tokenizer = AutoTokenizer.from_pretrained(
                    str(model_dir),
                    local_files_only=True,
                )
                model = AutoModelForSequenceClassification.from_pretrained(
                    str(model_dir),
                    local_files_only=True,
                )
                num_labels = int(getattr(model.config, "num_labels", 0))
                if num_labels != NUM_GOEMOTIONS:
                    raise ValueError(
                        f"Expected {NUM_GOEMOTIONS} emotion labels, found {num_labels}."
                    )
                device_name = _default_select_device(self._requested_device)
                model.to(torch.device(device_name))
                model.eval()

                self._model_dir = model_dir
                self._thresholds = thresholds
                self._tokenizer = tokenizer
                self._model = model
                self._device_name = device_name
                self._loaded = True
                logger.info(
                    "Loaded GoEmotions classifier lazily (model_id=%s, device=%s)",
                    DEFAULT_EQ_MODEL_ID,
                    device_name,
                )
                return True
            except Exception as exc:
                self._load_error = str(exc)
                logger.warning("GoEmotions classifier unavailable (%s)", exc)
                return False

    def _infer_probabilities(self, text: str) -> list[float]:
        if self._predict_fn is not None:
            raw = list(self._predict_fn(text))
            if len(raw) != NUM_GOEMOTIONS:
                raise ValueError(f"Expected {NUM_GOEMOTIONS} probabilities, got {len(raw)}")
            return [_clamp_unit(float(p)) for p in raw]

        assert self._tokenizer is not None and self._model is not None
        device = torch.device(self._device_name)
        encoded = self._tokenizer(
            text,
            truncation=True,
            max_length=self._max_length,
            padding=False,
            return_tensors="pt",
        )
        encoded = {k: v.to(device) for k, v in encoded.items()}
        with torch.inference_mode():
            logits = self._model(**encoded).logits[0]
            probs = torch.sigmoid(logits).detach().cpu().tolist()
        return [_clamp_unit(float(p)) for p in probs]

    def classify(self, text: str, *, top_k: int = 5) -> EmotionClassification:
        """Classify emotional tone of an interactive user prompt without storing/logging text."""
        cleaned = text.strip()
        if not cleaned:
            return EmotionClassification(
                status="skipped",
                device=self._device_name,
                detail="empty_text",
            )

        if not self._ensure_loaded():
            detail = "load_failed" if self._load_error else "model_not_found"
            return EmotionClassification(
                status="error" if self._load_error else "unavailable",
                device=self._device_name,
                detail=detail,
            )

        t0 = time.perf_counter()
        try:
            probs = self._infer_probabilities(cleaned)
        except Exception as exc:
            logger.warning("GoEmotions classification failed (%s)", exc)
            return EmotionClassification(
                status="error",
                device=self._device_name,
                detail=type(exc).__name__,
            )
        latency_ms = max(0.0, (time.perf_counter() - t0) * 1000.0)

        items = [
            DetectedEmotion(
                emotion=GOEMOTIONS_CATEGORIES[idx],
                probability=round(probs[idx], 4),
                threshold=round(self._thresholds[idx], 4),
            )
            for idx in range(NUM_GOEMOTIONS)
        ]
        detected = sorted(
            (item for item in items if item.probability >= item.threshold),
            key=lambda item: item.probability,
            reverse=True,
        )
        bounded_top_k = max(1, min(int(top_k), NUM_GOEMOTIONS))
        top_probs = sorted(items, key=lambda item: item.probability, reverse=True)[:bounded_top_k]

        non_neutral = [item for item in detected if item.emotion != NEUTRAL_LABEL]
        if non_neutral:
            primary = non_neutral[0].emotion
        elif detected:
            primary = detected[0].emotion
        elif top_probs:
            primary = top_probs[0].emotion
        else:
            primary = NEUTRAL_LABEL

        return EmotionClassification(
            status="ready",
            detected_emotions=detected,
            top_probabilities=top_probs,
            primary_emotion=primary,
            latency_ms=round(latency_ms, 3),
            device=self._device_name,
            model_id=DEFAULT_EQ_MODEL_ID,
        )

    @classmethod
    def build_prompt_context_block(
        cls,
        classification: EmotionClassification,
        *,
        mood_snapshot: SessionMoodSnapshot | None = None,
        priority: int = DEFAULT_PROMPT_PRIORITY,
    ) -> PromptContextBlock | None:
        """Convert non-neutral calibrated EQ signal and mood arc into a `PromptContextBlock`."""
        if classification.status != "ready":
            return None

        non_neutral = [
            item for item in classification.detected_emotions if item.emotion != NEUTRAL_LABEL
        ]
        trend = mood_snapshot.session_trend if mood_snapshot is not None else None
        trend_guidance = MOOD_TREND_GUIDANCE.get(trend or "", "")
        if not non_neutral and trend not in {"sustained_distressed", "escalating_tension"}:
            return None

        parts: list[str] = []
        if non_neutral:
            top_signals = non_neutral[:2]
            labels_text = ", ".join(
                f"{item.emotion} ({item.probability:.2f})" for item in top_signals
            )
            guidance_parts = [
                EMOTION_TONE_GUIDANCE[item.emotion]
                for item in top_signals
                if item.emotion in EMOTION_TONE_GUIDANCE
            ]
            guidance = (
                " ".join(guidance_parts)
                if guidance_parts
                else "Respond with fitting empathy and clarity."
            )
            parts.append(f"Detected user emotional tone: {labels_text}. {guidance}")

        if trend_guidance:
            parts.append(trend_guidance)

        parts.append(
            "Adapt conversational tone naturally without mentioning emotion detection, scores, "
            "or classifiers, and always prioritize explicit user requests and preferences."
        )
        return PromptContextBlock(
            label="User Emotional Tone Context (GoEmotions)",
            content=" ".join(parts),
            priority=priority,
        )


__all__ = [
    "DEFAULT_EQ_MODEL_ID",
    "DEFAULT_EQ_THRESHOLD",
    "DetectedEmotion",
    "EchoEmotionService",
    "EmotionClassification",
    "resolve_default_eq_model_dir",
]
