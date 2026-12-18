"""SSRF-hardened free Wikipedia & public Internet research client (`V2.2B`)."""

from __future__ import annotations

import asyncio
import html
import ipaddress
import re
import socket
from collections.abc import Callable, Mapping, Sequence
from dataclasses import dataclass
from html.parser import HTMLParser
from typing import Any, Literal
from urllib.parse import parse_qs, unquote, urljoin, urlparse

import httpx

from echo_core.cognitive.prompt import PromptContextBlock
from echo_core.logging_utils import redact_secrets

DnsResolver = Callable[[str, int | None], Sequence[str]]

_DEFAULT_USER_AGENT = "ECHO-Desktop-Companion/2.2 (+https://github.com/local-echo)"
_LANG_CODE_RE = re.compile(r"^[a-z]{2,3}(?:-[a-z]{2,4})?$")
_URL_IN_TEXT_RE = re.compile(r"https?://[^\s<>'\"]+", re.IGNORECASE)
_WHITESPACE_RE = re.compile(r"[ \t\r\f\v]+")
_NEWLINE_COLLAPSE_RE = re.compile(r"\n{3,}")
_HTML_TAG_RE = re.compile(r"<[^>]+>")

_FORBIDDEN_HOST_SUFFIXES: tuple[str, ...] = (
    ".local",
    ".internal",
    ".localhost",
    ".localdomain",
    ".home.arpa",
)


class WebResearchError(RuntimeError):
    """Raised when public URL validation, SSRF protection, or HTTP research fails."""

    def __init__(self, code: str, message: str) -> None:
        super().__init__(message)
        self.code = code
        self.message = message


def is_forbidden_ip_address(raw_ip: str) -> bool:
    """Return True for loopback, private, link-local, multicast, reserved, or unspecified IPs."""
    cleaned = raw_ip.split("%", 1)[0].strip()
    try:
        ip_obj = ipaddress.ip_address(cleaned)
    except ValueError:
        return True
    return bool(
        ip_obj.is_private
        or ip_obj.is_loopback
        or ip_obj.is_link_local
        or ip_obj.is_multicast
        or ip_obj.is_reserved
        or ip_obj.is_unspecified
    )


def default_dns_resolver(hostname: str, port: int | None) -> list[str]:
    """Resolve `hostname` IPv4/IPv6 addresses synchronously."""
    infos = socket.getaddrinfo(hostname, port or 443, type=socket.SOCK_STREAM)
    ips: list[str] = []
    for info in infos:
        sockaddr = info[4]
        if sockaddr and isinstance(sockaddr[0], str):
            ip_val = sockaddr[0]
            if ip_val not in ips:
                ips.append(ip_val)
    return ips


def validate_public_web_url(
    raw_url: str,
    *,
    allow_localhost: bool = False,
    dns_resolver: DnsResolver | None = None,
) -> str:
    """Validate an HTTP/HTTPS public web URL and reject private/loopback SSRF targets."""
    if not isinstance(raw_url, str) or not raw_url.strip():
        raise WebResearchError("invalid_url", "URL must be a non-empty string.")
    cleaned = raw_url.strip()
    if any(ch.isspace() for ch in cleaned):
        raise WebResearchError("invalid_url", "URL must not contain whitespace.")

    parsed = urlparse(cleaned)
    scheme = parsed.scheme.lower()
    if scheme not in {"http", "https"}:
        raise WebResearchError(
            "forbidden_url_scheme",
            f"URL scheme '{scheme or '<none>'}' is blocked; only http/https allowed.",
        )
    if parsed.username or parsed.password:
        raise WebResearchError(
            "forbidden_url_credentials",
            "Embedded credentials in URLs are prohibited.",
        )
    hostname = (parsed.hostname or "").strip().lower().rstrip(".")
    if not hostname:
        raise WebResearchError("invalid_url", "URL hostname is missing.")

    if hostname == "localhost" or hostname.endswith(".localhost"):
        if allow_localhost:
            return cleaned
        raise WebResearchError(
            "ssrf_localhost_blocked",
            "Localhost URLs are disabled by SSRF security policy.",
        )

    for suffix in _FORBIDDEN_HOST_SUFFIXES:
        if hostname.endswith(suffix):
            raise WebResearchError(
                "ssrf_internal_host_blocked",
                f"Internal hostname '{hostname}' is blocked by SSRF security policy.",
            )

    try:
        ipaddress.ip_address(hostname)
    except ValueError:
        pass
    else:
        raise WebResearchError(
            "forbidden_ip_literal",
            f"Direct IP literal host '{hostname}' is blocked by SSRF security policy.",
        )

    if dns_resolver is not None:
        resolved_ips = list(dns_resolver(hostname, parsed.port))
        if not resolved_ips:
            raise WebResearchError(
                "dns_resolution_failed",
                f"Could not resolve public IP addresses for '{hostname}'.",
            )
        for ip_str in resolved_ips:
            if is_forbidden_ip_address(ip_str):
                raise WebResearchError(
                    "ssrf_private_ip_blocked",
                    f"Host '{hostname}' resolved to blocked non-public address.",
                )

    return cleaned


