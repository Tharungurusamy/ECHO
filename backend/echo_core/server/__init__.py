"""FastAPI UDS server package for `echo_core`."""

from echo_core.server.app import create_app
from echo_core.server.events import EventHub
from echo_core.server.runtime import prepare_uds_socket, serve_uds
from echo_core.server.schemas import (
    ErrorDetail,
    ErrorEnvelope,
    HealthResponse,
    ServerEventMessage,
    ShutdownRequest,
    ShutdownResponse,
    SubsystemStatus,
)
from echo_core.server.watchdog import is_parent_process_alive, watch_parent_process

__all__ = [
    "ErrorDetail",
    "ErrorEnvelope",
    "EventHub",
    "HealthResponse",
    "ServerEventMessage",
    "ShutdownRequest",
    "ShutdownResponse",
    "SubsystemStatus",
    "create_app",
    "is_parent_process_alive",
    "prepare_uds_socket",
    "serve_uds",
    "watch_parent_process",
]
