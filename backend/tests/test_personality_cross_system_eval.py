"""Cross-system evaluation tests for `PHASE-K K3`: preset coherence & Rapid Learning."""

from __future__ import annotations

import hashlib
from collections.abc import AsyncIterator, Sequence
from pathlib import Path

from fastapi.testclient import TestClient

from echo_core.cognitive.router import ModelTierRouter
from echo_core.cognitive.types import (
    ChatMessage,
    ChatRole,
    LLMRequestConfig,
    LLMStreamChunk,
    ProviderKind,
)
from echo_core.config import EchoCoreConfig
from echo_core.personality import (
    STARTER_PRESETS,
    PersonalityPromptTranslator,
    compute_behaviour_priors,
)
from echo_core.server.app import create_app


def test_presets_drive_coherent_priors_and_cognitive_tone_without_learning_regression(
    tmp_path: Path,
) -> None:
    manifest_path = (
        Path(__file__).resolve().parents[1] / "models" / "behaviour" / "v0.1.0" / "manifest.json"
    )
    model_path = (
        Path(__file__).resolve().parents[1] / "models" / "behaviour" / "v0.1.0" / "model.pt"
    )
    manifest_before = hashlib.sha256(manifest_path.read_bytes()).hexdigest()
    model_before = hashlib.sha256(model_path.read_bytes()).hexdigest()

    captured_system_prompts: list[str] = []

    class _RecordingProvider:
        @property
        def provider_kind(self) -> ProviderKind:
            return ProviderKind.OPENAI

        @property
        def base_url(self) -> str:
            return "https://mock.echo.local/v1"

        @property
        def has_api_key(self) -> bool:
            return True

        async def stream_chat(
            self,
            messages: Sequence[ChatMessage],
            *,
            model: str,
            config: LLMRequestConfig | None = None,
        ) -> AsyncIterator[LLMStreamChunk]:
            system_text = "\n".join(m.content for m in messages if m.role == ChatRole.SYSTEM)
            captured_system_prompts.append(system_text)
            yield LLMStreamChunk(
                delta_text="Coherent reply.",
                finish_reason="stop",
                model=model,
                provider=self.provider_kind,
            )

    router = ModelTierRouter()
    router.register_provider(_RecordingProvider())
    app = create_app(EchoCoreConfig(data_dir=tmp_path / "k3_eval"), cognitive_router=router)

    with TestClient(app) as client:
        # 1. Seed a Rapid Learning cursor-gaze suppression delta first (PHASE-J override).
        apply_resp = client.post(
            "/v1/learning/apply",
            json={
                "text": "Stop following my cursor while coding",
                "source": "chat_turn",
                "context": {"app_category": "coding"},
            },
        )
        assert apply_resp.status_code == 200
        initial_deltas = client.get("/v1/learning/deltas").json()["items"]
        assert len(initial_deltas) == 1
        assert initial_deltas[0]["target_key"] == "cursor_gaze"
        initial_delta_value = initial_deltas[0]["delta"]
        assert initial_delta_value < 0.0

        # 2. Switch cleanly across presets and inspect priors + prompt translation.
        priors_by_preset: dict[str, dict[str, float]] = {}
        prompts_by_preset: dict[str, str] = {}
        for preset_id in ("calm", "balanced", "playful", "curious", "focused_mentor"):
            put_resp = client.put("/v1/personality", json={"preset": preset_id})
            assert put_resp.status_code == 200
            body = put_resp.json()
            assert body["profile"]["preset"] == preset_id
            assert "never personal feelings" in body["style_preview"].lower()
            priors_by_preset[preset_id] = body["priors"]

            with client.stream(
                "POST",
                "/v1/cognitive/chat",
                json={
                    "messages": [
                        {"role": "user", "content": "How should we organize this module?"}
                    ],
                    "tier": "fast",
                    "include_memory_context": False,
                    "include_rag_context": False,
                    "include_personality_style": True,
                },
            ) as stream_resp:
                assert stream_resp.status_code == 200
                _ = stream_resp.read()

            prompts_by_preset[preset_id] = captured_system_prompts[-1]
            expected_banner = f"Active persona preset: {STARTER_PRESETS[preset_id].name}."
            assert expected_banner in prompts_by_preset[preset_id]

            # Switching presets must NEVER mutate or erase Rapid Learning policy deltas.
            deltas_after = client.get("/v1/learning/deltas").json()["items"]
            assert len(deltas_after) == 1
            assert deltas_after[0]["delta"] == initial_delta_value

        # 3. Verify coherent cross-system monotonic differentiation across presets.
        playful_wander = priors_by_preset["playful"]["wander_utility_bias"]
        balanced_wander = priors_by_preset["balanced"]["wander_utility_bias"]
        calm_wander = priors_by_preset["calm"]["wander_utility_bias"]
        assert playful_wander > balanced_wander > calm_wander

        calm_sit = priors_by_preset["calm"]["sit_utility_bias"]
        playful_sit = priors_by_preset["playful"]["sit_utility_bias"]
        assert calm_sit > playful_sit
        assert priors_by_preset["curious"]["baseline_curiosity"] >= 0.90
        assert priors_by_preset["focused_mentor"]["baseline_focus"] >= 0.80

        assert "lightly spirited" in prompts_by_preset["playful"].lower()
        assert "calm, patient, measured tone" in prompts_by_preset["calm"].lower()
        assert "focused follow-up question" in prompts_by_preset["curious"].lower()
        assert "clear, direct recommendations" in prompts_by_preset["focused_mentor"].lower()

        # 4. Explicit brevity preference must continue overriding playful style.
        pref_resp = client.post(
            "/v1/learning/apply",
            json={
                "text": "Please keep answers brief and avoid emojis",
                "source": "chat_turn",
                "context": {},
            },
        )
        assert pref_resp.status_code == 200

        playful_again = client.put("/v1/personality", json={"preset": "playful"})
        assert playful_again.status_code == 200
        preview_with_pref = playful_again.json()["style_preview"].lower()
        assert "brevity preference active" in preview_with_pref
        assert "tasteful wit" not in preview_with_pref

        # Check standalone helper parity as well.
        calm_priors = compute_behaviour_priors(STARTER_PRESETS["calm"])
        calm_prompt = PersonalityPromptTranslator.translate(STARTER_PRESETS["calm"]).summary
        assert calm_priors.baseline_calmness == 0.90
        assert "calm, patient, measured tone" in calm_prompt.lower()

    assert hashlib.sha256(manifest_path.read_bytes()).hexdigest() == manifest_before
    assert hashlib.sha256(model_path.read_bytes()).hexdigest() == model_before
