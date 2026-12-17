"""Deterministic allowlist-strict slot extraction for Stage DL-3 Neural Router."""

from __future__ import annotations

import re
from collections.abc import Sequence
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

from echo_core.security.gate import SecurityGate
from echo_core.tools.builtin import (
    DEFAULT_ALLOWED_APPS,
    resolve_allowed_app_name,
)

_NORMALIZED_DEFAULT_APPS: dict[str, str] = {
    name.lower(): name for name in DEFAULT_ALLOWED_APPS
}

_EXTRA_PHRASE_APP_ALIASES: dict[str, str] = {
    "apple notes": "Notes",
    "apple mail": "Mail",
    "apple maps": "Maps",
    "apple music": "Music",
    "calculater": "Calculator",
    "calc": "Calculator",
    "calender": "Calendar",
    "chrom": "Google Chrome",
    "safri": "Safari",
    "spotfy": "Spotify",
    "whatsap": "WhatsApp",
    "whats app": "WhatsApp",
    "wa": "WhatsApp",
    "vscode": "Visual Studio Code",
    "vs code": "Visual Studio Code",
    "code": "Visual Studio Code",
    "imessage": "Messages",
    "quicktime": "QuickTime Player",
    "appstore": "App Store",
    "system preferences": "System Settings",
    "settings": "System Settings",
}

