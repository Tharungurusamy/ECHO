"""Tests for PHASE-E Milestone E3: immutable bundles, BehaviourNNService & UDS endpoint."""

from __future__ import annotations

import json
import os
import subprocess
import sys
import tempfile
import time
from pathlib import Path

import httpx
import pytest
from fastapi.testclient import TestClient

from echo_core.behaviour_nn import (
    BehaviourNNService,
    FeatureSchema,
    InvalidFeatureVectorError,
    SchemaHashMismatchError,
    TrainingConfig,
    build_bootstrap_dataset,
    evaluate_golden_cases,
    evaluate_model_on_samples,
    export_model_bundle,
    load_verified_bundle,
    resolve_default_model_bundle_dir,
    train_behaviour_model,
)
from echo_core.config import EchoCoreConfig
from echo_core.server.app import create_app


def _make_short_temp_dir(prefix: str) -> Path:
    return Path(tempfile.mkdtemp(prefix=prefix, dir="/tmp"))


def test_immutable_bundle_export_immutability_and_tamper_detection(tmp_path: Path) -> None:
    schema = FeatureSchema.load_default()
    dataset = build_bootstrap_dataset(seed=42, samples_per_class=40, val_ratio=0.2, schema=schema)
    artifact = train_behaviour_model(
        dataset,
        schema,
        TrainingConfig(seed=42, epochs=20, batch_size=16, early_stopping_patience=10),
    )
    val_m = evaluate_model_on_samples(
        artifact.model,
        artifact.scaler,
        dataset.val,
        schema,
        temperature=artifact.temperature,
    )
    gold_r = evaluate_golden_cases(
        artifact.model,
        artifact.scaler,
        dataset.golden,
        schema,
        temperature=artifact.temperature,
    )

    bundle_dir = export_model_bundle(
        artifact,
        schema,
        val_m,
        gold_r,
        tmp_path,
        model_version="v0.1.0",
        overwrite=False,
    )
    expected_files = (
        "model.pt",
        "scaler.json",
        "feature_schema.json",
        "metrics.json",
        "manifest.json",
    )
    for name in expected_files:
        assert (bundle_dir / name).is_file()

    # Exporting same version without overwrite=True must fail cleanly.
    with pytest.raises(FileExistsError, match="already exists"):
        export_model_bundle(
            artifact,
            schema,
            val_m,
            gold_r,
            tmp_path,
            model_version="v0.1.0",
            overwrite=False,
        )

    # Clean verification succeeds.
    model, scaler, loaded_schema, manifest = load_verified_bundle(
        bundle_dir, expected_schema=schema
    )
    assert manifest.model_version == "v0.1.0"
    assert loaded_schema.schema_hash == schema.schema_hash
    assert manifest.param_count == artifact.param_count

    # Tampering scaler.json triggers cryptographic SHA-256 verification error.
    scaler_file = bundle_dir / "scaler.json"
    os.chmod(scaler_file, 0o600)
    scaler_file.write_text(
        scaler_file.read_text(encoding="utf-8") + "\n ", encoding="utf-8"
    )
    with pytest.raises(ValueError, match="Artifact integrity check failed"):
        load_verified_bundle(bundle_dir, expected_schema=schema)


