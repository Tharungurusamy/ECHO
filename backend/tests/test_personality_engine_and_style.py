"""Tests for `PHASE-K K1`: 8D PersonalityProfile, presets, prompt precedence & WS sync."""

from __future__ import annotations

from collections.abc import AsyncIterator, Sequence
from pathlib import Path

from fastapi.testclient import TestClient

from echo_core.cognitive.prompt import PromptAssembler, PromptBudget
from echo_core.cognitive.router import ModelTierRouter
from echo_core.cognitive.types import (
    ChatMessage,
    ChatRole,
    LLMRequestConfig,
    LLMStreamChunk,
    ProviderKind,
)
from echo_core.config import EchoCoreConfig
from echo_core.memory import MemoryRepository, PreferenceMemory
from echo_core.personality import (
    STARTER_PRESETS,
    PersonalityEngine,
    PersonalityPromptTranslator,
    PersonalityTraits,
    compute_behaviour_priors,
)
from echo_core.server.app import create_app
from echo_core.storage.sqlite import SQLiteDatabase


def test_traits_clamping_presets_and_v7_persistence_across_restart(tmp_path: Path) -> None:
    clamped = PersonalityTraits(
        curiosity=2.5,
        humor=-0.4,
        playfulness=float("nan"),
        sociability=float("inf"),
        confidence=0.82,
        patience=0.91,
        calmness=-1.0,
        initiative=1.2,
    )
    assert clamped.curiosity == 1.0
    assert clamped.humor == 0.0
    assert clamped.playfulness == 0.50
    assert clamped.sociability == 0.50
    assert clamped.confidence == 0.82
    assert clamped.patience == 0.91
    assert clamped.calmness == 0.0
    assert clamped.initiative == 1.0

    assert set(STARTER_PRESETS.keys()) >= {"balanced", "calm", "playful", "curious"}

    db_path = tmp_path / "k1_personality.sqlite3"
    db1 = SQLiteDatabase(db_path)
    assert db1.run_migrations() == [1, 2, 3, 4, 5, 6, 7, 8, 9]

    engine1 = PersonalityEngine(db1)
    seeded = engine1.get_profile()
    assert seeded.preset == "balanced"

    updated = engine1.update_profile(preset="curious")
    assert updated.preset == "curious"
    assert updated.traits.curiosity >= 0.90

    # Custom trait tuning preserves across fresh DB connection / sidecar restart
    custom = engine1.update_profile(
        name="Night Owl",
        traits={"calmness": 0.95, "playfulness": 0.15},
    )
    assert custom.name == "Night Owl"
    assert custom.traits.calmness == 0.95
    assert custom.traits.playfulness == 0.15

    reloaded = PersonalityEngine(SQLiteDatabase(db_path)).get_profile()
    assert reloaded.name == "Night Owl"
    assert reloaded.traits.calmness == 0.95
    assert reloaded.traits.playfulness == 0.15

    priors = compute_behaviour_priors(reloaded)
    assert -0.25 <= priors.wander_utility_bias <= 0.25
    assert 0.5 <= priors.wander_multiplier <= 1.5
    assert 0.0 <= priors.baseline_calmness <= 1.0


