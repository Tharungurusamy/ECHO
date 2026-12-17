"""Stage DL-3 tests: 15K+ utterance corpus, <5ms neural intent router, slots, Planner & API."""

from __future__ import annotations

import asyncio
from pathlib import Path

import httpx
import pytest

from echo_core.agents.planner import Planner
from echo_core.config import EchoCoreConfig
from echo_core.rag.dual_index import DualIndexStore
from echo_core.rag.embedder import LocalEmbedder
from echo_core.rag.registry import RagIngestionPipeline, SourceRegistry
from echo_core.rag.router import RagQueryRouter
from echo_core.routing import (
    NeuralRouterService,
    build_intent_router_corpus,
    load_verified_router_bundle,
    save_router_bundle,
)
from echo_core.routing.model import NeuralIntentRouterNet
from echo_core.routing.train_dl3 import train_and_promote_intent_router
from echo_core.security import SecurityGate, SecurityPolicyConfig
from echo_core.server.app import create_app
from echo_core.storage.sqlite import SQLiteDatabase
from echo_core.tools import ToolRegistry, register_builtin_tools


def test_dl3_corpus_scale_balance_and_disjoint_templates() -> None:
    corpus = build_intent_router_corpus(train_size=15_600, val_size=1_800, seed=42)
    assert len(corpus.train_samples) >= 15_000
    assert len(corpus.val_samples) == 1_800
    assert len(corpus.golden_samples) == 32

    train_prefixes = {s.utterance.lower() for s in corpus.train_samples}
    assert any("pop open" in s.utterance.lower() for s in corpus.val_samples)
    assert not any(s.utterance.lower().startswith("pop open ") for s in corpus.train_samples)
    assert not any(
        s.utterance.lower().startswith("see if there are ") for s in corpus.train_samples
    )
    assert "open it" in train_prefixes


def test_dl3_bundle_sha256_tamper_rejected(tmp_path: Path) -> None:
    model = NeuralIntentRouterNet()
    bundle_dir = tmp_path / "router" / "v0.9.0"
    manifest = save_router_bundle(
        bundle_dir,
        version="v0.9.0",
        model=model,
        metrics={"neural_intent_accuracy": 0.99},
    )
    assert manifest.bundle_version == "v0.9.0"

    loaded_model, loaded_manifest = load_verified_router_bundle(bundle_dir)
    assert loaded_manifest.param_count == model.count_parameters()
    assert loaded_model.count_parameters() == model.count_parameters()

    model_file = bundle_dir / "router_model.pt"
    raw = bytearray(model_file.read_bytes())
    raw[-1] ^= 0xFF
    model_file.write_bytes(bytes(raw))
    with pytest.raises(ValueError, match="SHA-256 mismatch"):
        load_verified_router_bundle(bundle_dir)


