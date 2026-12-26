"""In-RAM per-session GoEmotions mood trajectory tracker (`PHASE-EQ EQ5.2`)."""

from __future__ import annotations

import math
import threading
from collections import Counter, OrderedDict, deque
from dataclasses import dataclass
from typing import TYPE_CHECKING, Literal

from pydantic import BaseModel, Field

from echo_core.eq.taxonomy import NEUTRAL_LABEL

if TYPE_CHECKING:
    from echo_core.eq.service import EmotionClassification

SessionMoodTrend = Literal[
    "initial",
    "steady",
    "improving",
    "sustained_positive",
    "sustained_distressed",
    "escalating_tension",
]

EMOTION_VALENCE_MAP: dict[str, float] = {
    "joy": 0.90,
    "love": 0.90,
    "gratitude": 0.85,
    "admiration": 0.80,
    "excitement": 0.80,
    "amusement": 0.75,
    "pride": 0.75,
    "relief": 0.70,
    "optimism": 0.70,
    "caring": 0.65,
    "approval": 0.55,
    "curiosity": 0.25,
    "realization": 0.15,
    "surprise": 0.10,
    "desire": 0.15,
    "neutral": 0.0,
    "confusion": -0.20,
    "embarrassment": -0.45,
    "nervousness": -0.55,
    "remorse": -0.55,
    "annoyance": -0.60,
    "disapproval": -0.55,
    "disappointment": -0.65,
    "fear": -0.75,
    "sadness": -0.80,
    "disgust": -0.75,
    "anger": -0.85,
    "grief": -0.95,
}

_TENSION_EMOTIONS: frozenset[str] = frozenset(
    {"anger", "annoyance", "disapproval", "disgust", "fear"}
)

MOOD_TREND_GUIDANCE: dict[str, str] = {
    "sustained_distressed": (
        "Session mood trend: sustained difficulty across recent turns — keep a consistently "
        "patient, reassuring, grounded tone."
    ),
    "escalating_tension": (
        "Session mood trend: rising frustration or stress — keep phrasing calm, direct, concise, "
        "and focused on resolving blockers without friction."
    ),
    "improving": (
        "Session mood trend: mood is lifting compared to earlier turns — warmly reinforce progress."
    ),
    "sustained_positive": (
        "Session mood trend: consistently positive rapport — maintain warm, constructive energy."
    ),
}


class SessionMoodSnapshot(BaseModel):
    """Non-PII trajectory summary for one active `session_id` (RAM only)."""

    session_id: str = Field(min_length=1)
    turn_count: int = Field(ge=1)
    ema_valence: float = Field(ge=-1.0, le=1.0)
    recent_primary_emotions: list[str] = Field(default_factory=list)
    session_trend: SessionMoodTrend = "initial"
    sustained_emotion: str | None = None


@dataclass(slots=True)
class _SessionMoodState:
    ema_valence: float
    turns: deque[tuple[str, float]]


def compute_turn_valence(classification: EmotionClassification) -> float:
    """Map calibrated non-neutral GoEmotions detections into a clamped `[-1.0, 1.0]` valence."""
    if classification.status != "ready":
        return 0.0
    non_neutral = [
        item for item in classification.detected_emotions if item.emotion != NEUTRAL_LABEL
    ][:3]
    if not non_neutral:
        return 0.0

    weighted_sum = 0.0
    weight_total = 0.0
    for item in non_neutral:
        prob = item.probability if math.isfinite(item.probability) else 0.0
        if prob <= 0.0:
            continue
        valence = EMOTION_VALENCE_MAP.get(item.emotion, 0.0)
        weighted_sum += valence * prob
        weight_total += prob

    if weight_total <= 0.0:
        return 0.0
    raw = weighted_sum / weight_total
    return max(-1.0, min(1.0, round(raw, 4)))