def test_explicit_preference_overrides_playful_personality_style_and_priority(
    tmp_path: Path,
) -> None:
    seen_messages: list[ChatMessage] = []

    class _StubProvider:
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
            seen_messages.extend(messages)
            yield LLMStreamChunk(
                delta_text="Done.",
                finish_reason="stop",
                model=model,
                provider=self.provider_kind,
            )

    router = ModelTierRouter()
    router.register_provider(_StubProvider())
    app = create_app(EchoCoreConfig(data_dir=tmp_path / "k1_precedence"), cognitive_router=router)

    with TestClient(app) as client:
        # 1. Switch to playful (high humor/playfulness) preset
        put_resp = client.put("/v1/personality", json={"preset": "playful"})
        assert put_resp.status_code == 200
        assert put_resp.json()["profile"]["preset"] == "playful"

        # Verify raw playful style permits playful/wit phrasing before brevity override
        engine: PersonalityEngine = app.state.personality_engine
        raw_translation = PersonalityPromptTranslator.translate(engine.get_profile())
        assert "brevity_override" not in raw_translation.yielded_directives
        assert "tasteful wit" in raw_translation.summary.lower()

        # 2. Add explicit User Preference for concise answers & no emojis
        repo: MemoryRepository = app.state.memory_repository
        prefs = PreferenceMemory(repo)
        prefs.set_preference(
            pref_key="response_brevity",
            pref_value="Keep answers concise and brief",
            scope="global",
        )
        prefs.set_preference(
            pref_key="style_avoidance",
            pref_value="Avoid emojis and banter",
            scope="global",
        )

        # Translator explicitly yields to explicit user preferences
        yielded_translation = PersonalityPromptTranslator.translate(
            engine.get_profile(),
            active_preferences=prefs.resolve_effective(),
        )
        assert "brevity_override" in yielded_translation.yielded_directives
        assert "style_avoidance_override" in yielded_translation.yielded_directives
        assert "tasteful wit" not in yielded_translation.summary.lower()
        assert "brevity preference active" in yielded_translation.summary.lower()

        # 3. Verify live /v1/cognitive/chat orders [User Preferences] ABOVE [Personality Style]
        with client.stream(
            "POST",
            "/v1/cognitive/chat",
            json={
                "messages": [{"role": "user", "content": "Give me a quick status check"}],
                "tier": "fast",
                "include_memory_context": True,
                "include_rag_context": False,
                "include_personality_style": True,
            },
        ) as resp:
            assert resp.status_code == 200
            _ = resp.read()

        system_prompt = "\n".join(
            m.content for m in seen_messages if m.role == ChatRole.SYSTEM
        )
        pref_idx = system_prompt.index("[User Preferences]")
        pers_idx = system_prompt.index("[Personality Style]")
        assert pref_idx < pers_idx
        assert "explicit user preferences always override" in system_prompt.lower()

        # 4. Under tight token budget, [Personality Style] (priority 400) drops before prefs (1000).
        pref_block = prefs.build_prompt_context_block()
        pers_block = engine.build_prompt_context_block()
        assert pref_block is not None and pref_block.priority > pers_block.priority
        base_tokens = PromptAssembler().assemble(
            [ChatMessage(role=ChatRole.USER, content="Hi")],
            context_blocks=[pref_block],
            budget=PromptBudget(max_context_tokens=512, reserved_output_tokens=64),
        ).estimated_tokens
        tight = PromptAssembler().assemble(
            [ChatMessage(role=ChatRole.USER, content="Hi")],
            context_blocks=[pref_block, pers_block],
            budget=PromptBudget(max_context_tokens=base_tokens + 64 + 5, reserved_output_tokens=64),
        )
        assert tight.dropped_context_count == 1
        assert "[User Preferences]" in tight.messages[0].content
        assert "[Personality Style]" not in tight.messages[0].content


def test_personality_endpoints_and_ws_broadcast(tmp_path: Path) -> None:
    app = create_app(EchoCoreConfig(data_dir=tmp_path / "k1_ws"))
    with TestClient(app) as client:
        # Unknown preset returns 400
        bad = client.put("/v1/personality", json={"preset": "does_not_exist"})
        assert bad.status_code == 400

        fetched = client.get("/v1/personality")
        assert fetched.status_code == 200
        assert fetched.json()["profile"]["preset"] == "balanced"
        assert "calm" in fetched.json()["presets"]

        with client.websocket_connect("/v1/events") as ws:
            welcome = ws.receive_json()
            assert welcome["type"] == "system.connected"

            updated = client.put("/v1/personality", json={"preset": "playful"})
            assert updated.status_code == 200
            body = updated.json()
            assert body["profile"]["preset"] == "playful"
            assert body["priors"]["wander_utility_bias"] > 0.0

            ws_msg = ws.receive_json()
            assert ws_msg["type"] == "personality.updated"
            assert ws_msg["payload"]["profile"]["preset"] == "playful"
            assert ws_msg["payload"]["priors"]["wander_multiplier"] > 1.0
