"""Stage V2.2B tests: SSRF-hardened web/Wikipedia tools, Planner, and Chat citations."""

from __future__ import annotations

import asyncio
import json
from pathlib import Path
from typing import Any

import httpx
import pytest
from httpx import ASGITransport

from echo_core.cognitive import (
    ChatRole,
    CognitiveRoutingConfig,
    LLMStreamChunk,
    ModelTierRouter,
    ProviderKind,
)
from echo_core.config import EchoCoreConfig
from echo_core.security import SecurityGate, SecurityPolicyConfig
from echo_core.server import create_app
from echo_core.tools import ToolRegistry, register_builtin_tools
from echo_core.tools.web_research import (
    WebResearchClient,
    WebResearchError,
    validate_public_web_url,
)


def _mock_web_transport() -> httpx.MockTransport:
    def _handler(request: httpx.Request) -> httpx.Response:
        url = str(request.url)
        host = request.url.host or ""
        if host.endswith("wikipedia.org") and request.url.path == "/w/api.php":
            if request.url.params.get("list") == "search":
                return httpx.Response(
                    200,
                    json={
                        "query": {
                            "search": [
                                {
                                    "pageid": 1208,
                                    "title": "Alan Turing",
                                    "snippet": (
                                        "English mathematician and "
                                        '<span class="searchmatch">computer</span> scientist.'
                                    ),
                                }
                            ]
                        }
                    },
                )
            return httpx.Response(
                200,
                json={
                    "query": {
                        "pages": {
                            "1208": {
                                "pageid": 1208,
                                "title": "Alan Turing",
                                "fullurl": "https://en.wikipedia.org/wiki/Alan_Turing",
                                "extract": (
                                    "Alan Mathison Turing OBE FRS was an English mathematician "
                                    "and pioneer of theoretical computer science."
                                ),
                            }
                        }
                    }
                },
            )
        if host == "html.duckduckgo.com":
            html_doc = """
            <html><body>
              <div class="result">
                <a class="result__a" href="https://html.duckduckgo.com/l/?uddg=https%3A%2F%2Fswift.org%2Fblog%2Fswift-6%2F">
                  Swift 6 Concurrency Overview
                </a>
                <a class="result__snippet">
                  Complete data-race safety in Swift 6 across Apple platforms.
                </a>
              </div>
            </body></html>
            """
            return httpx.Response(200, text=html_doc, headers={"content-type": "text/html"})
        if host == "example.org" and request.url.path == "/redirect-loopback":
            return httpx.Response(302, headers={"location": "http://127.0.0.1:8080/internal"})
        if host == "example.org":
            return httpx.Response(
                200,
                text=(
                    "<html><head><title>Public Notes</title>"
                    "<script>alert('ignore me')</script></head>"
                    "<body><h1>Notes</h1>"
                    "<p>Open research content sk-live-secret99999.</p></body></html>"
                ),
                headers={"content-type": "text/html; charset=utf-8"},
            )
        return httpx.Response(404, json={"detail": f"Unhandled URL {url}"})

    return httpx.MockTransport(_handler)


class _RecordingRouter(ModelTierRouter):
    def __init__(self) -> None:
        super().__init__(
            config=CognitiveRoutingConfig(
                provider=ProviderKind.CUSTOM,
                base_url="http://127.0.0.1:8080/v1",
            )
        )
        self.last_messages: list[dict[str, str]] = []

    async def stream_chat_resilient(
        self,
        messages,
        *,
        config=None,
        cancel_event=None,
        metrics=None,
        on_retry=None,
    ):
        self.last_messages = [{"role": m.role.value, "content": m.content} for m in messages]
        yield LLMStreamChunk(
            provider=ProviderKind.CUSTOM,
            model=self.resolve_model(config),
            delta_text="Alan Turing pioneered computer science [1].",
            is_finished=True,
        )


def test_ssrf_protection_blocks_private_loopback_metadata_credentials_and_redirect_escape() -> None:
    async def _run() -> None:
        for bad_url in (
            "file:///etc/passwd",
            "http://127.0.0.1:11434/api/tags",
            "http://localhost:8080/health",
            "http://169.254.169.254/latest/meta-data",
            "https://user:secret@example.org/private",
            "https://nas.local/admin",
            "http://metadata.internal/token",
        ):
            with pytest.raises(WebResearchError):
                validate_public_web_url(bad_url)

        with pytest.raises(WebResearchError, match="non-public"):
            validate_public_web_url(
                "https://rebind.example.org/",
                dns_resolver=lambda _host, _port: ["10.0.0.42"],
            )

        client = WebResearchClient(transport=_mock_web_transport())
        with pytest.raises(WebResearchError):
            await client.fetch_page("https://example.org/redirect-loopback")

        page = await client.fetch_page("https://example.org/article")
        assert page.title == "Public Notes"
        assert "alert('ignore me')" not in page.excerpt
        assert "[REDACTED]" in page.excerpt
        assert "sk-live-secret99999" not in page.excerpt

    asyncio.run(_run())


