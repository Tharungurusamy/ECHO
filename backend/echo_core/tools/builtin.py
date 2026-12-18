"""Initial verified Tier 0–2 safe tools and Verifier post-conditions (`PHASE-N N4`)."""

from __future__ import annotations

import asyncio
import difflib
import fnmatch
import os
import shutil
from collections.abc import Awaitable, Callable, Mapping
from pathlib import Path
from typing import TYPE_CHECKING, Any
from urllib.parse import urlparse

from pydantic import BaseModel, ConfigDict, Field

from echo_core.logging_utils import redact_secrets
from echo_core.rag.retriever import HybridRetriever
from echo_core.tools.code_runner import (
    CodeRunnerError,
    list_directory_tree,
    run_sandboxed_code,
)
from echo_core.tools.project_builder import (
    _MAX_PROJECT_TOTAL_BYTES,
    atomic_write_utf8,
    validate_safe_relative_path,
    validate_write_target_extension,
)
from echo_core.tools.registry import ToolRegistry, ToolSpec
from echo_core.tools.types import RiskTier
from echo_core.tools.web_research import WebResearchClient, WebResearchError

if TYPE_CHECKING:
    from echo_core.agents.verifier import Verifier
    from echo_core.security.gate import SecurityGate

DEFAULT_ALLOWED_APPS: frozenset[str] = frozenset(
    {
        "App Store",
        "Books",
        "Calculator",
        "Calendar",
        "ChatGPT",
        "Claude",
        "Clock",
        "Contacts",
        "Discord",
        "FaceTime",
        "Finder",
        "Google Chrome",
        "Keynote",
        "Mail",
        "Maps",
        "Messages",
        "Music",
        "Notes",
        "Numbers",
        "Ollama",
        "Pages",
        "Photos",
        "Podcasts",
        "Preview",
        "QuickTime Player",
        "Reminders",
        "Safari",
        "Shortcuts",
        "Slack",
        "Spotify",
        "System Settings",
        "TextEdit",
        "Visual Studio Code",
        "Voice Memos",
        "Weather",
        "WhatsApp",
        "Xcode",
        "Zoom",
    }
)

_BLOCKED_SYSTEM_SHELL_APPS: frozenset[str] = frozenset(
    {
        "terminal",
        "iterm",
        "iterm2",
        "script editor",
        "activity monitor",
        "disk utility",
        "console",
    }
)

_APP_ALIASES: dict[str, str] = {
    "whatsap": "whatsapp",
    "whats app": "whatsapp",
    "wa": "whatsapp",
    "chrome": "google chrome",
    "vscode": "visual studio code",
    "vs code": "visual studio code",
    "code": "visual studio code",
    "settings": "system settings",
    "system preferences": "system settings",
    "preferences": "system settings",
    "imessage": "messages",
    "apple music": "music",
    "quicktime": "quicktime player",
    "appstore": "app store",
}


def resolve_allowed_app_name(
    raw_name: str,
    normalized_apps: Mapping[str, str],
) -> str | None:
    """Resolve exact, alias, or close-typo app names strictly inside `normalized_apps`."""
    cleaned = raw_name.strip().lower()
    if not cleaned:
        return None
    if cleaned in _BLOCKED_SYSTEM_SHELL_APPS:
        return None
    if cleaned in normalized_apps:
        return normalized_apps[cleaned]
    if cleaned.endswith(" app") and len(cleaned) > 4:
        trimmed = cleaned[:-4].strip()
        if trimmed in _BLOCKED_SYSTEM_SHELL_APPS:
            return None
        if trimmed in normalized_apps:
            return normalized_apps[trimmed]
        cleaned = trimmed
    alias_target = _APP_ALIASES.get(cleaned)
    if alias_target and alias_target in normalized_apps:
        return normalized_apps[alias_target]
    candidates = difflib.get_close_matches(
        cleaned,
        list(normalized_apps.keys()),
        n=1,
        cutoff=0.78,
    )
    if candidates:
        return normalized_apps[candidates[0]]
    return None

AppLauncher = Callable[[str, Path | None], Awaitable[bool] | bool]
UrlLauncher = Callable[[str], Awaitable[bool] | bool]
FileLauncher = Callable[[Path], Awaitable[bool] | bool]

_MAX_READ_FILE_BYTES = 2 * 1024 * 1024


class FsSearchInput(BaseModel):
    model_config = ConfigDict(extra="forbid")

    root: str = Field(min_length=1, max_length=512)
    pattern: str = Field(default="*", min_length=1, max_length=120)
    query: str | None = Field(default=None, max_length=120)
    max_results: int = Field(default=50, ge=1, le=200)
    recursive: bool = True


