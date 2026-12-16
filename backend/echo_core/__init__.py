"""ECHO isolated Python backend (`echo_core`)."""

from __future__ import annotations

import sys

ECHO_CORE_VERSION = "0.1.0"
MINIMUM_PYTHON_VERSION = (3, 11)


def check_python_runtime() -> tuple[int, int, int]:
    """Verify `echo_core` runs under Python 3.11+ rather than macOS CLT Python 3.9."""
    version = sys.version_info[:3]
    if version < MINIMUM_PYTHON_VERSION:
        raise RuntimeError(
            f"echo_core requires Python >= 3.11, found {sys.version.split()[0]}"
        )
    return version
