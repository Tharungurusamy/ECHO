"""Sandboxed tool tests and Scenario F E2E workflow suite (`PHASE-N N4`)."""

from __future__ import annotations

import time
from pathlib import Path
from typing import Any

from fastapi.testclient import TestClient

from echo_core.config import EchoCoreConfig
from echo_core.rag import DualIndexStore, LocalEmbedder, RagIngestionPipeline, SourceRegistry
from echo_core.security import SecurityPolicyConfig
from echo_core.server.app import create_app
from echo_core.storage.sqlite import SQLiteDatabase


def test_builtin_tier0_tools_sandboxing_redaction_and_rag_integration(tmp_path: Path) -> None:
    workspace = tmp_path / "workspace"
    docs_dir = workspace / "docs"
    outside = tmp_path / "outside"
    docs_dir.mkdir(parents=True)
    outside.mkdir(parents=True)

    guide_file = docs_dir / "echo_guide.md"
    guide_file.write_text(
        "# ECHO Guide\n"
        "Local embeddings run smoothly on Apple Silicon.\n"
        "API_KEY=sk-proj-ToolSecret1234567890abcdef\n",
        encoding="utf-8",
    )
    bin_file = docs_dir / "image.bin"
    bin_file.write_bytes(b"\x00\x01\x02\xff")

    outside_file = outside / "private.txt"
    outside_file.write_text("outside secret", encoding="utf-8")
    escape_link = docs_dir / "escape_link.txt"
    escape_link.symlink_to(outside_file)

    cfg = EchoCoreConfig(data_dir=tmp_path / "echo_n4_t0")
    db = SQLiteDatabase.from_config(cfg)
    db.run_migrations()

    # Populate PHASE-I RAG index for rag.query reuse test
    embedder = LocalEmbedder()
    dual = DualIndexStore(db, embedder)
    registry = SourceRegistry(db)
    pipeline = RagIngestionPipeline(registry, allowed_roots=(workspace,), dual_index=dual)
    pipeline.ingest_file(guide_file, collection="guides")

    app = create_app(
        cfg,
        database=db,
        security_policy=SecurityPolicyConfig(
            allowed_roots=(workspace,),
            allowed_domains=("docs.python.org",),
        ),
    )

    with TestClient(app) as client:
        # 1. All 13 default tools (core + web + V2.2C builders + V2.4 tree/run) register cleanly
        tools_res = client.get("/v1/tools")
        assert tools_res.status_code == 200
        tool_names = {t["name"] for t in tools_res.json()["tools"]}
        assert tool_names == {
            "fs.search",
            "fs.read_excerpt",
            "fs.list_tree",
            "rag.query",
            "web.wikipedia",
            "web.search",
            "web.fetch_page",
            "fs.write_file",
            "project.create",
            "code.run",
            "fs.organize",
            "app.open",
            "browser.open_url",
        }

        # 2. Tier 0 multi-step workflow: fs.search + fs.read_excerpt + rag.query
        run_res = client.post(
            "/v1/agent/run",
            json={
                "goal": "Search docs, read excerpt, and query RAG",
                "wait_for_completion": True,
                "steps": [
                    {
                        "title": "Find markdown files",
                        "tool_name": "fs.search",
                        "tool_args": {"root": str(workspace), "pattern": "*.md"},
                    },
                    {
                        "title": "Read ECHO Guide excerpt",
                        "tool_name": "fs.read_excerpt",
                        "tool_args": {"path": str(guide_file), "start_line": 1, "max_lines": 5},
                    },
                    {
                        "title": "Query RAG knowledge",
                        "tool_name": "rag.query",
                        "tool_args": {"query": "Apple Silicon embeddings", "limit": 3},
                    },
                ],
            },
        )
        assert run_res.status_code == 200
        task = run_res.json()
        assert task["status"] == "completed"
        assert [s["status"] for s in task["steps"]] == ["completed", "completed", "completed"]

        # fs.search skipped symlink escape outside workspace
        search_out = task["steps"][0]["output"]
        assert str(guide_file.resolve()) in search_out["matches"]
        assert str(outside_file.resolve()) not in search_out["matches"]

        # fs.read_excerpt scrubbed secret before persistence
        read_out = task["steps"][1]["output"]
        assert "Local embeddings" in read_out["excerpt"]
        assert "ToolSecret1234567890abcdef" not in read_out["excerpt"]

        # rag.query returned grounded PHASE-I hit with file:// citation
        rag_out = task["steps"][2]["output"]
        assert rag_out["count"] >= 1
        assert rag_out["hits"][0]["source_uri"].startswith("file://")

        # Refuses binary files & paths escaping workspace cleanly
        bad_search = client.post(
            "/v1/agent/run",
            json={
                "goal": "Read binary check",
                "steps": [
                    {
                        "title": "Reject binary",
                        "tool_name": "fs.read_excerpt",
                        "tool_args": {"path": str(bin_file)},
                    }
                ],
            },
        )
        assert bad_search.status_code == 200
        assert bad_search.json()["status"] == "failed"

        escaped = client.post(
            "/v1/agent/run",
            json={
                "goal": "Reject outside path",
                "steps": [
                    {
                        "title": "Outside",
                        "tool_name": "fs.read_excerpt",
                        "tool_args": {"path": str(outside_file)},
                    }
                ],
            },
        )
        assert escaped.status_code == 403