class FsSearchOutput(BaseModel):
    model_config = ConfigDict(extra="forbid")

    root: str
    matches: list[str] = Field(default_factory=list)
    total_found: int = 0
    truncated: bool = False


class FsReadExcerptInput(BaseModel):
    model_config = ConfigDict(extra="forbid")

    path: str = Field(min_length=1, max_length=512)
    start_line: int = Field(default=1, ge=1, le=100_000)
    max_lines: int = Field(default=80, ge=1, le=250)


class FsReadExcerptOutput(BaseModel):
    model_config = ConfigDict(extra="forbid")

    path: str
    start_line: int
    line_count: int
    total_lines: int
    excerpt: str


class RagQueryInput(BaseModel):
    model_config = ConfigDict(extra="forbid")

    query: str = Field(min_length=1, max_length=500)
    collections: list[str] | None = Field(default=None, max_length=16)
    limit: int = Field(default=5, ge=1, le=20)


class RagQueryHit(BaseModel):
    model_config = ConfigDict(extra="forbid")

    chunk_id: int
    title: str
    collection: str
    source_uri: str
    page_number: int | None = None
    rrf_score: float
    snippet: str


class RagQueryOutput(BaseModel):
    model_config = ConfigDict(extra="forbid")

    query: str
    hits: list[RagQueryHit] = Field(default_factory=list)
    count: int = 0


class FsOrganizeInput(BaseModel):
    model_config = ConfigDict(extra="forbid")

    source_path: str = Field(min_length=1, max_length=512)
    dest_path: str = Field(min_length=1, max_length=512)
    create_dest_parents: bool = True
    overwrite: bool = False


class FsOrganizeOutput(BaseModel):
    model_config = ConfigDict(extra="forbid")

    source_path: str
    dest_path: str
    moved: bool
    byte_size: int = 0
    ok: bool = True


class AppOpenInput(BaseModel):
    model_config = ConfigDict(extra="forbid")

    app_name: str = Field(min_length=1, max_length=120)
    target_path: str | None = Field(default=None, max_length=512)


class AppOpenOutput(BaseModel):
    model_config = ConfigDict(extra="forbid")

    app_name: str
    target_path: str | None = None
    launched: bool
    ok: bool = True


class BrowserOpenUrlInput(BaseModel):
    model_config = ConfigDict(extra="forbid")

    url: str = Field(min_length=1, max_length=1000)


class BrowserOpenUrlOutput(BaseModel):
    model_config = ConfigDict(extra="forbid")

    url: str
    opened: bool
    ok: bool = True


class WebWikipediaInput(BaseModel):
    model_config = ConfigDict(extra="forbid")

    query: str = Field(min_length=1, max_length=300)
    limit: int = Field(default=3, ge=1, le=8)
    lang: str = Field(default="en", min_length=2, max_length=8)


class WebWikipediaHit(BaseModel):
    model_config = ConfigDict(extra="forbid")

    title: str
    url: str
    snippet: str
    extract: str
    page_id: int | None = None


class WebWikipediaOutput(BaseModel):
    model_config = ConfigDict(extra="forbid")

    query: str
    lang: str
    hits: list[WebWikipediaHit] = Field(default_factory=list)
    count: int = 0


class WebSearchInput(BaseModel):
    model_config = ConfigDict(extra="forbid")

    query: str = Field(min_length=1, max_length=300)
    limit: int = Field(default=5, ge=1, le=10)


class WebSearchHitItem(BaseModel):
    model_config = ConfigDict(extra="forbid")

    title: str
    url: str
    snippet: str
    source: str = "duckduckgo"


class WebSearchOutput(BaseModel):
    model_config = ConfigDict(extra="forbid")

    query: str
    hits: list[WebSearchHitItem] = Field(default_factory=list)
    count: int = 0


class WebFetchPageInput(BaseModel):
    model_config = ConfigDict(extra="forbid")

    url: str = Field(min_length=1, max_length=1000)
    max_chars: int = Field(default=4000, ge=200, le=16_000)


class WebFetchPageOutput(BaseModel):
    model_config = ConfigDict(extra="forbid")

    url: str
    final_url: str
    title: str | None = None
    content_type: str
    excerpt: str
    truncated: bool = False


class FsWriteFileInput(BaseModel):
    model_config = ConfigDict(extra="forbid")

    path: str = Field(min_length=1, max_length=512)
    content: str = Field(max_length=512_000)
    create_parents: bool = True
    overwrite: bool = False
    open_after_write: bool = False


