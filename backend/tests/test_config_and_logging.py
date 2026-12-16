"""Tests for `echo_core` Python version guard, config & redacted logging (`F1`)."""

from __future__ import annotations

import stat
import sys
from pathlib import Path

import pytest

from echo_core import check_python_runtime
from echo_core.config import EchoCoreConfig, default_data_dir
from echo_core.logging_utils import configure_logging, redact_secrets


def test_python_runtime_is_311_or_newer() -> None:
    version = check_python_runtime()
    assert version >= (3, 11)
    assert sys.version_info >= (3, 11)


def test_config_default_and_contained_directories(tmp_path: Path) -> None:
    expected = (Path.home() / "Library" / "Application Support" / "ECHO").resolve()
    assert default_data_dir() == expected

    data_dir = tmp_path / "echo_data"
    cfg = EchoCoreConfig(data_dir=data_dir)
    cfg.ensure_directories()

    assert cfg.db_path == (data_dir / "db" / "echo.db").resolve()
    assert cfg.rag_db_path == (data_dir / "db" / "rag.db").resolve()
    assert cfg.socket_path == (data_dir / "run" / "echo.sock").resolve()
    assert cfg.logs_dir == (data_dir / "logs").resolve()
    assert cfg.config_dir == (data_dir / "config").resolve()
    assert cfg.models_dir == (data_dir / "models").resolve()

    for directory in (
        cfg.data_dir,
        cfg.db_path.parent,
        cfg.socket_path.parent,
        cfg.logs_dir,
        cfg.config_dir,
        cfg.models_dir,
    ):
        assert directory.is_dir()
        assert (directory.stat().st_mode & 0o777) == 0o700


def test_config_rejects_path_escape_outside_data_dir(tmp_path: Path) -> None:
    data_dir = tmp_path / "echo_data"
    outside_db = tmp_path / "outside.db"

    with pytest.raises(ValueError, match="escapes configured data_dir"):
        EchoCoreConfig(data_dir=data_dir, db_path=outside_db)

    with pytest.raises(ValueError, match="escapes configured data_dir"):
        EchoCoreConfig(data_dir=data_dir, socket_path=Path("../escape.sock"))


def test_config_from_env(monkeypatch: pytest.MonkeyPatch, tmp_path: Path) -> None:
    custom_dir = tmp_path / "env_echo"
    monkeypatch.setenv("ECHO_DATA_DIR", str(custom_dir))
    monkeypatch.setenv("ECHO_LOG_LEVEL", "debug")
    monkeypatch.setenv("ECHO_PARENT_PID", "4242")

    cfg = EchoCoreConfig.from_env()
    assert cfg.data_dir == custom_dir.resolve()
    assert cfg.log_level == "DEBUG"
    assert cfg.parent_pid == 4242


def test_secret_redaction_and_rotating_log_permissions(tmp_path: Path) -> None:
    raw = (
        "Using openai sk-proj-abcd1234567890efgh, gemini AIzaSyA1234567890BCDEFG_HI, "
        "Authorization: Bearer tok_super_secret_99, api_key=my_secret_value_42, "
        "password='hidden_password_99'"
    )
    scrubbed = redact_secrets(raw)
    assert "sk-proj-abcd1234567890efgh" not in scrubbed
    assert "AIzaSyA1234567890BCDEFG_HI" not in scrubbed
    assert "tok_super_secret_99" not in scrubbed
    assert "my_secret_value_42" not in scrubbed
    assert "hidden_password_99" not in scrubbed
    assert "[REDACTED]" in scrubbed

    data_dir = tmp_path / "log_data"
    cfg = EchoCoreConfig(
        data_dir=data_dir,
        log_level="INFO",
        log_max_bytes=4_096,
        log_backup_count=2,
    )
    logger = configure_logging(cfg, logger_name="echo_core_test_redact")
    try:
        logger.info(
            "Boot with key=%s and token %s",
            "api_key=secret_arg_1234",
            "sk-ant-api03-abcdef1234567890",
        )
        for idx in range(120):
            logger.info("log-line-%03d Bearer abcdef1234567890 payload=%s", idx, "x" * 40)
        for handler in logger.handlers:
            handler.flush()
    finally:
        for handler in list(logger.handlers):
            logger.removeHandler(handler)
            handler.close()

    assert cfg.logs_dir is not None
    log_file = cfg.logs_dir / "echo_core.log"
    rotated_file = cfg.logs_dir / "echo_core.log.1"
    assert log_file.exists()
    assert rotated_file.exists()
    assert stat.S_IMODE(log_file.stat().st_mode) == 0o600
    assert stat.S_IMODE(cfg.logs_dir.stat().st_mode) == 0o700

    combined_logs = log_file.read_text(encoding="utf-8") + rotated_file.read_text(encoding="utf-8")
    assert "secret_arg_1234" not in combined_logs
    assert "sk-ant-api03-abcdef1234567890" not in combined_logs
    assert "abcdef1234567890" not in combined_logs
    assert "[REDACTED]" in combined_logs

    # Confirm zero log files escaped into parent tmp_path outside configured data_dir.
    assert [p.name for p in tmp_path.iterdir()] == ["log_data"]
