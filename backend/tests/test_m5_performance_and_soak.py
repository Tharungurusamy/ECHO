"""Apple Silicon M5 live UDS latency & 3,000-tick accelerated soak stability tests (`P2`)."""

from __future__ import annotations

import gc
import subprocess
import sys
import tempfile
import time
import tracemalloc
from pathlib import Path

import httpx

from echo_core.behaviour_nn.bandits import ShadowPolicyScorer
from echo_core.behaviour_nn.schema import FeatureSchema
from echo_core.behaviour_nn.service import BehaviourNNService
from echo_core.behaviour_nn.sim import DesktopSimState
from echo_core.config import EchoCoreConfig
from echo_core.rag import (
    DEFAULT_CACHE_CAPACITY,
    DualIndexStore,
    HybridRetriever,
    LocalEmbedder,
    RagIngestionPipeline,
    SourceRegistry,
)
from echo_core.storage.sqlite import SQLiteDatabase


def _percentile(sorted_vals: list[float], pct: float) -> float:
    if not sorted_vals:
        return 0.0
    idx = min(len(sorted_vals) - 1, max(0, int(round((pct / 100.0) * (len(sorted_vals) - 1)))))
    return sorted_vals[idx]


def test_live_uds_behaviour_latency_budgets() -> None:
    schema = FeatureSchema.load_default()
    features = DesktopSimState(
        context_category="development",
        activity_state="active",
        is_typing_suppressed=True,
        typing_recency_norm=0.9,
    ).encode_features()

    with tempfile.TemporaryDirectory(prefix="ep2_", dir="/tmp") as short_dir:
        data_dir = Path(short_dir)
        sock_path = data_dir / "run" / "echo.sock"

        proc = subprocess.Popen(
            [
                sys.executable,
                "-m",
                "echo_core.server",
                "--data-dir",
                str(data_dir),
                "--uds",
                str(sock_path),
                "--log-level",
                "WARNING",
            ],
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
        )
        try:
            transport = httpx.HTTPTransport(uds=str(sock_path))
            with httpx.Client(
                transport=transport,
                base_url="http://echo.local",
                timeout=3.0,
            ) as client:
                deadline = time.monotonic() + 8.0
                healthy = False
                while time.monotonic() < deadline:
                    if sock_path.exists():
                        try:
                            if client.get("/v1/health").status_code == 200:
                                healthy = True
                                break
                        except Exception:
                            pass
                    time.sleep(0.05)
                assert healthy, "UDS sidecar failed to become healthy within 8s"

                # Warmup before timing
                for _ in range(5):
                    assert (
                        client.post(
                            "/v1/behaviour/score",
                            json={
                                "schema_version": schema.schema_version,
                                "schema_hash": schema.schema_hash,
                                "features": features,
                                "policy_mode": "mlp",
                                "shadow_mode": True,
                            },
                        ).status_code
                        == 200
                    )

                mlp_latencies_ms: list[float] = []
                shadow_latencies_ms: list[float] = []
                for _ in range(100):
                    t0 = time.perf_counter_ns()
                    r_mlp = client.post(
                        "/v1/behaviour/score",
                        json={
                            "schema_version": schema.schema_version,
                            "schema_hash": schema.schema_hash,
                            "features": features,
                        },
                    )
                    mlp_latencies_ms.append((time.perf_counter_ns() - t0) / 1_000_000.0)
                    assert r_mlp.status_code == 200

                    t1 = time.perf_counter_ns()
                    r_sh = client.post(
                        "/v1/behaviour/score",
                        json={
                            "schema_version": schema.schema_version,
                            "schema_hash": schema.schema_hash,
                            "features": features,
                            "policy_mode": "mlp",
                            "shadow_mode": True,
                        },
                    )
                    shadow_latencies_ms.append((time.perf_counter_ns() - t1) / 1_000_000.0)
                    assert r_sh.status_code == 200

                mlp_sorted = sorted(mlp_latencies_ms)
                sh_sorted = sorted(shadow_latencies_ms)
                mlp_mean = sum(mlp_sorted) / len(mlp_sorted)
                mlp_p95 = _percentile(mlp_sorted, 95)
                sh_mean = sum(sh_sorted) / len(sh_sorted)
                sh_p95 = _percentile(sh_sorted, 95)

                # Live UDS round-trip must stay well below ECHO's 25 ms fail-open timeout budget
                assert mlp_mean < 10.0, f"MLP UDS mean {mlp_mean:.2f}ms too high"
                assert mlp_p95 < 15.0, f"MLP UDS p95 {mlp_p95:.2f}ms too high"
                assert sh_mean < 10.0, f"Shadow UDS mean {sh_mean:.2f}ms too high"
                assert sh_p95 < 15.0, f"Shadow UDS p95 {sh_p95:.2f}ms too high"

                shut_res = client.post("/v1/system/shutdown", json={"reason": "p2_done"})
                assert shut_res.status_code == 200
                proc.wait(timeout=4.0)
        finally:
            if proc.poll() is None:
                proc.terminate()
                proc.wait(timeout=2.0)


