"""Sandboxed code execution (`code.run`) and workspace tree inspection (`V2.4`)."""

from __future__ import annotations

import asyncio
import os
import shutil
import sys
import time
from dataclasses import dataclass
from pathlib import Path

from echo_core.logging_utils import redact_secrets

RUNNABLE_CODE_EXTENSIONS: frozenset[str] = frozenset({".py", ".js", ".mjs", ".swift"})

_DEFAULT_TIMEOUT_SECONDS = 10.0
_MAX_TIMEOUT_SECONDS = 15.0
_MIN_TIMEOUT_SECONDS = 1.0
_DEFAULT_MAX_OUTPUT_CHARS = 12_000


class CodeRunnerError(RuntimeError):
    """Raised when a target script cannot be safely executed."""

    def __init__(self, code: str, message: str) -> None:
        super().__init__(message)
        self.code = code
        self.message = message


@dataclass(frozen=True, slots=True)
class CodeRunResult:
    """Bounded result captured from an allowlisted non-shell code execution."""

    path: str
    interpreter: str
    exit_code: int
    stdout: str
    stderr: str
    timed_out: bool
    truncated: bool
    duration_ms: float


@dataclass(frozen=True, slots=True)
class WorkspaceTreeNode:
    """Single non-hidden entry returned when listing a Desktop/Documents folder."""

    path: str
    relative_path: str
    name: str
    is_dir: bool
    extension: str
    byte_size: int


def _truncate_and_redact(text: str, *, max_chars: int) -> tuple[str, bool]:
    scrubbed = redact_secrets(text)
    if len(scrubbed) <= max_chars:
        return scrubbed, False
    return scrubbed[:max_chars] + "\n…[output truncated]", True


def resolve_safe_interpreter(target: Path) -> tuple[str, list[str]]:
    """Map an allowlisted source extension strictly to a direct binary (no shell)."""
    suffix = target.suffix.lower()
    if suffix not in RUNNABLE_CODE_EXTENSIONS:
        supported = ", ".join(sorted(RUNNABLE_CODE_EXTENSIONS))
        raise CodeRunnerError(
            "unsupported_runnable_extension",
            f"Extension '{suffix or '<none>'}' is not runnable. Supported: {supported}.",
        )

    if suffix == ".py":
        return "python3", [sys.executable, "-I", str(target)]

    if suffix in {".js", ".mjs"}:
        node_bin = shutil.which("node")
        if not node_bin:
            raise CodeRunnerError(
                "interpreter_unavailable",
                "Node.js runtime ('node') was not found on PATH.",
            )
        return "node", [node_bin, str(target)]

    swift_bin = shutil.which("swift")
    if not swift_bin:
        raise CodeRunnerError(
            "interpreter_unavailable",
            "Swift CLI ('swift') was not found on PATH.",
        )
    return "swift", [swift_bin, str(target)]


def _build_minimal_env(workdir: Path) -> dict[str, str]:
    """Construct a sterile subprocess env with zero inherited API keys or secrets."""
    safe_path = os.environ.get("PATH", "/usr/bin:/bin:/usr/local/bin:/opt/homebrew/bin")
    return {
        "PATH": safe_path,
        "HOME": str(workdir),
        "TMPDIR": str(workdir),
        "LANG": "en_US.UTF-8",
        "LC_ALL": "en_US.UTF-8",
        "PYTHONNOUSERSITE": "1",
        "PYTHONDONTWRITEBYTECODE": "1",
    }


