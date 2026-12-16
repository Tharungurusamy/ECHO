"""UDS socket binding (`0600`) and Uvicorn runner for `echo_core.server` (`PHASE-F F2`)."""

from __future__ import annotations

import asyncio
import os
import socket
import stat
from pathlib import Path

import uvicorn

from echo_core.config import EchoCoreConfig
from echo_core.security import SecurityPolicyConfig
from echo_core.server.app import create_app


def prepare_uds_socket(socket_path: Path, *, mode: int = 0o600) -> socket.socket:
    """Bind a Unix Domain Socket and apply `0600` permissions before `listen()`."""
    resolved = socket_path.expanduser().resolve()
    encoded_path = str(resolved).encode("utf-8")
    if len(encoded_path) > 103:
        raise ValueError(
            f"UDS socket path exceeds macOS 103-byte sun_path limit "
            f"({len(encoded_path)} bytes): {resolved}"
        )
    resolved.parent.mkdir(parents=True, exist_ok=True)
    os.chmod(resolved.parent, 0o700)

    if resolved.exists() or resolved.is_symlink():
        st = resolved.lstat()
        if not stat.S_ISSOCK(st.st_mode):
            raise RuntimeError(f"Refusing to overwrite non-socket path: {resolved}")
        resolved.unlink()

    sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    try:
        sock.bind(str(resolved))
        os.chmod(resolved, mode)
        sock.listen(128)
        return sock
    except Exception:
        sock.close()
        raise


def serve_uds(
    config: EchoCoreConfig,
    *,
    heartbeat_interval: float = 10.0,
    watchdog_poll_interval: float = 0.25,
) -> None:
    """Start the FastAPI/Uvicorn sidecar over `config.socket_path` (`0600`) cleanly."""
    config.ensure_directories()
    assert config.socket_path is not None

    server_ref: list[uvicorn.Server] = []

    def _on_shutdown(_reason: str) -> None:
        if server_ref:
            server_ref[0].should_exit = True

    app = create_app(
        config,
        security_policy=SecurityPolicyConfig.default_desktop(),
        shutdown_callback=_on_shutdown,
        heartbeat_interval=heartbeat_interval,
        watchdog_poll_interval=watchdog_poll_interval,
    )
    uvicorn_config = uvicorn.Config(
        app=app,
        log_level=config.log_level.lower(),
        access_log=False,
        lifespan="on",
        timeout_graceful_shutdown=2,
    )
    server = uvicorn.Server(uvicorn_config)
    server_ref.append(server)

    sock = prepare_uds_socket(config.socket_path, mode=0o600)
    try:
        asyncio.run(server.serve(sockets=[sock]))
    finally:
        try:
            sock.close()
        finally:
            if config.socket_path.exists():
                with_unlink = config.socket_path
                try:
                    if stat.S_ISSOCK(with_unlink.lstat().st_mode):
                        with_unlink.unlink()
                except OSError:
                    pass