def test_sustained_3000_tick_soak_and_memory_stability(tmp_path: Path) -> None:
    cfg = EchoCoreConfig(data_dir=tmp_path / "echo_p2_soak")
    nn_service = BehaviourNNService.from_config(cfg)
    assert nn_service is not None
    schema = nn_service.schema
    scorer = ShadowPolicyScorer(mlp_service=nn_service, max_history=256)

    db = SQLiteDatabase.from_config(cfg)
    db.run_migrations()
    embedder = LocalEmbedder()
    dual = DualIndexStore(db, embedder)
    note = tmp_path / "note.md"
    note.write_text(
        "# Soak Note\nBounded LRU embedding and RRF retrieval check.\n",
        encoding="utf-8",
    )
    RagIngestionPipeline(SourceRegistry(db), dual_index=dual).ingest_file(note, collection="soak")
    retriever = HybridRetriever(dual)

    features = DesktopSimState(
        context_category="browser", activity_state="active"
    ).encode_features()

    # Warm caches before measuring net heap delta across 3,000 ticks
    for idx in range(50):
        scorer.score(
            features,
            schema_hash=schema.schema_hash,
            schema_version=schema.schema_version,
            shadow_mode=True,
        )
        _ = retriever.search(f"soak query {idx % 10}", limit=3)

    gc.collect()
    tracemalloc.start()
    snap_before = tracemalloc.take_snapshot()

    for idx in range(3000):
        mutated = list(features)
        mutated[0] = (idx % 100) / 100.0
        res = scorer.score(
            mutated,
            schema_hash=schema.schema_hash,
            schema_version=schema.schema_version,
            shadow_mode=True,
        )
        assert res.policy_used == "mlp"
        if idx % 10 == 0:
            hits = retriever.search(f"bounded rrf query {idx}", limit=2)
            assert isinstance(hits, list)

    gc.collect()
    snap_after = tracemalloc.take_snapshot()
    tracemalloc.stop()

    stats = snap_after.compare_to(snap_before, "lineno")
    net_delta_bytes = sum(stat.size_diff for stat in stats)
    net_delta_kib = net_delta_bytes / 1024.0

    # History deque and embedding LRU must remain strictly capped across 3,000 ticks
    summary = scorer.summary(limit=256)
    assert summary.total_comparisons == 3050
    assert len(summary.recent) == 256
    assert embedder.stats().cache_size <= DEFAULT_CACHE_CAPACITY
    # Net Python heap growth across 3,000 ticks must remain bounded (< 1 MiB)
    assert net_delta_kib < 1024.0, (
        f"Heap grew unexpectedly across 3,000 ticks: {net_delta_kib:.1f} KiB"
    )