class SessionMoodTracker:
    """Thread-safe bounded in-RAM tracker detecting emotional arcs without storing prompt text."""

    def __init__(
        self,
        *,
        max_sessions: int = 64,
        window_size: int = 8,
        ema_alpha: float = 0.45,
    ) -> None:
        self._max_sessions = max(1, int(max_sessions))
        self._window_size = max(2, min(int(window_size), 32))
        self._ema_alpha = max(0.05, min(float(ema_alpha), 0.95))
        self._sessions: OrderedDict[str, _SessionMoodState] = OrderedDict()
        self._lock = threading.Lock()

    def record(
        self,
        session_id: str,
        classification: EmotionClassification,
    ) -> SessionMoodSnapshot:
        """Record one classified interactive turn's tone scalar and compute trend."""
        cleaned_id = session_id.strip() or "default"
        turn_valence = compute_turn_valence(classification)
        primary = (
            classification.primary_emotion
            if classification.status == "ready"
            else NEUTRAL_LABEL
        )

        with self._lock:
            state = self._sessions.get(cleaned_id)
            if state is None:
                while len(self._sessions) >= self._max_sessions:
                    self._sessions.popitem(last=False)
                state = _SessionMoodState(
                    ema_valence=turn_valence,
                    turns=deque(maxlen=self._window_size),
                )
                self._sessions[cleaned_id] = state
                prev_ema = turn_valence
            else:
                self._sessions.move_to_end(cleaned_id)
                prev_ema = state.ema_valence
                state.ema_valence = max(
                    -1.0,
                    min(
                        1.0,
                        (self._ema_alpha * turn_valence) + ((1.0 - self._ema_alpha) * prev_ema),
                    ),
                )

            state.turns.append((primary, turn_valence))
            recent = list(state.turns)
            ema_rounded = round(state.ema_valence, 4)

        turn_count = len(recent)
        recent_emotions = [emo for emo, _ in recent]
        trend = _classify_trend(
            recent=recent,
            prev_ema=prev_ema,
            current_ema=ema_rounded,
            turn_valence=turn_valence,
            primary=primary,
        )
        sustained = _find_sustained_emotion(recent_emotions[-3:])
        return SessionMoodSnapshot(
            session_id=cleaned_id,
            turn_count=turn_count,
            ema_valence=ema_rounded,
            recent_primary_emotions=recent_emotions,
            session_trend=trend,
            sustained_emotion=sustained,
        )

    def snapshot(self, session_id: str) -> SessionMoodSnapshot | None:
        """Inspect current in-RAM mood state for `session_id` without mutating history."""
        cleaned_id = session_id.strip()
        if not cleaned_id:
            return None
        with self._lock:
            state = self._sessions.get(cleaned_id)
            if state is None or not state.turns:
                return None
            recent = list(state.turns)
            ema_rounded = round(state.ema_valence, 4)

        recent_emotions = [emo for emo, _ in recent]
        prev_ema = recent[-2][1] if len(recent) >= 2 else recent[-1][1]
        trend = _classify_trend(
            recent=recent,
            prev_ema=prev_ema,
            current_ema=ema_rounded,
            turn_valence=recent[-1][1],
            primary=recent[-1][0],
        )
        return SessionMoodSnapshot(
            session_id=cleaned_id,
            turn_count=len(recent),
            ema_valence=ema_rounded,
            recent_primary_emotions=recent_emotions,
            session_trend=trend,
            sustained_emotion=_find_sustained_emotion(recent_emotions[-3:]),
        )

    def clear_session(self, session_id: str | None = None) -> None:
        """Discard mood trajectory for `session_id`, or all sessions when `None`."""
        with self._lock:
            if session_id is None:
                self._sessions.clear()
                return
            self._sessions.pop(session_id.strip(), None)

    @property
    def active_session_count(self) -> int:
        with self._lock:
            return len(self._sessions)


def _find_sustained_emotion(window_emotions: list[str]) -> str | None:
    non_neutral = [e for e in window_emotions if e != NEUTRAL_LABEL]
    if len(non_neutral) < 2:
        return None
    top_emotion, count = Counter(non_neutral).most_common(1)[0]
    return top_emotion if count >= 2 else None


def _classify_trend(
    *,
    recent: list[tuple[str, float]],
    prev_ema: float,
    current_ema: float,
    turn_valence: float,
    primary: str,
) -> SessionMoodTrend:
    if len(recent) < 2:
        return "initial"

    last_three = recent[-3:]
    neg_count = sum(1 for _, val in last_three if val <= -0.25)
    pos_count = sum(1 for _, val in last_three if val >= 0.25)

    if prev_ema <= -0.15 and turn_valence >= 0.20:
        return "improving"

    if neg_count >= 2:
        if primary in _TENSION_EMOTIONS and (
            turn_valence <= -0.55 or turn_valence < prev_ema - 0.15
        ):
            return "escalating_tension"
        if current_ema <= -0.20 or turn_valence <= -0.35:
            return "sustained_distressed"

    if pos_count >= 2 and current_ema >= 0.25:
        return "sustained_positive"

    return "steady"


__all__ = [
    "EMOTION_VALENCE_MAP",
    "MOOD_TREND_GUIDANCE",
    "SessionMoodSnapshot",
    "SessionMoodTracker",
    "SessionMoodTrend",
    "compute_turn_valence",
]