class FsWriteFileOutput(BaseModel):
    model_config = ConfigDict(extra="forbid")

    path: str
    byte_size: int = 0
    created: bool
    overwritten: bool = False
    opened: bool = False
    ok: bool = True


class ProjectFileSpecInput(BaseModel):
    model_config = ConfigDict(extra="forbid")

    relative_path: str = Field(min_length=1, max_length=200)
    content: str = Field(max_length=512_000)


class ProjectCreateInput(BaseModel):
    model_config = ConfigDict(extra="forbid")

    directory: str = Field(min_length=1, max_length=512)
    title: str = Field(min_length=1, max_length=120)
    files: list[ProjectFileSpecInput] = Field(min_length=1, max_length=16)
    entry_file: str | None = Field(default="index.html", max_length=200)
    overwrite: bool = False
    launch_entry: bool = True


class ProjectCreateOutput(BaseModel):
    model_config = ConfigDict(extra="forbid")

    directory: str
    title: str
    created_files: list[str] = Field(default_factory=list)
    entry_path: str | None = None
    launched: bool = False
    total_bytes: int = 0
    ok: bool = True


class FsListTreeInput(BaseModel):
    model_config = ConfigDict(extra="forbid")

    path: str = Field(min_length=1, max_length=512)
    max_depth: int = Field(default=3, ge=1, le=6)
    limit: int = Field(default=120, ge=1, le=300)


class FsListTreeItem(BaseModel):
    model_config = ConfigDict(extra="forbid")

    path: str
    relative_path: str
    name: str
    is_dir: bool
    extension: str = ""
    byte_size: int = 0


class FsListTreeOutput(BaseModel):
    model_config = ConfigDict(extra="forbid")

    root: str
    items: list[FsListTreeItem] = Field(default_factory=list)
    count: int = 0
    truncated: bool = False


class CodeRunInput(BaseModel):
    model_config = ConfigDict(extra="forbid")

    path: str = Field(min_length=1, max_length=512)
    timeout_seconds: float = Field(default=10.0, ge=1.0, le=15.0)
    max_output_chars: int = Field(default=12_000, ge=256, le=32_000)


class CodeRunOutput(BaseModel):
    model_config = ConfigDict(extra="forbid")

    path: str
    interpreter: str
    exit_code: int
    stdout: str = ""
    stderr: str = ""
    timed_out: bool = False
    truncated: bool = False
    duration_ms: float = 0.0
    ok: bool = True


async def _default_macos_app_launcher(app_name: str, target_path: Path | None) -> bool:
    cmd = ["/usr/bin/open", "-a", app_name]
    if target_path is not None:
        cmd.append(str(target_path))
    proc = await asyncio.create_subprocess_exec(
        *cmd,
        stdout=asyncio.subprocess.DEVNULL,
        stderr=asyncio.subprocess.PIPE,
    )
    _, stderr_bytes = await asyncio.wait_for(proc.communicate(), timeout=8.0)
    if proc.returncode != 0:
        from echo_core.security.gate import SecurityGateError

        err = stderr_bytes.decode("utf-8", errors="replace").strip()
        raise SecurityGateError(
            "app_launch_failed",
            f"macOS open returned {proc.returncode}: {err}",
        )
    return True


async def _default_macos_url_launcher(url: str) -> bool:
    proc = await asyncio.create_subprocess_exec(
        "/usr/bin/open",
        url,
        stdout=asyncio.subprocess.DEVNULL,
        stderr=asyncio.subprocess.PIPE,
    )
    _, stderr_bytes = await asyncio.wait_for(proc.communicate(), timeout=8.0)
    if proc.returncode != 0:
        from echo_core.security.gate import SecurityGateError

        err = stderr_bytes.decode("utf-8", errors="replace").strip()
        raise SecurityGateError(
            "browser_launch_failed",
            f"macOS open returned {proc.returncode}: {err}",
        )
    return True


async def _default_macos_file_launcher(target: Path) -> bool:
    proc = await asyncio.create_subprocess_exec(
        "/usr/bin/open",
        str(target),
        stdout=asyncio.subprocess.DEVNULL,
        stderr=asyncio.subprocess.PIPE,
    )
    _, stderr_bytes = await asyncio.wait_for(proc.communicate(), timeout=8.0)
    if proc.returncode != 0:
        from echo_core.security.gate import SecurityGateError

        err = stderr_bytes.decode("utf-8", errors="replace").strip()
        raise SecurityGateError(
            "file_launch_failed",
            f"macOS open returned {proc.returncode}: {err}",
        )
    return True


