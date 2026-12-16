"""Tests for FastAPI UDS server (`0600`), health, error envelopes, WS & `--ppid` watchdog (`F2`)."""

from __future__ import annotations

import stat
import subprocess
import sys
import tempfile
import time
from pathlib import Path

import httpx
from fastapi.testclient import TestClient

from echo_core.config import EchoCoreConfig
from echo_core.server.app import create_app


def _wait_for_uds_health(
    socket_path: Path,
    proc: subprocess.Popen[str],
    *,
    timeout_seconds: float = 5.0,
) -> httpx.Response:
    deadline = time.monotonic() + timeout_seconds
    last_error: Exception | None = None
    transport = httpx.HTTPTransport(uds=str(socket_path))
    with httpx.Client(transport=transport, base_url="http://echo.local", timeout=1.0) as client:
        while time.monotonic() < deadline:
            if proc.poll() is not None:
                stderr_tail = proc.stderr.read() if proc.stderr else ""
                raise AssertionError(
                    f"UDS server exited early (code={proc.returncode}): {stderr_tail}"
                )
            if socket_path.exists():
                try:
                    response = client.get("/v1/health")
                    if response.status_code == 200:
                        return response
                except Exception as exc:
                    last_error = exc
            time.sleep(0.05)
    raise AssertionError(
        f"UDS server did not become healthy within {timeout_seconds}s: {last_error}"
    )


def test_health_error_envelopes_and_websocket_heartbeat(tmp_path: Path) -> None:
    cfg = EchoCoreConfig(data_dir=tmp_path / "echo_asgi")
    shutdown_reasons: list[str] = []
    app = create_app(
        cfg,
        shutdown_callback=shutdown_reasons.append,
        heartbeat_interval=0.05,
    )

    with TestClient(app) as client:
        health = client.get("/v1/health", headers={"X-Request-ID": "req-health-1"})
        assert health.status_code == 200
        assert health.headers["X-Request-ID"] == "req-health-1"
        body = health.json()
        assert body["status"] == "ok"
        assert body["version"] == "0.1.0"
        assert body["uptime_seconds"] >= 0.0
        subsystem_map = {item["name"]: item for item in body["subsystems"]}
        assert subsystem_map["sqlite"]["status"] == "ready"
        assert "wal" in (subsystem_map["sqlite"]["detail"] or "")
        assert subsystem_map["watchdog"]["status"] == "disabled"

        # 404 uses canonical ErrorEnvelope.
        missing = client.get("/v1/nonexistent")
        assert missing.status_code == 404
        missing_json = missing.json()
        assert missing_json["error"]["code"] == "http_404"
        assert missing_json["error"]["request_id"]

        # 422 uses canonical validation ErrorEnvelope.
        bad_shutdown = client.post("/v1/system/shutdown", json={"reason": ""})
        assert bad_shutdown.status_code == 422
        assert bad_shutdown.json()["error"]["code"] == "validation_error"

        # WS /v1/events sends connected greeting, responds to ping with pong, and emits heartbeat.
        with client.websocket_connect("/v1/events") as ws:
            connected = ws.receive_json()
            assert connected["type"] == "system.connected"
            assert connected["sequence"] >= 1

            ws.send_text("ping")
            seen_types: set[str] = set()
            deadline = time.monotonic() + 1.0
            while time.monotonic() < deadline and not {"pong", "heartbeat"}.issubset(seen_types):
                frame = ws.receive_json()
                seen_types.add(frame["type"])
            assert "pong" in seen_types
            assert "heartbeat" in seen_types

        shutdown = client.post("/v1/system/shutdown", json={"reason": "test_done"})
        assert shutdown.status_code == 200
        assert shutdown.json() == {
            "accepted": True,
            "status": "shutting_down",
            "reason": "test_done",
        }
        time.sleep(0.05)
        assert shutdown_reasons == ["test_done"]


def test_real_uds_socket_permissions_health_and_fast_graceful_shutdown() -> None:
    with tempfile.TemporaryDirectory(prefix="e2u_", dir="/tmp") as short_dir:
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
                "INFO",
            ],
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
        )
        try:
            resp = _wait_for_uds_health(sock_path, proc, timeout_seconds=5.0)
            assert resp.json()["status"] == "ok"

            # Strictly verify 0700 dir and 0600 socket permissions.
            assert stat.S_IMODE(sock_path.parent.stat().st_mode) == 0o700
            assert stat.S_IMODE(sock_path.stat().st_mode) == 0o600

            transport = httpx.HTTPTransport(uds=str(sock_path))
            with httpx.Client(
                transport=transport,
                base_url="http://echo.local",
                timeout=2.0,
            ) as client:
                t0 = time.monotonic()
                shut = client.post("/v1/system/shutdown", json={"reason": "uds_test"})
                assert shut.status_code == 200
                exit_code = proc.wait(timeout=1.5)
                elapsed = time.monotonic() - t0
            assert exit_code == 0
            assert elapsed < 1.0
            assert not sock_path.exists()
        finally:
            if proc.poll() is None:
                proc.kill()
                proc.wait(timeout=2.0)


def test_ppid_watchdog_exits_cleanly_within_2s_of_parent_exit() -> None:
    with tempfile.TemporaryDirectory(prefix="e2p_", dir="/tmp") as short_dir:
        data_dir = Path(short_dir)
        sock_path = data_dir / "run" / "echo.sock"

        mock_parent = subprocess.Popen([sys.executable, "-c", "import time; time.sleep(0.6)"])
        server_proc = subprocess.Popen(
            [
                sys.executable,
                "-m",
                "echo_core.server",
                "--data-dir",
                str(data_dir),
                "--uds",
                str(sock_path),
                "--ppid",
                str(mock_parent.pid),
                "--watchdog-interval",
                "0.1",
            ],
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
        )
        try:
            health = _wait_for_uds_health(sock_path, server_proc, timeout_seconds=5.0)
            assert health.json()["parent_pid"] == mock_parent.pid

            mock_parent.wait(timeout=3.0)
            t_parent_gone = time.monotonic()
            exit_code = server_proc.wait(timeout=2.0)
            exit_delay = time.monotonic() - t_parent_gone

            assert exit_code == 0
            assert exit_delay < 2.0
            assert not sock_path.exists()
        finally:
            if mock_parent.poll() is None:
                mock_parent.kill()
                mock_parent.wait(timeout=2.0)
            if server_proc.poll() is None:
                server_proc.kill()
                server_proc.wait(timeout=2.0)
