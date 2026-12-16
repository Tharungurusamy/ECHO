"""WebSocket heartbeat & event broadcast hub for `WS /v1/events` (`PHASE-F F2`)."""

from __future__ import annotations

import asyncio
from datetime import UTC, datetime
from typing import Any

from fastapi import WebSocket

from echo_core.server.schemas import ServerEventMessage


class EventHub:
    """Thread/async-safe fanout hub managing active `/v1/events` WebSocket connections."""

    def __init__(self) -> None:
        self._clients: set[WebSocket] = set()
        self._lock = asyncio.Lock()
        self._sequence = 0

    @property
    def client_count(self) -> int:
        return len(self._clients)

    async def connect(self, websocket: WebSocket) -> None:
        await websocket.accept()
        async with self._lock:
            self._clients.add(websocket)

    async def disconnect(self, websocket: WebSocket) -> None:
        async with self._lock:
            self._clients.discard(websocket)

    async def send_personal(
        self,
        websocket: WebSocket,
        event_type: str,
        payload: dict[str, Any] | None = None,
    ) -> None:
        message = self._build_message(event_type=event_type, payload=payload or {})
        await websocket.send_text(message.model_dump_json())

    async def broadcast(
        self,
        event_type: str,
        payload: dict[str, Any] | None = None,
    ) -> int:
        message = self._build_message(event_type=event_type, payload=payload or {})
        serialized = message.model_dump_json()

        async with self._lock:
            targets = list(self._clients)

        stale: list[WebSocket] = []
        delivered = 0
        for client in targets:
            try:
                await client.send_text(serialized)
                delivered += 1
            except Exception:
                stale.append(client)

        if stale:
            async with self._lock:
                for client in stale:
                    self._clients.discard(client)
        return delivered

    async def close_all(self, code: int = 1001, reason: str = "Server shutting down") -> None:
        async with self._lock:
            targets = list(self._clients)
            self._clients.clear()

        for client in targets:
            try:
                await client.close(code=code, reason=reason)
            except Exception:
                pass

    def _build_message(self, event_type: str, payload: dict[str, Any]) -> ServerEventMessage:
        self._sequence += 1
        return ServerEventMessage(
            type=event_type,
            timestamp=datetime.now(tz=UTC).isoformat(),
            sequence=self._sequence,
            payload=payload,
        )
