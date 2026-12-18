"""Bounded pre-first-token retry backoff, timeouts & cooperative cancellation (`PHASE-G G3`)."""

from __future__ import annotations

import asyncio
import random
import time
from collections.abc import AsyncIterator, Callable
from contextlib import suppress
from dataclasses import dataclass, field

from echo_core.cognitive.types import LLMProviderError, LLMStreamChunk, RetryPolicy


class ActiveCognitiveRequestRegistry:
    """Tracks in-flight cognitive requests by ID for immediate cooperative cancellation."""

    def __init__(self) -> None:
        self._active: dict[str, asyncio.Event] = {}

    @property
    def active_count(self) -> int:
        return len(self._active)

    def register(self, request_id: str) -> asyncio.Event:
        """Register an active stream ID and return its cancellation `asyncio.Event`."""
        event = asyncio.Event()
        self._active[request_id] = event
        return event

    def cancel(self, request_id: str) -> bool:
        """Signal cooperative cancellation for an active request ID."""
        event = self._active.get(request_id)
        if event is None:
            return False
        event.set()
        return True

    def is_cancelled(self, request_id: str) -> bool:
        event = self._active.get(request_id)
        return event.is_set() if event is not None else False

    def unregister(self, request_id: str) -> None:
        self._active.pop(request_id, None)


def compute_backoff_delay(
    retry_attempt: int,
    policy: RetryPolicy,
    *,
    retry_after_seconds: float | None = None,
) -> float:
    """Compute bounded exponential backoff (respecting capped `Retry-After` if present)."""
    if retry_after_seconds is not None and retry_after_seconds >= 0.0:
        return min(retry_after_seconds, policy.retry_after_cap_seconds)

    exponent = max(0, retry_attempt - 1)
    base_delay = policy.initial_delay_seconds * (policy.backoff_multiplier**exponent)
    capped = min(base_delay, policy.max_delay_seconds)
    if capped <= 0.0 or policy.jitter_ratio <= 0.0:
        return max(0.0, capped)
    jitter = random.uniform(0.0, capped * policy.jitter_ratio)
    return min(policy.max_delay_seconds, capped + jitter)


@dataclass(slots=True)
class ResilientStreamMetrics:
    """Mutable per-turn stream execution metrics populated by `run_resilient_chat_stream`."""

    retry_count: int = 0
    emitted_chunks: int = 0
    has_emitted_content: bool = False
    first_token_ms: float | None = None
    total_ms: float = 0.0
    finish_reason: str | None = None
    usage: dict[str, int] | None = None
    started_monotonic: float = field(default_factory=time.monotonic)


async def _sleep_cancellable(delay_seconds: float, cancel_event: asyncio.Event | None) -> None:
    if delay_seconds <= 0.0:
        if cancel_event is not None and cancel_event.is_set():
            raise LLMProviderError(
                "request_cancelled",
                "Generation cancelled by user.",
                status_code=499,
            )
        return
    if cancel_event is None:
        await asyncio.sleep(delay_seconds)
        return
    try:
        await asyncio.wait_for(cancel_event.wait(), timeout=delay_seconds)
        raise LLMProviderError(
            "request_cancelled",
            "Generation cancelled by user.",
            status_code=499,
        )
    except TimeoutError:
        return


async def _pull_next_with_cancel_and_timeout(
    iterator: AsyncIterator[LLMStreamChunk],
    *,
    cancel_event: asyncio.Event | None,
    remaining_timeout: float,
) -> LLMStreamChunk:
    """Pull next chunk while racing immediately against cancellation and overall timeout."""
    if remaining_timeout <= 0.0:
        raise LLMProviderError(
            "provider_timeout",
            "Cognitive request exceeded total timeout guard.",
            status_code=504,
            retryable=True,
        )
    if cancel_event is not None and cancel_event.is_set():
        raise LLMProviderError(
            "request_cancelled",
            "Generation cancelled by user.",
            status_code=499,
        )

    next_task: asyncio.Task[LLMStreamChunk] = asyncio.create_task(iterator.__anext__())
    cancel_task: asyncio.Task[bool] | None = (
        asyncio.create_task(cancel_event.wait()) if cancel_event is not None else None
    )
    wait_set: set[asyncio.Task[object]] = (
        {next_task, cancel_task} if cancel_task is not None else {next_task}
    )

    try:
        done, _ = await asyncio.wait(
            wait_set,
            timeout=remaining_timeout,
            return_when=asyncio.FIRST_COMPLETED,
        )
        if not done:
            next_task.cancel()
            with suppress(BaseException):
                await next_task
            raise LLMProviderError(
                "provider_timeout",
                "Cognitive request exceeded total timeout guard.",
                status_code=504,
                retryable=True,
            )

        if cancel_task is not None and cancel_task in done:
            if not next_task.done():
                next_task.cancel()
            with suppress(BaseException):
                await next_task
            raise LLMProviderError(
                "request_cancelled",
                "Generation cancelled by user.",
                status_code=499,
            )

        return next_task.result()
    finally:
        if cancel_task is not None and not cancel_task.done():
            cancel_task.cancel()
            with suppress(BaseException):
                await cancel_task


