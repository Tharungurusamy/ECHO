"""Shadow-mode comparison logging, opt-in bandit routing & instant revert tests (`PHASE-O O3`)."""

from __future__ import annotations

import json
from pathlib import Path

from fastapi.testclient import TestClient

from echo_core.behaviour_nn.bandits import DisjointLinUCBBandit, LinUCBConfig
from echo_core.behaviour_nn.schema import FeatureSchema
from echo_core.behaviour_nn.sim import DesktopSimState
from echo_core.config import EchoCoreConfig
from echo_core.server import create_app


def _sample_feature_vector() -> tuple[FeatureSchema, list[float]]:
    schema = FeatureSchema.load_default()
    features = DesktopSimState(
        context_category="browser",
        activity_state="active",
        energy=0.78,
        engagement=0.58,
        curiosity=0.55,
    ).encode_features()
    return schema, features


def test_shadow_mode_logs_bandit_comparison_without_changing_mlp_output(tmp_path: Path) -> None:
    schema, features = _sample_feature_vector()
    shadow_log = tmp_path / "telemetry" / "shadow_comparisons.jsonl"
    cfg = EchoCoreConfig(data_dir=tmp_path / "echo_o3_shadow")

    app = create_app(cfg, shadow_log_path=shadow_log)
    with TestClient(app) as client:
        # 1. Baseline MLP call (shadow_mode=False)
        base_res = client.post(
            "/v1/behaviour/score",
            json={
                "schema_version": schema.schema_version,
                "schema_hash": schema.schema_hash,
                "features": features,
            },
        )
        assert base_res.status_code == 200
        base_body = base_res.json()
        assert base_body["policy_used"] == "mlp"
        assert base_body["shadow_top_behaviour"] is None

        # 2. Shadow-mode call (`policy_mode="mlp", shadow_mode=True`) preserves exact MLP scores
        shadow_res = client.post(
            "/v1/behaviour/score",
            json={
                "schema_version": schema.schema_version,
                "schema_hash": schema.schema_hash,
                "features": features,
                "policy_mode": "mlp",
                "shadow_mode": True,
            },
        )
        assert shadow_res.status_code == 200
        shadow_body = shadow_res.json()
        assert shadow_body["policy_used"] == "mlp"
        assert shadow_body["model_version"] == base_body["model_version"]
        assert shadow_body["top_behaviour"] == base_body["top_behaviour"]
        assert shadow_body["scores"] == base_body["scores"]
        assert shadow_body["shadow_policy"] is not None
        assert shadow_body["shadow_top_behaviour"] in schema.behaviour_classes
        assert shadow_body["shadow_agreed"] == (
            shadow_body["top_behaviour"] == shadow_body["shadow_top_behaviour"]
        )

        # 3. Inspect /v1/behaviour/shadow summary + persisted JSONL log
        summary_res = client.get("/v1/behaviour/shadow?limit=10")
        assert summary_res.status_code == 200
        summary = summary_res.json()
        assert summary["bandit_available"] is True
        assert summary["total_comparisons"] == 1
        assert len(summary["recent"]) == 1
        assert summary["recent"][0]["mlp_top_behaviour"] == base_body["top_behaviour"]

    lines = [
        json.loads(line)
        for line in shadow_log.read_text(encoding="utf-8").splitlines()
        if line.strip()
    ]
    assert len(lines) == 1
    assert lines[0]["shadow_mode_enabled"] is True
    assert lines[0]["active_policy"] == "mlp"


def test_optin_bandit_activation_and_instant_revert_to_mlp(tmp_path: Path) -> None:
    schema, features = _sample_feature_vector()
    cfg = EchoCoreConfig(data_dir=tmp_path / "echo_o3_revert")

    # Bias bandit clearly toward "sit" on this feature vector so policy switch is observable.
    custom_bandit = DisjointLinUCBBandit(
        config=LinUCBConfig(l2_reg=0.5, conservative_lcb_beta=0.05, softmax_temperature=0.2),
        schema=schema,
        name="linucb_custom_test",
    )
    for _ in range(12):
        custom_bandit.update(features, "sit", reward=4.5, premask_unsafe=False)

    app = create_app(cfg, bandit_policy=custom_bandit)
    with TestClient(app) as client:
        mlp_first = client.post(
            "/v1/behaviour/score",
            json={
                "schema_version": schema.schema_version,
                "schema_hash": schema.schema_hash,
                "features": features,
                "policy_mode": "mlp",
                "shadow_mode": False,
            },
        )
        assert mlp_first.status_code == 200
        mlp_data = mlp_first.json()
        assert mlp_data["policy_used"] == "mlp"

        # Opt-in bandit mode routes primary decision to custom bandit
        bandit_res = client.post(
            "/v1/behaviour/score",
            json={
                "schema_version": schema.schema_version,
                "schema_hash": schema.schema_hash,
                "features": features,
                "policy_mode": "bandit",
                "shadow_mode": True,
            },
        )
        assert bandit_res.status_code == 200
        bandit_data = bandit_res.json()
        assert bandit_data["policy_used"] == "bandit"
        assert bandit_data["model_version"] == "linucb_custom_test"
        assert bandit_data["top_behaviour"] == "sit"
        assert bandit_data["shadow_top_behaviour"] == mlp_data["top_behaviour"]

        # Instant revert back to supervised MLP restores exact scores & top_behaviour immediately
        reverted = client.post(
            "/v1/behaviour/score",
            json={
                "schema_version": schema.schema_version,
                "schema_hash": schema.schema_hash,
                "features": features,
                "policy_mode": "mlp",
                "shadow_mode": False,
            },
        )
        assert reverted.status_code == 200
        reverted_data = reverted.json()
        assert reverted_data["policy_used"] == "mlp"
        assert reverted_data["model_version"] == mlp_data["model_version"]
        assert reverted_data["top_behaviour"] == mlp_data["top_behaviour"]
        assert reverted_data["scores"] == mlp_data["scores"]