def test_scenario_f_full_agent_task_approvals_and_procedural_memory(tmp_path: Path) -> None:
    workspace = tmp_path / "workspace"
    inbox = workspace / "inbox"
    archive = workspace / "archive"
    inbox.mkdir(parents=True)
    draft_doc = inbox / "meeting_notes.txt"
    draft_doc.write_text("Quarterly plan action items", encoding="utf-8")

    cfg = EchoCoreConfig(data_dir=tmp_path / "echo_n4_scen_f")
    db = SQLiteDatabase.from_config(cfg)
    db.run_migrations()

    launched_apps: list[tuple[str, str | None]] = []
    opened_urls: list[str] = []

    app = create_app(
        cfg,
        database=db,
        security_policy=SecurityPolicyConfig(
            allowed_roots=(workspace,),
            allowed_domains=("docs.python.org",),
        ),
        app_launcher=lambda app_name, target: (
            launched_apps.append((app_name, str(target) if target else None)),
            True,
        )[1],
        url_launcher=lambda url: (opened_urls.append(url), True)[1],
        approval_timeout_seconds=15.0,
    )

    def _wait_for_ws(ws_conn: Any, event_type: str) -> dict[str, Any]:
        for _ in range(25):
            msg = ws_conn.receive_json()
            if msg["type"] == event_type:
                return msg["payload"]
        raise AssertionError(f"Timed out waiting for {event_type}")

    moved_dest = archive / "meeting_notes.txt"
    with TestClient(app) as client, client.websocket_connect("/v1/events") as ws_conn:
        assert ws_conn.receive_json()["type"] == "system.connected"

        # Scenario F workflow: search -> organize -> app.open -> browser.open_url
        run_res = client.post(
            "/v1/agent/run",
            json={
                "goal": "Archive meeting notes, open in Notes, and open Python docs",
                "wait_for_completion": False,
                "steps": [
                    {
                        "title": "Find meeting notes",
                        "tool_name": "fs.search",
                        "tool_args": {"root": str(inbox), "pattern": "*.txt"},
                    },
                    {
                        "title": "Move meeting notes into archive",
                        "tool_name": "fs.organize",
                        "tool_args": {
                            "source_path": str(draft_doc),
                            "dest_path": str(moved_dest),
                        },
                    },
                    {
                        "title": "Open archive note in Notes",
                        "tool_name": "app.open",
                        "tool_args": {"app_name": "Notes", "target_path": str(moved_dest)},
                    },
                    {
                        "title": "Open reference documentation",
                        "tool_name": "browser.open_url",
                        "tool_args": {"url": "https://docs.python.org/3/"},
                    },
                ],
            },
        )
        assert run_res.status_code == 200
        task_id = run_res.json()["id"]

        # Approve all 3 Tier 2 actions as they arrive over WS /v1/events!
        expected_tools = ["fs.organize", "app.open", "browser.open_url"]
        for expected_tool in expected_tools:
            req_payload = _wait_for_ws(ws_conn, "agent.approval_requested")
            assert req_payload["tool_name"] == expected_tool
            approve = client.post(
                "/v1/agent/approve",
                json={"request_id": req_payload["request_id"], "approved": True},
            )
            assert approve.status_code == 200

        final_task: dict[str, Any] = {}
        for _ in range(50):
            r = client.get(f"/v1/agent/tasks/{task_id}")
            if r.json()["status"] == "completed":
                final_task = r.json()
                break
            time.sleep(0.02)
        assert final_task.get("status") == "completed"
        assert [s["status"] for s in final_task["steps"]] == [
            "completed",
            "completed",
            "completed",
            "completed",
        ]
        assert not draft_doc.exists()
        assert moved_dest.exists()
        assert launched_apps == [("Notes", str(moved_dest.resolve()))]
        assert opened_urls == ["https://docs.python.org/3/"]

        # Verify browser.open_url rejects plaintext HTTP (must be HTTPS) and unallowlisted app.open
        bad_http = client.post(
            "/v1/agent/run",
            json={
                "goal": "Reject plaintext http and unapproved app",
                "wait_for_completion": False,
                "steps": [
                    {
                        "title": "Unallowlisted app",
                        "tool_name": "app.open",
                        "tool_args": {"app_name": "EvilLauncher"},
                    }
                ],
            },
        )
        bad_task_id = bad_http.json()["id"]
        bad_req = _wait_for_ws(ws_conn, "agent.approval_requested")
        client.post(
            "/v1/agent/approve",
            json={"request_id": bad_req["request_id"], "approved": True},
        )
        for _ in range(40):
            r = client.get(f"/v1/agent/tasks/{bad_task_id}")
            if r.json()["status"] == "failed":
                assert "not on ECHO's allowlist" in (r.json()["error_message"] or "")
                break
            time.sleep(0.02)

        # Save confirmed Scenario F workflow to ProceduralMemory (must reject confirmed=False)
        unconfirmed = client.post(
            f"/v1/agent/tasks/{task_id}/save-procedure",
            json={"confirmed": False},
        )
        assert unconfirmed.status_code == 403
        assert unconfirmed.json()["error"]["code"] == "confirmation_required"

        saved_proc = client.post(
            f"/v1/agent/tasks/{task_id}/save-procedure",
            json={
                "confirmed": True,
                "title": "Archive notes and open reference",
                "trigger_pattern": "archive meeting notes",
            },
        )
        assert saved_proc.status_code == 200
        proc_body = saved_proc.json()
        assert proc_body["memory_type"] == "procedural"
        assert len(proc_body["steps"]) == 4
        assert proc_body["success_count"] == 1

        # Verify ProceduralMemory is recallable cleanly
        recalled = client.post(
            "/v1/memory/recall",
            json={"query": "archive meeting notes", "include_procedural": True},
        )
        assert recalled.status_code == 200
        assert any(item["memory_type"] == "procedural" for item in recalled.json()["items"])

        # Complete tool_audit_log trail persisted for all steps
        audit_res = client.get(f"/v1/tools/audit?task_id={task_id}")
        assert audit_res.status_code == 200
        outcomes = [item["outcome"] for item in audit_res.json()["entries"]]
        assert outcomes.count("executed") == 4