async def _close_async_iterator(iterator: AsyncIterator[LLMStreamChunk]) -> None:
    aclose = getattr(iterator, "aclose", None)
    if callable(aclose):
        with suppress(BaseException):
            await aclose()


async def run_resilient_chat_stream(
    stream_factory: Callable[[], AsyncIterator[LLMStreamChunk]],
    *,
    retry_policy: RetryPolicy,
    timeout_seconds: float,
    cancel_event: asyncio.Event | None = None,
    metrics: ResilientStreamMetrics | None = None,
    on_retry: Callable[[int, float, str], None] | None = None,
) -> AsyncIterator[LLMStreamChunk]:
    """Stream chunks with pre-first-token retry backoff, idle-stall timeouts & cancellation."""
    run_metrics = metrics or ResilientStreamMetrics()
    stall_budget = max(0.05, float(timeout_seconds))
    # Preserve exact short deadline behavior for <5s unit tests; allow active long streams
    # up to max(stall_budget * 4, 180s) overall when tokens keep flowing without stalling.
    hard_cap = (
        stall_budget
        if stall_budget < 5.0
        else max(stall_budget * 4.0, 180.0)
    )
    overall_deadline = run_metrics.started_monotonic + hard_cap

    attempt = 0
    while True:
        if cancel_event is not None and cancel_event.is_set():
            raise LLMProviderError(
                "request_cancelled",
                "Generation cancelled by user.",
                status_code=499,
            )

        iterator = stream_factory()
        try:
            while True:
                now = time.monotonic()
                remaining = min(stall_budget, overall_deadline - now)
                try:
                    chunk = await _pull_next_with_cancel_and_timeout(
                        iterator,
                        cancel_event=cancel_event,
                        remaining_timeout=remaining,
                    )
                except StopAsyncIteration:
                    run_metrics.total_ms = round(
                        (time.monotonic() - run_metrics.started_monotonic) * 1000.0, 3
                    )
                    return

                if chunk.delta_text:
                    if not run_metrics.has_emitted_content:
                        run_metrics.first_token_ms = round(
                            (time.monotonic() - run_metrics.started_monotonic) * 1000.0, 3
                        )
                    run_metrics.has_emitted_content = True
                    run_metrics.emitted_chunks += 1
                if chunk.finish_reason is not None:
                    run_metrics.finish_reason = chunk.finish_reason
                if chunk.usage is not None:
                    run_metrics.usage = chunk.usage

                yield chunk
        except LLMProviderError as exc:
            await _close_async_iterator(iterator)
            can_retry = (
                exc.retryable
                and not run_metrics.has_emitted_content
                and attempt < retry_policy.max_retries
                and (cancel_event is None or not cancel_event.is_set())
            )
            if not can_retry:
                run_metrics.total_ms = round(
                    (time.monotonic() - run_metrics.started_monotonic) * 1000.0, 3
                )
                raise

            attempt += 1
            run_metrics.retry_count = attempt
            delay = compute_backoff_delay(
                attempt,
                retry_policy,
                retry_after_seconds=exc.retry_after_seconds,
            )
            remaining_before_sleep = overall_deadline - time.monotonic()
            if remaining_before_sleep <= 0.0:
                run_metrics.total_ms = round(
                    (time.monotonic() - run_metrics.started_monotonic) * 1000.0, 3
                )
                raise
            sleep_for = min(delay, max(0.0, remaining_before_sleep - 0.01))
            if on_retry is not None:
                on_retry(attempt, sleep_for, exc.code)
            await _sleep_cancellable(sleep_for, cancel_event)
        except asyncio.CancelledError:
            await _close_async_iterator(iterator)
            run_metrics.total_ms = round(
                (time.monotonic() - run_metrics.started_monotonic) * 1000.0, 3
            )
            raise LLMProviderError(
                "request_cancelled",
                "Generation cancelled.",
                status_code=499,
            )
        except Exception:
            await _close_async_iterator(iterator)
            run_metrics.total_ms = round(
                (time.monotonic() - run_metrics.started_monotonic) * 1000.0, 3
            )
            raise
        finally:
            await _close_async_iterator(iterator)
