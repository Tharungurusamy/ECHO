"""Speech-to-text abstractions, RAM-only WAV encoding, and noise filtering (`PHASE-L L2`)."""

from __future__ import annotations

import io
import math
import struct
import wave
from collections.abc import Sequence
from dataclasses import dataclass
from typing import Protocol

import httpx

from echo_core.logging_utils import redact_secrets

DEFAULT_MIN_RMS: float = 0.008

_NON_SPEECH_MARKERS: frozenset[str] = frozenset(
    {
        "[blank_audio]",
        "[silence]",
        "(silence)",
        "[noise]",
        "(noise)",
        "[music]",
        "(music)",
        "[inaudible]",
        "(inaudible)",
        "[applause]",
        "[laughter]",
        "uh",
        "um",
        "uhh",
        "umm",
        "hmm",
        "hm",
        "er",
    }
)


class VoiceSTTUnavailableError(RuntimeError):
    """Raised when backend STT is invoked without a configured provider or fails."""


@dataclass(frozen=True, slots=True)
class TranscriptResult:
    """Normalized STT output emitted by backend adapters (`L2`)."""

    text: str
    is_final: bool = True
    filtered_noise: bool = False
    provider: str = "unconfigured"
    confidence: float = 1.0


def compute_rms_and_peak(samples: Sequence[float]) -> tuple[float, float]:
    """Compute bounded `(rms, peak)` over normalized `[-1.0, 1.0]` mono float samples."""
    if not samples:
        return 0.0, 0.0
    sum_sq = 0.0
    peak = 0.0
    for raw in samples:
        val = float(raw) if math.isfinite(raw) else 0.0
        val = max(-1.0, min(1.0, val))
        abs_v = abs(val)
        if abs_v > peak:
            peak = abs_v
        sum_sq += val * val
    rms = math.sqrt(sum_sq / len(samples))
    return rms, peak


def normalize_and_filter_transcript(
    raw_text: str,
    *,
    peak_rms: float | None = None,
    min_rms: float = DEFAULT_MIN_RMS,
) -> str | None:
    """Return cleaned speech text or `None` when transcript is empty or noise-only."""
    collapsed = " ".join(raw_text.split()).strip()
    if not collapsed:
        return None
    if collapsed.lower() in _NON_SPEECH_MARKERS:
        return None

    alnum_count = sum(1 for ch in collapsed if ch.isalnum())
    if alnum_count == 0:
        return None

    if peak_rms is not None and peak_rms < min_rms and alnum_count < 3:
        return None

    return collapsed


def encode_mono_wav(samples: Sequence[float], sample_rate: int = 16_000) -> bytes:
    """Encode float PCM samples cleanly into an in-memory 16-bit mono WAV byte buffer."""
    safe_rate = max(8_000, min(int(sample_rate), 48_000))
    pcm_values = []
    for raw in samples:
        val = float(raw) if math.isfinite(raw) else 0.0
        val = max(-1.0, min(1.0, val))
        pcm_values.append(int(round(val * 32767.0)))

    buf = io.BytesIO()
    with wave.open(buf, "wb") as wf:
        wf.setnchannels(1)
        wf.setsampwidth(2)
        wf.setframerate(safe_rate)
        wf.writeframes(struct.pack(f"<{len(pcm_values)}h", *pcm_values))
    return buf.getvalue()


class STTAdapter(Protocol):
    """Protocol for pluggable backend speech-to-text providers (local Whisper HTTP, etc.)."""

    @property
    def provider_name(self) -> str: ...

    async def transcribe_wav(
        self,
        wav_bytes: bytes,
        *,
        language: str | None = None,
    ) -> TranscriptResult: ...


class HTTPWhisperSTTProvider:
    """OpenAI/Whisper-compatible HTTP STT adapter using `httpx` (never writes audio to disk)."""

    def __init__(
        self,
        *,
        endpoint_url: str = "http://127.0.0.1:8080/v1/audio/transcriptions",
        model: str = "whisper-1",
        api_key: str | None = None,
        transport: httpx.AsyncBaseTransport | None = None,
        timeout_seconds: float = 15.0,
    ) -> None:
        self._endpoint_url = endpoint_url.strip()
        self._model = model
        self._api_key = api_key
        self._transport = transport
        self._timeout_seconds = max(1.0, timeout_seconds)

    @property
    def provider_name(self) -> str:
        return "whisper_http"

    async def transcribe_wav(
        self,
        wav_bytes: bytes,
        *,
        language: str | None = None,
    ) -> TranscriptResult:
        headers: dict[str, str] = {}
        if self._api_key:
            headers["Authorization"] = f"Bearer {self._api_key}"

        data: dict[str, str] = {"model": self._model}
        if language:
            data["language"] = language

        try:
            async with httpx.AsyncClient(
                transport=self._transport,
                timeout=self._timeout_seconds,
            ) as client:
                response = await client.post(
                    self._endpoint_url,
                    headers=headers,
                    data=data,
                    files={"file": ("utterance.wav", wav_bytes, "audio/wav")},
                )
        except Exception as exc:
            raise VoiceSTTUnavailableError(redact_secrets(str(exc))) from exc

        if response.status_code >= 400:
            raise VoiceSTTUnavailableError(
                f"STT endpoint returned status {response.status_code}: "
                f"{redact_secrets(response.text[:240])}"
            )

        payload = response.json()
        raw_text = str(payload.get("text", ""))
        cleaned = normalize_and_filter_transcript(raw_text)
        if cleaned is None:
            return TranscriptResult(
                text="",
                is_final=True,
                filtered_noise=True,
                provider=self.provider_name,
                confidence=0.0,
            )

        confidence = float(payload.get("confidence", 0.92))
        confidence = max(0.0, min(1.0, confidence)) if math.isfinite(confidence) else 0.92
        return TranscriptResult(
            text=cleaned,
            is_final=True,
            filtered_noise=False,
            provider=self.provider_name,
            confidence=confidence,
        )


class VoiceService:
    """Coordinates RAM-only pre-STT silence gating and optional backend `STTAdapter` (`L2`)."""

    def __init__(
        self,
        *,
        provider: STTAdapter | None = None,
        min_rms: float = DEFAULT_MIN_RMS,
    ) -> None:
        self._provider = provider
        self._min_rms = max(0.0005, min_rms)

    def set_provider(self, provider: STTAdapter | None) -> None:
        self._provider = provider

    async def transcribe_samples(
        self,
        samples: Sequence[float],
        *,
        sample_rate: int = 16_000,
        language: str | None = None,
    ) -> TranscriptResult:
        rms, peak = compute_rms_and_peak(samples)
        if not samples or peak < self._min_rms or rms < (self._min_rms * 0.25):
            return TranscriptResult(
                text="",
                is_final=True,
                filtered_noise=True,
                provider="noise_gate",
                confidence=0.0,
            )

        if self._provider is None:
            raise VoiceSTTUnavailableError(
                "No backend STT provider is configured; use Apple Speech on macOS "
                "or configure a local Whisper HTTP adapter."
            )

        wav_bytes = encode_mono_wav(samples, sample_rate=sample_rate)
        result = await self._provider.transcribe_wav(wav_bytes, language=language)
        cleaned = normalize_and_filter_transcript(
            result.text,
            peak_rms=peak,
            min_rms=self._min_rms,
        )
        if cleaned is None:
            return TranscriptResult(
                text="",
                is_final=True,
                filtered_noise=True,
                provider=result.provider,
                confidence=0.0,
            )
        return TranscriptResult(
            text=cleaned,
            is_final=result.is_final,
            filtered_noise=False,
            provider=result.provider,
            confidence=result.confidence,
        )