async def run_sandboxed_code(
    target: Path,
    *,
    timeout_seconds: float = _DEFAULT_TIMEOUT_SECONDS,
    max_output_chars: int = _DEFAULT_MAX_OUTPUT_CHARS,
) -> CodeRunResult:
    """Execute an allowlisted local script without shell expansion and with scrubbed env."""
    if target.name.startswith("."):
        raise CodeRunnerError("forbidden_file_type", "Refusing to execute hidden dotfile.")
    if target.is_symlink():
        raise CodeRunnerError("symlink_rejected", "Refusing to execute symlink target.")
    if not target.is_file():
        raise CodeRunnerError(
            "target_not_file",
            f"Target '{target}' does not exist as a regular file.",
        )

    clamped_timeout = max(
        _MIN_TIMEOUT_SECONDS, min(float(timeout_seconds), _MAX_TIMEOUT_SECONDS)
    )
    clamped_chars = max(256, min(int(max_output_chars), 32_000))
    interpreter_name, command = resolve_safe_interpreter(target)

    started = time.perf_counter()
    process = await asyncio.create_subprocess_exec(
        *command,
        cwd=str(target.parent),
        stdin=asyncio.subprocess.DEVNULL,
        stdout=asyncio.subprocess.PIPE,
        stderr=asyncio.subprocess.PIPE,
        env=_build_minimal_env(target.parent),
    )

    timed_out = False
    try:
        raw_stdout, raw_stderr = await asyncio.wait_for(
            process.communicate(),
            timeout=clamped_timeout,
        )
    except TimeoutError:
        timed_out = True
        process.kill()
        raw_stdout, raw_stderr = await process.communicate()

    elapsed_ms = (time.perf_counter() - started) * 1000.0
    exit_code = int(process.returncode if process.returncode is not None else -1)

    decoded_stdout = raw_stdout.decode("utf-8", errors="replace")
    decoded_stderr = raw_stderr.decode("utf-8", errors="replace")
    clean_stdout, out_truncated = _truncate_and_redact(decoded_stdout, max_chars=clamped_chars)
    clean_stderr, err_truncated = _truncate_and_redact(decoded_stderr, max_chars=clamped_chars)
    if timed_out:
        timeout_note = f"Execution timed out after {clamped_timeout:.1f}s."
        clean_stderr = f"{clean_stderr}\n{timeout_note}".strip()

    return CodeRunResult(
        path=str(target),
        interpreter=interpreter_name,
        exit_code=exit_code,
        stdout=clean_stdout,
        stderr=clean_stderr,
        timed_out=timed_out,
        truncated=out_truncated or err_truncated,
        duration_ms=round(elapsed_ms, 2),
    )


def list_directory_tree(
    root: Path,
    *,
    max_depth: int = 3,
    limit: int = 120,
) -> tuple[list[WorkspaceTreeNode], bool]:
    """List non-hidden files/subfolders under an approved directory, skipping symlinks."""
    if not root.exists() or not root.is_dir():
        raise CodeRunnerError(
            "directory_not_found",
            f"Directory '{root}' does not exist.",
        )
    clamped_depth = max(1, min(int(max_depth), 6))
    clamped_limit = max(1, min(int(limit), 300))

    items: list[WorkspaceTreeNode] = []
    truncated = False

    def _walk(current: Path, depth: int) -> None:
        nonlocal truncated
        if truncated or depth > clamped_depth:
            return
        try:
            children = sorted(
                current.iterdir(),
                key=lambda p: (not p.is_dir(), p.name.lower()),
            )
        except OSError:
            return

        for child in children:
            if child.name.startswith(".") or child.is_symlink():
                continue
            if len(items) >= clamped_limit:
                truncated = True
                return
            is_dir = child.is_dir()
            rel = str(child.relative_to(root)).replace("\\", "/")
            size = 0
            if not is_dir:
                try:
                    size = child.stat().st_size
                except OSError:
                    size = 0
            items.append(
                WorkspaceTreeNode(
                    path=str(child),
                    relative_path=rel,
                    name=child.name,
                    is_dir=is_dir,
                    extension="" if is_dir else child.suffix.lower().lstrip("."),
                    byte_size=size,
                )
            )
            if is_dir and depth < clamped_depth:
                _walk(child, depth + 1)

    _walk(root, 1)
    return items, truncated
