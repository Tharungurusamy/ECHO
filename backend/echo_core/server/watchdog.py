"""Asynchronous parent-PID watchdog preventing orphaned `echo_core` sidecar processes (`F2`)."""

from __future__ import annotations

import asyncio
import os
from collections.abc import Awaitable, Callable


def is_parent_process_alive(expected_ppid: int) -> bool:
    """Return False once the expected parent process exits or reparents away."""
    if expected_ppid <= 0:
        return False

    current_ppid = os.getppid()
    if current_ppid != expected_ppid and current_ppid == 1:
        return False

    try:
        os.kill(expected_ppid, 0)
    except ProcessLookupError:
        return False
    except PermissionError:
        return True
    except OSError:
        return False

    return True


async def watch_parent_process(
    parent_pid: int,
    on_parent_lost: Callable[[], Awaitable[None] | None],
    *,
    poll_interval: float = 0.25,
    stop_event: asyncio.Event | None = None,
) -> None:
    """Poll parent PID until exit/reparenting, then trigger shutdown cleanly."""
    interval = max(0.05, min(float(poll_interval), 5.0))
    while True:
        if stop_event is not None and stop_event.is_set():
            return
        if not is_parent_process_alive(parent_pid):
            result = on_parent_lost()
            if asyncio.iscoroutine(result):
                await result
            return
        await asyncio.sleep(interval)
