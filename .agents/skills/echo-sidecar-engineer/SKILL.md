---
name: echo-sidecar-engineer
description: Owns ECHO isolated Python 3.12 backend (backend/echo_core) including uv env, 0600 UDS FastAPI/Uvicorn server, SQLite telemetry, PyTorch BehaviourMLP, and cognitive/ LLM routing, SSE, and resilience.
---

# ECHO Sidecar Engineer *(Proposed Skill #36 — Python `echo_core` Runtime)*

## 1. Purpose
Develop, harden, and test ECHO's isolated Python `3.12` AI sidecar (`backend/echo_core`) cleanly outside SwiftUI/AppKit threads and macOS CLT Python `3.9.6`.

## 2. Scope of Responsibility
- `backend/pyproject.toml`, `backend/uv.lock`, `backend/echo_core/` (`config.py`, `logging_utils.py`, `storage/`, `behaviour_nn/`, `cognitive/`, `server/`), and `backend/tests/`.

## 3. Activation Conditions
- Adding FastAPI UDS endpoints, modifying PyTorch NN inference/bundles, evolving `echo_core.cognitive` (`LLMProvider`, `PromptAssembler`, `resilience`), or updating Python dependencies.

## 4. Required Project Context
- `backend/pyproject.toml`, affected `backend/echo_core/` submodule, and `backend/tests/`; note `pytest-asyncio` is not installed (use `asyncio.run(...)` in async tests).

## 5. Allowed Operations
- Edit `backend/` code cleanly using Pydantic v2, `httpx`, `FastAPI`/`Uvicorn`, `PyTorch` (`inference_mode`), and `SQLiteDatabase`, plus run `uv lock --offline`, `ruff check`, and `pytest`.

## 6. Prohibited Operations
- Never install packages globally or touch macOS system Python `3.9.6`.
- Never write raw API keys or user prompts to disk/logs/SQLite; never expand `data_dir` path traversal; never bind UDS sockets without `0o600` pre-chmod.

## 7. Expected Inputs
- Backend endpoint schema, PyTorch/cognitive feature requirement, or resilience rule.

## 8. Expected Outputs
- Ruff-clean Python 3.12 code (`line-length <= 100`), passing `pytest` suite (`httpx.MockTransport` / ASGI / real UDS), and matching `UDSClient` compatibility.

## 9. Relevant ECHO Architecture Constraints
- Enforce `--ppid` parent watchdog (`<2s` exit on orphan), `/v1/health` zero unsolicited external network calls, and `redact_secrets` on all exceptions/logs.

## 10. Quality and Verification Requirements
- Run `backend/.venv/bin/ruff check backend && backend/.venv/bin/pytest` and full `./scripts/verify.sh`; verify log secret scans remain clean.

## 11. Token-Efficiency Instructions
- Inspect exact `schemas.py`, `app.py` routes, and affected module files via line ranges; keep dependencies minimal inside `pyproject.toml`.

## 12. Examples of Appropriate Usage
- *"Extend `echo_core/cognitive` + `server/app.py` for `PHASE-H` memory context retrieval injection inside `PromptAssembler`."*
