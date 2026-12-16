"""Tests for `PHASE-L L3`: backend neural/HTTP TTS adapters & `/v1/voice/synthesize`."""

from __future__ import annotations

import base64
from pathlib import Path

import httpx
from fastapi.testclient import TestClient

from echo_core.config import EchoCoreConfig
from echo_core.server.app import create_app
from echo_core.voice import HTTPNeuralTTSProvider, TTSService, encode_mono_wav


def test_http_neural_tts_and_synthesize_endpoint(tmp_path: Path) -> None:
    sample_wav = encode_mono_wav([0.1, -0.1, 0.2, -0.2], sample_rate=22_050)
    calls: list[dict[str, object]] = []

    def handler(request: httpx.Request) -> httpx.Response:
        assert request.url.path == "/v1/audio/speech"
        calls.append({"len": len(request.content)})
        return httpx.Response(200, content=sample_wav)

    provider = HTTPNeuralTTSProvider(
        endpoint_url="https://mock.tts.local/v1/audio/speech",
        transport=httpx.MockTransport(handler),
    )
    tts_service = TTSService(provider=provider)
    app = create_app(
        EchoCoreConfig(data_dir=tmp_path / "l3_tts"),
        tts_service=tts_service,
    )

    with TestClient(app) as client:
        resp = client.post(
            "/v1/voice/synthesize",
            json={"text": "Hello ECHO, ready when you are.", "voice": "af_bella", "speed": 1.1},
        )
        assert resp.status_code == 200
        body = resp.json()
        assert body["provider"] == "neural_http_tts"
        assert body["sample_rate"] == 22_050
        decoded = base64.b64decode(body["audio_base64"])
        assert decoded == sample_wav
        assert len(calls) == 1

        # Blank input fails validation cleanly.
        blank_resp = client.post("/v1/voice/synthesize", json={"text": "   "})
        assert blank_resp.status_code in {400, 422}

    # Unconfigured TTS service returns clear 503.
    unconfigured = create_app(EchoCoreConfig(data_dir=tmp_path / "l3_tts_none"))
    with TestClient(unconfigured) as client:
        missing = client.post("/v1/voice/synthesize", json={"text": "Hello"})
        assert missing.status_code == 503