def test_dl3_training_promotion_slots_latency_and_endpoint(tmp_path: Path) -> None:
    data_dir = tmp_path / "echo_dl3_data"
    docs_dir = tmp_path / "Documents"
    dl_dir = tmp_path / "Downloads"
    docs_dir.mkdir(parents=True)
    dl_dir.mkdir(parents=True)
    (docs_dir / "readme.md").write_text("# Architecture\nBehaviour arbitration\n", encoding="utf-8")

    cfg = EchoCoreConfig(data_dir=data_dir)
    report = train_and_promote_intent_router(
        config=cfg,
        version="v1.0.0",
        train_size=2_800,
        val_size=350,
        epochs=6,
        min_intent_accuracy=0.88,
    )
    assert report["promoted"] is True
    assert report["neural_intent_accuracy"] >= 0.88
    assert report["neural_intent_accuracy"] > report["baseline_intent_accuracy"]
    assert report["neural_latency_p95_ms"] < 5.0

    service = NeuralRouterService.from_config(cfg)
    assert service is not None

    # 1. Natural slang + typo app launch -> app.open WhatsApp
    r_app = service.classify("pop open whatsap")
    assert r_app.intent == "app_open"
    assert r_app.is_desktop_action is True
    assert r_app.tool_name == "app.open"
    assert r_app.tool_args["app_name"] == "WhatsApp"
    assert r_app.latency_ms < 5.0

    # 2. Multi-turn follow-up resolution
    r_follow = service.classify(
        "open it",
        recent_turns=["Safari launched. Would you like to open Slack instead?"],
    )
    assert r_follow.intent == "app_open"
    assert r_follow.is_desktop_action is True
    assert r_follow.tool_args["app_name"] == "Slack"

    # 3. Natural phrasing file search without rigid verb prefixes
    gate = SecurityGate(policy=SecurityPolicyConfig(allowed_roots=(docs_dir, dl_dir)))
    r_search = service.classify("any pdfs in downloads?", security_gate=gate)
    assert r_search.intent == "fs_search"
    assert r_search.is_desktop_action is True
    assert r_search.tool_name == "fs.search"
    assert r_search.tool_args["pattern"] == "*.pdf"
    assert r_search.tool_args["root"] == str(dl_dir.resolve())

    # 4. Near-miss general chat & negation -> NOT desktop action
    r_neg = service.classify("do not open chrome, just explain v8")
    assert r_neg.is_desktop_action is False

    # 5. Blocked shell app -> safety_blocked True
    r_blocked = service.classify("open terminal")
    assert r_blocked.safety_blocked is True
    assert r_blocked.is_desktop_action is False

    # 6. Planner uses NeuralRouterService without calling Ollama LLM
    db = SQLiteDatabase.from_config(cfg)
    db.run_migrations()
    registry = ToolRegistry()
    register_builtin_tools(registry=registry, security_gate=gate)
    planner = Planner(registry=registry, security_gate=gate, router=None, neural_router=service)
    plan = asyncio.run(planner.build_plan("any pdfs in downloads?"))
    assert plan.used_llm is False
    assert plan.steps[0].tool_name == "fs.search"

    # 7. RagQueryRouter skips casual chat via neural router when index has chunks
    dual_index = DualIndexStore(db, LocalEmbedder())
    pipeline = RagIngestionPipeline(
        SourceRegistry(db),
        allowed_roots=[docs_dir],
        dual_index=dual_index,
    )
    pipeline.ingest_file(docs_dir / "readme.md", collection="default")
    rag_router = RagQueryRouter(dual_index, neural_router=service)
    chat_decision = rag_router.decide("explain how async await works cleanly")
    assert chat_decision.should_use_rag is False
    assert chat_decision.reason == "neural_non_rag_turn"

    rag_decision = rag_router.decide("search my knowledge base for behaviour arbitration")
    assert rag_decision.should_use_rag is True
    assert rag_decision.reason == "neural_rag_knowledge_query"

    # 8. FastAPI /v1/routing/classify + /v1/health endpoint verification
    app = create_app(
        cfg,
        database=db,
        security_policy=SecurityPolicyConfig(allowed_roots=(docs_dir, dl_dir)),
    )

    async def _check_http() -> None:
        transport = httpx.ASGITransport(app=app)
        async with httpx.AsyncClient(transport=transport, base_url="http://echo.local") as client:
            health = await client.get("/v1/health")
            assert health.status_code == 200
            subsystems = {s["name"]: s for s in health.json()["subsystems"]}
            assert "intent_router" in subsystems
            assert subsystems["intent_router"]["status"] == "ready"

            resp = await client.post(
                "/v1/routing/classify",
                json={"text": "pop open slack", "recent_turns": []},
            )
            assert resp.status_code == 200
            body = resp.json()
            assert body["intent"] == "app_open"
            assert body["is_desktop_action"] is True
            assert body["tool_name"] == "app.open"
            assert body["action_goal"] == "open Slack"
            assert body["latency_ms"] < 15.0

    asyncio.run(_check_http())