class _ReadableHTMLParser(HTMLParser):
    """Extracts page title and visible body prose while discarding scripts/chrome."""

    _SKIP_TAGS: frozenset[str] = frozenset(
        {"script", "style", "noscript", "svg", "template", "nav", "footer", "aside"}
    )
    _BLOCK_TAGS: frozenset[str] = frozenset(
        {"p", "div", "li", "h1", "h2", "h3", "h4", "h5", "h6", "tr", "br", "blockquote", "pre"}
    )

    def __init__(self) -> None:
        super().__init__(convert_charrefs=True)
        self._skip_depth = 0
        self._in_title = False
        self.title_parts: list[str] = []
        self.body_parts: list[str] = []

    def handle_starttag(self, tag: str, attrs: list[tuple[str, str | None]]) -> None:
        lower = tag.lower()
        if lower in self._SKIP_TAGS:
            self._skip_depth += 1
            return
        if self._skip_depth == 0:
            if lower == "title":
                self._in_title = True
            elif lower in self._BLOCK_TAGS:
                self.body_parts.append("\n")

    def handle_endtag(self, tag: str) -> None:
        lower = tag.lower()
        if lower in self._SKIP_TAGS:
            if self._skip_depth > 0:
                self._skip_depth -= 1
            return
        if lower == "title":
            self._in_title = False
        elif self._skip_depth == 0 and lower in self._BLOCK_TAGS:
            self.body_parts.append("\n")

    def handle_data(self, data: str) -> None:
        if self._skip_depth > 0:
            return
        if self._in_title:
            self.title_parts.append(data)
        else:
            self.body_parts.append(data)


def clean_html_to_text(raw_html: str) -> tuple[str | None, str]:
    """Extract clean page title and normalized text from HTML without external deps."""
    parser = _ReadableHTMLParser()
    parser.feed(raw_html)
    parser.close()

    raw_title = " ".join("".join(parser.title_parts).split()).strip()
    title = raw_title if raw_title else None

    raw_body = "".join(parser.body_parts)
    lines = [_WHITESPACE_RE.sub(" ", line).strip() for line in raw_body.splitlines()]
    joined = "\n".join(line for line in lines if line)
    normalized = _NEWLINE_COLLAPSE_RE.sub("\n\n", joined).strip()
    return title, normalized


def _strip_tags_inline(fragment: str) -> str:
    return " ".join(html.unescape(_HTML_TAG_RE.sub("", fragment)).split()).strip()


def _decode_ddg_redirect(href: str) -> str:
    cleaned = html.unescape(href.strip())
    if cleaned.startswith("//"):
        cleaned = f"https:{cleaned}"
    elif cleaned.startswith("/"):
        cleaned = urljoin("https://html.duckduckgo.com", cleaned)
    parsed = urlparse(cleaned)
    if parsed.netloc.endswith("duckduckgo.com") and parsed.path.startswith("/l/"):
        uddg = parse_qs(parsed.query).get("uddg")
        if uddg and uddg[0]:
            return unquote(uddg[0])
    return cleaned


