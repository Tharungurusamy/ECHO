"""Text-to-speech adapters and RAM-only WAV synthesis service (`PHASE-L L3`)."""

from __future__ import annotations

import io
import wave
from dataclasses import dataclass
from typing import Protocol

import httpx

from echo_core.logging_utils import redact_secrets


class VoiceTTSUnavailableError(RuntimeError):
    """Raised when backend TTS synthesis is requested without an active adapter or fails."""


@dataclass(frozen=True, slots=True)
class SynthesisResult:
    """In-memory synthesized WAV payload produced by `TTSService` (`L3`)."""

    wav_bytes: bytes
    provider: str
    sample_rate: int


class TTSAdapter(Protocol):
    """Protocol for pluggable neural/cloud TTS backends (Kokoro, Piper, OpenAI `/audio/speech`)."""

    @property
    def provider_name(self) -> str: ...

    async def synthesize_wav(
        self,
        text: str,
        *,
        voice: str | None = None,
        speed: float = 1.0,
    ) -> bytes: ...


def inspect_wav_sample_rate(wav_bytes: bytes, fallback: int = 24_000) -> int:
    """Inspect a WAV header cleanly in volatile RAM to extract sample rate."""
    try:
        with wave.open(io.BytesIO(wav_bytes), "rb") as wf:
            rate = int(wf.getframerate())
            return rate if rate > 0 else fallback
    except Exception:
        return fallback


class HTTPNeuralTTSProvider:
    """OpenAI/Kokoro/Piper `/v1/audio/speech`-compatible HTTP TTS adapter (`L3`)."""

    def __init__(
        self,
        *,
        endpoint_url: str = "http://127.0.0.1:8880/v1/audio/speech",
        model: str = "kokoro",
        default_voice: str = "af_bella",
        api_key: str | None = None,
        transport: httpx.AsyncBaseTransport | None = None,
        timeout_seconds: float = 20.0,
    ) -> None:
        self._endpoint_url = endpoint_url.strip()
        self._model = model
        self._default_voice = default_voice
        self._api_key = api_key
        self._transport = transport
        self._timeout_seconds = max(1.0, timeout_seconds)

    @property
    def provider_name(self) -> str:
        return "neural_http_tts"

    async def synthesize_wav(
        self,
        text: str,
        *,
        voice: str | None = None,
        speed: float = 1.0,
    ) -> bytes:
        cleaned = " ".join(text.split()).strip()
        if not cleaned:
            raise ValueError("TTS text must be non-empty.")

        headers: dict[str, str] = {"Content-Type": "application/json"}
        if self._api_key:
            headers["Authorization"] = f"Bearer {self._api_key}"

        safe_speed = max(0.5, min(float(speed), 2.0))
        payload = {
            "model": self._model,
            "input": cleaned,
            "voice": (voice or self._default_voice),
            "response_format": "wav",
            "speed": safe_speed,
        }

        try:
            async with httpx.AsyncClient(
                transport=self._transport,
                timeout=self._timeout_seconds,
            ) as client:
                response = await client.post(
                    self._endpoint_url,
                    headers=headers,
                    json=payload,
                )
        except Exception as exc:
            raise VoiceTTSUnavailableError(redact_secrets(str(exc))) from exc

        if response.status_code >= 400:
            raise VoiceTTSUnavailableError(
                f"TTS endpoint returned status {response.status_code}: "
                f"{redact_secrets(response.text[:240])}"
            )
        return bytes(response.content)


class TTSService:
    """Validates bounded input text and coordinates optional backend WAV synthesis (`L3`)."""

    def __init__(self, *, provider: TTSAdapter | None = None) -> None:
        self._provider = provider

    def set_provider(self, provider: TTSAdapter | None) -> None:
        self._provider = provider

    async def synthesize(
        self,
        text: str,
        *,
        voice: str | None = None,
        speed: float = 1.0,
    ) -> SynthesisResult:
        cleaned = " ".join(text.split()).strip()
        if not cleaned:
            raise ValueError("TTS text must be non-empty.")
        if self._provider is None:
            raise VoiceTTSUnavailableError(
                "No backend TTS provider is configured; use Apple AVSpeechSynthesizer on macOS "
                "or configure a local neural TTS adapter."
            )

        wav_bytes = await self._provider.synthesize_wav(
            cleaned[:4096],
            voice=voice,
            speed=speed,
        )
        return SynthesisResult(
            wav_bytes=wav_bytes,
            provider=self._provider.provider_name,
            sample_rate=inspect_wav_sample_rate(wav_bytes),
        )
