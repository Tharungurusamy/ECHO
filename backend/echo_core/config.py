"""Typed runtime configuration & strict directory containment for `echo_core` (`PHASE-F F1`)."""

from __future__ import annotations

import os
from pathlib import Path
from typing import Literal

from pydantic import BaseModel, Field, field_validator, model_validator

LogLevel = Literal["DEBUG", "INFO", "WARNING", "ERROR"]


def default_data_dir() -> Path:
    """Return ECHO's Application Support root (`~/Library/Application Support/ECHO`)."""
    return (Path.home() / "Library" / "Application Support" / "ECHO").resolve()


def _resolve_contained_path(base_dir: Path, raw_path: Path | str | None, default_rel: Path) -> Path:
    candidate = (base_dir / default_rel) if raw_path is None else Path(raw_path).expanduser()
    resolved = candidate.resolve() if candidate.is_absolute() else (base_dir / candidate).resolve()
    try:
        resolved.relative_to(base_dir)
    except ValueError as exc:
        raise ValueError(
            f"Configured path '{resolved}' escapes configured data_dir '{base_dir}'."
        ) from exc
    return resolved


class EchoCoreConfig(BaseModel):
    """Validated config keeping all files, sockets, DBs, and logs strictly inside `data_dir`."""

    data_dir: Path = Field(default_factory=default_data_dir)
    db_path: Path | None = None
    rag_db_path: Path | None = None
    socket_path: Path | None = None
    logs_dir: Path | None = None
    config_dir: Path | None = None
    models_dir: Path | None = None
    log_level: LogLevel = "INFO"
    log_max_bytes: int = Field(default=2_097_152, ge=4_096, le=52_428_800)
    log_backup_count: int = Field(default=3, ge=1, le=10)
    parent_pid: int | None = Field(default=None, gt=0)

    @field_validator("data_dir", mode="before")
    @classmethod
    def _normalize_data_dir(cls, value: Path | str) -> Path:
        return Path(value).expanduser().resolve()

    @field_validator("log_level", mode="before")
    @classmethod
    def _normalize_log_level(cls, value: str) -> str:
        return str(value).strip().upper()

    @model_validator(mode="after")
    def _resolve_and_contain_paths(self) -> EchoCoreConfig:
        base = self.data_dir
        self.db_path = _resolve_contained_path(base, self.db_path, Path("db") / "echo.db")
        self.rag_db_path = _resolve_contained_path(base, self.rag_db_path, Path("db") / "rag.db")
        self.socket_path = _resolve_contained_path(
            base, self.socket_path, Path("run") / "echo.sock"
        )
        self.logs_dir = _resolve_contained_path(base, self.logs_dir, Path("logs"))
        self.config_dir = _resolve_contained_path(base, self.config_dir, Path("config"))
        self.models_dir = _resolve_contained_path(base, self.models_dir, Path("models"))
        return self

    def ensure_directories(self) -> None:
        """Create contained Application Support subdirs with strict `0700` permissions."""
        assert self.db_path is not None
        assert self.socket_path is not None
        assert self.logs_dir is not None
        assert self.config_dir is not None
        assert self.models_dir is not None

        directories = (
            self.data_dir,
            self.db_path.parent,
            self.socket_path.parent,
            self.logs_dir,
            self.config_dir,
            self.models_dir,
        )
        for directory in directories:
            directory.mkdir(parents=True, exist_ok=True)
            os.chmod(directory, 0o700)

    @classmethod
    def from_env(cls) -> EchoCoreConfig:
        """Construct configuration from optional `ECHO_*` environment overrides."""
        kwargs: dict[str, object] = {}
        if env_data_dir := os.environ.get("ECHO_DATA_DIR"):
            kwargs["data_dir"] = Path(env_data_dir)
        if env_socket := os.environ.get("ECHO_SOCKET_PATH"):
            kwargs["socket_path"] = Path(env_socket)
        if env_db := os.environ.get("ECHO_DB_PATH"):
            kwargs["db_path"] = Path(env_db)
        if env_level := os.environ.get("ECHO_LOG_LEVEL"):
            kwargs["log_level"] = env_level
        if env_ppid := os.environ.get("ECHO_PARENT_PID"):
            kwargs["parent_pid"] = int(env_ppid)
        return cls(**kwargs)