class _DuckDuckGoHTMLParser(HTMLParser):
    """Lightweight parser for DuckDuckGo HTML search results (`result__a` + `result__snippet`)."""

    def __init__(self) -> None:
        super().__init__(convert_charrefs=True)
        self.results: list[dict[str, str]] = []
        self._in_title_link = False
        self._in_snippet = False
        self._current_href = ""
        self._current_title: list[str] = []
        self._current_snippet: list[str] = []

    def handle_starttag(self, tag: str, attrs: list[tuple[str, str | None]]) -> None:
        attr_map = dict(attrs)
        classes = set((attr_map.get("class") or "").split())
        if tag.lower() == "a" and "result__a" in classes:
            self._flush_pending()
            self._in_title_link = True
            self._current_href = attr_map.get("href") or ""
            self._current_title = []
            self._current_snippet = []
        elif "result__snippet" in classes:
            self._in_snippet = True

    def handle_endtag(self, tag: str) -> None:
        if tag.lower() == "a" and self._in_title_link:
            self._in_title_link = False
        elif self._in_snippet and tag.lower() in {"a", "div", "span", "td"}:
            self._in_snippet = False
            self._flush_pending()

    def handle_data(self, data: str) -> None:
        if self._in_title_link:
            self._current_title.append(data)
        elif self._in_snippet:
            self._current_snippet.append(data)

    def _flush_pending(self) -> None:
        title = " ".join("".join(self._current_title).split()).strip()
        href = _decode_ddg_redirect(self._current_href)
        snippet = " ".join("".join(self._current_snippet).split()).strip()
        if title and href.startswith(("http://", "https://")):
            self.results.append({"title": title, "url": href, "snippet": snippet})
        self._current_href = ""
        self._current_title = []
        self._current_snippet = []

    def finalize(self) -> list[dict[str, str]]:
        self._flush_pending()
        return self.results


@dataclass(frozen=True, slots=True)
class WikipediaHit:
    """Normalized Wikipedia article hit with clean prose extract."""

    title: str
    url: str
    snippet: str
    extract: str
    page_id: int | None = None


@dataclass(frozen=True, slots=True)
class WebSearchHit:
    """Normalized public web search hit."""

    title: str
    url: str
    snippet: str
    source: str = "duckduckgo"


@dataclass(frozen=True, slots=True)
class WebPageExcerpt:
    """Fetched public web page text excerpt after SSRF & secret scrubbing."""

    url: str
    final_url: str
    title: str | None
    content_type: str
    excerpt: str
    truncated: bool = False


@dataclass(frozen=True, slots=True)
class WebResearchDecision:
    """Routing decision for optional live web/Wikipedia enrichment in chat."""

    should_research: bool
    strategy: Literal["wikipedia", "web", "fetch"] | None
    reason: str
    query_or_url: str = ""


@dataclass(frozen=True, slots=True)
class WebResearchChatResult:
    """Budgeted web research context block paired with clickable `https://` citations."""

    context_blocks: tuple[PromptContextBlock, ...] = ()
    citations: tuple[dict[str, Any], ...] = ()
    strategy: str | None = None


def decide_chat_web_research(
    query: str,
    *,
    mode: Literal["auto", "always", "off"] = "auto",
) -> WebResearchDecision:
    """Classify whether a chat message needs live Wikipedia or web research grounding."""
    cleaned = query.strip()
    if mode == "off" or not cleaned:
        return WebResearchDecision(False, None, "web_research_disabled")

    lower = cleaned.lower()
    url_match = _URL_IN_TEXT_RE.search(cleaned)
    if url_match:
        return WebResearchDecision(
            True,
            "fetch",
            "explicit_url_in_prompt",
            url_match.group(0).rstrip(".,!?)"),
        )

    is_wiki = any(
        cue in lower
        for cue in (
            "wikipedia",
            "on wiki",
            "from wiki",
            "search wiki",
            "check wiki",
        )
    )
    if is_wiki:
        return WebResearchDecision(True, "wikipedia", "explicit_wikipedia_request", cleaned)

    if mode == "always":
        return WebResearchDecision(True, "web", "explicit_always_mode", cleaned)

    web_cues = (
        "search the web",
        "search online",
        "search internet",
        "web search",
        "look up online",
        "check online",
        "find online",
        "on the internet",
        "access the internet",
        "latest news",
        "recent news",
        "current news",
        "current version",
        "latest version",
        "latest release",
        "today's news",
    )
    if any(cue in lower for cue in web_cues) or lower.startswith(
        ("search ", "look up ", "research ", "google ")
    ):
        return WebResearchDecision(True, "web", "explicit_web_research_request", cleaned)

    return WebResearchDecision(False, None, "standard_chat_no_web_needed")


