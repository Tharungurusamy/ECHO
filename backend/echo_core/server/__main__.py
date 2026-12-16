"""CLI entrypoint for launching `echo_core` (`python -m echo_core.server`)."""

from __future__ import annotations

import argparse
from pathlib import Path

from echo_core import check_python_runtime
from echo_core.config import EchoCoreConfig, default_data_dir
from echo_core.server.runtime import serve_uds


def build_arg_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(prog="echo_core.server", description="ECHO Python AI sidecar")
    parser.add_argument(
        "--data-dir",
        type=Path,
        default=default_data_dir(),
        help="Application Support directory containing db/, run/, logs/, config/, models/",
    )
    parser.add_argument(
        "--uds",
        "--socket-path",
        dest="socket_path",
        type=Path,
        default=None,
        help="Unix Domain Socket path inside data-dir (default: <data-dir>/run/echo.sock)",
    )
    parser.add_argument(
        "--ppid",
        type=int,
        default=None,
        help="Parent Echo.app PID monitored by the async orphan-prevention watchdog",
    )
    parser.add_argument(
        "--log-level",
        type=str,
        default="INFO",
        help="Logging level (DEBUG, INFO, WARNING, ERROR)",
    )
    parser.add_argument(
        "--heartbeat-interval",
        type=float,
        default=10.0,
        help="WebSocket /v1/events heartbeat interval in seconds",
    )
    parser.add_argument(
        "--watchdog-interval",
        type=float,
        default=0.25,
        help="Parent-PID watchdog poll interval in seconds",
    )
    return parser


def main(argv: list[str] | None = None) -> int:
    check_python_runtime()
    args = build_arg_parser().parse_args(argv)
    config = EchoCoreConfig(
        data_dir=args.data_dir,
        socket_path=args.socket_path,
        parent_pid=args.ppid,
        log_level=args.log_level,
    )
    serve_uds(
        config,
        heartbeat_interval=args.heartbeat_interval,
        watchdog_poll_interval=args.watchdog_interval,
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