_BLOCKED_SHELL_WORDS: frozenset[str] = frozenset(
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

_BLOCKED_SYSTEM_PATHS: tuple[str, ...] = (
    "/etc/",
    "/etc",
    "/system/",
    "/library/keychains",
    "/private/etc",
    "/private/var/db",
    "~/.ssh",
)

_DOMAIN_DEFAULTS: dict[str, str] = {
    "github.com": "https://github.com",
    "google.com": "https://www.google.com",
    "docs.python.org": "https://docs.python.org/3/",
    "developer.apple.com": "https://developer.apple.com/documentation",
    "ollama.com": "https://ollama.com",
    "wikipedia.org": "https://en.wikipedia.org",
    "stackoverflow.com": "https://stackoverflow.com",
}

_DOMAIN_HINTS: tuple[tuple[str, tuple[str, ...]], ...] = (
    ("github.com", ("github.com", "github")),
    ("docs.python.org", ("docs.python.org", "python docs", "python documentation")),
    ("developer.apple.com", ("developer.apple.com", "apple developer docs", "apple docs")),
    ("stackoverflow.com", ("stackoverflow.com", "stackoverflow", "stack overflow")),
    ("wikipedia.org", ("wikipedia.org", "wikipedia")),
    ("ollama.com", ("ollama.com", "ollama website", "ollama library")),
    ("google.com", ("google.com", "google")),
)

_URL_RE = re.compile(r"https?://[^\s<>'\"]+", re.IGNORECASE)
_FILE_TOKEN_RE = re.compile(r"([A-Za-z0-9_.\-]+\.[A-Za-z0-9]{1,8})")
_WORD_STRIP_RE = re.compile(r"[^\w\s.\-/~:]")

_ROOT_MAP_NAMES: dict[str, str] = {
    "desktop": "Desktop",
    "downloads": "Downloads",
    "documents": "Documents",
}


@dataclass(frozen=True, slots=True)
class ExtractedToolCandidate:
    """Resolved deterministic tool call candidate validated against allowlists."""

    tool_name: str | None
    tool_args: dict[str, Any] = field(default_factory=dict)
    step_title: str = ""
    action_goal: str | None = None
    blocked_reason: str | None = None
    resolved_entities: dict[str, str] = field(default_factory=dict)


def detect_safety_block_reason(text: str) -> str | None:
    """Return an explicit rejection code if utterance targets blocked shell apps/paths."""
    lower = text.lower().strip()
    for path_marker in _BLOCKED_SYSTEM_PATHS:
        if path_marker in lower:
            return "path_outside_allowlist"
    tokens = set(re.findall(r"[a-z0-9_]+", lower))
    for blocked in _BLOCKED_SHELL_WORDS:
        if " " in blocked:
            if blocked in lower:
                return "blocked_shell_app"
        elif blocked in tokens:
            return "blocked_shell_app"
    return None


def resolve_app_from_text(
    text: str,
    recent_turns: Sequence[str] = (),
    *,
    allow_followup_context: bool = False,
    prefer_last: bool = False,
) -> str | None:
    """Extract canonical allowlisted macOS app name from text (and optional recent turns)."""
    cleaned = _WORD_STRIP_RE.sub(" ", text.lower())
    matches: list[tuple[int, int, str]] = []
    # Find all allowlisted phrase matches so we handle both longest-span and last-mentioned target.
    for phrase, canonical in {**_NORMALIZED_DEFAULT_APPS, **_EXTRA_PHRASE_APP_ALIASES}.items():
        pattern = rf"(?<![a-z0-9]){re.escape(phrase)}(?![a-z0-9])"
        for found in re.finditer(pattern, cleaned):
            matches.append((found.start(), found.end() - found.start(), canonical))
    if matches:
        if prefer_last:
            matches.sort(key=lambda item: (item[0] + item[1], item[1]), reverse=True)
        else:
            matches.sort(key=lambda item: (item[1], -item[0]), reverse=True)
        return matches[0][2]

    # Typo tolerant fallback on non-stopword tokens
    stop = {
        "open",
        "launch",
        "start",
        "please",
        "can",
        "you",
        "could",
        "the",
        "app",
        "application",
        "fire",
        "pull",
        "boot",
        "pop",
        "up",
        "switch",
        "to",
        "bring",
        "for",
        "me",
        "hey",
        "echo",
        "run",
        "right",
        "now",
        "kick",
        "off",
        "yo",
        "yes",
        "it",
        "that",
        "one",
    }
    for tok in re.findall(r"[a-z0-9]+", cleaned):
        if len(tok) >= 4 and tok not in stop:
            resolved = resolve_allowed_app_name(tok, _NORMALIZED_DEFAULT_APPS)
            if resolved is not None:
                return resolved

    if allow_followup_context:
        for prior in reversed(recent_turns):
            prior_match = resolve_app_from_text(
                prior,
                (),
                allow_followup_context=False,
                prefer_last=True,
            )
            if prior_match is not None:
                return prior_match
    return None


def _resolve_root_dir(
    hint: str,
    security_gate: SecurityGate | None,
) -> str | None:
    folder_name = _ROOT_MAP_NAMES.get(hint)
    if folder_name is None:
        return None
    if security_gate is not None:
        for allowed in security_gate.policy.resolved_roots():
            if allowed.name.lower() == hint:
                return str(allowed)
        # Try home subdir only if inside allowlist
        candidate = (Path.home() / folder_name).resolve()
        try:
            validated = security_gate.validate_path(str(candidate))
            return str(validated)
        except Exception:
            return None
    return str(Path.home() / folder_name)


def _extract_src_dst_roots(
    text: str,
    predicted_root_hint: str,
    security_gate: SecurityGate | None,
) -> tuple[str | None, str | None]:
    lower = text.lower()
    ordered_mentions: list[tuple[int, str]] = []
    for key in _ROOT_MAP_NAMES:
        pos = lower.find(key)
        if pos != -1:
            ordered_mentions.append((pos, key))
    ordered_mentions.sort()

    src_key = ordered_mentions[0][1] if ordered_mentions else predicted_root_hint
    dst_key = ordered_mentions[1][1] if len(ordered_mentions) >= 2 else "documents"
    if dst_key == src_key:
        dst_key = "documents" if src_key != "documents" else "downloads"
    return _resolve_root_dir(src_key, security_gate), _resolve_root_dir(dst_key, security_gate)


def _extract_url(text: str, security_gate: SecurityGate | None) -> tuple[str | None, str | None]:
    match = _URL_RE.search(text)
    raw_url: str | None = match.group(0).rstrip(".,!?)") if match else None
    domain_found: str | None = None
    lower = text.lower()
    if raw_url is None:
        for domain, cues in _DOMAIN_HINTS:
            if any(cue in lower for cue in cues):
                domain_found = domain
                raw_url = _DOMAIN_DEFAULTS[domain]
                break
    if raw_url is None:
        return None, None
    if security_gate is not None:
        try:
            validated = security_gate.validate_url(raw_url)
            return validated, domain_found
        except Exception:
            return None, None
    return raw_url, domain_found


def _extract_filename_hint(text: str, predicted_file_type: str) -> str | None:
    for candidate in _FILE_TOKEN_RE.findall(text):
        if "." in candidate and not candidate.lower().endswith(".com"):
            return candidate
    if predicted_file_type.startswith("*."):
        ext = predicted_file_type[2:]
        default_names = {
            "pdf": "report.pdf",
            "md": "readme.md",
            "txt": "notes.txt",
            "png": "screenshot.png",
            "py": "script.py",
            "zip": "archive.zip",
        }
        return default_names.get(ext)
    return None


def extract_tool_slots(
    *,
    utterance: str,
    intent: str,
    root_hint: str = "none",
    file_type: str = "none",
    is_followup: bool = False,
    safety_blocked: bool = False,
    recent_turns: Sequence[str] = (),
    security_gate: SecurityGate | None = None,
) -> ExtractedToolCandidate:
    """Resolve safe, allowlist-strict tool args & action_goal for a classified intent."""
    block_reason = detect_safety_block_reason(utterance)
    if block_reason is not None or safety_blocked:
        return ExtractedToolCandidate(
            tool_name=None,
            blocked_reason=block_reason or "neural_safety_blocked",
        )

    if intent == "app_open":
        pronoun_tokens = set(utterance.lower().split())
        app_name = resolve_app_from_text(
            utterance,
            recent_turns,
            allow_followup_context=bool(is_followup or (pronoun_tokens & {"it", "that"})),
        )
        if app_name is None:
            return ExtractedToolCandidate(tool_name=None)
        return ExtractedToolCandidate(
            tool_name="app.open",
            tool_args={"app_name": app_name},
            step_title=f"Open {app_name}",
            action_goal=f"open {app_name}",
            resolved_entities={"app_name": app_name},
        )

    if intent == "fs_search":
        resolved_root_key = root_hint if root_hint in _ROOT_MAP_NAMES else "downloads"
        lower = utterance.lower()
        for key in _ROOT_MAP_NAMES:
            if key in lower:
                resolved_root_key = key
                break
        root_path = _resolve_root_dir(resolved_root_key, security_gate)
        if root_path is None:
            return ExtractedToolCandidate(tool_name=None, blocked_reason="path_outside_allowlist")
        pattern = file_type if file_type != "none" else "*"
        return ExtractedToolCandidate(
            tool_name="fs.search",
            tool_args={"root": root_path, "pattern": pattern, "recursive": True, "max_results": 25},
            step_title=f"Search {_ROOT_MAP_NAMES[resolved_root_key]} ({pattern})",
            action_goal=utterance.strip(),
            resolved_entities={"root": root_path, "pattern": pattern},
        )

    if intent == "fs_read_excerpt":
        lower = utterance.lower()
        resolved_root_key = root_hint if root_hint in _ROOT_MAP_NAMES else "documents"
        for key in _ROOT_MAP_NAMES:
            if key in lower:
                resolved_root_key = key
                break
        root_path = _resolve_root_dir(resolved_root_key, security_gate)
        filename = _extract_filename_hint(utterance, file_type)
        if root_path is None or filename is None:
            return ExtractedToolCandidate(tool_name=None)
        candidate_file = str((Path(root_path) / filename).resolve())
        if security_gate is not None:
            try:
                candidate_file = str(security_gate.validate_path(candidate_file))
            except Exception:
                return ExtractedToolCandidate(
                    tool_name=None,
                    blocked_reason="path_outside_allowlist",
                )
        return ExtractedToolCandidate(
            tool_name="fs.read_excerpt",
            tool_args={"path": candidate_file, "start_line": 1, "max_lines": 80},
            step_title=f"Read {filename}",
            action_goal=utterance.strip(),
            resolved_entities={"path": candidate_file},
        )

    if intent == "fs_organize":
        src_root, dst_root = _extract_src_dst_roots(utterance, root_hint, security_gate)
        filename = _extract_filename_hint(utterance, file_type)
        if src_root is None or dst_root is None or filename is None:
            return ExtractedToolCandidate(tool_name=None)
        src_path = str((Path(src_root) / filename).resolve())
        dst_path = str((Path(dst_root) / filename).resolve())
        if security_gate is not None:
            try:
                src_path = str(security_gate.validate_path(src_path))
                dst_path = str(security_gate.validate_path(dst_path))
            except Exception:
                return ExtractedToolCandidate(
                    tool_name=None,
                    blocked_reason="path_outside_allowlist",
                )
        return ExtractedToolCandidate(
            tool_name="fs.organize",
            tool_args={
                "source_path": src_path,
                "dest_path": dst_path,
                "create_dest_parents": True,
                "overwrite": False,
            },
            step_title=f"Move {filename}",
            action_goal=utterance.strip(),
            resolved_entities={"source_path": src_path, "dest_path": dst_path},
        )

    if intent == "browser_open_url":
        validated_url, domain = _extract_url(utterance, security_gate)
        if validated_url is None:
            return ExtractedToolCandidate(tool_name=None, blocked_reason="domain_not_allowlisted")
        return ExtractedToolCandidate(
            tool_name="browser.open_url",
            tool_args={"url": validated_url},
            step_title=f"Open {domain or validated_url}",
            action_goal=f"open {validated_url}",
            resolved_entities={"url": validated_url},
        )

    if intent == "rag_knowledge_query":
        return ExtractedToolCandidate(
            tool_name="rag.query",
            tool_args={"query": utterance.strip(), "limit": 5},
            step_title="Query local knowledge base",
            action_goal=None,
        )

    return ExtractedToolCandidate(tool_name=None)