def _extract_search_subject(raw_query: str) -> str:
    cleaned = raw_query.strip()
    cleaned = re.sub(
        r"^(?:please\s+|can you\s+|could you\s+)?"
        r"(?:search(?:\s+the\s+web|\s+online|\s+wikipedia|\s+wiki)?|"
        r"look\s+up|research|check(?:\s+online|\s+wikipedia)?|find\s+out|google)\s+"
        r"(?:about|for|on)?\s*",
        "",
        cleaned,
        flags=re.IGNORECASE,
    )
    cleaned = re.sub(
        r"\s+(?:on\s+wikipedia|from\s+wikipedia|on\s+wiki|on\s+the\s+internet|online)\s*[?.!]*$",
        "",
        cleaned,
        flags=re.IGNORECASE,
    )
    return cleaned.strip(" ?.!") or raw_query.strip()


class WebResearchClient:
    """Async SSRF-hardened client for Wikipedia, DuckDuckGo web search, and page fetching."""

    def __init__(
        self,
        *,
        transport: httpx.AsyncBaseTransport | None = None,
        dns_resolver: DnsResolver | None = None,
        timeout_seconds: float = 8.0,
        max_bytes: int = 512 * 1024,
        allow_localhost: bool = False,
    ) -> None:
        self._transport = transport
        self._dns_resolver = dns_resolver
        self._timeout_seconds = max(1.0, float(timeout_seconds))
        self._max_bytes = max(4096, int(max_bytes))
        self._allow_localhost = allow_localhost

    def _open_client(self, *, timeout_seconds: float | None = None) -> httpx.AsyncClient:
        effective_timeout = max(0.5, float(timeout_seconds or self._timeout_seconds))
        timeout = httpx.Timeout(
            timeout=effective_timeout,
            connect=min(5.0, effective_timeout),
            read=effective_timeout,
            write=min(5.0, effective_timeout),
            pool=min(5.0, effective_timeout),
        )
        kwargs: dict[str, Any] = {
            "timeout": timeout,
            "follow_redirects": False,
            "headers": {
                "User-Agent": _DEFAULT_USER_AGENT,
                "Accept-Language": "en-US,en;q=0.9",
            },
        }
        if self._transport is not None:
            kwargs["transport"] = self._transport
        return httpx.AsyncClient(**kwargs)

    async def _ensure_public_url(self, raw_url: str) -> str:
        # Step 1: fast lexical/IP-literal/suffix checks synchronously.
        validated = validate_public_web_url(
            raw_url,
            allow_localhost=self._allow_localhost,
            dns_resolver=None,
        )
        if self._transport is not None and self._dns_resolver is None:
            # Deterministic mocked transports in tests do not require external DNS lookups.
            return validated

        parsed = urlparse(validated)
        hostname = (parsed.hostname or "").strip().lower().rstrip(".")
        resolver = self._dns_resolver or default_dns_resolver
        if self._dns_resolver is not None:
            ips = list(resolver(hostname, parsed.port))
        else:
            loop = asyncio.get_running_loop()
            try:
                infos = await loop.getaddrinfo(
                    hostname,
                    parsed.port or (443 if parsed.scheme == "https" else 80),
                    type=socket.SOCK_STREAM,
                )
                ips = [
                    info[4][0]
                    for info in infos
                    if info[4] and isinstance(info[4][0], str)
                ]
            except OSError as exc:
                raise WebResearchError(
                    "dns_resolution_failed",
                    f"Could not resolve hostname '{hostname}': {exc}",
                ) from exc

        if not ips:
            raise WebResearchError(
                "dns_resolution_failed",
                f"No public IP addresses resolved for '{hostname}'.",
            )
        for ip_str in ips:
            if is_forbidden_ip_address(ip_str):
                if self._allow_localhost and hostname in {"localhost", "127.0.0.1"}:
                    continue
                raise WebResearchError(
                    "ssrf_private_ip_blocked",
                    f"Host '{hostname}' resolved to blocked private/local address.",
                )
        return validated

    async def _get_with_validated_redirects(
        self,
        client: httpx.AsyncClient,
        url: str,
        *,
        params: Mapping[str, Any] | None = None,
        max_redirects: int = 5,
    ) -> tuple[str, httpx.Response]:
        current_url = await self._ensure_public_url(url)
        current_params = dict(params) if params else None
        for _ in range(max_redirects + 1):
            resp = await client.get(current_url, params=current_params)
            current_params = None
            if resp.status_code in {301, 302, 303, 307, 308}:
                location = resp.headers.get("location")
                if not location:
                    return current_url, resp
                next_url = urljoin(current_url, location.strip())
                current_url = await self._ensure_public_url(next_url)
                continue
            return current_url, resp
        raise WebResearchError(
            "too_many_redirects",
            f"Exceeded {max_redirects} HTTP redirects while fetching URL.",
        )

    async def search_wikipedia(
        self,
        query: str,
        *,
        limit: int = 3,
        lang: str = "en",
        timeout_seconds: float | None = None,
    ) -> list[WikipediaHit]:
        cleaned_query = _extract_search_subject(query)
        if not cleaned_query:
            raise WebResearchError("empty_query", "Wikipedia query must not be empty.")
        cleaned_lang = lang.strip().lower()
        if not _LANG_CODE_RE.match(cleaned_lang):
            raise WebResearchError("invalid_lang", f"Unsupported Wikipedia language: {lang!r}")

        bounded_limit = max(1, min(int(limit), 8))
        api_url = f"https://{cleaned_lang}.wikipedia.org/w/api.php"

        async with self._open_client(timeout_seconds=timeout_seconds) as client:
            _, search_resp = await self._get_with_validated_redirects(
                client,
                api_url,
                params={
                    "action": "query",
                    "list": "search",
                    "srsearch": cleaned_query,
                    "srlimit": bounded_limit,
                    "format": "json",
                    "utf8": 1,
                },
            )
            search_resp.raise_for_status()
            search_payload = search_resp.json()
            raw_hits = (search_payload.get("query") or {}).get("search") or []
            if not raw_hits:
                return []

            titles = [
                str(item.get("title") or "").strip()
                for item in raw_hits
                if item.get("title")
            ]
            extracts_by_title: dict[str, dict[str, Any]] = {}
            if titles:
                _, extract_resp = await self._get_with_validated_redirects(
                    client,
                    api_url,
                    params={
                        "action": "query",
                        "prop": "extracts|info",
                        "exintro": 1,
                        "explaintext": 1,
                        "exchars": 1200,
                        "inprop": "url",
                        "titles": "|".join(titles[:bounded_limit]),
                        "format": "json",
                        "utf8": 1,
                    },
                )
                if extract_resp.status_code == 200:
                    pages = (extract_resp.json().get("query") or {}).get("pages") or {}
                    if isinstance(pages, Mapping):
                        for page in pages.values():
                            if isinstance(page, Mapping) and page.get("title"):
                                extracts_by_title[str(page["title"])] = dict(page)

        hits: list[WikipediaHit] = []
        for item in raw_hits[:bounded_limit]:
            title = str(item.get("title") or "").strip()
            if not title:
                continue
            snippet = _strip_tags_inline(str(item.get("snippet") or ""))
            page_info = extracts_by_title.get(title, {})
            extract = " ".join(str(page_info.get("extract") or "").split()).strip()
            page_url = str(
                page_info.get("fullurl")
                or f"https://{cleaned_lang}.wikipedia.org/wiki/{title.replace(' ', '_')}"
            )
            page_id_val = item.get("pageid") or page_info.get("pageid")
            hits.append(
                WikipediaHit(
                    title=redact_secrets(title),
                    url=page_url,
                    snippet=redact_secrets(snippet or extract[:260]),
                    extract=redact_secrets(extract or snippet),
                    page_id=int(page_id_val) if isinstance(page_id_val, int) else None,
                )
            )
        return hits

    async def search_web(
        self,
        query: str,
        *,
        limit: int = 5,
        timeout_seconds: float | None = None,
    ) -> list[WebSearchHit]:
        cleaned_query = _extract_search_subject(query)
        if not cleaned_query:
            raise WebResearchError("empty_query", "Web search query must not be empty.")
        bounded_limit = max(1, min(int(limit), 10))
        hits: list[WebSearchHit] = []

        async with self._open_client(timeout_seconds=timeout_seconds) as client:
            try:
                _, html_resp = await self._get_with_validated_redirects(
                    client,
                    "https://html.duckduckgo.com/html/",
                    params={"q": cleaned_query},
                )
                if html_resp.status_code == 200 and html_resp.text:
                    parser = _DuckDuckGoHTMLParser()
                    parser.feed(html_resp.text)
                    parser.close()
                    for item in parser.finalize()[:bounded_limit]:
                        hits.append(
                            WebSearchHit(
                                title=redact_secrets(item["title"]),
                                url=item["url"],
                                snippet=redact_secrets(item["snippet"]),
                                source="duckduckgo",
                            )
                        )
            except (httpx.HTTPError, WebResearchError):
                pass

            if len(hits) < bounded_limit:
                try:
                    _, ia_resp = await self._get_with_validated_redirects(
                        client,
                        "https://api.duckduckgo.com/",
                        params={
                            "q": cleaned_query,
                            "format": "json",
                            "no_html": 1,
                            "skip_disambig": 1,
                        },
                    )
                    if ia_resp.status_code == 200:
                        ia_data = ia_resp.json()
                        abstract = str(ia_data.get("AbstractText") or "").strip()
                        abstract_url = str(ia_data.get("AbstractURL") or "").strip()
                        heading = str(ia_data.get("Heading") or cleaned_query).strip()
                        if abstract and abstract_url.startswith(("http://", "https://")):
                            if all(h.url != abstract_url for h in hits):
                                hits.append(
                                    WebSearchHit(
                                        title=redact_secrets(heading),
                                        url=abstract_url,
                                        snippet=redact_secrets(abstract[:400]),
                                        source="duckduckgo_instant",
                                    )
                                )
                        for topic in ia_data.get("RelatedTopics") or []:
                            if len(hits) >= bounded_limit:
                                break
                            if isinstance(topic, Mapping):
                                first_url = str(topic.get("FirstURL") or "").strip()
                                text = str(topic.get("Text") or "").strip()
                                if (
                                    first_url.startswith(("http://", "https://"))
                                    and text
                                    and all(h.url != first_url for h in hits)
                                ):
                                    title_part = text.split(" - ", 1)[0][:100]
                                    hits.append(
                                        WebSearchHit(
                                            title=redact_secrets(title_part),
                                            url=first_url,
                                            snippet=redact_secrets(text[:360]),
                                            source="duckduckgo_instant",
                                        )
                                    )
                except (httpx.HTTPError, ValueError, WebResearchError):
                    pass

        if len(hits) < max(1, min(2, bounded_limit)):
            try:
                wiki_hits = await self.search_wikipedia(
                    cleaned_query,
                    limit=max(1, bounded_limit - len(hits)),
                    timeout_seconds=timeout_seconds,
                )
                for wh in wiki_hits:
                    if len(hits) >= bounded_limit:
                        break
                    if all(h.url != wh.url for h in hits):
                        hits.append(
                            WebSearchHit(
                                title=f"{wh.title} — Wikipedia",
                                url=wh.url,
                                snippet=wh.extract[:360] or wh.snippet,
                                source="wikipedia",
                            )
                        )
            except (httpx.HTTPError, ValueError, WebResearchError):
                pass

        return hits[:bounded_limit]

    async def fetch_page(
        self,
        url: str,
        *,
        max_chars: int = 4000,
        timeout_seconds: float | None = None,
    ) -> WebPageExcerpt:
        bounded_chars = max(200, min(int(max_chars), 16_000))
        async with self._open_client(timeout_seconds=timeout_seconds) as client:
            final_url, resp = await self._get_with_validated_redirects(client, url)
            resp.raise_for_status()

            raw_ct = resp.headers.get("content-type") or "text/plain"
            content_type = raw_ct.split(";", 1)[0].lower()
            raw_bytes = resp.content[: self._max_bytes]
            if b"\x00" in raw_bytes:
                raise WebResearchError(
                    "binary_content_rejected",
                    f"Refusing binary response ({content_type}) from '{final_url}'.",
                )
            decoded = raw_bytes.decode("utf-8", errors="replace")
            if "html" in content_type or "<html" in decoded[:512].lower():
                title, text = clean_html_to_text(decoded)
            else:
                title, text = None, _NEWLINE_COLLAPSE_RE.sub("\n\n", decoded).strip()

            truncated = len(text) > bounded_chars or len(resp.content) > self._max_bytes
            excerpt = redact_secrets(text[:bounded_chars])
            safe_title = redact_secrets(title) if title else None
            return WebPageExcerpt(
                url=url,
                final_url=final_url,
                title=safe_title,
                content_type=content_type,
                excerpt=excerpt,
                truncated=truncated,
            )

    async def research_for_chat(
        self,
        query: str,
        *,
        mode: Literal["auto", "always", "off"] = "auto",
        limit: int = 3,
        timeout_seconds: float = 4.5,
    ) -> WebResearchChatResult:
        """Fetch budgeted web/Wikipedia facts & clickable `https://` citations when needed."""
        decision = decide_chat_web_research(query, mode=mode)
        if not decision.should_research or decision.strategy is None:
            return WebResearchChatResult()

        bounded_limit = max(1, min(int(limit), 5))
        lines: list[str] = [
            "Ground factual claims in these live retrieved web/Wikipedia sources when helpful, "
            "citing sources inline as [1], [2], etc.:"
        ]
        citations: list[dict[str, Any]] = []

        if decision.strategy == "fetch":
            page = await self.fetch_page(
                decision.query_or_url,
                max_chars=2400,
                timeout_seconds=timeout_seconds,
            )
            label_title = page.title or urlparse(page.final_url).netloc or page.final_url
            snippet = page.excerpt[:260]
            lines.append(f"[1] {label_title} ({page.final_url})\n{page.excerpt[:1500]}")
            citations.append(
                {
                    "citation_index": 1,
                    "chunk_id": 900_001,
                    "source_id": 900_001,
                    "collection": "web",
                    "source_path": label_title,
                    "file_uri": page.final_url,
                    "section": page.title,
                    "page_number": None,
                    "chunk_index": 0,
                    "snippet": snippet,
                    "rrf_score": 1.0,
                    "lexical_score": 1.0,
                    "vector_score": None,
                    "matched_modes": ["web.fetch_page"],
                }
            )
        elif decision.strategy == "wikipedia":
            wiki_hits = await self.search_wikipedia(
                decision.query_or_url,
                limit=bounded_limit,
                timeout_seconds=timeout_seconds,
            )
            for idx, hit in enumerate(wiki_hits, start=1):
                body = hit.extract or hit.snippet
                lines.append(f"[{idx}] {hit.title} ({hit.url})\n{body[:900]}")
                citations.append(
                    {
                        "citation_index": idx,
                        "chunk_id": 910_000 + idx,
                        "source_id": 910_000 + idx,
                        "collection": "wikipedia",
                        "source_path": hit.title,
                        "file_uri": hit.url,
                        "section": "Wikipedia",
                        "page_number": None,
                        "chunk_index": idx - 1,
                        "snippet": (hit.snippet or body)[:220],
                        "rrf_score": round(1.0 / idx, 4),
                        "lexical_score": 1.0,
                        "vector_score": None,
                        "matched_modes": ["web.wikipedia"],
                    }
                )
        else:
            web_hits = await self.search_web(
                decision.query_or_url,
                limit=bounded_limit,
                timeout_seconds=timeout_seconds,
            )
            for idx, hit in enumerate(web_hits, start=1):
                lines.append(f"[{idx}] {hit.title} ({hit.url})\n{hit.snippet[:600]}")
                citations.append(
                    {
                        "citation_index": idx,
                        "chunk_id": 920_000 + idx,
                        "source_id": 920_000 + idx,
                        "collection": "wikipedia" if hit.source == "wikipedia" else "web",
                        "source_path": hit.title,
                        "file_uri": hit.url,
                        "section": hit.source,
                        "page_number": None,
                        "chunk_index": idx - 1,
                        "snippet": hit.snippet[:220],
                        "rrf_score": round(1.0 / idx, 4),
                        "lexical_score": 1.0,
                        "vector_score": None,
                        "matched_modes": [hit.source],
                    }
                )

        if not citations:
            return WebResearchChatResult()

        block = PromptContextBlock(
            label="Live Web & Wikipedia Research Context",
            content="\n\n".join(lines),
            priority=750,
        )
        return WebResearchChatResult(
            context_blocks=(block,),
            citations=tuple(citations),
            strategy=decision.strategy,
        )