def register_builtin_tools(
    *,
    registry: ToolRegistry,
    security_gate: SecurityGate,
    verifier: Verifier | None = None,
    rag_retriever: HybridRetriever | None = None,
    web_client: WebResearchClient | None = None,
    allowed_apps: frozenset[str] = DEFAULT_ALLOWED_APPS,
    app_launcher: AppLauncher | None = None,
    url_launcher: UrlLauncher | None = None,
    file_launcher: FileLauncher | None = None,
) -> list[ToolSpec]:
    """Register ECHO's 11 core Tier 0–2 tools and post-condition checks onto `registry`."""
    from echo_core.security.gate import PathContainmentError, SecurityGateError

    resolved_app_launcher = app_launcher or _default_macos_app_launcher
    resolved_url_launcher = url_launcher or _default_macos_url_launcher
    resolved_file_launcher = file_launcher or _default_macos_file_launcher
    resolved_web_client = web_client or WebResearchClient()
    normalized_apps = {name.strip().lower(): name.strip() for name in allowed_apps if name.strip()}

    def _handle_fs_search(args: FsSearchInput) -> FsSearchOutput:
        root_dir = security_gate.validate_path(args.root)
        if not root_dir.exists() or not root_dir.is_dir():
            raise SecurityGateError(
                "invalid_search_root",
                f"Search root '{root_dir}' does not exist or is not a directory.",
            )

        query_lower = args.query.strip().lower() if args.query else None
        matched: list[str] = []
        truncated = False
        iterator = root_dir.rglob("*") if args.recursive else root_dir.glob("*")

        for candidate in sorted(iterator):
            # Refuse symlinks pointing outside allowlisted roots cleanly.
            try:
                resolved = security_gate.validate_path(str(candidate))
            except PathContainmentError:
                continue
            if not resolved.is_file():
                continue
            if not args.pattern.startswith(".") and resolved.name.startswith("."):
                continue
            name_matches = fnmatch.fnmatch(resolved.name, args.pattern)
            if not name_matches:
                continue
            if query_lower and query_lower not in resolved.name.lower():
                continue
            matched.append(str(resolved))
            if len(matched) >= args.max_results:
                truncated = True
                break

        return FsSearchOutput(
            root=str(root_dir),
            matches=matched,
            total_found=len(matched),
            truncated=truncated,
        )

    def _handle_fs_read_excerpt(args: FsReadExcerptInput) -> FsReadExcerptOutput:
        target_file = security_gate.validate_path(args.path)
        if not target_file.exists() or not target_file.is_file():
            raise SecurityGateError(
                "file_not_found",
                f"File '{target_file}' does not exist or is not a regular file.",
            )
        file_size = target_file.stat().st_size
        if file_size > _MAX_READ_FILE_BYTES:
            raise SecurityGateError(
                "file_too_large",
                f"File '{target_file.name}' exceeds {_MAX_READ_FILE_BYTES} byte read limit.",
            )
        raw_bytes = target_file.read_bytes()
        if b"\x00" in raw_bytes:
            raise SecurityGateError(
                "binary_file_rejected",
                f"Refusing binary excerpt read on '{target_file.name}'.",
            )
        text = raw_bytes.decode("utf-8", errors="replace")
        all_lines = text.splitlines()
        start_idx = args.start_line - 1
        end_idx = start_idx + args.max_lines
        slice_lines = all_lines[start_idx:end_idx]
        redacted_excerpt = redact_secrets("\n".join(slice_lines))
        return FsReadExcerptOutput(
            path=str(target_file),
            start_line=args.start_line,
            line_count=len(slice_lines),
            total_lines=len(all_lines),
            excerpt=redacted_excerpt,
        )

    async def _handle_rag_query(args: RagQueryInput) -> RagQueryOutput:
        if rag_retriever is None:
            return RagQueryOutput(query=args.query, hits=[], count=0)
        hits = await rag_retriever.search_async(
            args.query,
            limit=args.limit,
            collections=args.collections,
        )
        serialized = [
            RagQueryHit(
                chunk_id=hit.chunk_id,
                title=Path(hit.source_path).name or hit.source_path,
                collection=hit.collection,
                source_uri=Path(hit.source_path).resolve().as_uri()
                if Path(hit.source_path).is_absolute()
                else hit.source_path,
                page_number=hit.page_number,
                rrf_score=round(hit.rrf_score, 6),
                snippet=redact_secrets(hit.content[:400]),
            )
            for hit in hits
        ]
        return RagQueryOutput(
            query=args.query,
            hits=serialized,
            count=len(serialized),
        )

    def _handle_fs_organize(args: FsOrganizeInput) -> FsOrganizeOutput:
        src = security_gate.validate_path(args.source_path)
        dst = security_gate.validate_path(args.dest_path)

        if not src.exists():
            raise SecurityGateError("source_not_found", f"Source '{src}' does not exist.")
        if src in security_gate.policy.resolved_roots():
            raise SecurityGateError(
                "cannot_move_root",
                "Refusing to move an allowlisted workspace root directory.",
            )
        if dst.exists():
            if not args.overwrite:
                raise SecurityGateError(
                    "destination_exists",
                    f"Destination '{dst}' already exists and overwrite=False.",
                )
            if dst.is_dir():
                raise SecurityGateError(
                    "destination_is_directory",
                    "Refusing destructive directory overwrite via fs.organize.",
                )

        if not dst.parent.exists():
            if args.create_dest_parents:
                dst.parent.mkdir(parents=True, exist_ok=True)
            else:
                raise SecurityGateError(
                    "destination_parent_missing",
                    f"Destination parent '{dst.parent}' does not exist.",
                )

        byte_size = src.stat().st_size if src.is_file() else 0
        shutil.move(str(src), str(dst))
        return FsOrganizeOutput(
            source_path=str(src),
            dest_path=str(dst),
            moved=True,
            byte_size=byte_size,
            ok=True,
        )

    async def _handle_app_open(args: AppOpenInput) -> AppOpenOutput:
        canonical_app = resolve_allowed_app_name(args.app_name, normalized_apps)
        if canonical_app is None:
            raise SecurityGateError(
                "app_not_allowlisted",
                f"Application '{args.app_name}' is not on ECHO's allowlist.",
            )
        validated_target: Path | None = None
        if args.target_path is not None:
            validated_target = security_gate.validate_path(args.target_path)

        launched = resolved_app_launcher(canonical_app, validated_target)
        if hasattr(launched, "__await__"):
            launched_ok = bool(await launched)
        else:
            launched_ok = bool(launched)

        return AppOpenOutput(
            app_name=canonical_app,
            target_path=str(validated_target) if validated_target is not None else None,
            launched=launched_ok,
            ok=launched_ok,
        )

    async def _handle_browser_open_url(args: BrowserOpenUrlInput) -> BrowserOpenUrlOutput:
        validated_url = security_gate.validate_url(args.url)
        parsed = urlparse(validated_url)
        if parsed.scheme.lower() != "https":
            raise SecurityGateError(
                "https_required",
                "browser.open_url strictly permits HTTPS URLs only.",
            )

        opened = resolved_url_launcher(validated_url)
        if hasattr(opened, "__await__"):
            opened_ok = bool(await opened)
        else:
            opened_ok = bool(opened)

        return BrowserOpenUrlOutput(
            url=validated_url,
            opened=opened_ok,
            ok=opened_ok,
        )

    async def _handle_web_wikipedia(args: WebWikipediaInput) -> WebWikipediaOutput:
        try:
            hits = await resolved_web_client.search_wikipedia(
                args.query,
                limit=args.limit,
                lang=args.lang,
            )
        except WebResearchError as exc:
            raise SecurityGateError(exc.code, exc.message) from exc
        except Exception as exc:
            raise SecurityGateError("wikipedia_lookup_failed", str(exc)) from exc
        serialized = [
            WebWikipediaHit(
                title=h.title,
                url=h.url,
                snippet=h.snippet,
                extract=h.extract,
                page_id=h.page_id,
            )
            for h in hits
        ]
        return WebWikipediaOutput(
            query=args.query,
            lang=args.lang.strip().lower(),
            hits=serialized,
            count=len(serialized),
        )

    async def _handle_web_search(args: WebSearchInput) -> WebSearchOutput:
        try:
            hits = await resolved_web_client.search_web(
                args.query,
                limit=args.limit,
            )
        except WebResearchError as exc:
            raise SecurityGateError(exc.code, exc.message) from exc
        except Exception as exc:
            raise SecurityGateError("web_search_failed", str(exc)) from exc
        serialized = [
            WebSearchHitItem(
                title=h.title,
                url=h.url,
                snippet=h.snippet,
                source=h.source,
            )
            for h in hits
        ]
        return WebSearchOutput(
            query=args.query,
            hits=serialized,
            count=len(serialized),
        )

    async def _handle_web_fetch_page(args: WebFetchPageInput) -> WebFetchPageOutput:
        checked_url = security_gate.validate_public_url(args.url)
        try:
            page = await resolved_web_client.fetch_page(
                checked_url,
                max_chars=args.max_chars,
            )
        except WebResearchError as exc:
            raise SecurityGateError(exc.code, exc.message) from exc
        except Exception as exc:
            raise SecurityGateError("web_fetch_failed", str(exc)) from exc
        return WebFetchPageOutput(
            url=page.url,
            final_url=page.final_url,
            title=page.title,
            content_type=page.content_type,
            excerpt=page.excerpt,
            truncated=page.truncated,
        )

    async def _handle_fs_write_file(args: FsWriteFileInput) -> FsWriteFileOutput:
        target = security_gate.validate_path(args.path)
        try:
            validate_write_target_extension(target)
        except ValueError as exc:
            raise SecurityGateError("forbidden_file_type", str(exc)) from exc

        if target.exists():
            if target.is_dir():
                raise SecurityGateError(
                    "destination_is_directory",
                    f"Destination '{target}' is a directory.",
                )
            if not args.overwrite:
                raise SecurityGateError(
                    "destination_exists",
                    f"File '{target.name}' already exists and overwrite=False.",
                )
            existed = True
        else:
            existed = False

        if not target.parent.exists() and not args.create_parents:
            raise SecurityGateError(
                "destination_parent_missing",
                f"Parent directory '{target.parent}' does not exist.",
            )

        try:
            byte_size = atomic_write_utf8(target, args.content)
        except ValueError as exc:
            raise SecurityGateError("write_rejected", str(exc)) from exc

        opened = False
        if args.open_after_write and target.suffix.lower() in {".html", ".htm"}:
            launch_res = resolved_file_launcher(target)
            if hasattr(launch_res, "__await__"):
                opened = bool(await launch_res)
            else:
                opened = bool(launch_res)

        return FsWriteFileOutput(
            path=str(target),
            byte_size=byte_size,
            created=True,
            overwritten=existed,
            opened=opened,
            ok=True,
        )

    async def _handle_project_create(args: ProjectCreateInput) -> ProjectCreateOutput:
        project_dir = security_gate.validate_path(args.directory)
        if project_dir in security_gate.policy.resolved_roots():
            raise SecurityGateError(
                "cannot_overwrite_root",
                "Project directory must be a dedicated subfolder, not a root folder.",
            )
        if project_dir.exists() and project_dir.is_file():
            raise SecurityGateError(
                "destination_is_file",
                f"Project path '{project_dir}' is an existing regular file.",
            )

        normalized_files: list[tuple[Path, str, str]] = []
        total_bytes = 0
        seen_rel: set[str] = set()
        for item in args.files:
            try:
                rel = validate_safe_relative_path(item.relative_path)
            except ValueError as exc:
                raise SecurityGateError("invalid_project_file", str(exc)) from exc
            if rel in seen_rel:
                raise SecurityGateError(
                    "duplicate_project_file",
                    f"Duplicate relative path '{rel}' in project files.",
                )
            seen_rel.add(rel)

            encoded_len = len(item.content.encode("utf-8"))
            total_bytes += encoded_len
            if total_bytes > _MAX_PROJECT_TOTAL_BYTES:
                raise SecurityGateError(
                    "project_too_large",
                    f"Project payload exceeds {_MAX_PROJECT_TOTAL_BYTES} byte limit.",
                )

            project_dir.mkdir(parents=True, exist_ok=True)
            resolved_dest = Path(os.path.realpath(str(project_dir / rel)))
            try:
                resolved_dest.relative_to(project_dir)
            except ValueError as exc:
                raise SecurityGateError(
                    "path_outside_allowlist",
                    f"Project file '{rel}' escapes target directory.",
                ) from exc
            if resolved_dest.exists() and not args.overwrite:
                raise SecurityGateError(
                    "destination_exists",
                    f"Project file '{rel}' already exists and overwrite=False.",
                )
            normalized_files.append((resolved_dest, rel, item.content))

        created_paths: list[str] = []
        for dest_path, _rel, file_content in normalized_files:
            atomic_write_utf8(dest_path, file_content)
            created_paths.append(str(dest_path))

        entry_path: Path | None = None
        if args.entry_file:
            candidate_rel = args.entry_file.strip()
            for dest_path, rel, _ in normalized_files:
                if rel == candidate_rel:
                    entry_path = dest_path
                    break
        if entry_path is None and normalized_files:
            entry_path = normalized_files[0][0]

        launched = False
        if args.launch_entry and entry_path is not None:
            launch_target = (
                entry_path
                if entry_path.suffix.lower() in {".html", ".htm"}
                else project_dir
            )
            launch_res = resolved_file_launcher(launch_target)
            if hasattr(launch_res, "__await__"):
                launched = bool(await launch_res)
            else:
                launched = bool(launch_res)

        return ProjectCreateOutput(
            directory=str(project_dir),
            title=args.title.strip(),
            created_files=created_paths,
            entry_path=str(entry_path) if entry_path is not None else None,
            launched=launched,
            total_bytes=total_bytes,
            ok=True,
        )

    async def _handle_fs_list_tree(args: FsListTreeInput) -> FsListTreeOutput:
        root_dir = security_gate.validate_path(args.path)
        try:
            nodes, truncated = list_directory_tree(
                root_dir,
                max_depth=args.max_depth,
                limit=args.limit,
            )
        except CodeRunnerError as exc:
            raise SecurityGateError(exc.code, exc.message) from exc
        items = [
            FsListTreeItem(
                path=node.path,
                relative_path=node.relative_path,
                name=node.name,
                is_dir=node.is_dir,
                extension=node.extension,
                byte_size=node.byte_size,
            )
            for node in nodes
        ]
        return FsListTreeOutput(
            root=str(root_dir),
            items=items,
            count=len(items),
            truncated=truncated,
        )

    async def _handle_code_run(args: CodeRunInput) -> CodeRunOutput:
        target = security_gate.validate_path(args.path)
        try:
            result = await run_sandboxed_code(
                target,
                timeout_seconds=args.timeout_seconds,
                max_output_chars=args.max_output_chars,
            )
        except CodeRunnerError as exc:
            raise SecurityGateError(exc.code, exc.message) from exc
        return CodeRunOutput(
            path=result.path,
            interpreter=result.interpreter,
            exit_code=result.exit_code,
            stdout=result.stdout,
            stderr=result.stderr,
            timed_out=result.timed_out,
            truncated=result.truncated,
            duration_ms=result.duration_ms,
            ok=True,
        )

    specs = [
        ToolSpec(
            name="fs.search",
            description="Search files inside allowlisted directories cleanly (read-only).",
            risk_tier=RiskTier.READ_ONLY,
            input_model=FsSearchInput,
            output_model=FsSearchOutput,
            handler=_handle_fs_search,  # type: ignore[arg-type]
        ),
        ToolSpec(
            name="fs.read_excerpt",
            description="Read a bounded, secret-redacted text excerpt from an allowlisted file.",
            risk_tier=RiskTier.READ_ONLY,
            input_model=FsReadExcerptInput,
            output_model=FsReadExcerptOutput,
            handler=_handle_fs_read_excerpt,  # type: ignore[arg-type]
        ),
        ToolSpec(
            name="rag.query",
            description="Query indexed local documents using hybrid BM25 + vector retrieval.",
            risk_tier=RiskTier.READ_ONLY,
            input_model=RagQueryInput,
            output_model=RagQueryOutput,
            handler=_handle_rag_query,  # type: ignore[arg-type]
        ),
        ToolSpec(
            name="web.wikipedia",
            description="Search Wikipedia articles and return clean extracts/URLs (read-only).",
            risk_tier=RiskTier.READ_ONLY,
            input_model=WebWikipediaInput,
            output_model=WebWikipediaOutput,
            handler=_handle_web_wikipedia,  # type: ignore[arg-type]
        ),
        ToolSpec(
            name="web.search",
            description="Search the public Internet for free links and snippets (read-only).",
            risk_tier=RiskTier.READ_ONLY,
            input_model=WebSearchInput,
            output_model=WebSearchOutput,
            handler=_handle_web_search,  # type: ignore[arg-type]
        ),
        ToolSpec(
            name="web.fetch_page",
            description="Fetch readable text from a public HTTP/HTTPS URL (SSRF-safe, read-only).",
            risk_tier=RiskTier.READ_ONLY,
            input_model=WebFetchPageInput,
            output_model=WebFetchPageOutput,
            handler=_handle_web_fetch_page,  # type: ignore[arg-type]
        ),
        ToolSpec(
            name="fs.write_file",
            description=(
                "Write a validated UTF-8 text/code file inside approved folders "
                "(requires approval)."
            ),
            risk_tier=RiskTier.DESTRUCTIVE_EXTERNAL,
            input_model=FsWriteFileInput,
            output_model=FsWriteFileOutput,
            handler=_handle_fs_write_file,  # type: ignore[arg-type]
        ),
        ToolSpec(
            name="project.create",
            description=(
                "Create a multi-file runnable project or HTML5 game inside approved folders "
                "and launch it (requires approval)."
            ),
            risk_tier=RiskTier.DESTRUCTIVE_EXTERNAL,
            input_model=ProjectCreateInput,
            output_model=ProjectCreateOutput,
            handler=_handle_project_create,  # type: ignore[arg-type]
        ),
        ToolSpec(
            name="fs.list_tree",
            description="List files and subfolders inside an approved directory (read-only).",
            risk_tier=RiskTier.READ_ONLY,
            input_model=FsListTreeInput,
            output_model=FsListTreeOutput,
            handler=_handle_fs_list_tree,  # type: ignore[arg-type]
        ),
        ToolSpec(
            name="code.run",
            description=(
                "Run an allowlisted local script (.py/.js/.mjs/.swift) without shell "
                "expansion and capture bounded console output (requires approval)."
            ),
            risk_tier=RiskTier.GUI_AUTOMATION,
            input_model=CodeRunInput,
            output_model=CodeRunOutput,
            handler=_handle_code_run,  # type: ignore[arg-type]
        ),
        ToolSpec(
            name="fs.organize",
            description="Move or rename files inside approved folders (requires approval).",
            risk_tier=RiskTier.DESTRUCTIVE_EXTERNAL,
            input_model=FsOrganizeInput,
            output_model=FsOrganizeOutput,
            handler=_handle_fs_organize,  # type: ignore[arg-type]
        ),
        ToolSpec(
            name="app.open",
            description="Open an allowlisted macOS application (and optional allowlisted path).",
            risk_tier=RiskTier.DESTRUCTIVE_EXTERNAL,
            input_model=AppOpenInput,
            output_model=AppOpenOutput,
            handler=_handle_app_open,  # type: ignore[arg-type]
        ),
        ToolSpec(
            name="browser.open_url",
            description="Open an allowlisted HTTPS URL in the browser (requires approval).",
            risk_tier=RiskTier.DESTRUCTIVE_EXTERNAL,
            input_model=BrowserOpenUrlInput,
            output_model=BrowserOpenUrlOutput,
            handler=_handle_browser_open_url,  # type: ignore[arg-type]
        ),
    ]

    for spec in specs:
        registry.register(spec, replace=True)

    if verifier is not None:
        verifier.register_post_condition(
            "fs.organize",
            lambda out, _args: _verify_fs_organize(out),  # type: ignore[arg-type]
        )
        verifier.register_post_condition(
            "fs.read_excerpt",
            lambda out, _args: isinstance(out, FsReadExcerptOutput)
            and os.path.exists(out.path),
        )
        verifier.register_post_condition(
            "fs.search",
            lambda out, _args: isinstance(out, FsSearchOutput)
            and os.path.isdir(out.root),
        )
        verifier.register_post_condition(
            "web.wikipedia",
            lambda out, _args: isinstance(out, WebWikipediaOutput),
        )
        verifier.register_post_condition(
            "web.search",
            lambda out, _args: isinstance(out, WebSearchOutput),
        )
        verifier.register_post_condition(
            "web.fetch_page",
            lambda out, _args: isinstance(out, WebFetchPageOutput)
            and bool(out.final_url),
        )
        verifier.register_post_condition(
            "fs.write_file",
            lambda out, _args: _verify_fs_write_file(out),  # type: ignore[arg-type]
        )
        verifier.register_post_condition(
            "project.create",
            lambda out, _args: _verify_project_create(out),  # type: ignore[arg-type]
        )
        verifier.register_post_condition(
            "fs.list_tree",
            lambda out, _args: isinstance(out, FsListTreeOutput)
            and os.path.isdir(out.root),
        )
        verifier.register_post_condition(
            "code.run",
            lambda out, _args: isinstance(out, CodeRunOutput)
            and isinstance(out.exit_code, int),
        )

    return specs