def test_shipped_bundle_service_and_asgi_validation_errors(tmp_path: Path) -> None:
    bundle_dir = resolve_default_model_bundle_dir(model_version="v0.1.0")
    assert bundle_dir is not None and bundle_dir.is_dir()

    service = BehaviourNNService(bundle_dir)
    sample = build_bootstrap_dataset(seed=42, samples_per_class=20, val_ratio=0.2).golden[0]

    result = service.score(
        sample.features,
        schema_hash=service.schema.schema_hash,
        schema_version=service.schema.schema_version,
    )
    assert result.model_version == "v0.1.0"
    assert result.top_behaviour == sample.label
    assert len(result.ranked) == 10
    assert result.ranked[0].probability == result.confidence
    assert abs(sum(result.scores.values()) - 1.0) < 1e-3

    with pytest.raises(SchemaHashMismatchError, match="Schema hash mismatch"):
        service.score(sample.features, schema_hash="0" * 64)

    with pytest.raises(InvalidFeatureVectorError, match="Expected 32 features"):
        service.score(sample.features[:10], schema_hash=service.schema.schema_hash)

    cfg = EchoCoreConfig(data_dir=tmp_path / "echo_e3")
    app = create_app(cfg, behaviour_service=service)
    with TestClient(app) as client:
        health_res = client.get("/v1/health")
        assert health_res.status_code == 200
        subsystems = {item["name"]: item for item in health_res.json()["subsystems"]}
        assert subsystems["behaviour_nn"]["status"] == "ready"
        assert "version=v0.1.0" in subsystems["behaviour_nn"]["detail"]

        ok_res = client.post(
            "/v1/behaviour/score",
            json={
                "schema_version": 1,
                "schema_hash": service.schema.schema_hash,
                "features": sample.features,
            },
        )
        assert ok_res.status_code == 200
        body = ok_res.json()
        assert body["model_version"] == "v0.1.0"
        assert body["top_behaviour"] == sample.label

        mismatch_res = client.post(
            "/v1/behaviour/score",
            json={
                "schema_version": 1,
                "schema_hash": "deadbeef" * 8,
                "features": sample.features,
            },
        )
        assert mismatch_res.status_code == 422
        assert mismatch_res.json()["error"]["code"] == "schema_hash_mismatch"

        bad_len_res = client.post(
            "/v1/behaviour/score",
            json={
                "schema_version": 1,
                "schema_hash": service.schema.schema_hash,
                "features": [0.5, 0.5],
            },
        )
        assert bad_len_res.status_code == 422
        assert bad_len_res.json()["error"]["code"] == "invalid_features"

        # JSON cannot represent raw NaN safely, verify non-finite rejection via NaN string/float
        nan_res = client.post(
            "/v1/behaviour/score",
            content=json.dumps(
                {
                    "schema_version": 1,
                    "schema_hash": service.schema.schema_hash,
                    "features": [1e400] + [0.0] * 31,
                }
            ).replace("Infinity", "NaN"),
            headers={"Content-Type": "application/json"},
        )
        assert nan_res.status_code == 422
        assert nan_res.json()["error"]["code"] in ("validation_error", "invalid_features")


def test_real_uds_behaviour_score_roundtrip_under_5ms() -> None:
    short_dir = _make_short_temp_dir("echo_e3_")
    socket_path = short_dir / "echo.sock"
    backend_root = Path(__file__).resolve().parents[2]

    proc = subprocess.Popen(
        [
            sys.executable,
            "-m",
            "echo_core.server",
            "--data-dir",
            str(short_dir),
            "--uds",
            str(socket_path),
            "--ppid",
            str(os.getpid()),
            "--log-level",
            "WARNING",
        ],
        cwd=str(backend_root),
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
    )
    try:
        transport = httpx.HTTPTransport(uds=str(socket_path))
        with httpx.Client(transport=transport, base_url="http://localhost", timeout=2.0) as client:
            deadline = time.monotonic() + 8.0
            while time.monotonic() < deadline:
                if socket_path.exists():
                    try:
                        res = client.get("/v1/health")
                        if res.status_code == 200:
                            break
                    except httpx.HTTPError:
                        pass
                time.sleep(0.05)

            health_res = client.get("/v1/health")
            assert health_res.status_code == 200
            subsystems = {item["name"]: item for item in health_res.json()["subsystems"]}
            assert subsystems["behaviour_nn"]["status"] == "ready"

            schema = FeatureSchema.load_default()
            dataset = build_bootstrap_dataset(seed=42, samples_per_class=20)
            golden_features = dataset.golden[0].features
            payload = {
                "schema_version": schema.schema_version,
                "schema_hash": schema.schema_hash,
                "features": golden_features,
            }

            # Warmup + measure 50 batch=1 POST /v1/behaviour/score calls over live UDS
            warm = client.post("/v1/behaviour/score", json=payload)
            assert warm.status_code == 200

            latencies_ms: list[float] = []
            for _ in range(50):
                t0 = time.perf_counter_ns()
                r = client.post("/v1/behaviour/score", json=payload)
                dt_ms = (time.perf_counter_ns() - t0) / 1_000_000.0
                assert r.status_code == 200
                latencies_ms.append(dt_ms)

            mean_ms = sum(latencies_ms) / len(latencies_ms)
            p95_ms = sorted(latencies_ms)[int(0.95 * len(latencies_ms)) - 1]
            assert mean_ms < 5.0, f"Expected UDS batch=1 mean < 5.0 ms, got {mean_ms:.3f} ms"
            assert p95_ms < 5.0, f"Expected UDS batch=1 p95 < 5.0 ms, got {p95_ms:.3f} ms"

            shutdown = client.post("/v1/system/shutdown", json={"reason": "e3_test_done"})
            assert shutdown.status_code == 200
            proc.wait(timeout=3.0)
    finally:
        if proc.poll() is None:
            proc.kill()
            proc.wait(timeout=2.0)
        for root_child in sorted(short_dir.rglob("*"), reverse=True):
            if root_child.is_file() or root_child.is_socket():
                root_child.unlink(missing_ok=True)
            elif root_child.is_dir():
                root_child.rmdir()
        short_dir.rmdir()
