"""Rotating, secret-redacting structured logging for `echo_core` (`PHASE-F F1`)."""

from __future__ import annotations

import logging
import os
import re
from logging.handlers import RotatingFileHandler
from pathlib import Path

from echo_core.config import EchoCoreConfig

_SECRET_PATTERNS: tuple[tuple[re.Pattern[str], str], ...] = (
    # Bearer & Authorization headers
    (re.compile(r"(?i)(authorization\s*[:=]\s*bearer\s+)[^\s,;\"']+"), r"\1[REDACTED]"),
    (re.compile(r"(?i)\bbearer\s+[A-Za-z0-9._\-]{8,}"), "Bearer [REDACTED]"),
    # Common API token prefixes (OpenAI/Anthropic/Google/GitHub/Slack)
    (re.compile(r"\bsk-(?:proj-|ant-[a-z0-9]+-)?[A-Za-z0-9_\-]{12,}\b"), "[REDACTED]"),
    (re.compile(r"\bAIza[0-9A-Za-z_\-]{16,}\b"), "[REDACTED]"),
    (re.compile(r"\b(?:ghp|gho|ghu|ghs)_[A-Za-z0-9]{16,}\b"), "[REDACTED]"),
    (re.compile(r"\bxox[baprs]-[A-Za-z0-9\-]{10,}\b"), "[REDACTED]"),
    # Generic key/token/password assignments
    (
        re.compile(
            r"(?i)\b(api[_-]?key|secret|token|password|passwd|access[_-]?key)\b(\s*[:=]\s*)([\"']?)([^\s,;\"']{4,})\3"
        ),
        r"\1\2[REDACTED]",
    ),
)


def redact_secrets(text: str) -> str:
    """Scrub API keys, bearer tokens, and secret assignments before writing to logs."""
    cleaned = text
    for pattern, replacement in _SECRET_PATTERNS:
        cleaned = pattern.sub(replacement, cleaned)
    return cleaned


class SecretRedactingFilter(logging.Filter):
    """Logging filter sanitizing `LogRecord` messages and string arguments in place."""

    def filter(self, record: logging.LogRecord) -> bool:
        if isinstance(record.msg, str):
            record.msg = redact_secrets(record.msg)
        if record.args:
            if isinstance(record.args, dict):
                record.args = {
                    k: redact_secrets(v) if isinstance(v, str) else v
                    for k, v in record.args.items()
                }
            elif isinstance(record.args, tuple):
                record.args = tuple(
                    redact_secrets(arg) if isinstance(arg, str) else arg for arg in record.args
                )
        return True


class SecretRedactingFormatter(logging.Formatter):
    """Formatter guaranteeing the rendered log line (including formatted exceptions) is redacted."""

    def format(self, record: logging.LogRecord) -> str:
        return redact_secrets(super().format(record))


class SecureRotatingFileHandler(RotatingFileHandler):
    """RotatingFileHandler ensuring newly created and rolled log files carry `0600` permissions."""

    def _open(self):  # type: ignore[override]
        stream = super()._open()
        try:
            os.chmod(self.baseFilename, 0o600)
        except OSError:
            pass
        return stream


def configure_logging(config: EchoCoreConfig, logger_name: str = "echo_core") -> logging.Logger:
    """Configure rotating redacted logging strictly inside `config.logs_dir`."""
    config.ensure_directories()
    assert config.logs_dir is not None

    log_path: Path = config.logs_dir / "echo_core.log"
    logger = logging.getLogger(logger_name)
    logger.setLevel(getattr(logging, config.log_level))
    logger.propagate = False

    # Close and clear previous handlers so repeated calls stay clean and leak-free in tests.
    for existing in list(logger.handlers):
        logger.removeHandler(existing)
        try:
            existing.close()
        except Exception:
            pass

    formatter = SecretRedactingFormatter(
        fmt="%(asctime)sZ | %(levelname)s | %(name)s | %(message)s",
        datefmt="%Y-%m-%dT%H:%M:%S",
    )
    redacting_filter = SecretRedactingFilter()

    file_handler = SecureRotatingFileHandler(
        filename=log_path,
        maxBytes=config.log_max_bytes,
        backupCount=config.log_backup_count,
        encoding="utf-8",
    )
    file_handler.setFormatter(formatter)
    file_handler.addFilter(redacting_filter)
    logger.addHandler(file_handler)

    return logger