def _verify_fs_write_file(out: Any) -> tuple[bool, str]:
    if not isinstance(out, FsWriteFileOutput):
        return False, "Unexpected fs.write_file output type."
    target = Path(out.path)
    if not target.is_file():
        return False, f"Post-condition failed: written file '{out.path}' missing."
    return True, "Verified written file exists on disk."


def _verify_project_create(out: Any) -> tuple[bool, str]:
    if not isinstance(out, ProjectCreateOutput):
        return False, "Unexpected project.create output type."
    if not out.created_files:
        return False, "Post-condition failed: project created 0 files."
    for file_path in out.created_files:
        if not Path(file_path).is_file():
            return False, f"Post-condition failed: project file '{file_path}' missing."
    return True, f"Verified {len(out.created_files)} project file(s) exist on disk."


def _verify_fs_organize(out: Any) -> tuple[bool, str]:
    if not isinstance(out, FsOrganizeOutput):
        return False, "Unexpected fs.organize output type."
    dst_exists = Path(out.dest_path).exists()
    src_exists = Path(out.source_path).exists()
    if not dst_exists:
        return False, f"Post-condition failed: destination '{out.dest_path}' missing."
    if src_exists and out.source_path != out.dest_path:
        return False, f"Post-condition failed: source '{out.source_path}' still remains."
    return True, "Verified destination exists and source moved cleanly."
