"""Tests for `PHASE-L L2`: backend STT adapters, RAM WAV encoding & noise filtering."""

from __future__ import annotations

import asyncio
import io
import math
import wave
from pathlib import Path

import httpx
from fastapi.testclient import TestClient

from echo_core.config import EchoCoreConfig
from echo_core.server.app import create_app
from echo_core.voice import (
    HTTPWhisperSTTProvider,
    VoiceService,
    encode_mono_wav,
    normalize_and_filter_transcript,
)


def test_wav_encoding_and_transcript_noise_filter() -> None:
    wav_bytes = encode_mono_wav([0.0, 0.25, -0.25, 0.5], sample_rate=16_000)
    with wave.open(io.BytesIO(wav_bytes), "rb") as wf:
        assert wf.getnchannels() == 1
        assert wf.getsampwidth() == 2
        assert wf.getframerate() == 16_000
        assert wf.getnframes() == 4

    assert normalize_and_filter_transcript("   ") is None
    assert normalize_and_filter_transcript("[BLANK_AUDIO]") is None
    assert normalize_and_filter_transcript("(noise)") is None
    assert normalize_and_filter_transcript("um") is None
    assert normalize_and_filter_transcript("...") is None
    assert normalize_and_filter_transcript("hi", peak_rms=0.001) is None
    assert (
        normalize_and_filter_transcript("  Summarize  my   notes ", peak_rms=0.1)
        == "Summarize my notes"
    )


def test_whisper_http_provider_and_transcribe_endpoint(tmp_path: Path) -> None:
    stt_calls = 0

    def handler(request: httpx.Request) -> httpx.Response:
        nonlocal stt_calls
        stt_calls += 1
        assert request.url.path == "/v1/audio/transcriptions"
        body_bytes = request.content
        assert b"utterance.wav" in body_bytes
        if stt_calls == 1:
            return httpx.Response(200, json={"text": "Summarize today's notes", "confidence": 0.94})
        return httpx.Response(200, json={"text": "[silence]"})

    provider = HTTPWhisperSTTProvider(
        endpoint_url="https://mock.whisper.local/v1/audio/transcriptions",
        transport=httpx.MockTransport(handler),
    )
    voice_service = VoiceService(provider=provider)
    app = create_app(
        EchoCoreConfig(data_dir=tmp_path / "l2_voice"),
        voice_service=voice_service,
    )

    speech_samples = [0.2 * math.sin(idx * 0.1) for idx in range(800)]
    silent_samples = [0.0005] * 800

    with TestClient(app) as client:
        # 1. Silent/noise audio filters before hitting STT adapter -> 0 upstream STT calls.
        quiet_resp = client.post(
            "/v1/voice/transcribe",
            json={"samples": silent_samples, "sample_rate": 16_000},
        )
        assert quiet_resp.status_code == 200
        assert quiet_resp.json()["filtered_noise"] is True
        assert quiet_resp.json()["text"] == ""
        assert stt_calls == 0

        # 2. Meaningful speech invokes STT adapter & returns normalized text.
        speech_resp = client.post(
            "/v1/voice/transcribe",
            json={"samples": speech_samples, "sample_rate": 16_000, "language": "en"},
        )
        assert speech_resp.status_code == 200
        body = speech_resp.json()
        assert body["text"] == "Summarize today's notes"
        assert body["filtered_noise"] is False
        assert body["provider"] == "whisper_http"
        assert stt_calls == 1

        # 3. Adapter returning [silence] gets filtered cleanly.
        artifact_resp = client.post(
            "/v1/voice/transcribe",
            json={"samples": speech_samples, "sample_rate": 16_000},
        )
        assert artifact_resp.status_code == 200
        assert artifact_resp.json()["filtered_noise"] is True
        assert artifact_resp.json()["text"] == ""
        assert stt_calls == 2

    # Unconfigured provider fails gracefully (503 on speech, still 200 filtered on empty).
    unconfigured_app = create_app(EchoCoreConfig(data_dir=tmp_path / "l2_unconfigured"))
    with TestClient(unconfigured_app) as client:
        empty_res = client.post("/v1/voice/transcribe", json={"samples": [], "sample_rate": 16_000})
        assert empty_res.status_code == 200
        assert empty_res.json()["filtered_noise"] is True

        missing_res = client.post(
            "/v1/voice/transcribe",
            json={"samples": speech_samples, "sample_rate": 16_000},
        )
        assert missing_res.status_code == 503

    # Also test direct async provider call without FastAPI wrapper.
    direct = asyncio.run(
        HTTPWhisperSTTProvider(
            endpoint_url="https://mock.whisper.local/v1/audio/transcriptions",
            transport=httpx.MockTransport(
                lambda _req: httpx.Response(200, json={"text": "Direct test"})
            ),
        ).transcribe_wav(encode_mono_wav(speech_samples))
    )
    assert direct.text == "Direct test"
    assert direct.filtered_noise is False