def test_web_wikipedia_search_and_fetch_page_agent_tools(tmp_path: Path) -> None:
    async def _run() -> None:
        config = EchoCoreConfig(
            data_dir=tmp_path / "echo_data",
            log_level="INFO",
        )
        fake_home = tmp_path / "home"
        (fake_home / "Desktop").mkdir(parents=True)
        policy = SecurityPolicyConfig.default_desktop(home=fake_home)
        web_client = WebResearchClient(transport=_mock_web_transport())
        app = create_app(
            config,
            security_policy=policy,
            web_client=web_client,
        )

        # Preflight check ensures custom count & SecurityGate public fetch guard work cleanly.
        registry = ToolRegistry()
        gate = SecurityGate(policy=policy)
        specs = register_builtin_tools(
            registry=registry,
            security_gate=gate,
            web_client=web_client,
        )
        assert len(specs) == 13
        validated_fetch = registry.validate_call(
            "web.fetch_page",
            {"url": "https://arbitrary-public-site.example.org/docs"},
        )
        assert gate.inspect_and_check_containment(validated_fetch).authorized_urls == (
            "https://arbitrary-public-site.example.org/docs",
        )

        async with (
            app.router.lifespan_context(app),
            httpx.AsyncClient(
                transport=ASGITransport(app=app),
                base_url="http://echo.local",
            ) as client,
        ):
            wiki_resp = await client.post(
                "/v1/agent/run",
                json={"goal": "Search Wikipedia for Alan Turing", "wait_for_completion": True},
            )
            assert wiki_resp.status_code == 200
            wiki_task = wiki_resp.json()
            assert wiki_task["status"] == "completed"
            wiki_summary = wiki_task["result_summary"] or ""
            assert "Alan Turing" in wiki_summary
            assert "https://en.wikipedia.org/wiki/Alan_Turing" in wiki_summary

            search_resp = await client.post(
                "/v1/agent/run",
                json={
                    "goal": "Search the web for Swift 6 concurrency",
                    "wait_for_completion": True,
                },
            )
            assert search_resp.status_code == 200
            search_task = search_resp.json()
            assert search_task["status"] == "completed"
            assert "Swift 6 Concurrency Overview" in (search_task["result_summary"] or "")
            assert "https://swift.org/blog/swift-6/" in (search_task["result_summary"] or "")

            fetch_resp = await client.post(
                "/v1/agent/run",
                json={"goal": "Read https://example.org/public-notes", "wait_for_completion": True},
            )
            assert fetch_resp.status_code == 200
            fetch_task = fetch_resp.json()
            assert fetch_task["status"] == "completed"
            assert "Public Notes" in (fetch_task["result_summary"] or "")

    asyncio.run(_run())


def test_cognitive_chat_grounds_wikipedia_and_respects_web_off(tmp_path: Path) -> None:
    async def _run() -> None:
        call_count = {"requests": 0}

        def _counting_handler(request: httpx.Request) -> httpx.Response:
            call_count["requests"] += 1
            return _mock_web_transport().handle_request(request)

        config = EchoCoreConfig(
            data_dir=tmp_path / "echo_chat_data",
            log_level="INFO",
        )
        router = _RecordingRouter()
        app = create_app(
            config,
            cognitive_router=router,
            web_client=WebResearchClient(transport=httpx.MockTransport(_counting_handler)),
        )

        async with (
            app.router.lifespan_context(app),
            httpx.AsyncClient(
                transport=ASGITransport(app=app),
                base_url="http://echo.local",
            ) as client,
        ):
            resp = await client.post(
                "/v1/cognitive/chat",
                json={
                    "messages": [{"role": "user", "content": "Search Wikipedia for Alan Turing"}],
                    "include_memory_context": False,
                    "include_rag_context": False,
                    "web_research_mode": "auto",
                },
            )
            assert resp.status_code == 200
            assert call_count["requests"] >= 1
            assert any(
                "Live Web & Wikipedia Research Context" in msg["content"]
                for msg in router.last_messages
                if msg["role"] == ChatRole.SYSTEM.value
            )

            metadata_payload: dict[str, Any] = {}
            for block in resp.text.split("\n\n"):
                if block.startswith("event: metadata"):
                    for line in block.splitlines():
                        if line.startswith("data: "):
                            metadata_payload = json.loads(line[len("data: ") :])
            citations = metadata_payload.get("citations") or []
            assert len(citations) == 1
            assert citations[0]["collection"] == "wikipedia"
            assert citations[0]["file_uri"] == "https://en.wikipedia.org/wiki/Alan_Turing"

            before_off = call_count["requests"]
            resp_off = await client.post(
                "/v1/cognitive/chat",
                json={
                    "messages": [{"role": "user", "content": "Search Wikipedia for Alan Turing"}],
                    "include_memory_context": False,
                    "include_rag_context": False,
                    "web_research_mode": "off",
                },
            )
            assert resp_off.status_code == 200
            assert call_count["requests"] == before_off

    asyncio.run(_run())
